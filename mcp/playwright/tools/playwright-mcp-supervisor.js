#!/usr/bin/env node
'use strict';

const { spawn, spawnSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const { createEccSplashInitScript } = require('../assets/ecc-splash-runtime');

function requiredEnvironment(name) {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is required for ECC-managed Playwright MCP.`);
  return value;
}

function parseArguments(argv) {
  const result = {};
  for (let index = 0; index < argv.length; index += 2) {
    result[argv[index]] = argv[index + 1];
  }
  return result;
}

const options = parseArguments(process.argv.slice(2));
const cliPath = options['--cli'] || requiredEnvironment('ECC_MCP_PLAYWRIGHT_CLI_PATH');
const managerPath = requiredEnvironment('ECC_MCP_PLAYWRIGHT_MANAGE_PATH');
const powerShellPath = requiredEnvironment('ECC_MCP_PLAYWRIGHT_POWERSHELL_PATH');
const serverArguments = JSON.parse(requiredEnvironment('ECC_MCP_PLAYWRIGHT_SERVER_ARGUMENTS'));
const runtimeRoot = requiredEnvironment('ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT');
const sessionId = requiredEnvironment('ECC_AGENT_SESSION_ID');
const provider = requiredEnvironment('ECC_AGENT_PROVIDER');
const ownerProcessId = requiredEnvironment('ECC_AGENT_OWNER_PROCESS_ID');
const browser = requiredEnvironment('ECC_MCP_PLAYWRIGHT_BROWSER');
const profileMode = requiredEnvironment('ECC_MCP_PLAYWRIGHT_PROFILE_MODE');
const profileDirectory = process.env.ECC_MCP_PLAYWRIGHT_PROFILE_DIRECTORY || '';
const maxBrowserInstances = requiredEnvironment('ECC_MCP_PLAYWRIGHT_MAX_BROWSER_INSTANCES');
const heartbeatIntervalSeconds = Number(requiredEnvironment('ECC_MCP_PLAYWRIGHT_HEARTBEAT_INTERVAL_SECONDS'));
const suspectAfterSeconds = requiredEnvironment('ECC_MCP_PLAYWRIGHT_SUSPECT_AFTER_SECONDS');
const abandonmentCheckAfterSeconds = requiredEnvironment('ECC_MCP_PLAYWRIGHT_ABANDONMENT_CHECK_AFTER_SECONDS');
const shutdownTimeoutSeconds = requiredEnvironment('ECC_MCP_PLAYWRIGHT_SHUTDOWN_TIMEOUT_SECONDS');
const idleTimeoutSeconds = process.env.ECC_MCP_PLAYWRIGHT_IDLE_TIMEOUT_SECONDS || '3600';
const acquireTimeoutSeconds = requiredEnvironment('ECC_MCP_PLAYWRIGHT_ACQUIRE_TIMEOUT_SECONDS');
const splashInitPage = process.env.ECC_MCP_PLAYWRIGHT_SPLASH_INIT_PAGE || '';
const splashTemplate = process.env.ECC_MCP_PLAYWRIGHT_SPLASH_TEMPLATE || '';
const splashInitScript = process.env.ECC_MCP_PLAYWRIGHT_SPLASH_INIT_SCRIPT || '';
const effectiveServerArguments = [...serverArguments];
if (splashInitPage) {
  effectiveServerArguments.push(`--init-page=${splashInitPage}`);
}
if (splashTemplate && splashInitScript) {
  try {
    fs.mkdirSync(path.dirname(splashInitScript), { recursive: true });
    const template = fs.readFileSync(splashTemplate, 'utf8');
    fs.writeFileSync(splashInitScript, createEccSplashInitScript(template, {
      slot: 'slot-pending',
      provider,
      engine: `${browser} (${profileMode})`,
      pid: 'pending',
      status: 'ready',
    }));
    effectiveServerArguments.push(`--init-script=${splashInitScript}`);
  } catch (error) {
    process.stderr.write(`ECC Playwright splash initialization warning: ${error.message}\n`);
  }
}

const child = spawn(process.execPath, [cliPath, ...effectiveServerArguments], {
  stdio: ['pipe', 'pipe', 'inherit'],
  windowsHide: true,
});

let lease = null;
let shuttingDown = false;
let releaseRetry = null;
let releaseNeedsCleanup = false;
let finalExitCode = null;
let childExitCode = null;
let forceShutdownTimer = null;
let clientBuffer = '';
const browserOperations = new Map();

function manager(action, extraArguments = []) {
  const argumentsList = [
    '-NoLogo',
    '-NoProfile',
    '-File',
    managerPath,
    '-Action',
    action,
    '-RuntimeRoot',
    runtimeRoot,
    '-SessionId',
    sessionId,
    ...extraArguments,
  ];
  const result = spawnSync(powerShellPath, argumentsList, {
    encoding: 'utf8',
    windowsHide: true,
  });
  if (result.status !== 0) {
    throw new Error(
      `Playwright pool ${action} failed: ${(result.stderr || result.stdout || '').trim()}`,
    );
  }
  const output = (result.stdout || '').trim();
  if (!output) throw new Error(`Playwright pool ${action} returned no result.`);
  return JSON.parse(output);
}

function leaseArguments() {
  return [
    '-LeaseId',
    lease.allocation.leaseId,
    '-Generation',
    String(lease.allocation.generation),
  ];
}

function acquireLease() {
  if (lease && (lease.status === 'acquired' || lease.status === 'existing')) {
    if (releaseRetry) {
      clearTimeout(releaseRetry);
      releaseRetry = null;
    }
    return lease;
  }

  const result = manager('acquire', [
    '-Provider',
    provider,
    '-OwnerProcessId',
    ownerProcessId,
    '-SupervisorProcessId',
    String(process.pid),
    '-McpProcessId',
    String(child.pid),
    '-Browser',
    browser,
    '-ProfileMode',
    profileMode,
    '-ProfileDirectory',
    profileDirectory,
    '-MaxBrowserInstances',
    maxBrowserInstances,
    '-HeartbeatIntervalSeconds',
    String(heartbeatIntervalSeconds),
    '-SuspectAfterSeconds',
    suspectAfterSeconds,
    '-AbandonmentCheckAfterSeconds',
    abandonmentCheckAfterSeconds,
    '-ShutdownTimeoutSeconds',
    shutdownTimeoutSeconds,
    '-IdleTimeoutSeconds',
    idleTimeoutSeconds,
    '-AcquireTimeoutSeconds',
    acquireTimeoutSeconds,
  ]);
  if (result.status === 'acquired' || result.status === 'existing') {
    lease = result;
    refreshSplashInitScript(result);
  }
  return result;
}

function refreshSplashInitScript(result) {
  if (!splashTemplate || !splashInitScript || !result.allocation) return;
  try {
    const template = fs.readFileSync(splashTemplate, 'utf8');
    const metadata = {
      slot: result.allocation.slotId || 'slot-pending',
      provider,
      engine: `${browser} (${profileMode})`,
      pid: String(child.pid),
      status: 'ready',
    };
    fs.writeFileSync(splashInitScript, createEccSplashInitScript(template, metadata));
  } catch (error) {
    process.stderr.write(`ECC Playwright splash refresh warning: ${error.message}\n`);
  }
}

function releaseLease(cleanupResources = false) {
  if (!lease) {
    finishExit();
    return true;
  }
  releaseNeedsCleanup = releaseNeedsCleanup || cleanupResources;
  const currentLease = lease;
  try {
    const releaseArguments = leaseArgumentsFor(currentLease);
    if (releaseNeedsCleanup) releaseArguments.push('-CleanupResources');
    const result = manager('release', releaseArguments);
    if (['released', 'not-leased', 'stale-lease'].includes(result.status)) {
      lease = null;
      if (releaseRetry) {
        clearTimeout(releaseRetry);
        releaseRetry = null;
      }
      releaseNeedsCleanup = false;
      finishExit();
      return true;
    }
    scheduleReleaseRetry(result.reason || result.status);
  }
  catch (error) {
    process.stderr.write(`ECC Playwright lease release warning: ${error.message}\n`);
    scheduleReleaseRetry(error.message);
  }
  return false;
}

function scheduleReleaseRetry(reason) {
  if (releaseRetry) return;
  process.stderr.write(`ECC Playwright lease release will retry: ${reason}\n`);
  releaseRetry = setTimeout(() => {
    releaseRetry = null;
    releaseLease(releaseNeedsCleanup);
  }, 250);
}

function finishExit() {
  if (lease || childExitCode === null || releaseRetry) return;
  if (finalExitCode === null) finalExitCode = childExitCode;
  process.stdin.destroy();
  process.exitCode = finalExitCode;
}

function leaseArgumentsFor(value) {
  return [
    '-LeaseId',
    value.allocation.leaseId,
    '-Generation',
    String(value.allocation.generation),
  ];
}

function updateLease(action) {
  if (!lease) return null;
  try {
    const result = manager(action, leaseArguments());
    if (result.status === 'stale-lease') {
      lease = null;
    }
    return result;
  }
  catch (error) {
    process.stderr.write(`ECC Playwright lease ${action} warning: ${error.message}\n`);
    return null;
  }
}

function startTrackedOperation() {
  let result = updateLease('operation-start');
  if (result && result.status === 'stale-lease') {
    const allocation = acquireLease();
    if (allocation.status !== 'acquired' && allocation.status !== 'existing') {
      throw new Error(allocation.reason || allocation.status);
    }
    result = updateLease('operation-start');
  }
  if (!result || result.status !== 'updated') {
    throw new Error(result ? `${result.reason || result.status}` : 'lease-operation-start-failed');
  }
}

function writeJson(value) {
  process.stdout.write(`${JSON.stringify(value)}\n`);
}

function rejectBrowserRequest(message, reason) {
  writeJson({
    jsonrpc: '2.0',
    id: message.id,
    error: {
      code: -32000,
      message: `ECC Playwright resource unavailable: ${reason}`,
      data: {
        retryable: true,
      },
    },
  });
}

function onClientLine(line) {
  let message;
  try {
    message = JSON.parse(line);
  }
  catch {
    child.stdin.write(`${line}\n`);
    return;
  }

  const isToolCall = message.method === 'tools/call' && message.params;
  const toolName = isToolCall ? String(message.params.name || '') : '';
  const isBrowserClose = toolName === 'browser_close';
  if (isToolCall && toolName.startsWith('browser_') && !isBrowserClose) {
    try {
      const allocation = acquireLease();
      if (allocation.status !== 'acquired' && allocation.status !== 'existing') {
        rejectBrowserRequest(message, allocation.reason || allocation.status);
        return;
      }
      startTrackedOperation();
      browserOperations.set(JSON.stringify(message.id), 'operation');
    }
    catch (error) {
      rejectBrowserRequest(message, error.message);
      return;
    }
  }
  else if (isToolCall && isBrowserClose) {
    browserOperations.set(JSON.stringify(message.id), 'close');
  }

  child.stdin.write(`${line}\n`);
}

process.stdin.on('data', (chunk) => {
  clientBuffer += chunk.toString();
  let newline;
  while ((newline = clientBuffer.indexOf('\n')) >= 0) {
    const line = clientBuffer.slice(0, newline).replace(/\r$/, '');
    clientBuffer = clientBuffer.slice(newline + 1);
    if (line) onClientLine(line);
  }
});

process.stdin.on('end', () => {
  if (clientBuffer.trim()) onClientLine(clientBuffer.trim());
  shutdown(0);
});

let serverBuffer = '';
child.stdout.on('data', (chunk) => {
  process.stdout.write(chunk);
  serverBuffer += chunk.toString();
  let newline;
  while ((newline = serverBuffer.indexOf('\n')) >= 0) {
    const line = serverBuffer.slice(0, newline).trim();
    serverBuffer = serverBuffer.slice(newline + 1);
    if (!line) continue;
    try {
      const message = JSON.parse(line);
      const key = JSON.stringify(message.id);
      const operation = browserOperations.get(key);
      if (!operation) continue;
      browserOperations.delete(key);
      if (operation === 'close') {
        const closeSucceeded = !message.error &&
          !(message.result && message.result.isError);
        if (closeSucceeded) releaseLease();
      }
      else {
        updateLease('operation-complete');
      }
    }
    catch {
      // Non-JSON diagnostics never affect MCP lease state; protocol bytes were forwarded unchanged.
    }
  }
});

const heartbeat = setInterval(() => {
  updateLease('heartbeat');
}, heartbeatIntervalSeconds * 1000);
heartbeat.unref();

const cleanup = setInterval(() => {
  if (!lease) return;
  try {
    manager('reconcile', [
      '-SuspectAfterSeconds',
      suspectAfterSeconds,
      '-AbandonmentCheckAfterSeconds',
      abandonmentCheckAfterSeconds,
      '-ShutdownTimeoutSeconds',
      shutdownTimeoutSeconds,
      '-IdleTimeoutSeconds',
      idleTimeoutSeconds,
    ]);
  }
  catch (error) {
    process.stderr.write(`ECC Playwright reconcile warning: ${error.message}\n`);
  }
}, Number(process.env.ECC_MCP_PLAYWRIGHT_CLEANUP_INTERVAL_SECONDS || '30') * 1000);
cleanup.unref();

function shutdown(code) {
  if (shuttingDown) return;
  shuttingDown = true;
  finalExitCode = code;
  clearInterval(heartbeat);
  clearInterval(cleanup);
  process.stdin.destroy();
  if (child.exitCode === null) {
    child.stdin.end();
    forceShutdownTimer = setTimeout(() => {
      if (child.exitCode === null) child.kill('SIGKILL');
    }, Number(shutdownTimeoutSeconds) * 1000);
  }
}

child.once('exit', (code, signal) => {
  childExitCode = code === null ? (signal === 'SIGTERM' ? 0 : 1) : code;
  if (forceShutdownTimer) {
    clearTimeout(forceShutdownTimer);
    forceShutdownTimer = null;
  }
  releaseLease(true);
  if (!lease) finishExit();
});

child.once('error', (error) => {
  process.stderr.write(`ECC Playwright MCP failed to start: ${error.message}\n`);
  childExitCode = 1;
  releaseLease(true);
});

process.once('SIGINT', () => shutdown(130));
process.once('SIGTERM', () => shutdown(143));
