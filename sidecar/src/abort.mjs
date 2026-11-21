// Work to undo when the app stops a run (its timeout sends SIGTERM): the signal handler exits the process at once,
// so a held Chrome lease would otherwise stay taken until it expires and block the next publish or collect.
const cleanups = new Set();

/// Registers `fn` to run if the run is stopped; call the returned function once the work is cleaned up normally.
export function onAbort(fn) {
  cleanups.add(fn);
  return () => cleanups.delete(fn);
}

/// Runs every registered cleanup (synchronously, as the process is about to exit).
export function runAbortCleanups() {
  for (const fn of [...cleanups]) {
    try { fn(); } catch {}
  }
  cleanups.clear();
}
