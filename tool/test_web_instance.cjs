// Run with Node.js, Playwright and local Google Chrome (or CHROME_EXECUTABLE).
// node tool/test_web_instance.cjs
// All requests are intercepted. Only the generated Flutter bootstrap is faked.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

const read = file => fs.readFileSync(path.join(__dirname, '../web', file), 'utf8');
const app = JSON.parse(read('manifest.json'));
const index = read('index.html').replace('$FLUTTER_BASE_HREF', '/app/');
const origin = 'https://editor.invalid';
const url = origin + '/app/';
const chrome = process.env.CHROME_EXECUTABLE;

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
        return serve('window.started = (window.started || 0) + 1;', 'text/javascript');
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
    console.log(app.name, app.id, 'passed in Chrome', browser.version());
  } finally {
    await browser.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
