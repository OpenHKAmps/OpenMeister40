// Exercise the actual startup script with no browser profile or network.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const vm = require('node:vm');

const web = path.join(__dirname, '..', 'web');
const source = fs.readFileSync(path.join(web, 'instance.js'), 'utf8');
const product = 'org.openhkamp.openmeister40';

test('the web editor uses the desktop host and preserves browser gestures', () => {
  const html = fs.readFileSync(path.join(web, 'index.html'), 'utf8');
  const css = fs.readFileSync(path.join(web, 'instance.css'), 'utf8');
  const bootstrap = fs.readFileSync(path.join(web, 'flutter_bootstrap.js'), 'utf8');
  assert.match(html, /<div id="editor" hidden>/);
  assert.doesNotMatch(html, /user-scalable=no|maximum-scale=/);
  const panel = css.match(/#editor\s*\{([^}]+)\}/)[1];
  assert.match(panel, /width:\s*1024px/);
  assert.match(panel, /height:\s*810px/);
  assert.match(panel, /margin:\s*0 auto;/);
  assert.match(css, /touch-action:[^;]*pinch-zoom/);

  let wheel;
  let host;
  const editor = {
    hidden: true,
    addEventListener(type, listener, options) {
      assert.equal(type, 'wheel');
      assert.equal(options.capture, true);
      assert.equal(options.passive, true);
      wheel = listener;
    },
  };
  // Flutter substitutes these two tokens at build time.
  vm.runInNewContext(bootstrap.replace('{{flutter_js}}', '').replace('{{flutter_build_config}}', ''), {
    document: { getElementById: id => id === 'editor' ? editor : null },
    _flutter: { loader: { load: ({ config }) => { host = config.hostElement; } } },
  });
  assert.equal(host, editor);
  assert.equal(editor.hidden, false);
  for (const gesture of [
    { ctrlKey: true }, { metaKey: true }, { shiftKey: true }, { deltaX: 8 },
  ]) {
    let stopped = false;
    wheel({ ...gesture, deltaY: 32, stopPropagation: () => { stopped = true; } });
    assert.equal(stopped, true);
  }
  wheel({ deltaY: 32, stopPropagation: () => assert.fail('Ordinary scroll must reach Flutter') });
});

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
