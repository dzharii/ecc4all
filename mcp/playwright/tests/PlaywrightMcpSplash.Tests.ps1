#requires -Version 7.0

Describe 'Playwright MCP ECC splash integration' {
    BeforeAll {
        $componentRoot = Split-Path -Path $PSScriptRoot -Parent
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        $splashHtml = Join-Path $componentRoot 'assets/ecc-splash.html'
        $initPage = Join-Path $componentRoot 'assets/ecc-splash-init-page.js'
        $runtimeHelper = Join-Path $componentRoot 'assets/ecc-splash-runtime.js'
        $playwrightEntry = Join-Path $componentRoot '.mcp/node_modules/playwright/index.js'
    }

    It 'provides a verified standalone splash template and init-page hook' {
        $resolved = Get-PlaywrightMcpSplashInitPagePath
        $startScript = [IO.File]::ReadAllText((Join-Path $componentRoot 'Start-PlaywrightMcp.ps1'))

        $resolved | Should -Be $initPage
        Test-Path -LiteralPath $splashHtml -PathType Leaf | Should -BeTrue
        $startScript | Should -Match 'Get-PlaywrightMcpSplashInitPagePath'
        $startScript | Should -Match 'ECC_MCP_PLAYWRIGHT_SPLASH_INIT_PAGE'
        $startScript | Should -Match 'ECC_MCP_PLAYWRIGHT_SPLASH_TEMPLATE'
        $startScript | Should -Match 'ECC_MCP_PLAYWRIGHT_SPLASH_INIT_SCRIPT'
        $startScript | Should -Match "ECC_MCP_PLAYWRIGHT_HEADLESS -ieq 'true'"

        $supervisorScript = [IO.File]::ReadAllText(
            (Join-Path $componentRoot 'tools/playwright-mcp-supervisor.js')
        )
        $supervisorScript | Should -Match 'ECC_MCP_PLAYWRIGHT_SPLASH_INIT_PAGE'
        $supervisorScript | Should -Match 'ECC_MCP_PLAYWRIGHT_SPLASH_INIT_SCRIPT'
        $supervisorScript | Should -Match '--init-page='
        $supervisorScript | Should -Match '--init-script='
    }

    It 'keeps the template fully self-contained and text-safe' {
        $html = [IO.File]::ReadAllText($splashHtml)

        $html | Should -Match 'prefers-color-scheme: dark'
        $html | Should -Match 'var\(--tick, rgba'
        $html | Should -Match 'var\(--frame-bg, transparent'
        $html | Should -Match 'data:image/svg\+xml'
        $html | Should -Match 'textContent = slot'
        $html | Should -Match 'new URLSearchParams'
        $html | Should -Match 'window\.__ECC_SPLASH__'
        $html | Should -Not -Match '<script[^>]+src='
        $html | Should -Not -Match '<link[^>]+rel=["'']stylesheet'
        $html | Should -Not -Match '<img'
        $html | Should -Not -Match 'fetch\(|XMLHttpRequest|WebSocket'
        $html | Should -Not -Match 'url\(["'']?https?://'
    }

    It 'validates blank-page runtime behavior without generated browser dependencies' {
        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        $jsRuntime = $null
        try { $jsRuntime = Resolve-PlaywrightMcpJsRuntime } catch { }
        if ($null -eq $jsRuntime) {
            Set-ItResult -Skipped -Because 'Node.js 20+ or Bun 1.4+ is required for splash runtime verification.'
            return
        }

        $driver = Join-Path $TestDrive 'splash-runtime-driver.js'
        $driverText = @'
'use strict';
const assert = require('node:assert/strict');
const {
  createEccSplashInitScript,
  isBlankBrowserLocation,
} = require('RUNTIME_HELPER_PATH');

for (const location of [
  'about:blank',
  'about:blank#new',
  'about:newtab',
  'chrome://new-tab-page/',
  'chrome://newtab/',
  'edge://newtab/',
]) {
  assert.equal(isBlankBrowserLocation(location), true, location);
}
for (const location of [
  'https://example.com',
  'data:text/html,destination',
  'file:///tmp/example.html',
]) {
  assert.equal(isBlankBrowserLocation(location), false, location);
}

const template = '<main class="splash">template</main>';
const metadata = {
  slot: 'slot-042',
  provider: 'value with "quotes"',
  engine: 'chromium (isolated)',
  pid: '48210',
  status: 'ready',
};
const script = createEccSplashInitScript(template, metadata);
assert.ok(script.includes('if (!isBlank(location.href)) return;'));
assert.ok(script.includes(JSON.stringify(template)));
assert.ok(script.includes(JSON.stringify(metadata)));
'@
        $driverText = $driverText.Replace(
            'RUNTIME_HELPER_PATH',
            $runtimeHelper.Replace('\', '\\')
        )
        $driverText | Set-Content -LiteralPath $driver -Encoding utf8

        $output = & $jsRuntime.ExecutablePath $driver 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 0 -Because $output
    }

    It 'renders offline metadata safely and leaves destination pages untouched' {
        if ($env:ECC_RUN_PLAYWRIGHT_VISUAL_TESTS -ne '1') {
            Set-ItResult -Skipped -Because (
                'Opt-in browser test; set ECC_RUN_PLAYWRIGHT_VISUAL_TESTS=1 to run it.'
            )
            return
        }

        Import-Module (Join-Path $componentRoot 'PlaywrightMcpLauncher.psm1') -Force
        $jsRuntime = $null
        try { $jsRuntime = Resolve-PlaywrightMcpJsRuntime } catch { }
        if ($null -eq $jsRuntime) {
            Set-ItResult -Skipped -Because 'Node.js 20+ or Bun 1.4+ is required for browser layout verification.'
            return
        }
        if (-not (Test-Path -LiteralPath $playwrightEntry -PathType Leaf)) {
            Set-ItResult -Skipped -Because 'The generated local Playwright installation is not present.'
            return
        }

        $browserProbe = @'
const { chromium } = require(process.argv[1]);
chromium.launch({ headless: true })
  .then(browser => browser.close())
  .catch(() => { process.exitCode = 1; });
'@
        & $jsRuntime.ExecutablePath -e $browserProbe $playwrightEntry *> $null
        if ($LASTEXITCODE -ne 0) {
            Set-ItResult -Skipped -Because 'The generated Playwright browser cannot run in this environment.'
            return
        }

        $driver = Join-Path $TestDrive 'splash-visual-driver.js'
        $driverText = @'
'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { pathToFileURL } = require('node:url');
const { chromium } = require('PLAYWRIGHT_MODULE_PATH');
const {
  createEccSplashInitScript,
} = require('RUNTIME_HELPER_PATH');

const componentRoot = 'COMPONENT_ROOT';
const htmlPath = path.join(componentRoot, 'assets', 'ecc-splash.html');
const initPagePath = path.join(componentRoot, 'assets', 'ecc-splash-init-page.js');
const html = fs.readFileSync(htmlPath, 'utf8');
const screenshotPaths = [];
const screenshotRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'ecc-splash-'));

async function assertLayout(page, expected) {
  const state = await page.evaluate(() => {
    const mark = document.querySelector('.mark');
    const markBox = mark.getBoundingClientRect();
    const meta = Array.from(document.querySelectorAll('.meta'));
    const corners = Array.from(document.querySelectorAll('.corner'));
    const bodyStyle = getComputedStyle(document.body);
    return {
      title: document.title,
      slot: document.getElementById('slot').textContent,
      provider: document.getElementById('provider').textContent,
      engine: document.getElementById('engine').textContent,
      pid: document.getElementById('pid').textContent,
      status: document.getElementById('status').textContent,
      markWidth: markBox.width,
      markHeight: markBox.height,
      metadataLines: meta.filter(element => {
        const box = element.getBoundingClientRect();
        return box.width > 0 && box.height > 0;
      }).length,
      corners: corners.length,
      background: bodyStyle.backgroundColor,
      grid: bodyStyle.backgroundImage,
      favicon: document.querySelector('link[rel="icon"]')?.href || '',
      overflowX: document.documentElement.scrollWidth - innerWidth,
      overflowY: document.documentElement.scrollHeight - innerHeight,
      injected: Boolean(window.__eccInjected),
      images: document.images.length,
    };
  });
  assert.equal(state.slot, expected.slot);
  assert.equal(state.provider, expected.provider);
  assert.equal(state.engine, expected.engine);
  assert.equal(state.pid, `pid ${expected.pid}`);
  assert.equal(state.status, `status: ${expected.status}`);
  assert.ok(state.title.includes(expected.slot));
  assert.ok(state.markWidth > 240 && state.markHeight > 140);
  assert.equal(state.metadataLines, 2);
  assert.equal(state.corners, 4);
  assert.notEqual(state.grid, 'none');
  assert.ok(state.favicon.startsWith('data:image/svg+xml'));
  assert.equal(state.overflowX, 0);
  assert.ok(state.overflowY >= 0);
  assert.equal(state.injected, false);
  assert.equal(state.images, 0);
  return state;
}

async function main() {
  const browser = await chromium.launch({ headless: true });
  try {
    const attack = '<img src=x onerror=window.__eccInjected=1>';
    const cases = [
      { colorScheme: 'light', width: 800, height: 600 },
      { colorScheme: 'dark', width: 800, height: 600 },
      { colorScheme: 'light', width: 1280, height: 720 },
      { colorScheme: 'dark', width: 1280, height: 720 },
    ];
    const expected = {
      slot: 'slot-042',
      provider: attack,
      engine: 'chromium (isolated)',
      pid: '48210',
      status: 'ready',
    };
    for (const testCase of cases) {
      const context = await browser.newContext({
        colorScheme: testCase.colorScheme,
        viewport: { width: testCase.width, height: testCase.height },
      });
      const page = await context.newPage();
      const requests = [];
      page.on('request', request => {
        if (!/^(file:|data:)/.test(request.url())) requests.push(request.url());
      });
      const url = pathToFileURL(htmlPath);
      for (const [key, value] of Object.entries(expected)) {
        url.searchParams.set(key, String(value));
      }
      await page.goto(url.href);
      const state = await assertLayout(page, expected);
      assert.equal(
        state.background,
        testCase.colorScheme === 'dark' ? 'rgb(18, 19, 22)' : 'rgb(245, 243, 236)',
      );
      assert.deepEqual(requests, []);
      const screenshot = path.join(
        screenshotRoot,
        `ecc-splash-${testCase.colorScheme}-${testCase.width}x${testCase.height}.png`,
      );
      await page.screenshot({ path: screenshot, fullPage: true });
      screenshotPaths.push(screenshot);
      await context.close();
    }

    const injectedContext = await browser.newContext({
      colorScheme: 'dark',
      viewport: { width: 1280, height: 720 },
    });
    const injectedPage = await injectedContext.newPage();
    await injectedPage.goto('about:blank');
    const globalMetadata = {
      slot: 'slot-global',
      provider: 'copilot',
      engine: 'firefox (persistent)',
      pid: '9001',
      status: 'ready',
    };
    await injectedPage.evaluate(metadata => {
      window.__ECC_SPLASH__ = metadata;
    }, globalMetadata);
    await injectedPage.setContent(html);
    await assertLayout(injectedPage, globalMetadata);
    await injectedContext.close();

    const repeatedContext = await browser.newContext({
      colorScheme: 'light',
      viewport: { width: 800, height: 600 },
    });
    await repeatedContext.addInitScript({
      content: createEccSplashInitScript(html, {
        slot: 'slot-repeated',
        provider: 'copilot',
        engine: 'msedge (persistent)',
        pid: '7331',
        status: 'ready',
      }),
    });
    const repeatedPage = await repeatedContext.newPage();
    await repeatedPage.goto('about:blank');
    await repeatedPage.waitForTimeout(100);
    await assertLayout(repeatedPage, {
      slot: 'slot-repeated',
      provider: 'copilot',
      engine: 'msedge (persistent)',
      pid: '7331',
      status: 'ready',
    });
    await repeatedContext.close();

    const runtimeRoot = fs.mkdtempSync(path.join(os.tmpdir(), 'ecc-splash-runtime-'));
    try {
      const recordsRoot = path.join(runtimeRoot, 'pool', 'default', 'records');
      fs.mkdirSync(recordsRoot, { recursive: true });
      fs.writeFileSync(path.join(recordsRoot, 'slot-007.json'), JSON.stringify({
        slotId: 'slot-007',
        generation: 7,
        owner: { sessionId: 'splash-session' },
        mcp: { processId: 4242 },
      }));
      const previous = {
        runtimeRoot: process.env.ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT,
        sessionId: process.env.ECC_AGENT_SESSION_ID,
        provider: process.env.ECC_AGENT_PROVIDER,
        browser: process.env.ECC_MCP_PLAYWRIGHT_BROWSER,
        profileMode: process.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE,
        headless: process.env.ECC_MCP_PLAYWRIGHT_HEADLESS,
      };
      process.env.ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT = runtimeRoot;
      process.env.ECC_AGENT_SESSION_ID = 'splash-session';
      process.env.ECC_AGENT_PROVIDER = 'codex';
      process.env.ECC_MCP_PLAYWRIGHT_BROWSER = 'chromium';
      process.env.ECC_MCP_PLAYWRIGHT_PROFILE_MODE = 'isolated';
      process.env.ECC_MCP_PLAYWRIGHT_HEADLESS = 'false';
      const { default: initPage } = require(initPagePath);
      const managedPage = await browser.newPage();
      await initPage({ page: managedPage });
      await assertLayout(managedPage, {
        slot: 'slot-007',
        provider: 'codex',
        engine: 'chromium (isolated)',
        pid: '4242',
        status: 'ready',
      });
      assert.equal(managedPage.url(), 'about:blank');
      await managedPage.goto('about:blank');
      await managedPage.waitForTimeout(100);
      await assertLayout(managedPage, {
        slot: 'slot-007',
        provider: 'codex',
        engine: 'chromium (isolated)',
        pid: '4242',
        status: 'ready',
      });
      await managedPage.goto('data:text/html,<title>Destination</title><main id="target">unchanged</main>');
      assert.equal(await managedPage.title(), 'Destination');
      assert.equal(await managedPage.locator('#target').textContent(), 'unchanged');
      assert.equal(await managedPage.locator('.splash').count(), 0);

      const headlessPage = await browser.newPage();
      process.env.ECC_MCP_PLAYWRIGHT_HEADLESS = 'true';
      await initPage({ page: headlessPage });
      assert.equal(await headlessPage.locator('.splash').count(), 0);
      for (const [name, value] of Object.entries(previous)) {
        const envName = {
          runtimeRoot: 'ECC_MCP_PLAYWRIGHT_RUNTIME_ROOT',
          sessionId: 'ECC_AGENT_SESSION_ID',
          provider: 'ECC_AGENT_PROVIDER',
          browser: 'ECC_MCP_PLAYWRIGHT_BROWSER',
          profileMode: 'ECC_MCP_PLAYWRIGHT_PROFILE_MODE',
          headless: 'ECC_MCP_PLAYWRIGHT_HEADLESS',
        }[name];
        if (value === undefined) delete process.env[envName];
        else process.env[envName] = value;
      }
    } finally {
      fs.rmSync(runtimeRoot, { recursive: true, force: true });
    }
    console.log(JSON.stringify({ screenshotPaths, screenshotRoot }));
  } finally {
    await browser.close();
  }
}

main().catch(error => {
  console.error(error.stack || String(error));
  process.exitCode = 1;
});
'@
        $driverText = $driverText.Replace('PLAYWRIGHT_MODULE_PATH', (Join-Path $componentRoot '.mcp/node_modules/playwright'))
        $driverText = $driverText.Replace(
            'RUNTIME_HELPER_PATH',
            (Join-Path $componentRoot 'assets/ecc-splash-runtime.js')
        )
        $driverText = $driverText.Replace('COMPONENT_ROOT', $componentRoot.Replace('\', '\\'))
        $driverText | Set-Content -LiteralPath $driver -Encoding utf8

        $result = $null
        try {
            $output = & $jsRuntime.ExecutablePath $driver 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            $result = $output.Trim().Split("`n") | Select-Object -Last 1 | ConvertFrom-Json
            $result.screenshotPaths.Count | Should -Be 4
            foreach ($screenshot in $result.screenshotPaths) {
                Test-Path -LiteralPath $screenshot -PathType Leaf | Should -BeTrue
            }
        }
        finally {
            if ($null -ne $result -and
                -not [string]::IsNullOrWhiteSpace([string] $result.screenshotRoot) -and
                (Test-Path -LiteralPath $result.screenshotRoot -PathType Container)) {
                Remove-Item -LiteralPath $result.screenshotRoot -Recurse -Force
            }
        }
    }
}
