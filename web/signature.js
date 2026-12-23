/** @module signature */
import { adoptStyles, iconAction } from "./draft-media.js";
import { credit } from "./message.js";

const css = `
  #signature{display:flex;align-items:center;gap:4px;margin:0 0 8px;color:var(--muted);font-size:14px}
  #signature>span{min-width:0;overflow-wrap:anywhere}
  @media(hover:hover){#signature:not(:hover,:focus-within) button{opacity:0}}`;

/**
 * The line about UFB that ends an email, shown where it will be sent.
 * @param {ShadowRoot|Document} root Where the line will be, for its styles.
 * @param {object} options
 * @param {HTMLButtonElement} options.add Menu item that brings the line back.
 * @param {Function} options.changed Called when the person leaves it out or adds it.
 * @returns {object} element, included, and email, which says whether this draft is an email.
 */
export function mountSignature(root, { add, changed }) {
  adoptStyles(root, css);
  const element = document.createElement("div");
  element.id = "signature";
  const text = document.createElement("span");
  text.textContent = credit;
  let included = true, email = false, locked = false;
  function render() {
    element.hidden = !email || !included;
    add.hidden = !email || included;
    remove.hidden = locked;
  }
  const choose = value => {
    included = value;
    render();
    changed();
  };
  const remove = iconAction("Leave out signature", "close", () => choose(false), 14);
  add.addEventListener("click", () => choose(true));
  element.append(text, remove);
  render();
  return {
    element,
    get included() { return included; },
    set included(value) {
      included = value;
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
