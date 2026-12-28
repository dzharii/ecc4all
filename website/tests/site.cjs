const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {join} = require('node:path');
const {pathToFileURL} = require('node:url');
const {chromium, firefox} = require('../../mcp/playwright/.mcp/node_modules/playwright');

const root = join(__dirname, '..');
const home = pathToFileURL(join(root, 'index.html')).href;

async function verify(engine) {
  const browser = await engine.launch({headless: true});
  try {
    const page = await browser.newPage({offline: true});
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    page.on('requestfailed', request => errors.push(request.url()));
    page.on('request', request => {
      if (/^https?:/.test(request.url())) errors.push(request.url());
    });
    // Exercise copy and denial without touching the system clipboard.
    await page.addInitScript(() => {
      Object.defineProperty(navigator, 'clipboard', {value: {
        writeText: async text => {
          if (window.denyCopy) throw new Error('Permission denied');
          window.copiedText = text;
        }
      }});
    });
    const targets = new Map();
    const links = [];
    for (const file of ['index.html', 'how-it-works.html', 'get-started.html', 'handoff.html', 'office.html']) {
      const url = new URL(file, home).href;
      await page.goto(url);
      await page.evaluate(async () => {
        await Promise.all(Array.from(document.images, image => {
          image.loading = 'eager';
          return image.decode();
        }));
        await document.fonts.ready;
      });
      const invalidImages = await page.locator('img[src$=".webp"]').evaluateAll(images => images
        .filter(image => !image.hasAttribute('alt') ||
          image.naturalWidth !== Number(image.getAttribute('width')) ||
          image.naturalHeight !== Number(image.getAttribute('height')))
        .map(image => image.getAttribute('src')));
      assert.deepEqual(invalidImages, [], 'Check image metadata on ' + file);
      assert.equal(await page.locator('h1').count(), 1);
      if (file === 'index.html') {
        assert.equal(await page.locator('#no-hooks img[alt]').count(), 1);
        assert.equal(await page.locator('.hero a[href="office.html"]').count(), 1);
      }
      if (['index.html', 'how-it-works.html', 'handoff.html'].includes(file)) {
        assert.ok((await page.locator('main').innerText()).includes('limit=10x'),
          'Keep the search example and journal lookup consistent in ' + file);
      }
      const ids = await page.locator('[id]').evaluateAll(nodes => nodes.map(n => n.id));
      assert.equal(new Set(ids).size, ids.length, 'Duplicate id in ' + file);
      targets.set(url, new Set(ids));
      links.push(...await page.locator('a').evaluateAll(nodes => nodes.map(n => n.href)));
      for (const summary of await page.locator('summary').all()) {
        await summary.click();
        assert.equal(await summary.evaluate(el => el.parentNode.open), true);
      }
      for (const width of [320, 390, 768, 850, 1024, 1440]) {
        await page.setViewportSize({width, height: 850});
        assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), width, file);
        assert.equal(await page.evaluate(() => [...document.querySelectorAll('pre')].every(el =>
          el.scrollWidth <= el.clientWidth)), true, file + ' at ' + width);
      }
    }
    for (const href of links) {
      const link = new URL(href);
      if (link.protocol === 'https:') continue;
      const id = link.hash.slice(1);
      link.hash = '';
      assert.ok(targets.has(link.href), href);
      if (id) assert.ok(targets.get(link.href).has(id), href);
    }
    await page.goto(home);
    await page.locator('#example a').click();
    assert.equal(page.url(), new URL('how-it-works.html', home).href);
    await page.locator('#project a[href="get-started.html#path"]').click();
    await page.locator('#path summary').click();
    assert.ok(await page.locator('#path p').first().isVisible());
    await page.goto(home);
    await page.locator('.button').click();
    assert.equal(page.url(), new URL('get-started.html', home).href);
    assert.equal(await page.locator('#permissions').isVisible(), true);
    assert.equal(await page.evaluate(() => document.querySelector('#permissions')
      .nextElementSibling.id), 'agent');
    await page.locator('a[href="handoff.html#exercise"]').click();
    assert.equal(page.url(), new URL('handoff.html#exercise', home).href);
    const prompts = page.locator('.prompt');
    assert.equal(await prompts.count(), 2);
    await prompts.first().getByRole('button').click();
    assert.equal(await page.evaluate(() => window.copiedText), await prompts.first().locator('p').textContent());
    await page.evaluate(() => { window.denyCopy = true; });
    await prompts.last().getByRole('button').click();
    assert.equal(await page.evaluate(() => getSelection().toString()), await prompts.last().locator('p').textContent());
    await page.locator('.brand').click();
    assert.equal(page.url(), home);
    assert.deepEqual(errors, []);
    console.log(engine.name(), 'passed');
  } finally {
    await browser.close();
  }
}

(async () => {
  for (const engine of [chromium, firefox]) await verify(engine);
})().catch(error => { console.error(error); process.exitCode = 1; });
