import { adoptStyles, bindPopover } from "./draft-media.js";
import { icon } from "./icons.js";

const css = `
  .about-button{flex:none;gap:5px;min-height:30px;padding:4px 8px;font-size:13px;font-weight:400}
  .about-button.public{color:light-dark(#8a4b10,#ffbf85)}
  .about{width:min(320px,94vw);padding:14px 16px;font-size:13px;color:var(--muted);overflow-wrap:anywhere}
  .about:popover-open{display:block}
  .about strong{color:var(--ink);font-size:14px;font-weight:600}
  .about>div{margin:0 0 6px}
  .about a{color:var(--brand)}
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
 * @param {boolean} [place.quiet] Don't mention a missing visibility, as for an email address.
 * @param {HTMLElement[]} [place.choices] Buttons to add at the end.
 * @returns {HTMLElement[]} The button and its popover.
 */
export function destinationDetails(root, { name, address, visibility, privacy, quiet, choices = [] }) {
  adoptStyles(root, css);
  const trigger = document.createElement("button"), about = document.createElement("div");
  const said = { public: "Public", private: "Private" }[visibility];
  const state = said ?? (quiet ? "" : "Readers not stated");
  trigger.type = "button";
  trigger.className = "plain about-button" + (visibility === "public" ? " public" : "");
  trigger.innerHTML = icon(visibility === "public" ? "globe" : visibility === "private" ? "lock" : "info", 15);
  // A padlock is enough for private.
  if (visibility !== "private") trigger.append(state);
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
  if (address) line(isolated("span", address));
  if (visibility === "public") line("Anyone can read reports.");
  else if (visibility === "private") line("Only a limited group can read reports.");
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
