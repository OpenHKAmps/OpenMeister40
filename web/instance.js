// A lock is scoped to one product in this browser storage partition. Keep the
// request pending until document teardown. Releasing it on blur or pagehide
// would let a resumable Flutter page outlive its ownership.
(() => {
  const product = document.currentScript.dataset.product;
  const panel = document.getElementById('instance');
  const link = panel.querySelector('#startup-link');
  const help = panel.querySelector('#help');
  const retry = panel.querySelector('#retry');
  const waiting = panel.querySelector('#waiting');
  retry.addEventListener('click', () => location.reload());
  help.addEventListener('click', () => {
    explain('Using a single tab',
      'OpenMeister uses a browser feature called Web Locks to check for another open editor. ' +
      'Try opening the secure site in a current version of desktop Chrome.', retry);
    retry.focus();
  });

  function explain(heading, detail, action) {
    panel.querySelector('h2').textContent = heading;
    panel.querySelector('p').textContent = detail;
    for (const element of [link, help, retry, waiting]) {
      element.hidden = element !== action;
    }
  }

  function start() {
    explain('Starting…', '');
    const script = document.createElement('script');
    script.src = 'flutter_bootstrap.js';
    // Loading the bootstrap script only starts Flutter's asynchronous engine
    // and entry-point downloads. Keep the panel until Flutter actually paints.
    const timeout = window.setTimeout(failed, 60000);
    function failed() {
      explain('Couldn’t load the editor',
        'Check your internet connection, then try loading OpenMeister again.', retry);
      stopWatching();
    }
    function stopWatching() {
      window.clearTimeout(timeout);
      window.removeEventListener('error', failed);
      window.removeEventListener('unhandledrejection', failed);
      script.onerror = null;
    }
    window.addEventListener('error', failed);
    window.addEventListener('unhandledrejection', failed);
    // Keep listening for the real catalog result even after a slow bootstrap
    // times out. Never unlock the tab until this document closes or reloads.
    function libraryFailed() {
      stopWatching();
      window.removeEventListener('flutter-first-frame', ready);
      explain('Can’t open your library',
        'Check that your browser allows this site to store data, then try again.', retry);
    }
    function ready() {
      stopWatching();
      window.removeEventListener('openmeister-library-error', libraryFailed);
      // Keep keyboard and screen-reader focus on the startup actions until
      // the catalog is open and there is a real editor to interact with.
      document.getElementById('editor').inert = false;
      panel.remove();
    }
    window.addEventListener('openmeister-library-error', libraryFailed, { once: true });
    window.addEventListener('flutter-first-frame', ready, { once: true });
    script.onerror = failed;
    document.head.append(script);
    return new Promise(() => {});
  }

  async function enter() {
    if (!window.isSecureContext) {
      const secure = new URL(location.href);
      secure.protocol = 'https:';
      link.href = secure.href;
      link.textContent = 'Open secure site';
      explain('Secure connection required',
        'This page opened over HTTP. Switch to HTTPS to use OpenMeister.', link);
      return;
    }
    if (!navigator.locks?.request || !product) {
      throw new Error('Web Locks unavailable');
    }
    // Probe atomically rather than showing the duplicate screen to every user.
    // If busy, join the queue. Never steal a lock from a running app.
    await navigator.locks.request(product, { ifAvailable: true }, lock => {
      if (lock) return start();
      explain('Already open in another tab',
        'Switch to that tab, or save your edits and close it. This tab will open automatically.',
        waiting);
      return navigator.locks.request(product, start);
    });
  }

  enter().catch(() => explain('Can’t check for another tab',
    'OpenMeister needs Web Locks to keep two tabs from controlling your amp at once.', help));
})();
