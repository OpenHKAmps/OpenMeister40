// Run with Node.js, Playwright and local Google Chrome (or CHROME_EXECUTABLE).
// node tool/test_web_instance.cjs [--built]
// Intercept all requests. Use --built to also exercise the local release build.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');
const { checkWebStore, checkWebRecall, checkWebPoll, checkWebCompare } = require('./check_web_poll.cjs');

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

// Replace MIDI before the compiled plugin registers. No permission prompts,
// device enumeration or calls to the host's MIDI driver are allowed here.
async function checkBrowserAccess(context, href) {
  const page = await context.newPage();
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  const button = name => page.getByRole('button', { name, exact: true });
  const ready = async () => {
    await page.locator('#instance').waitFor({ state: 'detached' });
    await button('Enable accessibility').evaluate(el => el.click());
  };
  await page.addInitScript(() => {
    if (!sessionStorage.storageEnabled) {
      Object.defineProperty(window, 'indexedDB', {
        get() { throw new DOMException('Private browser details', 'SecurityError'); },
      });
    }
    window.requests = [];
    Object.defineProperty(navigator, 'requestMIDIAccess', {
      value: sessionStorage.midiEnabled ? async options => {
        window.requests.push(options.sysex);
        if (window.requests.length === 1) {
          throw new DOMException('Private permission details', 'NotAllowedError');
        }
        return { sysexEnabled: true, inputs: new Map(), outputs: new Map() };
      } : undefined,
    });
  });
  await page.goto(href);
  await page.getByRole('heading', { name: 'Can’t open your library' }).waitFor();
  assert.doesNotMatch(await page.locator('body').ariaSnapshot(), /Private browser details/);
  assert.deepEqual(await page.evaluate(() => window.requests), []);
  await page.evaluate(() => { sessionStorage.storageEnabled = 'yes'; });
  await Promise.all([page.waitForEvent('load'), button('Try again').click()]);
  await ready();
  await button('Learn more').waitFor();
  assert.match(await page.locator('body').ariaSnapshot(), /Web MIDI unavailable/);
  assert.equal(await button('Connect amp').count(), 0);
  await adjustOfflineDial(page);
  await button('Learn more').click();
  await button('Got it').click();
  await button('Got it').waitFor({ state: 'hidden' });
  await page.evaluate(() => { sessionStorage.midiEnabled = 'yes'; });
  await page.reload();
  await ready();
  await button('Connect amp').waitFor();
  const draft = await adjustOfflineDial(page);
  assert.deepEqual(await page.evaluate(() => window.requests), []);
  await button('Connect amp').click();
  await button('How to allow').waitFor();
  const denied = await page.locator('body').ariaSnapshot();
  assert.match(denied, /MIDI access blocked/);
  assert.doesNotMatch(denied, /Private permission details/);
  await button('How to allow').click();
  await button('Got it').click();
  await button('Got it').waitFor({ state: 'hidden' });
  assert.deepEqual(await page.evaluate(() => window.requests), [true]);
  await button('Retry').click();
  await button('Connect amp').waitFor();
  assert.deepEqual(await page.evaluate(() => window.requests), [true, true]);
  const offline = await page.locator('body').ariaSnapshot();
  assert.match(offline, /No MIDI devices found/);
  assert.doesNotMatch(offline, /MIDI access blocked|alertdialog/);
  assert.equal(await page.getByRole('slider', { name: 'Reverb level' }).getAttribute('aria-valuetext'), draft);
  assert.deepEqual(errors, []);
  await page.close();
  console.log('Library recovery, offline mode, one SysEx request per click and permission retry passed.');
}

async function adjustOfflineDial(page) {
  const dial = page.getByRole('slider', { name: 'Reverb level' });
  const before = await dial.getAttribute('aria-valuetext');
  assert.ok(before);
  await dial.hover();
  // New APP slots start with Reverb at its minimum.
  await page.mouse.wheel(0, -140);
  await page.waitForFunction(old => {
    const dial = document.querySelector('[role="slider"][aria-label="Reverb level"]');
    const value = dial?.getAttribute('aria-valuetext');
    return value && value !== old;
  }, before);
  return dial.getAttribute('aria-valuetext');
}

async function checkLibraryDownload(page) {
  const control = name => page.getByRole('button', { name, exact: true });
  await control('Library').click();
  await control('New memory').click();
  await control('Save').click();
  await control('Select').click();
  const rows = page.getByRole('checkbox');
  await rows.nth(1).waitFor();
  await rows.first().click();
  await rows.nth(1).click();
  const [zip] = await Promise.all([page.waitForEvent('download'), control('Export').click()]);
  assert.equal(zip.suggestedFilename(), 'OpenMeister40 - 2 memories.zip');
  assert.equal(await zip.failure(), null);
  const bytes = fs.readFileSync(await zip.path());
  assert.equal(bytes.readUInt32LE(0), 0x04034b50);
  assert.equal(bytes.readUInt32LE(bytes.length - 22), 0x06054b50);
  assert.equal(bytes.readUInt16LE(bytes.length - 12), 2);
  // A synthetic bank with nonzero reserved bytes must survive a download
  // as an exact report. No MIDI port or personal library is involved.
  const report = Buffer.alloc(4108);
  report.set([0xf0, 0, 0x20, 0x44, 0, 0x10, 0, 10, 0, 0x41]);
  for (let i = 0; i < 128; i++) {
    report[10 + 32 * i + 1] = i;
    report[10 + 32 * i + 26] = 127 - i;
  }
  report[4106] = report.subarray(0, 4106).reduce((sum, byte) => sum ^ byte, 0) & 127;
  report[4107] = 0xf7;
  const [pick] = await Promise.all([page.waitForEvent('filechooser'), control('Import').click()]);
  await pick.setFiles({ name: 'RoundTrip.syx', mimeType: 'application/octet-stream', buffer: report });
  const row = page.getByRole('button', { name: /Drag to reorder RoundTrip/ });
  await row.getByRole('button', { name: 'Show menu' }).click();
  const [raw] = await Promise.all([
    page.waitForEvent('download'),
    page.getByRole('menuitem', { name: 'Export SysEx' }).click(),
  ]);
  assert.equal(raw.suggestedFilename(), 'RoundTrip.syx');
  assert.deepEqual(fs.readFileSync(await raw.path()), report);
  console.log('Library downloaded a two-memory ZIP and an exact 4,108-byte SysEx report.');

  await control('Preset catalogue').click();
  await page.getByRole('button', { name: /Factory presets/ }).click();
  const [reference] = await Promise.all([
    page.waitForEvent('filechooser'),
    control('Choose bank').click(),
  ]);
  await reference.setFiles({ name: 'Reference.syx', mimeType: 'application/octet-stream', buffer: report });
  await page.getByText(/Factory origin unverified/).first().waitFor();
  assert.equal(await page.getByRole('dialog').count(), 0);
  console.log('The catalogue added a local reference directly and reported its unverified origin.');
}

// Use an isolated profile and a local, self-contained Flutter build. Check the
// real rendering surface as well as its host, independently of machine speed.
async function checkBuiltEditor(browser) {
  const root = path.resolve(__dirname, '../build/web');
  const html = fs.readFileSync(path.join(root, 'index.html'), 'utf8');
  const base = new URL(html.match(/<base href="([^"]+)"/)[1], origin);
  assert.equal(base.origin, origin);
  const makeContext = () => browser.newContext({
    serviceWorkers: 'block', viewport: { width: 1366, height: 850 },
  });
  const prepare = async context => {
    // Disable native MIDI throughout, including popups and reloads. Pages
    // needing Web MIDI install their own synthetic navigator property.
    await context.addInitScript(() => {
      Object.defineProperty(Navigator.prototype, 'requestMIDIAccess', { value: undefined });
    });
    await context.route('**/*', route => {
      const target = new URL(route.request().url());
      if (!target.href.startsWith(base.href)) return route.abort();
      const name = decodeURIComponent(target.pathname.slice(base.pathname.length));
      const file = path.resolve(root, name || 'index.html');
      if (!file.startsWith(root + path.sep) || !fs.existsSync(file)) return route.abort();
      return route.fulfill({ path: file });
    });
  };
  const comparison = await makeContext();
  try {
    await prepare(comparison);
    await checkWebCompare(comparison, base.href);
  } finally {
    await comparison.close();
  }
  const store = await makeContext();
  try {
    await prepare(store);
    await checkWebStore(store, base.href);
  } finally {
    await store.close();
  }
  const recall = await makeContext();
  try {
    await prepare(recall);
    await checkWebRecall(recall, base.href);
  } finally {
    await recall.close();
  }
  // The synthetic factory bank should never enter the export fixtures.
  const connected = await makeContext();
  try {
    await prepare(connected);
    await checkWebPoll(connected, base.href);
  } finally {
    await connected.close();
  }
  const context = await makeContext();
  try {
    await prepare(context);
    await checkBrowserAccess(context, base.href);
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
    await adjustOfflineDial(page);
    // Intercept the destination before opening it. No request reaches GitHub.
    const issues = 'https://github.com/OpenHKAmps/OpenMeister40/issues/new/choose';
    await context.route(issues, route => route.fulfill({ contentType: 'text/html', body: 'Issue chooser' }));
    await page.getByRole('button', { name: 'Info', exact: true }).click();
    const feedback = page.getByRole('button', { name: /Feedback/ });
    const [tab] = await Promise.all([context.waitForEvent('page'), feedback.click()]);
    await tab.waitForURL(issues);
    assert.equal(await tab.evaluate(() => window.opener), null);
    await tab.close();
    assert.equal(page.url(), base.href);
    await feedback.waitFor({ state: 'visible' });
    console.log('Built web editor passed resize, wheel and Feedback tab checks.');
    await page.keyboard.press('Escape');
    await checkLibraryDownload(page);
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
    const serveShell = route => {
      const href = route.request().url().replace(/^http:/, 'https:');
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
    };
    await context.route('**/*', serveShell);
    const noScript = await browser.newPage({ javaScriptEnabled: false, serviceWorkers: 'block' });
    await noScript.route('**/*', serveShell);
    await noScript.goto(url);
    await noScript.getByRole('heading', { name: 'JavaScript is disabled' }).waitFor();
    assert.equal(await noScript.getByText('Starting…').isVisible(), false);
    const reload = noScript.getByRole('link', { name: 'Reload' });
    await Promise.all([noScript.waitForEvent('load'), reload.click()]);
    await noScript.close();
    const insecure = await context.newPage();
    await insecure.goto(url.replace('https:', 'http:'));
    await insecure.getByRole('heading', { name: 'Secure connection required' }).waitFor();
    assert.equal(await insecure.getByRole('link', { name: 'Open secure site' }).getAttribute('href'), url);
    assert.equal(starts, 0);
    await insecure.close();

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
      await page.getByRole('status').getByText('Already open in another tab').waitFor();
      await page.getByText('Waiting for the other tab').waitFor();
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
      await blocked.getByRole('status').getByText('Can’t check for another tab').waitFor();
      await blocked.getByRole('button', { name: 'Browser help' }).click();
      await blocked.getByRole('heading', { name: 'Using a single tab' }).waitFor();
      await blocked.getByRole('button', { name: 'Try again' }).waitFor();
      assert.equal(starts, 4);
      await blocked.close();
    }

    offline = true;
    const retry = await open();
    await retry.getByText('Couldn’t load the editor').waitFor();
    offline = false;
    await retry.getByRole('button', { name: 'Try again' }).click();
    await active(retry);
    assert.equal(starts, 5);
    await retry.close();

    // Neither of two simultaneous launches gets to rely on an earlier owner.
    const racers = await Promise.all([open(), open()]);
    await Promise.all(racers.map(page => page.waitForFunction(() =>
      window.started === 1 || document.querySelector('h2')?.textContent === 'Already open in another tab')));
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
