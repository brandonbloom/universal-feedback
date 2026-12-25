/** @module signature */
import { adoptStyles, iconAction } from "./draft-media.js";
import { credit } from "./message.js";

const css = `
  #signature{display:flex;align-items:center;gap:4px;margin:0 0 8px;color:var(--muted);font-size:14px}
  #signature>span{min-width:0;overflow-wrap:anywhere;white-space:pre-line}
  @media(hover:hover){#signature:not(:hover,:focus-within) button{opacity:0}}`;

/**
 * The lines that end an email, shown where they will be sent. At first they say that UFB sent it.
 * @param {ShadowRoot|Document} root Where the line will be, for its styles.
 * @param {object} options
 * @param {HTMLButtonElement} options.add Menu item that brings the line back.
 * @param {Function} [options.usual] Returns the person's own choice: text, and whether new emails have it.
 * @param {Function} options.changed Called when the person leaves it out or adds it.
 * @returns {object} element, text to send, included for this draft, and email, which says whether
 * this draft is an email. Call render() after the usual choice changes.
 */
export function mountSignature(root, { add, changed, usual = () => ({}) }) {
  adoptStyles(root, css);
  const element = document.createElement("div");
  element.id = "signature";
  const text = document.createElement("span");
  // Undefined follows the usual choice.
  let chosen, email = false, locked = false;
  const words = () => (usual().text ?? credit).trim();
  const included = () => chosen ?? usual().usual ?? true;
  function render() {
    text.textContent = words();
    element.hidden = !email || !included() || !words();
    add.hidden = !email || included() || !words();
    remove.hidden = locked;
  }
  const choose = value => {
    chosen = value;
    render();
    changed();
  };
  const remove = iconAction("Leave out signature", "close", () => choose(false), 14);
  add.addEventListener("click", () => choose(true));
  element.append(text, remove);
  render();
  return {
    element,
    render,
    get text() { return included() ? words() : ""; },
    get included() { return chosen; },
    set included(value) {
      chosen = value;
      render();
    },
    set email(value) {
      email = value;
      render();
    },
    set locked(value) {
      locked = value;
      render();
    },
  };
}
