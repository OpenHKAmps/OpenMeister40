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
  assert.match(html, /<div id="editor" hidden inert>/);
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

function launch({ occupied = false, secure = true, lockFailure } = {}) {
  const window = new EventTarget();
  const nodes = {
    h2: {}, p: {}, '#startup-link': {}, '#waiting': {},
    editor: { inert: true },
    '#help': new EventTarget(), '#retry': new EventTarget(),
  };
  nodes['#retry'].focus = () => { page.retryFocused = true; };
  const page = {
    window,
    nodes,
    scripts: [],
    removed: false,
    released: false,
    reloaded: false,
  };
  window.isSecureContext = secure;
  window.setTimeout = callback => { page.timeout = callback; return 1; };
  window.clearTimeout = () => { page.timeout = null; };
  const panel = {
    querySelector: selector => nodes[selector],
    remove: () => { page.removed = true; },
  };
  const document = {
    title: 'OpenMeister',
    currentScript: { dataset: { product } },
    getElementById: id => id === 'instance' ? panel : nodes[id],
    createElement: () => ({}),
    head: { append: element => page.scripts.push(element) },
  };
  function acquire(callback) {
    return Promise.resolve(callback({})).finally(() => { page.released = true; });
  }
  const locks = {
    request(name, options, callback) {
      if (lockFailure === 'blocked') return Promise.reject(new Error('Private browser detail'));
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
  const location = {
    href: 'http://editor.invalid/app/?view=panel#settings',
    reload: () => { page.reloaded = true; },
  };
  const navigator = lockFailure === 'missing' ? {} : { locks };
  vm.runInNewContext(source, { document, window, navigator, location, URL });
  return page;
}

test('disabled scripting offers a native reload link', () => {
  const html = fs.readFileSync(path.join(web, 'index.html'), 'utf8');
  assert.match(html, /<noscript>\s*<h2>JavaScript is disabled<\/h2>[\s\S]*?<a href="">Reload<\/a>/);
});

test('an insecure page links to its HTTPS equivalent without booting', () => {
  const page = launch({ secure: false });
  assert.equal(page.nodes.h2.textContent, 'Secure connection required');
  const link = page.nodes['#startup-link'];
  assert.equal(link.hidden, false);
  assert.equal(link.textContent, 'Open secure site');
  assert.equal(link.href, 'https://editor.invalid/app/?view=panel#settings');
  assert.equal(page.scripts.length, 0);
});

for (const lockFailure of ['missing', 'blocked']) {
  test('Web Locks ' + lockFailure + ' offers browser help before retry', async () => {
    const page = launch({ lockFailure });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(page.scripts.length, 0);
    assert.equal(page.nodes.h2.textContent, 'Can’t check for another tab');
    assert.doesNotMatch(page.nodes.p.textContent, /Private browser detail/);
    assert.equal(page.nodes['#help'].hidden, false);
    page.nodes['#help'].dispatchEvent(new Event('click'));
    assert.equal(page.nodes.h2.textContent, 'Using a single tab');
    assert.equal(page.nodes['#help'].hidden, true);
    assert.equal(page.nodes['#retry'].hidden, false);
    assert.equal(page.retryFocused, true);
    page.nodes['#retry'].dispatchEvent(new Event('click'));
    assert.equal(page.reloaded, true);
  });
}

test('only the lock owner starts Flutter, and waits for its first frame', () => {
  const html = fs.readFileSync(path.join(web, 'index.html'), 'utf8');
  assert.ok(html.includes('src="instance.js" data-product="' + product + '"'));
  assert.ok(!html.includes('src="flutter_bootstrap.js"'));
  const page = launch({ occupied: true });
  assert.equal(page.nodes.h2.textContent, 'Already open in another tab');
  assert.equal(page.nodes['#waiting'].hidden, false);
  assert.equal(page.scripts.length, 0);
  page.accept();
  assert.equal(page.nodes['#waiting'].hidden, true);
  assert.equal(page.scripts.length, 1);
  assert.equal(page.scripts[0].src, 'flutter_bootstrap.js');
  page.scripts[0].onload?.();
  assert.equal(page.removed, false);
  page.window.dispatchEvent(new Event('flutter-first-frame'));
  assert.equal(page.removed, true);
  assert.equal(page.nodes.editor.inert, false);
  assert.equal(page.timeout, null);
  page.window.dispatchEvent(new Event('error'));
  page.window.dispatchEvent(new Event('openmeister-library-error'));
  assert.equal(page.nodes['#retry'].hidden, true);
});

test('a catalog failure keeps the library message, lock and retry action', async () => {
  const page = launch();
  page.window.dispatchEvent(new Event('openmeister-library-error'));
  assert.equal(page.timeout, null);
  page.window.dispatchEvent(new Event('error'));
  page.window.dispatchEvent(new Event('flutter-first-frame'));
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(page.removed, false);
  assert.equal(page.released, false);
  assert.equal(page.nodes.h2.textContent, 'Can’t open your library');
  assert.equal(page.nodes.editor.inert, true);
  assert.equal(page.nodes['#retry'].hidden, false);
  page.nodes['#retry'].dispatchEvent(new Event('click'));
  assert.equal(page.reloaded, true);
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
    assert.equal(page.nodes.h2.textContent, 'Couldn’t load the editor');
    assert.equal(page.nodes['#retry'].hidden, false);
    assert.equal(page.released, false);
    page.nodes['#retry'].dispatchEvent(new Event('click'));
    assert.equal(page.reloaded, true);
    // Slow startup can finish before the user acts on the retry prompt.
    page.window.dispatchEvent(new Event('flutter-first-frame'));
    assert.equal(page.removed, true);
  });
}
