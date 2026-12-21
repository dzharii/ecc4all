const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { spawn, spawnSync } = require('node:child_process');

const argumentsList = process.argv.slice(2);
function argument(name) {
  const index = argumentsList.indexOf(name);
  if (index < 0 || !argumentsList[index + 1]) throw new Error(`Missing ${name}`);
  return argumentsList[index + 1];
}
const configuration = JSON.parse(readFileSync(argument('--config'), 'utf8'));
const managerPath = argument('--manager');
const powerShellPath = argument('--pwsh');
const runBrowser = argumentsList.includes('--run-browser');
const clients = [];

function connectServer(name) {
  const server = configuration.mcpServers[name];
  const environment = { ...process.env, ...server.env };
  if (name === 'ecc-playwright-private') {
    // The private launcher must not inherit another workflow's saved state or config.
    environment.PLAYWRIGHT_MCP_STORAGE_STATE = `${process.env.ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT}/unused-state.json`;
    environment.PLAYWRIGHT_MCP_CONFIG = `${process.env.ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT}/unused-config.json`;
  }
  const child = spawn(server.command, server.args, {
    env: environment,
    stdio: ['pipe', 'pipe', 'inherit'],
    windowsHide: true,
    shell: process.platform === 'win32',
  });
  let buffer = '';
  let nextId = 1;
  let exited = false;
  const pending = new Map();
  const exit = new Promise((resolve) => {
    function finish(error) {
      if (exited) return;
      exited = true;
      for (const request of pending.values()) {
        clearTimeout(request.timer);
        request.reject(error || new Error(`${name} exited before responding`));
      }
      pending.clear();
      resolve();
    }
    child.once('error', finish);
    child.once('exit', () => finish());
  });
  child.stdout.on('data', (chunk) => {
    buffer += chunk.toString();
    let newline;
    while ((newline = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, newline);
      buffer = buffer.slice(newline + 1);
      let message;
      try { message = JSON.parse(line); } catch { continue; }
      const request = pending.get(message.id);
      if (!request) continue;
      clearTimeout(request.timer);
      pending.delete(message.id);
      if (message.error || message.result?.isError) {
        request.reject(new Error(`${name}: ${JSON.stringify(message.error || message.result)}`));
      } else {
        request.resolve(message.result);
      }
    }
  });
  function send(method, params, timeout = 60000) {
    const id = nextId++;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(new Error(`${name}: timed out waiting for ${method}`));
      }, timeout);
      pending.set(id, { resolve, reject, timer });
      child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', id, method, params })}\n`, (error) => {
        if (!error) return;
        clearTimeout(timer);
        pending.delete(id);
        reject(error);
      });
    });
  }
  const client = {
    name,
    browserMayBeOpen: false,
    async initialize() {
      await send('initialize', {
        protocolVersion: '2025-06-18',
        capabilities: {},
        clientInfo: { name: 'ecc-dual-profile-test', version: '1.0.0' },
      });
      child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', method: 'notifications/initialized' })}\n`);
      const result = await send('tools/list', {});
      assert(result.tools.some((tool) => tool.name === 'browser_navigate'));
    },
    async call(name, args = {}, timeout = 60000) {
      if (name !== 'browser_close') client.browserMayBeOpen = true;
      const result = await send('tools/call', { name, arguments: args }, timeout);
      if (name === 'browser_close') client.browserMayBeOpen = false;
      return result.content.filter((item) => item.type === 'text').map((item) => item.text).join('\n');
    },
    async disconnect() {
      try {
        if (!exited && client.browserMayBeOpen) await client.call('browser_close', {}, 15000);
      } finally {
        if (!exited) child.stdin.end();
        const timer = setTimeout(() => { if (!exited) child.kill(); }, 10000);
        let deadline;
        try {
          await Promise.race([
            exit,
            new Promise((resolve, reject) => {
              deadline = setTimeout(() => reject(new Error(`${name}: shutdown timed out`)), 20000);
            }),
          ]);
        } finally {
          clearTimeout(timer);
          clearTimeout(deadline);
        }
      }
    },
  };
  clients.push(client);
  return client;
}

function status(route = 'default') {
  const result = spawnSync(powerShellPath, [
    '-NoProfile', '-File', managerPath, '-Action', 'status', '-Route', route,
    '-MaxBrowserInstances', '2',
  ], { encoding: 'utf8', timeout: 15000 });
  assert.equal(result.status, 0, result.stderr || result.error?.message);
  return JSON.parse(result.stdout.trim());
}

async function waitForCount(expected) {
  for (let attempt = 0; attempt < 10; attempt++) {
    const result = status();
    if (result.running === expected) return result;
    await new Promise((resolve) => setTimeout(resolve, 250));
  }
  throw new Error(`Pool did not reach ${expected} allocations`);
}

async function evaluate(client, expression) {
  const text = await client.call('browser_evaluate', { function: expression });
  const result = text.match(/### Result\s*\n([\s\S]*?)(?:\n###|$)/);
  assert(result, 'Missing browser evaluation result');
  return JSON.parse(result[1].trim());
}

async function run() {
  const normal = connectServer('ecc-playwright');
  const privateClient = connectServer('ecc-playwright-private');
  await Promise.all([normal.initialize(), privateClient.initialize()]);
  assert.equal(status().running, 0);
  assert.equal(status('private').ownAllocation, null);
  console.log('PASS both MCP routes initialize without allocating browsers');
  if (!runBrowser) return;

  await normal.call('browser_navigate', { url: 'https://example.com/' });
  await evaluate(normal, '() => { localStorage.setItem("ecc-dual-profile-test", "normal"); return true; }');
  await privateClient.call('browser_navigate', { url: 'https://example.com/' });
  assert.equal(await evaluate(privateClient, '() => localStorage.getItem("ecc-dual-profile-test")'), null);
  await evaluate(privateClient, '() => { localStorage.setItem("ecc-dual-profile-test", "private"); return true; }');
  assert.equal(await evaluate(normal, '() => localStorage.getItem("ecc-dual-profile-test")'), 'normal');
  const normalAllocation = status().ownAllocation;
  const privateAllocation = status('private').ownAllocation;
  assert.equal(status().running, 2);
  assert.equal(normalAllocation.profileMode, 'persistent');
  assert.equal(privateAllocation.profileMode, 'isolated');
  assert.notEqual(normalAllocation.leaseId, privateAllocation.leaseId);
  console.log('PASS persistent and private browsers coexist with separate state and leases');

  await privateClient.call('browser_close');
  await waitForCount(1);
  assert.equal(status().ownAllocation.leaseId, normalAllocation.leaseId);
  assert.equal(status('private').ownAllocation, null);
  assert.equal(await evaluate(normal, '() => localStorage.getItem("ecc-dual-profile-test")'), 'normal');
  await privateClient.call('browser_navigate', { url: 'https://example.com/' });
  assert.equal(await evaluate(privateClient, '() => localStorage.getItem("ecc-dual-profile-test")'), null);
  assert.notEqual(status('private').ownAllocation.leaseId, privateAllocation.leaseId);
  console.log('PASS private close preserves normal browser; reopening private starts fresh');
  await privateClient.call('browser_close');
  await normal.call('browser_close');
  await waitForCount(0);
  await normal.call('browser_navigate', { url: 'https://example.com/' });
  assert.equal(await evaluate(normal, '() => localStorage.getItem("ecc-dual-profile-test")'), 'normal');
  console.log('PASS dedicated persistent profile retains only its own test state');
}

(async () => {
  try {
    await run();
  } catch (error) {
    console.error(`DUAL-PROFILE TEST FAILED: ${error.message}`);
    process.exitCode = 1;
  } finally {
    const results = await Promise.allSettled(clients.map((client) => client.disconnect()));
    for (const result of results) {
      if (result.status === 'rejected') {
        console.error(`CLEANUP FAILED: ${result.reason.message}`);
        process.exitCode = 1;
      }
    }
    try {
      await waitForCount(0);
      console.log('PASS all owned browser allocations released');
    } catch (error) {
      console.error(`CLEANUP FAILED: ${error.message}`);
      process.exitCode = 1;
    }
  }
})();
