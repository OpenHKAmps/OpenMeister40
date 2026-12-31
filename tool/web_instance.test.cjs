// Exercise the actual startup script with no browser profile or network.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const web = path.join(__dirname, '..', 'web');
const source = fs.readFileSync(path.join(web, 'instance.js'), 'utf8');
const product = 'org.openhkamp.openmeister40';

function launch({ occupied = false } = {}) {
  const window = new EventTarget();
  const button = new EventTarget();
  const nodes = { button, h2: {}, p: {} };
  const page = {
    window,
    nodes,
    scripts: [],
    removed: false,
    released: false,
    reloaded: false,
  };
  window.isSecureContext = true;
  window.setTimeout = callback => { page.timeout = callback; return 1; };
  window.clearTimeout = () => { page.timeout = null; };
  const panel = {
    querySelector: selector => nodes[selector],
    remove: () => { page.removed = true; },
  };
  const document = {
    title: 'OpenMeister',
    currentScript: { dataset: { product } },
    getElementById: id => id === 'instance' ? panel : null,
    createElement: () => ({}),
    head: { append: element => page.scripts.push(element) },
  };
  function acquire(callback) {
    return Promise.resolve(callback({})).finally(() => { page.released = true; });
  }
  const locks = {
    request(name, options, callback) {
      assert.equal(name, product);
      if (typeof options === 'function') {
        return new Promise(resolve => {
          page.accept = () => resolve(acquire(options));
        });
      }
      assert.equal(options.ifAvailable, true);
      return occupied ? callback(null) : acquire(callback);
    },
  };
  const location = { reload: () => { page.reloaded = true; } };
  vm.runInNewContext(source, { document, window, navigator: { locks }, location });
  return page;
}

test('only the lock owner starts Flutter, and waits for its first frame', () => {
  const html = fs.readFileSync(path.join(web, 'index.html'), 'utf8');
  assert.ok(html.includes('src="instance.js" data-product="' + product + '"'));
  assert.ok(!html.includes('src="flutter_bootstrap.js"'));
  const page = launch({ occupied: true });
  assert.equal(page.nodes.h2.textContent, 'Already open');
  assert.equal(page.scripts.length, 0);
  page.accept();
  assert.equal(page.scripts.length, 1);
  assert.equal(page.scripts[0].src, 'flutter_bootstrap.js');
  page.scripts[0].onload?.();
  assert.equal(page.removed, false);
  page.window.dispatchEvent(new Event('flutter-first-frame'));
  assert.equal(page.removed, true);
  assert.equal(page.timeout, null);
  page.window.dispatchEvent(new Event('error'));
  assert.equal(page.nodes.button.hidden, true);
});

for (const cause of ['script', 'error', 'unhandledrejection', 'timeout']) {
  test('startup ' + cause + ' offers retry and retains ownership', async () => {
    const page = launch();
    if (cause === 'script') {
      page.scripts[0].onerror();
    } else {
      page.scripts[0].onload?.();
      if (cause === 'timeout') page.timeout();
      else page.window.dispatchEvent(new Event(cause));
    }
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(page.removed, false);
    assert.equal(page.nodes.h2.textContent, 'Could not load the app');
    assert.equal(page.nodes.button.hidden, false);
    assert.equal(page.released, false);
    page.nodes.button.dispatchEvent(new Event('click'));
    assert.equal(page.reloaded, true);
    // Slow startup can finish before the user acts on the retry prompt.
    page.window.dispatchEvent(new Event('flutter-first-frame'));
    assert.equal(page.removed, true);
  });
}
