// Run with Node.js, Playwright and local Google Chrome (or CHROME_EXECUTABLE).
// node tool/test_web_instance.cjs [--built]
// Intercept all requests. Use --built to also exercise the local release build.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const read = file => fs.readFileSync(path.join(__dirname, '../web', file), 'utf8');
const app = JSON.parse(read('manifest.json'));
const index = read('index.html').replace('$FLUTTER_BASE_HREF', '/app/');
const bootstrap = read('flutter_bootstrap.js')
  .replace('{{flutter_build_config}}', '')
  .replace('{{flutter_js}}', `
    const _flutter = { loader: { load({ config }) {
      window.started = (window.started || 0) + 1;
      config.hostElement.appendChild(document.createElement('flutter-view'));
      window.dispatchEvent(new Event('flutter-first-frame'));
    } } };
  `);
const origin = 'https://editor.invalid';
const url = origin + '/app/';
const chrome = process.env.CHROME_EXECUTABLE;

// Use an isolated profile and a local, self-contained Flutter build. Check the
// real rendering surface as well as its host, independently of machine speed.
async function checkBuiltEditor(browser) {
  const root = path.resolve(__dirname, '../build/web');
  const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  const base = new URL(html.match(/<base href="([^"]+)"/)[1], origin);
  assert.equal(base.origin, origin);
  const context = await browser.newContext({
    serviceWorkers: 'block', viewport: { width: 1366, height: 850 },
  });
  try {
    await context.route('**/*', route => {
      const target = new URL(route.request().url());
      if (!target.href.startsWith(base.href)) return route.abort();
      const name = decodeURIComponent(target.pathname.slice(base.pathname.length));
      const file = path.resolve(root, name || 'index.html');
      if (!file.startsWith(root + path.sep) || !fs.existsSync(file)) return route.abort();
      return route.fulfill({ path: file });
    });
    const page = await context.newPage();
    await page.goto(base.href);
    await page.locator('#instance').waitFor({ state: 'detached' });
    await page.getByRole('button', { name: 'Enable accessibility' }).evaluate(el => el.click());
    const dial = page.getByRole('slider', { name: 'Reverb level' });
    const before = await dial.getAttribute('aria-valuetext');
    assert.ok(before);
    const view = page.locator('#editor flutter-view');
    assert.deepEqual(await view.boundingBox(), { x: 171, y: 0, width: 1024, height: 810 });
    await view.evaluate(element => {
      window.sizes = new Set();
      new ResizeObserver(() => {
        window.sizes.add([element.clientWidth, element.clientHeight].join('x'));
      }).observe(element);
    });
    for (let i = 1; i <= 72; i++) {
      const distance = (1 - Math.cos(i * 2 * Math.PI / 72)) / 2;
      await page.setViewportSize({
        width: 1366 - Math.round(800 * distance),
        height: 850 - Math.round(375 * distance),
      });
      await page.evaluate(() => new Promise(resolve => requestAnimationFrame(resolve)));
    }
    assert.deepEqual(await page.evaluate(() => [...window.sizes]), ['1024x810']);
    await page.setViewportSize({ width: 690, height: 512 });
    await dial.hover();
    assert.deepEqual(await page.evaluate(() => [scrollX, scrollY]), [0, 0]);
    await page.mouse.wheel(0, 140);
    await page.waitForFunction(() => scrollY > 0);
    await page.mouse.wheel(140, 0);
    await page.waitForFunction(() => scrollX > 0);
    await page.setViewportSize({ width: 1366, height: 850 });
    await page.waitForFunction(() => scrollX === 0 && scrollY === 0);
    assert.equal(await dial.getAttribute('aria-valuetext'), before);
    // Pinch zoom leaves the document width unchanged and clips the viewport.
    const session = await context.newCDPSession(page);
    await session.send('Emulation.setPageScaleFactor', { pageScaleFactor: 2 });
    await page.waitForFunction(() => visualViewport.width < 1024);
    await dial.hover();
    const top = await page.evaluate(() => visualViewport.pageTop);
    await page.mouse.wheel(0, 140);
    await page.waitForFunction(y => visualViewport.pageTop > y, top);
    await session.send('Emulation.setPageScaleFactor', { pageScaleFactor: 1 });
    await page.waitForFunction(() => visualViewport.width >= 1024);
    assert.equal(await dial.getAttribute('aria-valuetext'), before);
    await dial.hover();
    await page.mouse.wheel(0, 140);
    await page.waitForFunction(old => {
      const dial = document.querySelector('[role="slider"][aria-label="Reverb level"]');
      const value = dial?.getAttribute('aria-valuetext');
      return value && value !== old;
    }, before);
    console.log('Built web editor kept one 1024x810 surface through 72 resizes and passed wheel checks.');
  } finally {
    await context.close();
  }
}

async function run() {
  const browser = await chromium.launch(chrome ? { executablePath: chrome } : { channel: 'chrome' });
  try {
    const context = await browser.newContext({
      serviceWorkers: 'block',
      viewport: { width: 320, height: 480 },
    });
    context.setDefaultTimeout(5000);
    let starts = 0;
    let offline = false;
    await context.route('**/*', route => {
      const href = route.request().url();
      const serve = (body, contentType) => route.fulfill({ body, contentType });
      if (href === url) return serve(index, 'text/html');
      if (href === url + 'instance.css') return serve(read('instance.css'), 'text/css');
      if (href === url + 'instance.js') return serve(read('instance.js'), 'text/javascript');
      if (href === url + 'flutter_bootstrap.js') {
        if (offline) return route.abort();
        starts++;
        return serve(bootstrap, 'text/javascript');
      }
      return route.abort();
    });

    async function open(init) {
      const page = await context.newPage();
      if (init) await page.addInitScript(init);
      await page.goto(url);
      return page;
    }
    async function active(page) {
      await page.waitForFunction(() => window.started === 1);
      await page.locator('#instance').waitFor({ state: 'detached' });
      const locks = await page.evaluate(() => navigator.locks.query());
      assert.equal(locks.held.filter(lock => lock.name === app.id && lock.mode === 'exclusive').length, 1);
    }
    async function waiting(page) {
      await page.getByRole('status').getByText('Already open').waitFor();
      await page.waitForFunction(async product =>
        (await navigator.locks.query()).pending.some(lock => lock.name === product), app.id);
      assert.equal(await page.evaluate(() => window.started), undefined);
      assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 320);
    }

    const first = await open();
    await active(first);
    const panel = first.locator('#editor');
    await panel.locator('flutter-view').waitFor({ state: 'attached' });
    assert.deepEqual(await panel.boundingBox(), { x: 0, y: 0, width: 1024, height: 810 });
    await first.evaluate(() => scrollTo(10000, 10000));
    const corner = await panel.boundingBox();
    assert.ok(corner.x < 0 && corner.y < 0, 'Both axes can scroll');
    // Changing the window height must never move the connection bar.
    for (const [width, height, x] of [
      [1366, 850, 171], [1366, 1200, 171], [1920, 1080, 448], [1024, 810, 0],
    ]) {
      await first.setViewportSize({ width, height });
      assert.deepEqual(await panel.boundingBox(), { x, y: 0, width: 1024, height: 810 });
      assert.equal(await first.evaluate(() => document.documentElement.scrollHeight), height);
    }
    await active(first);
    await first.reload();
    await active(first);
    const second = await open();
    await waiting(second);
    const third = await open();
    await waiting(third);
    assert.equal(starts, 2);
    await first.close();
    await active(second);
    await waiting(third);
    assert.equal(starts, 3);
    await second.reload();
    await active(third);
    await waiting(second);
    assert.equal(starts, 4);
    await second.close();
    await third.close();

    for (const init of [
      () => Object.defineProperty(navigator, 'locks', { value: undefined }),
      () => Object.defineProperty(navigator, 'locks', {
        value: { request: () => Promise.reject(new DOMException('Blocked', 'SecurityError')) },
      }),
    ]) {
      const blocked = await open(init);
      await blocked.getByRole('status').getByText(/HTTPS/).waitFor();
      await blocked.getByRole('button', { name: 'Try again' }).waitFor();
      assert.equal(starts, 4);
      await blocked.close();
    }

    offline = true;
    const retry = await open();
    await retry.getByText('Could not load the app').waitFor();
    offline = false;
    await retry.getByRole('button', { name: 'Try again' }).click();
    await active(retry);
    assert.equal(starts, 5);
    await retry.close();

    // Neither of two simultaneous launches gets to rely on an earlier owner.
    const racers = await Promise.all([open(), open()]);
    await Promise.all(racers.map(page => page.waitForFunction(() =>
      window.started === 1 || document.querySelector('h2')?.textContent === 'Already open')));
    const winner = await racers[0].evaluate(() => window.started === 1) ? 0 : 1;
    await active(racers[winner]);
    await waiting(racers[1 - winner]);
    assert.equal(starts, 6);
    await racers[winner].close();
    await active(racers[1 - winner]);
    assert.equal(starts, 7);
    if (process.argv.includes('--built')) await checkBuiltEditor(browser);
    console.log(app.name, app.id, 'passed in Chrome', browser.version());
  } finally {
    await browser.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
