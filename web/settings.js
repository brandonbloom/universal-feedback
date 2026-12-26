import { keyPlace } from "./choices.js";
import { pluginIcon } from "./destination.js";
import { destinationPlugins, pluginFor } from "./plugins.js";
import { adoptStyles, iconAction } from "./draft-media.js";
import { icon } from "./icons.js";
import { credit } from "./message.js";

const css = `
  .settings{width:min(720px,96vw);height:min(520px,92dvh);max-height:92dvh;padding:0;overflow:hidden}
  .settings[open]{display:grid;grid-template:auto minmax(0,1fr)/184px minmax(0,1fr)}
  .settings nav{grid-row:1/3;display:flex;flex-direction:column;gap:2px;padding:14px 10px;background:var(--soft);border-right:1px solid var(--edge);overflow:auto}
  .settings nav button{justify-content:start;gap:9px;min-height:36px;padding:6px 10px;border-radius:8px;font-weight:400;font-size:14px;color:var(--ink);background:none;text-align:start}
  .settings nav button:hover{background:var(--tint)}
  .settings nav button[aria-current]{background:var(--brand);color:var(--on-brand)}
  .settings nav small{margin:12px 10px 2px;font-size:12px}
  .settings>header{display:flex;flex-wrap:nowrap;justify-content:start;align-items:center;gap:4px;min-height:56px;margin:0;padding:8px 10px 4px 20px}
  .settings>header h2{flex:1;min-width:0;margin:0;font-size:16px;letter-spacing:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
  .settings>header h2:focus-visible{outline:none}
  .settings .back{margin-left:-10px}
  .settings .pane{overflow:auto;padding:4px 20px 20px;font-size:14px;overscroll-behavior:contain}
  .settings .group{border:1px solid var(--edge);border-radius:12px;margin-bottom:16px}
  .settings .row-line{display:flex;align-items:center;justify-content:start;gap:10px;width:100%;min-height:44px;padding:6px 14px;font-size:14px;font-weight:400;color:var(--ink);background:none;border-radius:0;text-align:start}
  .settings .row-line+.row-line{border-top:1px solid var(--edge)}
  .settings .row-line>.icon{color:var(--muted)}
  .settings .row-line>.unsure{color:light-dark(#b45f06,#ffb366)}
  .settings .row-line>.name{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
  .settings button.row-line:hover{background:var(--soft)}
  .settings .group>:first-child{border-radius:11px 11px 0 0}
  .settings .group>:last-child{border-radius:0 0 11px 11px}
  .settings .group>:only-child{border-radius:11px}
  .settings .value{color:var(--muted);display:flex;align-items:center;gap:6px;overflow-wrap:anywhere}
  .settings select{flex:none;max-width:60%;padding:4px 6px;border-radius:8px;font-size:14px}
  .settings .search{width:100%;margin-bottom:12px}
  .settings textarea{width:100%;min-height:104px;resize:vertical;field-sizing:content}
  .settings .check{display:flex;align-items:center;gap:9px;margin:4px 0 14px;cursor:pointer}
  .settings .danger-text{color:light-dark(#b52027,#ff9898)}
  .settings .empty{padding:60px 0;text-align:center;color:var(--muted)}
  .settings details.row-line{display:block;padding:0}
  .settings details summary{display:flex;align-items:center;gap:10px;min-height:44px;padding:6px 14px;font-size:14px;font-weight:400;color:var(--ink)}
  .settings details code{display:block;padding:3px 14px 3px 40px;font-size:13px;overflow-wrap:anywhere}
  .settings details code:last-child{padding-bottom:12px}
  @media(max-width:600px){
    .settings[open]{grid-template-columns:160px minmax(0,1fr)}
    .settings nav{padding-inline:6px}
    .settings .pane{padding-inline:14px}
    .settings>header{padding-left:14px}
  }
  @media(max-width:520px){
    .settings{width:100vw;max-width:100vw;height:100dvh;max-height:100dvh;border:0;border-radius:0}
    .settings[open]{grid-template:auto auto minmax(0,1fr)/minmax(0,1fr)}
    .settings nav{grid-row:auto;flex-direction:row;order:1;padding:0 12px 10px;border:0;background:none;scrollbar-width:none}
    .settings nav small,.settings nav .icon{display:none}
    .settings nav button{flex:none;min-height:34px;background:var(--tint)}
    .settings>header{padding-left:16px}
    .settings .pane{order:2;padding-inline:16px}
    .settings :is(textarea,select,input){font-size:16px}
  }
  @media(pointer:coarse){.settings nav button{min-height:42px}}`;

const rules = [["always", "Always"], ["ask", "Ask"], ["never", "Never"]];
const ruleName = Object.fromEntries(rules);
const day = (date, options) => new Date(date).toLocaleDateString(undefined, options ?? {
  month: "short", day: "numeric", ...(new Date(date).getFullYear() !== new Date().getFullYear() && { year: "numeric" }),
});
const readers = { public: ["globe", "Public"], private: ["lock", "Private"], undefined: ["question", "Not stated"] };

function el(tag, className, ...children) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  node.append(...children);
  return node;
}
const drawn = (markup, className) => {
  const holder = document.createElement("template");
  holder.innerHTML = markup;
  if (className) holder.content.firstElementChild.classList.add(className);
  return holder.content;
};
const kindIcon = key => drawn(pluginIcon(pluginFor(key.split(/[?#]/, 1)[0])?.id ?? "website"));

/**
 * What this device remembers: how emails end, where feedback went and what to do
 * there. Every change counts at once.
 * @param {ShadowRoot|Document} root
 * @param {object} choices From openChoices.
 * @param {object} [options]
 * @param {string} [options.pane] signature, destinations, location or providers.
 * @param {Function} [options.changed] Called after each change.
 * @returns {HTMLDialogElement}
 */
export function openSettings(root, choices, { pane = "destinations", changed = () => {} } = {}) {
  adoptStyles(root, css);
  const dialog = el("dialog", "settings"), nav = el("nav"), header = el("header"), title = el("h2"), body = el("div", "pane");
  title.tabIndex = -1;
  title.id = "settings-title";
  dialog.setAttribute("aria-label", "Settings");
  nav.setAttribute("aria-label", "Settings");
  body.setAttribute("role", "region");
  body.setAttribute("aria-labelledby", title.id);
  const back = iconAction("Back to destinations", "back", () => show("destinations"));
  back.classList.add("back");
  header.append(back, title, iconAction("Close settings", "close", () => dialog.close()));

  const line = (name, ...rest) => el("div", "row-line", el("span", "name", name), ...rest);
  const select = (label, options, value, choose) => {
    const field = el("select", "", ...options.map(([id, text]) => new Option(text, id)));
    field.value = value;
    field.setAttribute("aria-label", label);
    field.onchange = () => {
      choose(field.value);
      changed();
    };
    return field;
  };
  const check = (text, on, choose) => {
    const box = el("input"), label = el("label", "", text, box);
    box.type = "checkbox";
    box.checked = on;
    box.onchange = () => {
      choose(box.checked);
      changed();
    };
    return label;
  };
  const sees = (visibility, trusted) => drawn(icon(readers[visibility][0], 16), visibility !== "private" && !trusted ? "unsure" : "seen");

  const panes = {
    signature: ["Signature", "signature", () => {
      const { text, usual } = choices.signature;
      const field = el("textarea"), original = el("button", "", "Use the original signature");
      const save = () => {
        choices.signature = { ...choices.signature, text: field.value === credit ? undefined : field.value };
        original.hidden = field.value === credit;
        changed();
      };
      field.value = text ?? credit;
      field.maxLength = 1000;
      field.setAttribute("aria-label", "Signature");
      field.placeholder = "None";
      field.oninput = save;
      original.type = "button";
      original.hidden = field.value === credit;
      original.onclick = () => {
        field.value = credit;
        save();
        field.focus();
      };
      const add = check("Add to new emails", usual, on => { choices.signature = { ...choices.signature, usual: on }; });
      add.className = "check";
      add.prepend(add.lastChild);
      body.append(add, field, original);
    }],
    destinations: ["Destinations", "tray", () => {
      const all = choices.destinations, list = el("div");
      const draw = (words = "") => {
        const found = all.filter(({ name }) => name.toLowerCase().includes(words));
        list.className = found.length ? "group" : "empty";
        list.replaceChildren(...found.length ? found.map(({ key, name, last, trusted }) => {
          const { email, visibility } = keyPlace(key);
          const row = el("button", "row-line", kindIcon(key), el("span", "name", name), el("span", "value", last ? day(last) : ""),
            ...(email ? [] : [sees(visibility, trusted)]));
          row.type = "button";
          if (!email) row.setAttribute("aria-label", [name, readers[visibility][1], last && day(last)].filter(Boolean).join(", "));
          row.onclick = () => showPlace(key);
          return row;
        }) : [all.length ? "No results" : "No destinations yet"]);
      };
      if (all.length > 8) {
        const search = el("input", "search");
        Object.assign(search, { type: "search", placeholder: "Search" });
        search.setAttribute("aria-label", "Search destinations");
        search.oninput = () => draw(search.value.trim().toLowerCase());
        body.append(search);
      }
      body.append(list);
      draw();
    }],
    location: ["Photo locations", "place", () => {
      const places = choices.destinations, own = places.filter(place => place.location), others = places.filter(place => !place.location);
      const group = el("div", "group", ...own.map(({ key, name, location }) => {
        const row = line(name, select("Photo locations for " + name, rules, location, value => choices.setLocation(value, key, name)),
          iconAction("Remove the rule for " + name, "close", () => {
            choices.setLocation(undefined, key, name);
            changed();
            show("location");
          }, 14));
        row.prepend(kindIcon(key));
        return row;
      }), line("Everywhere else", select("Everywhere else", rules, choices.location(), value => choices.setLocation(value))));
      body.append(group);
      if (others.length) body.append(select("Add destination", [["", "Add destination…"], ...others.map(({ key, name }) => [key, name])], "", key => {
        choices.setLocation(choices.location(), key, choices.find(key).name);
        show("location");
      }));
    }],
    providers: ["Providers", "puzzle", () => {
      body.append(el("div", "group", ...[...destinationPlugins].sort((a, b) => a.name.localeCompare(b.name)).map(({ id, name, patterns }) => {
        const summary = el("summary", "", drawn(pluginIcon(id)), name);
        return el("details", "row-line", summary, ...patterns.map(pattern => el("code", "", pattern)));
      })));
    }],
  };

  function showPlace(key) {
    const known = choices.find(key), { email, address: canonical, origin, forwards, visibility } = keyPlace(key);
    start("destinations", known.name);
    back.hidden = false;
    const about = el("div", "group");
    const address = line("Address", el("span", "value", email ?? canonical?.replace(/^[^:]*:\/\//, "") ?? origin.replace("https://", "")));
    about.append(address);
    if (!email) {
      const seen = el("span", "value");
      const draw = () => seen.replaceChildren(sees(visibility, choices.trusts(key)), readers[visibility][1]);
      draw();
      about.append(line("Visibility", seen));
      if (forwards) about.append(line("Feedback goes to", el("span", "value", forwards)));
      if (visibility !== "private" || forwards) {
        const trust = check(el("span", "name", "Trust this destination"), choices.trusts(key), on => {
          choices.setTrust(key, known.name, on);
          draw();
        });
        trust.className = "row-line";
        about.append(trust);
      }
    }
    const rule = el("div", "group", line("Photo locations", select("Photo locations",
      [["", `Default (${ruleName[choices.location()]})`], ...rules], known.location ?? "",
      value => choices.setLocation(value || undefined, key, known.name))));
    const history = el("div", "group");
    if (known.last) history.append(line("Last sent", el("span", "value", day(known.last, { dateStyle: "medium" }))),
      line("Sent", el("span", "value", String(known.count))));
    const remove = el("button", "row-line danger-text", "Remove destination");
    remove.type = "button";
    remove.onclick = () => {
      choices.forget(key);
      changed();
      show("destinations");
    };
    history.append(remove);
    body.append(about, rule, history);
  }

  function start(id, name) {
    back.hidden = true;
    title.textContent = name;
    body.replaceChildren();
    body.scrollTop = 0;
    for (const button of nav.querySelectorAll("button")) {
      if (button.dataset.pane === id) button.setAttribute("aria-current", "page");
      else button.removeAttribute("aria-current");
    }
    if (dialog.open && !nav.contains(dialog.getRootNode().activeElement)) title.focus();
  }
  function show(id) {
    const [name, , fill] = panes[id];
    start(id, name);
    fill();
  }
  for (const [id, [name, symbol]] of Object.entries(panes)) {
    if (id === "location") nav.append(el("small", "", "Rules"));
    if (id === "providers") nav.append(el("small", "", "Other"));
    const button = el("button", "", drawn(icon(symbol, 17)), name);
    button.type = "button";
    button.dataset.pane = id;
    button.onclick = () => show(id);
    nav.append(button);
  }
  dialog.append(nav, header, body);
  dialog.addEventListener("close", () => dialog.remove());
  dialog.onclick = event => {
    if (event.target !== dialog) return;
    const box = dialog.getBoundingClientRect();
    if (event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom) dialog.close();
  };
  (root.body ?? root).append(dialog);
  show(pane);
  dialog.showModal();
  title.focus();
  return dialog;
}
