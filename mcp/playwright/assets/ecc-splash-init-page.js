'use strict';

const fs = require('node:fs');
const path = require('node:path');
const {
  createEccSplashInitScript,
  isBlankBrowserLocation,
} = require('./ecc-splash-runtime');

function readActiveLease(runtimeRoot, sessionId) {
  if (!runtimeRoot || !sessionId) return null;
  const recordsRoot = path.join(runtimeRoot, 'pool', 'default', 'records');
  let fileNames;
  try {
    fileNames = fs.readdirSync(recordsRoot);
  } catch {
    return null;
  }

  const records = [];
  for (const fileName of fileNames) {
    if (!fileName.endsWith('.json')) continue;
    try {
      const record = JSON.parse(fs.readFileSync(path.join(recordsRoot, fileName), 'utf8'));
      if (record.owner && record.owner.sessionId === sessionId) records.push(record);
    } catch {
      // Reconciliation owns corrupt records; the splash remains non-blocking.
    }
  }
  return records.sort((left, right) => Number(right.generation) - Number(left.generation))[0] || null;
}

async function applyEccSplash({ page }) {
  if (process.env.ECC_MCP_PLAYWRIGHT_HEADLESS === 'true') return;

  const templatePath = path.join(__dirname, 'ecc-splash.html');
  let template;
  try {
    template = fs.readFileSync(templatePath, 'utf8');
  } catch {
    return;
  }

  const lease = readActiveLease(
    process.env.ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT,
    process.env.ECC_AGENT_SESSION_ID,
  );
  const metadata = {
    slot: lease?.slotId || 'slot-pending',
    provider: process.env.ECC_AGENT_PROVIDER || 'agent',
    engine: [
      process.env.ECC_MCP_PLAYWRIGHT_BROWSER || 'browser',
      `(${process.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE || 'isolated'})`,
    ].join(' '),
    pid: String(lease?.mcp?.processId || process.pid),
    status: 'ready',
  };

  try {
    await page.addInitScript({
      content: createEccSplashInitScript(template, metadata),
    });
    if (isBlankBrowserLocation(page.url())) {
      await page.evaluate((splash) => {
        window.__ECC_SPLASH__ = splash;
      }, metadata);
      await page.setContent(template, { waitUntil: 'domcontentloaded' });
    }
  } catch {
    // Splash rendering is non-blocking; navigation and MCP protocol behavior continue.
  }
}

module.exports = { default: applyEccSplash };
