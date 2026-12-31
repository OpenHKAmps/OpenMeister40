// A lock is scoped to one product in this browser storage partition. Keep the
// request pending until document teardown. Releasing it on blur or pagehide
// would let a resumable Flutter page outlive its ownership.
(() => {
  const product = document.currentScript.dataset.product;
  const panel = document.getElementById('instance');
  const retry = panel.querySelector('button');
  retry.addEventListener('click', () => location.reload());

  function explain(heading, detail, canRetry = false) {
    panel.querySelector('h2').textContent = heading;
    panel.querySelector('p').textContent = detail;
    retry.hidden = !canRetry;
  }

  function start() {
    explain('Starting…', '');
    const script = document.createElement('script');
    script.src = 'flutter_bootstrap.js';
    // Loading the bootstrap script only starts Flutter's asynchronous engine
    // and entry-point downloads. Keep the panel until Flutter actually paints.
    const timeout = window.setTimeout(failed, 60000);
    function failed() {
      explain('Could not load the app',
        'Check your connection and try again. Closing this tab lets another tab start.', true);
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
    // A slow first frame can still arrive after a timeout. Ownership remains
    // with this document until reload or close, including after a failure.
    window.addEventListener('flutter-first-frame', () => {
      stopWatching();
      panel.remove();
    }, { once: true });
    script.onerror = failed;
    document.head.append(script);
    return new Promise(() => {});
  }

  async function enter() {
    if (!window.isSecureContext || !navigator.locks?.request || !product) {
      throw new Error('Web Locks unavailable');
    }
    // Probe atomically rather than showing the duplicate screen to every user.
    // If busy, join the queue. Never steal a lock from a running app.
    await navigator.locks.request(product, { ifAvailable: true }, lock => {
      if (lock) return start();
      explain('Already open',
        'Switch to the ' + document.title + ' tab or app window to continue. ' +
        'To use this tab instead, save your work and close the other window or tab. ' +
        'Waiting tabs start automatically in turn.');
      return navigator.locks.request(product, start);
    });
  }

  enter().catch(() => explain('Unable to check for another window',
    'Open this app over HTTPS in a browser that allows Web Locks. ' +
    'If access is blocked, check your site permissions and try again.', true));
})();
