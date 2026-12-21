const { spawn } = require('node:child_process');
const { resolve } = require('node:path');

const wrapper = resolve(__dirname, '..', 'ecc-playwright-mcp-run.cmd');
const child = spawn(wrapper, [], { stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true });

let detectedTools = false;
child.stdout.on('data', (chunk) => {
  const lines = chunk.toString().split(/\r?\n/);
  for (const line of lines) {
    if (!line.trim()) continue;
    const message = JSON.parse(line);
    if (message.result?.tools) {
      detectedTools = message.result.tools.some((tool) => tool.name === 'browser_navigate');
      child.kill();
      process.exit(detectedTools ? 0 : 1);
    }
  }
});

child.stdin.write(JSON.stringify({
  jsonrpc: '2.0',
  id: 1,
  method: 'initialize',
  params: {
    protocolVersion: '2025-06-18',
    capabilities: {},
    clientInfo: { name: 'ecc-smoke-test', version: '1.0.0' }
  }
}) + '\n');

setTimeout(() => {
  child.stdin.write(JSON.stringify({ jsonrpc: '2.0', id: 2, method: 'tools/list', params: {} }) + '\n');
}, 500);

child.on('exit', (code) => {
  if (!detectedTools) process.exit(code || 1);
});

setTimeout(() => {
  if (!detectedTools) {
    child.kill();
    process.exit(1);
  }
}, 15000);

