import { validateMailbox } from "./mail.js";
import { adoptStyles, bindPopover } from "./draft-media.js";
import { icon } from "./icons.js";

const css = `
  .to-field{position:relative;display:flex;align-items:center;min-width:0;min-height:40px}
  .to-field label{flex:none;width:var(--labels,64px);color:var(--muted);font-size:14px;margin:0}
  .to-field .place{display:flex;align-items:center;flex:1;min-width:0;height:30px;border-radius:15px;cursor:text}
  .to-field .place.chosen:not(:has(input:focus)){flex:0 1 auto;padding:0 12px 0 10px;background:var(--tint);cursor:pointer}
  .to-field .place.chosen:not(:has(input:focus)) input{cursor:pointer;text-overflow:ellipsis}
  .to-field .place.wrong:not(:has(input:focus)){padding-right:2px;background:light-dark(#fdebec,#4a2a2d)}
  .to-field .place.chosen:not(:has(input:focus),.wrong):hover{box-shadow:inset 0 0 0 1px var(--edge)}
  .to-field .destination-icon{flex:none;color:var(--muted);margin-right:6px}
  .to-field .wrong .destination-icon{color:inherit}
  .to-field .wrong{color:light-dark(#b52027,#ff9898)}
  .destination-icon svg{display:block}
  .to-field input[aria-invalid=true],.to-field .destination-error{color:light-dark(#b52027,#ff9898)}
  .to-field .destination-error{flex:none;padding:0;min-width:28px;min-height:28px;border-radius:50%;background:none}
  .destination-error-detail{position:absolute;z-index:5;left:var(--labels,64px);top:100%;max-width:min(320px,100%);
    padding:8px 10px;background:var(--paper);color:var(--ink);font-size:13px;overflow-wrap:anywhere;
    border:1px solid var(--edge);border-radius:8px;box-shadow:0 6px 24px #16233533}
  .destination-error:not(:hover,:focus)+.destination-error-detail,.destination-error[hidden]+.destination-error-detail{display:none}
  .to-field input{flex:1;min-width:0;border:0;border-radius:0;outline:none;background:transparent;padding:0;font-size:14px;font-weight:500}
  .to-field .chosen:not(:has(input:focus)) input{flex:0 1 auto;field-sizing:content}
  .to-field input::placeholder{font-weight:400}
  .places{position:fixed;inset:auto;margin:0;padding:4px;width:min(360px,94vw);box-sizing:border-box;color:var(--ink);
    background:var(--paper);border:1px solid var(--edge);border-radius:10px;box-shadow:0 6px 24px #16233533}
  .places [role=option]{padding:7px 10px;border-radius:7px;cursor:pointer;overflow-wrap:anywhere;font-size:14px}
  .places [role=option]:hover,.places [aria-selected=true]{background:var(--tint)}
  .places small{display:block;margin:0;font-size:12px;color:var(--muted)}
  @media (pointer:coarse){.places [role=option]{padding-block:12px}}
  .about-button{flex:none;gap:5px;min-height:30px;padding:4px 8px;font-size:13px;font-weight:400}
  .about-button.public{color:light-dark(#8a4b10,#ffbf85)}
  .about{width:min(320px,94vw);padding:14px 16px;font-size:13px;color:var(--muted);overflow-wrap:anywhere}
  .about:popover-open{display:block}
  .about strong{color:var(--ink);font-size:14px;font-weight:600}
  .about>div{margin:0 0 6px}
  .about a{color:var(--brand)}
  .about button{margin:4px 0 0 -12px}
  @media (max-width:520px){.to-field input{font-size:16px}}
  @media (forced-colors:active){.places [aria-selected=true]{outline:2px solid Highlight}}`;

/** The mailbox this text names, if it is complete. */
export function typedMailbox(text) {
  try {
    return validateMailbox(text.trim().replace(/^mailto:/i, ""));
  } catch { /* Not finished, or a website. */ }
}

const reservedOwners = new Set([
  "settings", "orgs", "users", "search", "topics", "marketplace", "login", "notifications",
  "features", "explore", "sponsors", "collections", "enterprise", "about", "apps", "organizations",
]);
const repositoryPages = new Set(["issues", "pull", "tree", "blob", "releases", "commit", "discussions", "actions"]);

function github(text) {
  // Inspect the original path. URL parsing collapses dot segments and default ports.
  if (/[\s\p{Cc}]/u.test(text)) return;
  const web = /^(?:https:\/\/)?github\.com\//i.test(text);
  const canonical = /^ufb\+github:\/\/github\.com\//i.test(text);
  let path = text.replace(/^(?:(?:https|ufb\+github):\/\/)?github\.com\//i, "");
  if (web) path = path.split(/[?#]/, 1)[0];
  if (!canonical) path = path.replace(/\/$/, "");
  const [owner, repo, ...rest] = path.split("/");
  if (!/^[a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?$/i.test(owner) || reservedOwners.has(owner.toLowerCase()) ||
      !repo || !/^[a-z0-9_.-]{1,100}$/i.test(repo) || repo === "." || repo === ".." || /\.git$/i.test(repo)) return;
  if (rest.length && (!web || !repositoryPages.has(rest[0]))) return;
  try {
    if (rest.some(part => !part || /^(?:\.|\.\.)$|[\/\\]/.test(decodeURIComponent(part)))) return;
  } catch { return; }
  const title = (owner + "/" + repo).toLowerCase();
  return { title, url: "ufb+github://github.com/" + title, page: "https://github.com/" + title };
}

function website(text) {
  if (text.includes("@") || /\s/.test(text)) return;
  try {
    const site = new URL(text.includes("://") ? text : "https://" + text);
    if (!["https:", "http:"].includes(site.protocol) || site.username || site.password) return;
    if (!text.includes("://") && !site.hostname.includes(".") && site.hostname !== "localhost") return;
    return { title: site.host, url: site.origin };
  } catch { /* Still typing. */ }
}

export const destinationPlugins = [
  {
    id: "email", name: "Email", scheme: "mailto",
    icon: "M2 4h16v12H2z M2 4l8 6 8-6",
    patterns: ["name@example.org", "mailto:name@example.org"],
    match(text) {
      const title = typedMailbox(text);
      if (title) return { title, url: "mailto:" + title };
    },
  },
  {
    id: "github", name: "GitHub Issues", scheme: "ufb+github",
    // GitHub’s mark, from its MIT-licensed Octicons.
    solid: true, icon: "M8.61 13.74C6.29 13.46 4.66 11.79 4.66 9.63C4.66 8.75 4.97 7.8 5.5 7.17C5.27 6.59 5.31 5.36 5.57 4.85C6.27 4.76 7.22 5.13 7.78 5.64C8.45 5.43 9.16 5.32 10.02 5.32C10.88 5.32 11.58 5.43 12.22 5.62C12.76 5.13 13.73 4.76 14.43 4.85C14.68 5.32 14.71 6.55 14.48 7.15C15.04 7.82 15.34 8.72 15.34 9.63C15.34 11.79 13.71 13.43 11.35 13.73C11.95 14.11 12.35 14.96 12.35 15.92L12.35 17.75C12.35 18.28 12.79 18.58 13.32 18.37C16.5 17.15 19 13.97 19 10.03C19 5.06 14.96 1 9.98 1C5.01 1 1 5.06 1 10.03C0.99 11.86 1.55 13.63 2.59 15.13C3.63 16.62 5.11 17.76 6.82 18.38C7.29 18.56 7.75 18.24 7.75 17.77L7.75 16.36C7.5 16.47 7.19 16.54 6.91 16.54C5.75 16.54 5.06 15.91 4.57 14.73C4.38 14.25 4.16 13.97 3.76 13.92C3.55 13.9 3.48 13.81 3.48 13.71C3.48 13.5 3.83 13.34 4.18 13.34C4.69 13.34 5.13 13.66 5.59 14.31C5.94 14.82 6.31 15.04 6.75 15.04C7.19 15.04 7.47 14.89 7.87 14.48C8.17 14.18 8.4 13.92 8.61 13.74z",
    patterns: ["owner/repo", "github.com/owner/repo", "https://github.com/owner/repo",
      ...Array.from(repositoryPages, page => "github.com/owner/repo/" + page),
      "ufb+github://github.com/owner/repo"],
    match: github,
  },
  {
    id: "website", name: "Website", scheme: "https", fallback: true,
    icon: "M2 10a8 8 0 1 0 16 0a8 8 0 1 0-16 0 M2 10h16 M10 2c-5 4-5 12 0 16c5-4 5-12 0-16",
    patterns: ["example.org", "https://example.org/page"],
    match: website,
  },
];

/** Local candidates only. The host still checks website permissions and discovers the sink. */
export function resolveDestinations(input, registry = destinationPlugins) {
  const text = input.trim();
  if (!text) return [];
  const scheme = /^(mailto|ufb\+[^:]*):/i.exec(text)?.[1].toLowerCase();
  const matches = [];
  for (const plugin of registry) {
    if (scheme && plugin.scheme !== scheme) continue;
    const match = plugin.match(text);
    if (match) matches.push({ plugin, ...match });
  }
  const compare = (a, b) => a < b ? -1 : a > b ? 1 : 0;
  const specific = matches.filter(item => !item.plugin.fallback);
  const choices = specific.length ? specific : matches;
  choices.sort((a, b) => compare(a.plugin.name, b.plugin.name) || compare(a.title, b.title) ||
    compare(a.url, b.url) || compare(a.plugin.id, b.plugin.id));
  const seen = new Set();
  return choices.filter(({ url }) => !seen.has(url) && seen.add(url));
}

function unavailable(matches) {
  if (matches.length > 1) return "Choose a destination.";
  const match = matches[0];
  if (match && !["email", "website"].includes(match.plugin.id))
    return `Can’t send to ${match.plugin.name} from here. Save a copy or choose another destination.`;
}

/**
 * “To”, as in a mail app: type an address, or pick a suggestion from the list under it.
 *
 * The host must drop the last destination in edited(), so a draft can't go
 * there while the field says something else. A missing message prevents delivery.
 * @param {HTMLElement} container
 * @param {object} host
 * @param {string} [host.localName] Display name of the built-in local receiver.
 * @param {Array} [host.registry] Local destination plugins.
 * @param {() => {title: string, detail?: string, pick: () => any}[]} host.suggestions
 * @param {(text: string, missing?: string, place?: object) => void} host.edited Called for every change. A resolved place may still have a private security contact.
 * @param {(text: string) => Promise<boolean>} host.enter Look up finished text. Returns whether it worked.
 * @param {() => void} host.done Someone chose a destination with the keyboard or from the list.
 */
export function mountDestination(container, { suggestions, edited, enter, done, registry, localName }) {
  adoptStyles(container.getRootNode(), css);
  container.classList.add("to-field");
  container.innerHTML = `<label for="to">To</label>
    <div class="place"><span class="destination-icon" role="img" hidden>
      <svg aria-hidden="true" width="16" height="16" viewBox="0 0 20 20" fill="none"
        stroke="currentColor" stroke-width="1.8" stroke-linejoin="round" stroke-linecap="round"><path/></svg>
    </span>
    <input id="to" role="combobox" aria-autocomplete="list" aria-expanded="false" aria-controls="places"
      inputmode="email" enterkeyhint="go" autocapitalize="off" autocomplete="off" spellcheck="false"
      placeholder="Email, website or repository">
    <button type="button" class="destination-error" hidden aria-label="Destination error" aria-describedby="destination-error">
      <svg aria-hidden="true" width="17" height="17" viewBox="0 0 20 20" fill="none"
        stroke="currentColor" stroke-width="2" stroke-linecap="round">
        <circle cx="10" cy="10" r="8"/><path d="M10 6v5m0 3v.1"/>
      </svg>
    </button>
    <div class="destination-error-detail" id="destination-error" role="tooltip"></div></div>
    <div id="places" class="places" role="listbox" aria-label="Suggested destinations" popover="manual"></div>`;
  const input = container.querySelector("input"), list = container.querySelector(".places");
  const place = container.querySelector(".place");
  let items = [], active = -1, unresolved = false;
  function shape() {
    place.classList.toggle("chosen", Boolean(input.value.trim()));
    input.size = Math.max(1, input.value.length); // Where field-sizing isn't supported.
  }
  place.onclick = event => { if (!event.target.closest("button, input")) input.focus(); };

  const warning = container.querySelector(".destination-error"), detail = container.querySelector("#destination-error");
  warning.onclick = () => warning.focus(); // Touch and Safari don't always focus buttons on tap.
  warning.onkeydown = event => {
    if (event.key === "Escape") {
      event.stopPropagation();
      input.focus();
    }
  };
  function error(message) {
    warning.hidden = !message;
    detail.textContent = message ?? "";
    place.classList.toggle("wrong", Boolean(message));
    api.onproblem?.(message);
    if (message) {
      input.setAttribute("aria-invalid", "true");
      input.setAttribute("aria-errormessage", detail.id);
    } else {
      input.removeAttribute("aria-invalid");
      input.removeAttribute("aria-errormessage");
    }
  }
  const icon = container.querySelector(".destination-icon");
  function showPlugin(plugin) {
    icon.hidden = !plugin;
    if (!plugin) return;
    icon.title = plugin.name;
    icon.setAttribute("aria-label", plugin.name);
    // A plugin can supply path data, never markup or a remote image.
    const path = icon.querySelector("path");
    path.setAttribute("d", plugin.icon ?? "M2 3h8l8 8-7 7-9-9z M6 7h.1");
    path.setAttribute("fill", plugin.solid ? "currentColor" : "none");
    path.setAttribute("stroke", plugin.solid ? "none" : "currentColor");
  }
  function hide() {
    if (list.matches(":popover-open")) list.hidePopover();
    input.setAttribute("aria-expanded", "false");
    input.removeAttribute("aria-activedescendant");
    active = -1;
  }
  function highlight(index) {
    active = index;
    [...list.children].forEach((option, i) => option.setAttribute("aria-selected", String(i === index)));
    if (index < 0) input.removeAttribute("aria-activedescendant");
    else input.setAttribute("aria-activedescendant", list.children[index].id);
  }
  function show() {
    const text = input.value.trim(), words = text.toLowerCase();
    // The destination that was there is something to change, not something to search for.
    const search = unresolved && words, complete = typedMailbox(text);
    const matches = search ? resolveDestinations(text, registry) : [];
    const ambiguous = matches.length > 1;
    const title = item => item.title.toLowerCase();
    items = suggestions().filter(item => !search || title(item).includes(words) && (title(item) !== words || !complete));
    if (search) items.sort((a, b) => title(b).startsWith(words) - title(a).startsWith(words)); // Best matches first.
    if (unavailable(matches)) {
      items = matches.map(match => ({
        title: match.title, detail: match.plugin.name, pick: () => submit(text, [match]),
      }));
    } else if (search && matches[0]?.plugin.id === "website" && words.includes(".") && !items.some(item => item.title === words))
      items.push({ title: text, detail: "Ask this website where its feedback goes", pick: () => submit(text) });
    list.replaceChildren(...items.map((item, index) => {
      const option = document.createElement("div");
      option.id = "place-" + index;
      option.setAttribute("role", "option");
      option.append(item.title);
      if (item.detail) {
        const detail = document.createElement("small");
        detail.textContent = item.detail;
        option.append(detail);
      }
      option.onpointerdown = event => event.preventDefault(); // Keep focus in the field.
      option.onclick = () => choose(item);
      return option;
    }));
    if (!items.length) return hide();
    if (!list.matches(":popover-open")) list.showPopover();
    const box = input.getBoundingClientRect();
    list.style.left = Math.max(6, Math.min(box.left, innerWidth - list.offsetWidth - 6)) + "px";
    list.style.top = box.bottom + 2 + "px";
    input.setAttribute("aria-expanded", "true");
    // Return keeps a finished address, even if a longer one starts the same way.
    highlight(search && !complete && !ambiguous ? 0 : -1);
  }
  async function submit(text, matches = resolveDestinations(text, registry)) {
    if (matches.length > 1) return false;
    unresolved = false;
    const match = matches[0];
    showPlugin(match?.plugin);
    if (!match) {
      error(text.includes("@") ? "Enter an email address, such as sam@example.org." : "Check the destination address.");
      edited(text, "");
      return false;
    }
    const missing = unavailable(matches);
    if (missing) {
      input.value = match.title;
      shape();
      error(missing);
      edited(input.value, "", { ...match, missing });
      return true;
    }
    return enter(match.plugin.id === "website" ? text : match.url);
  }
  async function choose(item) {
    hide();
    unresolved = false;
    if (await item.pick() !== false) done();
  }
  input.onfocus = () => {
    input.select(); // Typing replaces the last destination.
    show();
  };
  input.onclick = show;
  input.oninput = () => {
    unresolved = true;
    shape();
    const matches = resolveDestinations(input.value, registry);
    showPlugin(matches.length === 1 && matches[0].plugin);
    error();
    const hint = matches.length > 1 ? unavailable(matches)
      : matches[0]?.plugin.id === "website" ? "Press Enter to ask this website where its feedback goes." : "";
    edited(input.value, hint);
    show();
  };
  input.onblur = () => {
    hide();
    const text = input.value.trim();
    if (unresolved && text && !typedMailbox(text)) submit(text);
  };
  input.onkeydown = async event => {
    if (event.isComposing) return;
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault();
      if (!list.matches(":popover-open")) return show();
      const step = event.key === "ArrowDown" ? 1 : -1;
      highlight(active < 0 && step < 0 ? items.length - 1 : (active + step + items.length) % items.length);
    } else if (event.key === "Escape" && list.matches(":popover-open")) {
      // Close the list and leave the draft open.
      event.preventDefault();
      event.stopPropagation();
      hide();
    } else if (event.key === "Tab" && !event.shiftKey && active >= 0) {
      event.preventDefault();
      return choose(items[active]);
    } else if (event.key === "Enter" && !event.metaKey && !event.ctrlKey) {
      event.preventDefault();
      if (active >= 0) return choose(items[active]);
      const text = input.value.trim();
      if (unresolved && resolveDestinations(text, registry).length > 1) return show();
      hide();
      if (text && await submit(text)) done();
    }
  };
  const api = {
    input, error,
    /** What is wrong with this destination, if anything. Set onproblem to hear of changes. */
    get problem() { return detail.textContent; },
    /** Show a destination that didn't come from typing. */
    set(text, plugin) {
      unresolved = false;
      error();
      const matches = resolveDestinations(text, registry);
      if (localName && text === localName) showPlugin({ name: localName, icon: "M2 3h16v11H2z M10 14v3 M6 17h8" });
      else showPlugin(plugin ?? (matches.length === 1 && matches[0].plugin));
      if (input.value !== text) input.value = text;
      shape();
    },
  };
  return api;
}

/**
 * Who can read reports, as a button that opens the rest: name, address, policy
 * and other choices about this destination.
 * @param {object} place
 * @param {string} [place.name]
 * @param {string} [place.address]
 * @param {string} [place.audience] public or private.
 * @param {string} [place.privacy] Address of the privacy policy.
 * @param {boolean} [place.quiet] Don't mention a missing audience, as for an email address.
 * @param {HTMLElement[]} [place.choices] Buttons to add at the end.
 * @returns {HTMLElement[]} The button and its popover.
 */
export function destinationDetails({ name, address, audience, privacy, quiet, choices = [] }) {
  const trigger = document.createElement("button"), about = document.createElement("div");
  const said = { public: "Public", private: "Private" }[audience];
  const label = said ?? (quiet ? "" : "Readers not stated");
  trigger.type = "button";
  trigger.className = "plain about-button" + (audience === "public" ? " public" : "");
  trigger.innerHTML = icon(audience === "public" ? "globe" : audience === "private" ? "lock" : "info", 15);
  trigger.append(label);
  trigger.title = "About this destination";
  trigger.setAttribute("aria-label", (label ? label + ". " : "") + trigger.title);
  about.className = "tool-menu about";
  const line = (...parts) => {
    const row = document.createElement("div");
    row.append(...parts);
    about.append(row);
  };
  const isolated = (tag, text) => {
    const el = document.createElement(tag), inner = document.createElement("bdi");
    inner.textContent = text;
    el.append(inner);
    return el;
  };
  if (name) line(isolated("strong", name), said ? " · " + said : "");
  if (address) line(isolated("span", address));
  if (audience === "public") line("Anyone can read reports.");
  else if (audience === "private") line("Only a limited group can read reports.");
  else if (!quiet) line("It hasn’t said who can read reports.");
  if (privacy) {
    const policy = document.createElement("a");
    Object.assign(policy, { textContent: "Privacy policy", href: privacy, target: "_blank", rel: "noreferrer" });
    line(policy);
  }
  about.append(...choices);
  bindPopover(trigger, about, undefined, true);
  return [trigger, about];
}
