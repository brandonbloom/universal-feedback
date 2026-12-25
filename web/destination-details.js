import { adoptStyles, bindPopover } from "./draft-media.js";
import { icon } from "./icons.js";

const css = `
  .about-button{flex:none;min-height:30px}
  .about-button.unsure{color:light-dark(#b45f06,#ffb366)}
  .about{width:min(320px,94vw);padding:14px 16px;font-size:13px;color:var(--muted);overflow-wrap:anywhere}
  .about:popover-open{display:block}
  .about strong{color:var(--ink);font-size:14px;font-weight:600}
  .about>div{margin:0 0 6px}
  .about a{color:var(--brand)}
  .about label{display:flex;align-items:center;gap:8px;margin:10px 0 4px;color:var(--ink);cursor:pointer}
  .about button{margin:4px 0 0 -12px}
`;

/**
 * Who can read reports, as a button that opens the rest: name, address, policy
 * and other choices about this destination.
 * @param {Document|ShadowRoot} root Where they will be shown.
 * @param {object} place
 * @param {string} [place.name]
 * @param {string} [place.address]
 * @param {string} [place.visibility] public or private.
 * @param {string} [place.privacy] Address of the privacy policy.
 * @param {boolean} [place.trusted] The person said that a public or unclear place is fine.
 * @param {Function} [place.trust] Changes that. Leave it out where nothing is remembered.
 * @param {boolean} [place.quiet] Don't mention a missing visibility, as for an email address.
 * @param {HTMLElement[]} [place.choices] Buttons to add at the end.
 * @returns {HTMLElement[]} The button and its popover.
 */
export function destinationDetails(root, { name, address, visibility, privacy, trusted, trust, quiet, choices = [] }) {
  adoptStyles(root, css);
  const trigger = document.createElement("button"), about = document.createElement("div");
  const said = { public: "Public", private: "Private" }[visibility];
  const state = said ?? (quiet ? "" : "Readers not stated");
  trigger.type = "button";
  const unsure = !quiet && visibility !== "private";
  trigger.className = "plain icon-button about-button" + (unsure && !trusted ? " unsure" : "");
  trigger.innerHTML = icon(visibility === "public" ? "globe" : visibility === "private" ? "lock" : quiet ? "info" : "question", 17);
  trigger.title = state || "About this destination";
  trigger.setAttribute("aria-label", (state && state + ". ") + "About this destination");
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
  else if (said) line(said);
  if (address) line(isolated("span", address));
  if (!said && !quiet) line("It hasn’t said who can read reports.");
  if (privacy) {
    const policy = document.createElement("a");
    Object.assign(policy, { textContent: "Privacy policy", href: privacy, target: "_blank", rel: "noreferrer" });
    line(policy);
  }
  if (unsure && trust) {
    const label = document.createElement("label"), box = document.createElement("input");
    box.type = "checkbox";
    box.checked = Boolean(trusted);
    box.onchange = () => {
      trigger.classList.toggle("unsure", !box.checked);
      trust(box.checked);
    };
    label.append(box, "Trust this destination");
    about.append(label);
  }
  about.append(...choices);
  bindPopover(trigger, about, undefined, true);
  return [trigger, about];
}
