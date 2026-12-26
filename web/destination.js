import { adoptStyles } from "./draft-media.js";
import { icon } from "./icons.js";
import { destinationPlugins, resolveDestinations, typedMailbox } from "./plugins.js";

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
  @media (max-width:520px){.to-field input{font-size:16px}}
  @media (forced-colors:active){.places [aria-selected=true]{outline:2px solid Highlight}}`;

/** Markup for a built-in kind of place. */
export function pluginIcon(id, size = 16) {
  const { icon, solid } = destinationPlugins.find(plugin => plugin.id === id);
  return `<svg class="icon" aria-hidden="true" width="${size}" height="${size}" viewBox="0 0 20 20" ${
    solid ? 'fill="currentColor"' : 'fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"'}><path d="${icon}"/></svg>`;
}

function unavailable(matches) {
  if (matches.length > 1) return "Choose a destination.";
  const match = matches[0];
  if (match && !match.plugin.delivery)
    return `Can’t send to ${match.plugin.name} from here.`;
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
    items = items.slice(0, 8);
    if (unavailable(matches)) {
      items = matches.map(match => ({
        title: match.title, detail: match.plugin.name, pick: () => submit(text, [match]),
      }));
    } else if (search && matches[0]?.plugin.id === "website" && words.includes(".") && !items.some(item => item.title === words))
      items.push({ title: text, detail: "Ask this website where its feedback goes", pick: () => submit(text) });
    else if (search && matches[0]?.plugin.place && !complete && !items.some(item => item.title === matches[0].title))
      items.push({ title: matches[0].title, detail: matches[0].plugin.name, pick: () => submit(text) });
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
