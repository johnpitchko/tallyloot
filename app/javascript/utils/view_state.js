// Per-tab memory for chart view choices (Gross/Net, Future/Today's $, person
// filter), so they survive the results reloading when a what-if lever moves.
export function readViewState(key) {
  try {
    return JSON.parse(sessionStorage.getItem(`view:${key}`)) || {};
  } catch {
    return {};
  }
}

export function writeViewState(key, state) {
  try {
    sessionStorage.setItem(`view:${key}`, JSON.stringify(state));
  } catch {
    // Storage can be unavailable (private windows); the view just resets.
  }
}
