#!/usr/bin/env node
'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { createRequire } = require('node:module');

const installDir = path.resolve(process.argv[2] || path.join(__dirname, '..', '.mcp'));
const requireFromInstall = createRequire(path.join(installDir, 'resource-loader.cjs'));

function discoverPackage(name) {
  try {
    const entryPath = requireFromInstall.resolve(name);
    let directory = path.dirname(entryPath);
    let manifestPath = null;
    while (directory !== path.dirname(directory)) {
      const candidate = path.join(directory, 'package.json');
      if (fs.existsSync(candidate)) {
        const manifest = JSON.parse(fs.readFileSync(candidate, 'utf8'));
        if (manifest.name === name) {
          manifestPath = candidate;
          break;
        }
      }
      directory = path.dirname(directory);
    }
    if (!manifestPath) {
      return { name, installed: false, reason: 'package-manifest-not-resolved' };
    }
    const manifest = JSON.parse(fs.readFileSync(manifestPath, 'utf8'));
    return {
      name,
      installed: true,
      version: manifest.version,
      entryPath,
      packageRoot: path.dirname(manifestPath),
    };
  }
  catch (error) {
    if (error.code === 'MODULE_NOT_FOUND') {
      return { name, installed: false, reason: 'module-not-installed' };
    }
    return { name, installed: false, reason: error.message };
  }
}

function browserCacheRoots() {
  if (process.env.PLAYWRIGHT_BROWSERS_PATH) {
    return [path.resolve(process.env.PLAYWRIGHT_BROWSERS_PATH)];
  }
  if (process.platform === 'win32') {
    return [path.join(process.env.LOCALAPPDATA || os.homedir(), 'ms-playwright')];
  }
  if (process.platform === 'darwin') {
    return [path.join(os.homedir(), 'Library', 'Caches', 'ms-playwright')];
  }
  return [path.join(os.homedir(), '.cache', 'ms-playwright')];
}

const packages = ['@playwright/mcp', 'playwright', 'playwright-core', '@playwright/test'].map(
  discoverPackage,
);
const browsers = [];
try {
  const playwright = requireFromInstall('playwright');
  for (const [name, type] of Object.entries({
    chromium: playwright.chromium,
    firefox: playwright.firefox,
    webkit: playwright.webkit,
  })) {
    const executablePath = type.executablePath();
    const cacheRelative = path.relative(browserCacheRoots()[0], executablePath);
    browsers.push({
      name,
      installed: fs.existsSync(executablePath),
      executablePath,
      revisionDirectory: cacheRelative.split(path.sep)[0],
    });
  }
}
catch {
  for (const name of ['chromium', 'firefox', 'webkit']) {
    browsers.push({ name, installed: false, reason: 'playwright-module-unavailable' });
  }
}

const playwrightPackage = packages.find((entry) => entry.name === 'playwright');
const testPackage = packages.find((entry) => entry.name === '@playwright/test');
process.stdout.write(`${JSON.stringify({
  schemaVersion: 1,
  installDir,
  packages,
  browsers,
  browserCacheRoots: browserCacheRoots(),
  reuse: {
    programmaticAutomation: Boolean(playwrightPackage && playwrightPackage.installed),
    browserBinaries: browsers.some((entry) => entry.installed),
    automatedTesting: Boolean(testPackage && testPackage.installed),
  },
})}\n`);
