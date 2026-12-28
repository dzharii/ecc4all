const assert = require('node:assert/strict');
const {join} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium, firefox} = require('../../mcp/playwright/.mcp/node_modules/playwright');

const root = join(__dirname, '..');
const officeUrl = pathToFileURL(join(root, 'office.html')).href;

const stories = {
  resume: 'handoff.html#report',
  reuse: 'how-it-works.html#skills',
  switch: 'how-it-works.html#launchers',
  team: 'how-it-works.html#topics',
};
const storyKeys = Object.keys(stories);
const widths = [320, 360, 390, 820, 1280];

function attachGuards(page, errors) {
  page.on('pageerror', error => errors.push(error.message));
  page.on('requestfailed', request => errors.push(request.url()));
  page.on('request', request => {
    if (/^https?:/.test(request.url())) errors.push(request.url());
  });
}

async function assertSelected(page, expectedKey) {
  const buttons = page.locator('button[data-story]');
  assert.equal(await buttons.count(), storyKeys.length, 'Expected four story buttons');
  for (const key of storyKeys) {
    const pressed = await page.locator(`button[data-story="${key}"]`).getAttribute('aria-pressed');
    assert.equal(pressed, key === expectedKey ? 'true' : 'false', `aria-pressed mismatch for ${key}`);
  }
  assert.equal(await page.locator('#scene').getAttribute('data-story'), expectedKey);
  const outcomeLinks = page.locator('#outcome a[href]');
  assert.equal(await outcomeLinks.count(), 1, `Expected one outcome link for ${expectedKey}`);
  const href = await outcomeLinks.first().getAttribute('href');
  assert.equal(href, stories[expectedKey], `Unexpected outcome link for ${expectedKey}`);
  assert.ok((await page.locator('#outcome').innerText()).trim().length > 0, 'Outcome text should be readable');
}

async function waitForState(page, states, label) {
  const allowed = Array.isArray(states) ? states : [states];
  await page.waitForFunction(
    expected => {
      const scene = document.querySelector('#scene');
      return scene && expected.includes(scene.getAttribute('data-state'));
    },
    allowed,
    {timeout: 3000}
  ).catch(async () => {
    const actual = await page.locator('#scene').getAttribute('data-state');
    assert.fail(`${label}: expected data-state in [${allowed.join(', ')}], got ${actual}`);
  });
}

async function verify(engine) {
  const browser = await engine.launch({headless: true});
  const errors = [];
  try {
    // 1. Default interactive flow, controls, keyboard, and responsive layout
    const defaultContext = await browser.newContext({
      offline: true,
      reducedMotion: 'no-preference',
      viewport: {width: 390, height: 844},
    });
    const page = await defaultContext.newPage();
    attachGuards(page, errors);
    await page.goto(officeUrl);
    await page.evaluate(async () => {
      await Promise.all(Array.from(document.images, image => {
        image.loading = 'eager';
        return image.decode();
      }));
      await document.fonts.ready;
    });

    assert.equal(await page.locator('h1').count(), 1, 'Expected single h1');
    const ids = await page.locator('[id]').evaluateAll(nodes => nodes.map(node => node.id));
    assert.equal(new Set(ids).size, ids.length, 'Duplicate id in office.html');
    assert.equal(
      await page.locator('#scene').evaluate(el => el.tagName.toLowerCase()),
      'svg',
      '#scene must be an SVG element'
    );

    await waitForState(page, ['playing', 'finished'], 'initial load');
    await assertSelected(page, 'resume');

    // Mid-stride interruption: start reuse, then immediately interrupt with switch
    await page.locator('button[data-story="reuse"]').click();
    await waitForState(page, 'playing', 'reuse start');
    await assertSelected(page, 'reuse');

    await page.locator('button[data-story="switch"]').click();
    await waitForState(page, 'playing', 'switch interrupt');
    await assertSelected(page, 'switch');

    // Pause and replay controls
    await page.locator('#replay').click();
    await waitForState(page, 'playing', 'replay before pause');
    await page.locator('#pause').click();
    await waitForState(page, 'paused', 'pause click');
    await page.locator('#replay').click();
    await waitForState(page, 'playing', 'replay after pause');
    await assertSelected(page, 'switch');

    // Keyboard activation (Enter and Space)
    const teamButton = page.locator('button[data-story="team"]');
    await teamButton.focus();
    await page.keyboard.press('Enter');
    await waitForState(page, ['playing', 'finished'], 'team via Enter');
    await assertSelected(page, 'team');

    const resumeButton = page.locator('button[data-story="resume"]');
    await resumeButton.focus();
    await page.keyboard.press('Space');
    await waitForState(page, ['playing', 'finished'], 'resume via Space');
    await assertSelected(page, 'resume');

    // Responsive check: no horizontal overflow across target widths
    for (const width of widths) {
      await page.setViewportSize({width, height: 844});
      const scrollWidth = await page.evaluate(() => document.documentElement.scrollWidth);
      assert.ok(scrollWidth <= width, `Horizontal overflow at ${width}px: scrollWidth=${scrollWidth}`);
    }
    // At a typical phone size each result should be readable without a scroll.
    await page.setViewportSize({width: 390, height: 844});
    for (const key of storyKeys) {
      await page.locator('button[data-story="' + key + '"]').click();
      const bottom = await page.locator('#outcome a').evaluate(a => a.getBoundingClientRect().bottom);
      assert.ok(bottom <= 844, key + ' result falls below the phone viewport');
    }

    // Advance one clock through the handoff, including the empty room.
    const timed = await defaultContext.newPage();
    attachGuards(timed, errors);
    await timed.clock.install({time: new Date('2026-12-25T17:14:00Z')});
    await timed.clock.pauseAt(new Date('2026-12-25T17:14:01Z'));
    await timed.goto(officeUrl);
    const visibleProps = () => timed.evaluate(() =>
      ['scarf', 'entry', 'pony'].filter(id => Number(document.getElementById(id).getAttribute('opacity')) > 0));
    assert.deepEqual(await visibleProps(), ['scarf']);
    await timed.clock.fastForward(2900);
    assert.deepEqual(await visibleProps(), ['entry'], 'The journal waits between shifts');
    assert.equal(await timed.locator('#entry text').textContent(), '10x');
    await timed.clock.fastForward(900);
    assert.deepEqual(await visibleProps(), ['entry', 'pony']);
    await timed.clock.fastForward(2500);
    assert.equal(await timed.locator('#scene').getAttribute('data-state'), 'finished');
    assert.equal(await timed.locator('#ticket text').textContent(), 'search.test.js');
    assert.equal(await timed.locator('#trail').getAttribute('marker-start'), 'url(#arrow)');
    await defaultContext.close();

    // 2. Reduced motion selects final state immediately
    const reducedContext = await browser.newContext({
      offline: true,
      reducedMotion: 'reduce',
      viewport: {width: 390, height: 844},
    });
    const reducedPage = await reducedContext.newPage();
    attachGuards(reducedPage, errors);
    await reducedPage.goto(officeUrl);
    await waitForState(reducedPage, 'finished', 'reduced-motion initial load');
    await assertSelected(reducedPage, 'resume');

    await reducedPage.locator('button[data-story="reuse"]').click();
    await waitForState(reducedPage, 'finished', 'reduced-motion story switch');
    await assertSelected(reducedPage, 'reuse');
    assert.equal(await reducedPage.locator('#replay').isVisible(), false);
    for (const key of ['switch', 'team']) {
      await reducedPage.locator('button[data-story="' + key + '"]').click();
      await assertSelected(reducedPage, key);
      assert.equal(await reducedPage.locator('#scene').getAttribute('data-state'), 'finished');
    }
    await reducedContext.close();

    // 3. No-JS fallback exposes readable links to all four destinations
    const noJsContext = await browser.newContext({
      offline: true,
      javaScriptEnabled: false,
      viewport: {width: 390, height: 844},
    });
    const noJsPage = await noJsContext.newPage();
    attachGuards(noJsPage, errors);
    await noJsPage.goto(officeUrl);
    assert.ok((await noJsPage.locator('main').innerText()).trim().length > 0, 'No-JS main text missing');
    for (const [key, href] of Object.entries(stories)) {
      const link = noJsPage.locator(`a[href="${href}"]`).first();
      assert.equal(await link.isVisible(), true, `No-JS fallback link for ${key} (${href}) must be visible`);
    }
    await noJsContext.close();

    assert.deepEqual(errors, [], `Unexpected page/network errors in ${engine.name()}`);
    console.log(engine.name(), 'passed');
  } finally {
    await browser.close();
  }
}

(async () => {
  for (const engine of [chromium, firefox]) await verify(engine);
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
