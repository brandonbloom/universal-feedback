/** @module embed */
// The only eager module. No listeners, collection, or network until invoked.
/**
 * Load the feedback dialog on demand. No collection runs at import time.
 */
export async function present(options = {}) {
  const { openComposer } = await import("./composer.js");
  return openComposer(options);
}
