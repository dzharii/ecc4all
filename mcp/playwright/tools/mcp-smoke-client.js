// mcp-smoke-client.js
//
// Minimal MCP stdio client for the pinned local Microsoft Playwright MCP. In health-only mode
// it performs initialize -> tools/list without starting a browser. In browser mode it navigates
// the requested URLs and closes the page on every exit path.
//
// Invoked by Test-PlaywrightMcp.ps1.
//
// Usage:
//   node mcp-smoke-client.js --cli <cli.js> --health-only
//   node mcp-smoke-client.js --cli <cli.js> --pw-args "--browser=msedge --isolated --headless" --url https://playwright.dev
//
// Everything after --pw-args (a single quoted string) is forwarded to @playwright/mcp.
// Each --url is navigated in order.

const { spawn } = require('node:child_process');

// ---- parse args ----
const argv = process.argv.slice(2);
const urls = [];
let cliPath = '';
let launcherPath = '';
let healthOnly = false;
let closeBrowser = true;
let snapshotAfterNavigation = false;
let pwArgs = '--browser=msedge';
for (let i = 0; i < argv.length; i++) {
  if (argv[i] === '--url') { urls.push(argv[++i]); }
  else if (argv[i] === '--cli') { cliPath = argv[++i]; }
  else if (argv[i] === '--launcher') { launcherPath = argv[++i]; }
  else if (argv[i] === '--health-only') { healthOnly = true; }
  else if (argv[i] === '--skip-browser-close') { closeBrowser = false; }
  else if (argv[i] === '--snapshot') { snapshotAfterNavigation = true; }
  else if (argv[i] === '--pw-args') { pwArgs = argv[++i]; }
  else if (argv[i] === '--pw-args-file') {
    pwArgs = JSON.parse(require('node:fs').readFileSync(argv[++i], 'utf8'));
  }
}
if (!cliPath && !launcherPath) {
  console.error('SMOKE ERROR: --cli <path-to-installed-cli.js> or --launcher <stdio-command> is required');
  process.exit(2);
}
if (!healthOnly && urls.length === 0) urls.push('https://playwright.dev');

const pwArgList = Array.isArray(pwArgs) ? pwArgs : pwArgs.split(/\s+/).filter(Boolean);
const initializationTimeoutMs = healthOnly ? 15000 : 60000;

const command = launcherPath || process.execPath;
const commandArguments = launcherPath ? [] : [cliPath, ...pwArgList];
const child = spawn(command, commandArguments, {
  stdio: ['pipe', 'pipe', 'inherit'],
  windowsHide: true,
  shell: Boolean(launcherPath && process.platform === 'win32'),
});

let buf = '';
const pending = new Map();
let nextId = 1;
let browserMayBeOpen = false;
let childExited = false;

const childExit = new Promise((resolve) => {
  const finish = (code, signal, error) => {
    if (childExited) return;
    childExited = true;
    for (const request of pending.values()) {
      clearTimeout(request.timer);
      request.reject(error || new Error(`MCP server exited before responding (code=${code}, signal=${signal})`));
    }
    pending.clear();
    resolve();
  };
  child.once('exit', (code, signal) => finish(code, signal));
  child.once('error', (error) => finish(null, null, error));
});

child.stdout.on('data', (d) => {
  buf += d.toString();
  let idx;
  while ((idx = buf.indexOf('\n')) >= 0) {
    const line = buf.slice(0, idx).trim();
    buf = buf.slice(idx + 1);
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { continue; }
    if (msg.id && pending.has(msg.id)) {
      const request = pending.get(msg.id);
      clearTimeout(request.timer);
      request.resolve(msg);
      pending.delete(msg.id);
    }
  }
});

function send(method, params, timeoutMs = 60000) {
  const id = nextId++;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error('timeout: ' + method));
    }, timeoutMs);
    pending.set(id, { resolve, reject, timer });
    child.stdin.write(
      JSON.stringify({ jsonrpc: '2.0', id, method, params }) + '\n',
      (error) => {
        if (!error) return;
        clearTimeout(timer);
        pending.delete(id);
        reject(error);
      },
    );
  });
}
function notify(method, params) {
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', method, params }) + '\n');
}
function textOf(res) {
  const c = res.result && res.result.content;
  if (Array.isArray(c)) return c.filter(x => x.type === 'text').map(x => x.text).join('\n');
  return JSON.stringify(res.result || res.error);
}

function requireSuccess(response, operation) {
  if (response.error) {
    throw new Error(`${operation}: ${JSON.stringify(response.error)}`);
  }
  if (response.result && response.result.isError) {
    throw new Error(`${operation}: ${textOf(response)}`);
  }
  return response;
}

async function shutdown() {
  if (browserMayBeOpen && closeBrowser && !childExited) {
    await send('tools/call', { name: 'browser_close', arguments: {} }, 15000)
      .then((response) => requireSuccess(response, 'browser_close'))
      .catch((error) => {
        console.error('CLEANUP WARNING: browser_close failed:', error.message);
      });
  }

  if (!childExited) child.stdin.end();
  const graceful = await Promise.race([
    childExit.then(() => true),
    new Promise((resolve) => setTimeout(() => resolve(false), 5000)),
  ]);
  if (!graceful && !childExited) {
    child.kill();
    await Promise.race([
      childExit,
      new Promise((resolve) => setTimeout(resolve, 5000)),
    ]);
  }
}

(async () => {
  let exitCode = 0;
  try {
    const init = requireSuccess(await send('initialize', {
      protocolVersion: '2025-06-18',
      capabilities: {},
      clientInfo: { name: 'ecc-playwright-smoke', version: '1.0.0' },
    }, initializationTimeoutMs), 'initialize');
    console.log('INITIALIZED server:', JSON.stringify(init.result.serverInfo));
    notify('notifications/initialized', {});

    const tools = requireSuccess(await send('tools/list', {}, initializationTimeoutMs), 'tools/list');
    if (healthOnly) {
      console.log('TOOLS:', tools.result.tools.length);
    } else {
      console.log('TOOLS(' + tools.result.tools.length + '):', tools.result.tools.map(t => t.name).join(', '));
    }

    if (healthOnly) {
      console.log('HEALTH OK: MCP initialized and listed tools without launching a browser.');
      return;
    }

    for (const url of urls) {
      console.log('\n--- navigate: ' + url + ' ---');
      browserMayBeOpen = true;
      const r = requireSuccess(
        await send('tools/call', { name: 'browser_navigate', arguments: { url } }),
        `browser_navigate ${url}`,
      );
      const lines = textOf(r).split('\n');
      const summary = lines.filter(l => /Page URL|Page Title/.test(l)).join('\n');
      console.log(summary || lines.slice(0, 6).join('\n'));
      if (snapshotAfterNavigation) {
        const snapshot = requireSuccess(
          await send('tools/call', { name: 'browser_snapshot', arguments: {} }),
          `browser_snapshot ${url}`,
        );
        console.log(textOf(snapshot));
      }
    }

    console.log('\nDONE');
  } catch (e) {
    console.error('SMOKE ERROR:', e.message);
    exitCode = 1;
  } finally {
    await shutdown();
    process.exitCode = exitCode;
  }
})();
