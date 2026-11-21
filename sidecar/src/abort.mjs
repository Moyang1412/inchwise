// Work to undo when the app stops a run (its timeout sends SIGTERM): the signal handler would otherwise exit at once,
// leaving a Chrome lease taken until it expires, or a tab of an already-open Chrome still reading pages after
// another task took the browser.
const cleanups = new Set();

/// Registers `fn` to run if the run is stopped; call the returned function once the work is cleaned up normally.
export function onAbort(fn) {
  cleanups.add(fn);
  return () => cleanups.delete(fn);
}

/// Runs every registered cleanup, newest first (tabs close before the lease is given back); waits at most `ms` for
/// the ones that return a promise.
export async function runAbortCleanups(ms = 3000) {
  const pending = [];
  for (const fn of [...cleanups].reverse()) {
    try {
      const out = fn();
      if (out && typeof out.then === 'function') pending.push(out.catch(() => {}));
    } catch {}
  }
  cleanups.clear();
  if (pending.length) await Promise.race([Promise.all(pending), new Promise((r) => setTimeout(r, ms))]);
}
