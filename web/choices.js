/** @module choices */

const storageKey = "ufb.choices";
const most = 500;
const repository = "ufb+github://github.com/";

/**
 * What this device calls a place. Who can read reports is part of it, so a site
 * that changes its mind is a new place.
 * @param {object} place
 * @param {string} [place.email]
 * @param {string} [place.github] A repository, such as owner/repo.
 * @param {string} [place.origin] Origin of the site.
 * @param {string} [place.send] Where the site's feedback goes.
 * @param {"public"|"private"} [place.visibility]
 */
export function placeKey({ email, github, origin, send, visibility }) {
  if (email) return "mailto:" + email.toLowerCase();
  if (github) return repository + github.toLowerCase();
  const site = new URL(origin), host = send && new URL(send, origin).host;
  return site.origin + (host && host !== site.host ? "?to=" + encodeURIComponent(host) : "") +
    (visibility ? "#" + visibility : "");
}

/** The parts of a key again. */
export function keyPlace(key) {
  if (key.startsWith("mailto:")) return { email: key.slice(7) };
  if (key.startsWith(repository)) return { github: key.slice(repository.length) };
  const { origin, searchParams, hash } = new URL(key);
  return { origin, forwards: searchParams.get("to") ?? undefined, visibility: hash.slice(1) || undefined };
}

const isChoice = value => ["always", "ask", "never"].includes(value);

/**
 * Where someone has sent feedback, and what they decided there. It stays on this
 * device. Without storage it lasts as long as the page.
 * @param {Storage} [storage]
 * @returns {object}
 */
export function openChoices(storage) {
  let saved;
  // Another tab can change these too, so read them again before each use.
  function read() {
    try {
      const text = storage?.getItem(storageKey);
      if (text) saved = JSON.parse(text);
      else if (storage) saved = undefined;
    } catch { /* Use what this page knows. */ }
    if (!Array.isArray(saved?.destinations)) saved = { ...saved, destinations: [] };
    return saved;
  }
  function write() {
    try {
      storage?.setItem(storageKey, JSON.stringify(saved));
    } catch { /* A full store must never stop someone from sending. */ }
  }
  const find = key => read().destinations.find(place => place.key === key);
  function change(key, name, edit) {
    let place = find(key);
    if (!place) saved.destinations.push(place = { key, name });
    edit(place);
    saved.destinations = saved.destinations.sort((a, b) => (b.last ?? 0) - (a.last ?? 0)).slice(0, most);
    write();
  }
  const api = {
    /** Whether nothing was ever saved here. */
    get isNew() {
      try {
        return Boolean(storage) && storage.getItem(storageKey) === null;
      } catch { return false; }
    },
    /** Every place, the latest first. */
    get destinations() { return [...read().destinations]; },
    find,
    /** Note that a report went there. */
    record(key, name, date = Date.now()) {
      change(key, name, place => {
        place.name = name;
        place.last = Math.max(date, place.last ?? 0);
        place.count = (place.count ?? 0) + 1;
      });
    },
    forget(key) {
      read();
      saved.destinations = saved.destinations.filter(place => place.key !== key);
      write();
    },
    trusts: key => Boolean(key && find(key)?.trusted),
    setTrust(key, name, trusted) { change(key, name, place => { place.trusted = trusted; }); },
    /** Whether photos keep the place they were taken: always, ask or never. */
    location(key) {
      const own = key && find(key)?.location, usual = read().location;
      return isChoice(own) ? own : isChoice(usual) ? usual : "never";
    },
    /** Set the rule for one place, or for everywhere else without a key. Leave the choice out to drop a place's own rule. */
    setLocation(choice, key, name) {
      if (key) change(key, name, place => { place.location = choice; });
      else {
        read().location = choice;
        write();
      }
    },
    /** How emails end: text, and whether new emails have it. */
    get signature() {
      const { text, usual } = read().signature ?? {};
      return { text: typeof text === "string" ? text : undefined, usual: usual !== false };
    },
    set signature(value) {
      read().signature = value;
      write();
    },
  };
  return api;
}
