<#
Feature: Per-user ECC settings.

Return only supported overrides; leave entries commented to use repository
defaults. See mcp/playwright/README.md for complete setting relationships.
#>

@{
    # Startup terminal example:
    # 'ecc.startup.terminal.linux' = 'ghostty'

    # Preferred JavaScript runtime for ECC tooling such as Playwright MCP ('auto', 'node', 'bun').
    # 'auto' uses Node.js 20+ when runnable and falls back to Bun 1.4+ (for example when Node.js
    # is disabled on a managed workstation).
    # 'ecc.javascript.runtime' = 'auto'

    # Optional default npm registry URL (for example a corporate proxy). When set and
    # npm_config_registry is not already defined in the environment, ECC exports this value
    # as npm_config_registry at startup so both npm and Bun use one consistent registry.
    # Leave commented to use npm/Bun defaults. Do not commit internal private feed URLs to
    # public repositories.
    # 'ecc.javascript.npm.registry' = 'https://registry.npmjs.org/'

    # Journal storage root for progress reports and notes.
    # Leave empty (or commented) to use ~/.ecc/journals on all platforms.
    # Set to a cloud-synced folder (OneDrive, Google Drive, Dropbox) to share across machines:
    # 'ecc.journal.root' = ''

    # Default Playwright MCP: visible, automatic platform browser, disposable state.
    # 'ecc.mcp.playwright.enabled' = $true
    # 'ecc.mcp.playwright.browser.default' = 'auto'
    # 'ecc.mcp.playwright.profile.mode' = 'isolated'
    # 'ecc.mcp.playwright.headless' = $false

    # A separate isolated, headed route is available by default when MCP is enabled.
    # It shares pool capacity and does not change the normal profile mode.
    # 'ecc.mcp.playwright.private.enabled' = $true
    # Set to $false to register only the normal route.

    # Persistent authenticated Firefox using a dedicated Playwright profile:
    # 'ecc.mcp.playwright.enabled' = $true
    # 'ecc.mcp.playwright.browser.default' = 'firefox'
    # 'ecc.mcp.playwright.profile.mode' = 'persistent'
    # 'ecc.mcp.playwright.profile.directory' = 'auto'
    # 'ecc.mcp.playwright.headless' = $false

    # Headless disposable automation:
    # 'ecc.mcp.playwright.browser.default' = 'chromium'
    # 'ecc.mcp.playwright.profile.mode' = 'isolated'
    # 'ecc.mcp.playwright.headless' = $true

    # Platform defaults when browser.default is auto:
    # 'ecc.mcp.playwright.browser.default' = 'auto'
    # 'ecc.mcp.playwright.browser.windows' = 'msedge'
    # 'ecc.mcp.playwright.browser.linux' = 'firefox'

    # Restricted capacity; lifecycle timing can keep its documented defaults:
    # 'ecc.mcp.playwright.pool.max-instances' = 2
    # 'ecc.mcp.playwright.pool.heartbeat-interval-seconds' = 15
    # 'ecc.mcp.playwright.pool.suspect-after-seconds' = 60
    # 'ecc.mcp.playwright.pool.abandonment-check-after-seconds' = 120
    # 'ecc.mcp.playwright.pool.idle-timeout-seconds' = 3600
}
