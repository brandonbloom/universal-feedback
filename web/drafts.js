/** @module drafts */
import { randomID } from "./id.js";

const done = tx => new Promise((resolve, reject) => {
  tx.oncomplete = resolve;
  tx.onabort = () => reject(tx.error);
});
const answer = request => new Promise((resolve, reject) => {
  request.onsuccess = () => resolve(request.result);
  request.onerror = () => reject(request.error);
});

/**
 * Open the drafts this browser profile keeps for this origin. Rejects where
 * the browser keeps nothing. A draft is plain data with an id, and its files
 * array holds objects with a File.
 * @param {string} name Name of the database.
 */
export async function openDrafts(name) {
  const request = indexedDB.open(name, 2);
  request.onupgradeneeded = () => {
    for (const store of ["drafts", "files"])
      if (!request.result.objectStoreNames.contains(store)) request.result.createObjectStore(store);
  };
  const database = await answer(request);
  // Files have a store of their own, so an edit doesn't write a video again.
  // Copy each file once. A file on disk can change after it was chosen.
  const copies = new WeakMap();
  function copy(file) {
    if (!copies.has(file)) copies.set(file, file.arrayBuffer().then(bytes =>
      ({ key: randomID(), file: new File([bytes], file.name, { type: file.type }) })));
    return copies.get(file);
  }
  const begin = mode => {
    const tx = database.transaction(["drafts", "files"], mode);
    return { drafts: tx.objectStore("drafts"), files: tx.objectStore("files"), end: done(tx) };
  };
  const held = draft => (draft?.files ?? []).flatMap(({ key }) => key ?? []);
  return {
    async all() {
      const { drafts, files } = begin("readonly");
      const found = await answer(drafts.getAll());
      return Promise.all(found.filter(draft => draft.id).map(async draft => ({
        ...draft, files: await Promise.all(draft.files.map(async ({ key, ...item }) => {
          const file = await answer(files.get(key));
          copies.set(file, Promise.resolve({ key, file }));
          return { ...item, file };
        })),
      })));
    },
    /** What an older version kept under a fixed name. Reading it takes it out. */
    async old(key) {
      const { drafts, end } = begin("readwrite");
      const found = await answer(drafts.get(key));
      drafts.delete(key);
      await end;
      return found;
    },
    async put(draft) {
      const kept = await Promise.all(draft.files.map(({ file }) => copy(file)));
      const { drafts, files, end } = begin("readwrite");
      const before = held(await answer(drafts.get(draft.id)));
      for (const { key, file } of kept) if (!before.includes(key)) files.put(file, key);
      for (const key of before) if (!kept.some(copy => copy.key === key)) files.delete(key);
      drafts.put({ ...draft, files: draft.files.map(({ file, ...item }, index) => ({ ...item, key: kept[index].key })) }, draft.id);
      await end;
    },
    async remove(id) {
      const { drafts, files, end } = begin("readwrite");
      for (const key of held(await answer(drafts.get(id)))) files.delete(key);
      drafts.delete(id);
      await end;
    },
  };
}

/**
 * Keep other tabs off a draft while it is open here.
 * @returns {Promise<Function|undefined>} Lets go of the draft, or nothing if another tab has it.
 */
export function claimDraft(id) {
  if (!navigator.locks) return Promise.resolve(() => {});
  return new Promise((resolve, reject) => {
    navigator.locks.request("ufb-draft " + id, { ifAvailable: true }, lock => lock
      ? new Promise(release => resolve(release)) : resolve()).catch(reject);
  });
}

/**
 * Save a draft after each edit, one write at a time. Edits made during a write
 * share the next one.
 * @param {Function} write Saves the draft as it is now.
 * @param {Function} settled Called after the last write, with its error if it failed.
 * @returns {Function} Call it after an edit. Resolves to whether the draft is saved.
 */
export function autosave(write, settled) {
  let waiting = false, writing;
  async function run() {
    let error;
    while (waiting) {
      waiting = false;
      error = undefined;
      try {
        await write();
      } catch (problem) {
        error = problem;
      }
    }
    writing = undefined;
    settled(error);
    return !error;
  }
  return () => {
    waiting = true;
    return writing ??= run();
  };
}
