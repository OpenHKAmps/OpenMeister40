// Exercise the compiled app through the actual Web MIDI adapter. This code
// runs before any app script, with synthetic ports in a disposable context.
const assert = require('node:assert/strict');

function installMidiFixture({ hint = 1, speaker = false, store = false } = {}) {
  const state = window.fixture = { access: [], programs: [], writes: [], panels: 0, slots: 0, banks: 0, reports: 0, factory: 0, unexpected: [] };
  const port = id => ({
    id, name: 'Synthetic duplex', manufacturer: 'OpenMeister', state: 'connected',
    async open() { return this; },
    async close() { return this; },
  });
  const input = port('fixture-in');
  const output = port('fixture-out');
  Object.defineProperty(navigator, 'requestMIDIAccess', {
    value: async options => {
      state.access.push(options.sysex);
      return {
        sysexEnabled: true,
        inputs: new Map([[input.id, input]]),
        outputs: new Map([[output.id, output]]),
      };
    },
  });

  function reply(bytes) {
    input.onmidimessage({ timeStamp: performance.now(), data: Uint8Array.from(bytes) });
  }
  function report(command, payload) {
    const body = [0xf0, 0, 0x20, 0x44, 0, 0x10, 0, 10, 0, command, ...payload];
    reply([...body, body.reduce((xor, b) => xor ^ b, 0) & 127, 0xf7]);
  }
  const stored = Array(4096).fill(0);
  stored[1] = 101; // Slot 1 Gain differs from the empty APP library's 127.
  if (store) stored[32 + 31] = 2 << 4; // 1B has 5 W, APP defaults to Speaker Off.
  output.send = bytes => {
    if (bytes.join() === '240,126,127,6,1,247') {
      reply([240, 126, 0, 6, 2, 0, 32, 68, 16, 0, 9, 0, 49, 46, 49, 54, 247]);
    } else if (store && bytes.join() === '240,0,32,68,0,16,0,9,0,0,0,0,1,12,247') {
      state.slots++;
      report(0x40, [0, 0, 1, ...stored.slice(32, 64)]);
    } else if (store && bytes.length === 47 &&
        bytes.slice(0, 13).join() === '240,0,32,68,0,16,0,9,0,64,0,0,1') {
      stored.splice(32, 32, ...bytes.slice(13, 45));
      state.writes.push(stored[32 + 31] >> 4);
      report(0x4f, [127]);
    } else if (speaker && bytes.length === 2 && bytes[0] === 0xc0) {
      hint = bytes[1];
      state.programs.push(hint);
    } else if (bytes[7] === 9 && bytes[9] === 0 && bytes[10] === 127) {
      state.panels++;
      const tone = Array(32).fill(0);
      tone[15] = 65; // Distinguish the connected Reverb level from APP defaults.
      report(0x40, [127, 127, hint, ...tone]);
    } else if (bytes.join() === '240,0,32,68,0,16,0,9,0,0,0,0,0,13,247') {
      state.slots++;
      report(0x40, [0, 0, 0, ...stored.slice(0, 32)]);
    } else if (bytes.join() === '240,0,32,68,0,16,0,9,0,1,12,247') {
      state.banks++;
      report(0x41, stored);
    } else if (bytes[7] === 9 && bytes[9] === 0x10) {
      const respond = () => {
        state.resume = null;
        state.reports++;
        report(0x50, [16, 0, 0, speaker ? 1 : 0]);
      };
      // The first report completes setup. Hold only a scheduled health
      // check so even a single in-flight UI frame is observable.
      if (state.hold) {
        state.hold = false;
        state.resume = respond;
      } else {
        respond();
      }
    } else if (bytes.join() === '240,0,32,68,0,16,0,9,0,17,28,247') {
      state.factory++;
      report(0x51, Array(4096).fill(0));
    } else {
      state.unexpected.push([...bytes]);
    }
  };
}

async function checkWebPoll(context, href) {
  const page = await context.newPage();
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  let loads = 0;
  page.on('load', () => loads++);
  await page.addInitScript(installMidiFixture);
  await page.goto(href);
  await page.locator('#instance').waitFor({ state: 'detached' });
  const button = name => page.getByRole('button', { name, exact: true });
  await button('Enable accessibility').evaluate(el => el.click());
  const snapshot = () => page.locator('body').ariaSnapshot();
  const paint = () => page.evaluate(() => new Promise(resolve =>
    requestAnimationFrame(() => requestAnimationFrame(resolve))));
  const holdPoll = async () => {
    await page.evaluate(() => { window.fixture.hold = true; });
    await page.waitForFunction(() => !!window.fixture.resume);
    await paint();
  };
  const answer = async () => {
    await page.evaluate(() => window.fixture.resume());
    await paint();
  };

  await button('Connect amp').click();
  // Opening the Web MIDI adapter can emit a topology notification. Allow
  // the normal debounced recheck, without pressing Retry or connecting again.
  await page.waitForFunction(() => window.fixture.reports > 0);
  await paint();
  assert.match(await snapshot(), /Deluxe 40 connected Firmware 1\.16/);
  const dial = page.getByRole('slider', { name: 'Reverb level' });
  const initial = await dial.getAttribute('aria-valuetext');
  assert.match(initial, /65 of 255/);

  // Keep one pointer down throughout the check. Replacing the control would
  // cancel the gesture even if it were visible again by the next click.
  const box = await dial.boundingBox();
  const x = box.x + box.width / 2;
  const y = box.y + box.height / 2;
  const dragUp = async distance => {
    await page.mouse.move(x, y - distance, { steps: 5 });
    await paint();
    return dial.getAttribute('aria-valuetext');
  };
  await page.mouse.move(x, y);
  await page.mouse.down();
  const before = await dragUp(11);
  assert.notEqual(before, initial);
  await holdPoll();
  // Probe the held frame directly, before Playwright can retry after timeout.
  assert.equal(await dial.isVisible(), true, 'Reverb disappeared during a status poll');
  assert.doesNotMatch(await snapshot(), /Reading AMP|progressbar/);
  const during = await dragUp(26);
  assert.notEqual(during, before);
  await answer();
  assert.equal(await dial.getAttribute('aria-valuetext'), during);
  const edited = await dragUp(40);
  await page.mouse.up();
  assert.notEqual(edited, during);

  // A second poll must not turn a background check into a manual read,
  // steal a click from a settings button or close the user's dialog.
  await page.getByRole('button', { name: /^global settings$/i }).click();
  await button('Recheck speaker jack').waitFor();
  await holdPoll();
  assert.doesNotMatch(await snapshot(), /Checking speaker jack|Reading amp settings/);
  for (const name of ['Recheck speaker jack', 'Read current tone', 'Read amp settings']) {
    assert.equal(await button(name).isEnabled({ timeout: 500 }), true, name);
  }
  await answer();
  await button('Close settings').click();
  await dial.waitFor();
  assert.match(await snapshot(), /Deluxe 40 connected/);
  assert.equal(await dial.getAttribute('aria-valuetext'), edited);
  assert.equal(loads, 1, 'Browser reloaded the editor');
  await button('Library').click();
  await button('Preset catalogue').click();
  await page.getByRole('button', { name: /Factory presets/ }).click();
  assert.equal(await page.evaluate(() => window.fixture.factory), 0);
  const read = button('Read factory presets from amp');
  await read.click();
  await page.getByText(/Added 128 factory presets/).first().waitFor();
  await read.click();
  await page.getByText(/factory presets are already/).first().waitFor();
  const state = await page.evaluate(() => window.fixture);
  assert.equal(state.factory, 2);
  console.log('Explicit factory read and duplicate detection passed.');
  assert.deepEqual(state.access, [true]);
  assert.ok(state.panels >= 1 && state.reports >= 3);
  assert.deepEqual(state.unexpected, []);
  assert.deepEqual(errors, []);
  await page.close();
  console.log('Synthetic Deluxe 40 kept Reverb and Global Settings usable across two status polls.');
}

// Use a fresh profile with no cached bank. A tap reads only the indicated
// slot, while holding the same button compares the two complete banks.
async function checkWebCompare(context, href) {
  const page = await context.newPage();
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', message => {
    if (message.type() === 'error') errors.push(message.text());
  });
  await page.addInitScript(installMidiFixture, { hint: 0 });
  await page.goto(href);
  const button = name => page.getByRole('button', { name });
  await button('Enable accessibility').evaluate(el => el.click());
  await button('Connect amp').click();
  await page.waitForFunction(() => window.fixture.reports > 0);
  const snapshot = () => page.locator('body').ariaSnapshot();
  const compare = button(/^COMPARE /);
  await compare.click();
  await page.waitForFunction(() => window.fixture.slots === 1);
  await button(/Comparison bank.*COMPARE 1A/).waitFor();
  assert.match(await snapshot(), /STORED PRESET 1/);
  assert.equal(await page.evaluate(() => window.fixture.banks), 0);
  await compare.click();
  await button(/Preset name.*CURRENT TONE/).waitFor();

  await compare.click({ delay: 3300 });
  await page.getByRole('heading', { name: 'Compare Memories', exact: true }).waitFor();
  const first = button(/\b1A\b.*#1\b/);
  const exact = page.getByRole('switch', { name: 'Show exact values' });
  assert.equal(await exact.isChecked(), true);
  await first.click();
  // Flutter groups the selectable rows under a single accessible name.
  const details = page.getByRole('group', { name: /^Gain 40% \(101\/255\) 50% \(127\/255\)/ });
  await details.waitFor();
  const png = await details.screenshot();
  const bounds = await details.boundingBox();
  assert.ok(bounds.height <= 580 && bounds.y + bounds.height <= page.viewportSize().height,
    JSON.stringify(bounds));

  // A Flutter error tile previously obscured the values. Sample the first
  // row below the header. Each column needs more ink than a meter alone.
  const header = await first.boundingBox();
  const visible = await page.evaluate(async ({ bytes, top }) => {
    const image = await createImageBitmap(new Blob([bytes], { type: 'image/png' }));
    const { width } = image;
    const ctx = new OffscreenCanvas(width, 32).getContext('2d');
    ctx.drawImage(image, 0, -top);
    image.close();
    return [1, 2].every(column => {
      const rgba = ctx.getImageData(column * width / 3, 0, width / 3, 32).data;
      let ink = 0;
      for (let i = 0; i < rgba.length; i += 4) if (rgba[i + 1] > 120) ink++;
      return ink > 160 && ink < rgba.length / 8;
    });
  }, { bytes: new Uint8Array(png), top: header.height });
  assert.ok(visible, 'One or both Gain values are blank or obscured');

  // Changing display options must not issue another bank request.
  const reads = await page.evaluate(() => window.fixture.banks);
  await exact.click();
  await page.getByRole('group', { name: /^Gain 40% 50%/ }).waitFor();
  assert.equal(await exact.isChecked(), false);
  assert.doesNotMatch(await snapshot(), /\/255/);
  await exact.click();
  await details.waitFor();
  assert.equal(await exact.isChecked(), true);
  await button('Expand all').click();
  await page.getByRole('group', { name: /^Gain 0% / }).first().waitFor();
  await button('Collapse all').click();
  await details.waitFor({ state: 'hidden' });
  await button('Expand all').waitFor();

  async function filter(label, options, choice) {
    await button(label).click();
    const item = name => page.getByRole('menuitem', { name, exact: true });
    for (const option of options) await item(option).waitFor();
    await item(choice).click();
    await item(choice).waitFor({ state: 'hidden' });
  }
  await filter('All changes', ['Increased', 'Decreased', 'Other'], 'Increased');
  await filter('All controls', ['Amp', 'EQ', 'Effects', 'Power Soak', 'Details'], 'EQ');
  await first.click();
  await page.getByRole('group', { name: /^Bass 0% / }).first().waitFor();
  assert.doesNotMatch(await snapshot(), /Gain 40%/);
  await filter('Increased', ['All changes'], 'Decreased');
  await first.waitFor({ state: 'hidden' });
  assert.equal(await page.evaluate(() => window.fixture.banks), reads);
  const state = await page.evaluate(() => window.fixture);
  assert.equal(state.slots, 1);
  assert.ok(state.banks > 0);
  assert.deepEqual(state.writes, []);
  assert.deepEqual(state.programs, []);
  assert.deepEqual(state.unexpected, []);
  assert.deepEqual(errors, []);
  console.log('Compare verified slot 1, exact values, expansion and combined filters.');
}

// Fresh route with a speaker-jack report and an initial 1B panel hint.
// Only this fixture accepts Program Change, and only on MIDI channel 1.
async function checkWebRecall(context, href) {
  const page = await context.newPage();
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.addInitScript(installMidiFixture, { hint: 1, speaker: true });
  await page.goto(href);
  const button = name => page.getByRole('button', { name, exact: true });
  await button('Enable accessibility').evaluate(el => el.click());
  await button('Connect amp').click();
  await page.waitForFunction(() => window.fixture.reports > 0);
  await button('Preset slot AMP 1B').waitFor();
  assert.match(await page.locator('body').ariaSnapshot(), /Deluxe 40 connected Firmware 1\.16/);

  async function recall(control, selected, programs) {
    const before = await page.evaluate(() => window.fixture.panels);
    await button(control).click();
    await button(selected).waitFor();
    const state = await page.evaluate(() => window.fixture);
    assert.deepEqual(state.programs, programs);
    assert.ok(state.panels >= before + 2, 'Recall requires two panel readbacks');
    assert.deepEqual(state.unexpected, []);
    assert.equal(await page.getByRole('dialog').count(), 0);
  }

  await recall('PRESET UP', 'Preset C Selected', [2]);
  await button('BANK UP').click();
  await button('Preset C Pending, bank 2').waitFor();
  assert.deepEqual(await page.evaluate(() => window.fixture.programs), [2]);
  await recall('Preset D', 'Preset D Selected', [2, 7]);
  assert.deepEqual(errors, []);
  console.log('PRESET UP recalled 1C directly. BANK UP staged 2C and D recalled 2D.');
}

// Only this synthetic peer accepts a write, limited to stored slot 1B.
// Program changes, live Power Soak and other writes fall through to unexpected.
async function checkWebStore(context, href) {
  const page = await context.newPage();
  page.setDefaultTimeout(12000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  await page.addInitScript(installMidiFixture, { hint: 0, store: true });
  await page.goto(href);
  const button = name => page.getByRole('button', { name, exact: true });
  await button('Enable accessibility').evaluate(el => el.click());
  await button('Connect amp').click();
  await page.waitForFunction(() => window.fixture.reports > 0);
  const snapshot = () => page.locator('body').ariaSnapshot();

  // Use pointer clicks on the selector. Flutter exposes its inner slider
  // as disabled even when tapping the surrounding knob switches memories.
  const amp = button('Preset slot AMP 1A');
  await amp.waitFor();
  const memory = page.getByRole('slider', { name: 'Memory selector' });
  await memory.click({ force: true });
  await amp.waitFor({ state: 'hidden' });
  await button('STORE Off').click();
  await button('STORE On').waitFor();
  await memory.click({ force: true });
  await amp.waitFor();

  async function review() {
    await button('Preset B').click();
    await button('Cancel').waitFor();
    const text = await snapshot();
    assert.match(text, /#2 · 1B/);
    assert.match(text, /5 W to Speaker Off/);
    assert.deepEqual(await page.evaluate(() => window.fixture.writes), []);
  }

  await review();
  await button('Cancel').click();
  await button('STORE On').waitFor();
  assert.deepEqual(await page.evaluate(() => window.fixture.writes), []);
  await review();
  await button('Store').click();
  await page.getByText(/All 128 slots match\./).first().waitFor();
  const state = await page.evaluate(() => window.fixture);
  assert.deepEqual(state.writes, [0]);
  assert.ok(state.slots >= 2);
  assert.deepEqual(state.unexpected, []);
  assert.deepEqual(errors, []);
  console.log('Reviewed 1B from 5 W to Speaker Off. Cancel skipped writes and Store verified the bank.');
}

module.exports = { checkWebStore, checkWebRecall, checkWebPoll, checkWebCompare };
