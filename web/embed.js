// The only eager module. No listeners, collection, or network until invoked.
export async function present(options = {}) {
  const { openComposer } = await import("./composer.js");
  return openComposer(options);
}
