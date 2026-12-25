/** @module from */
import { adoptStyles } from "./draft-media.js";

const anonymous = "anonymous";
const css = `
  #from{display:flex;align-items:center;gap:2px 6px;flex-wrap:wrap;min-height:40px;padding:4px 0;border-bottom:1px solid var(--edge);font-size:14px}
  #from label{flex:none;width:calc(var(--labels,64px) - 6px);color:var(--muted)}
  #from select{width:auto;max-width:100%;padding:4px;margin-left:-4px;font-size:14px;border-radius:8px;border-color:transparent;field-sizing:content}
  #from select:hover{border-color:var(--edge)}
  #from input{flex:1 1 140px;padding:4px 10px;font-size:14px;border-color:transparent;border-radius:8px;background:var(--soft)}
  #from small{flex:1 0 100%;margin:0 0 4px var(--labels,64px);font-size:12px}
  @media(max-width:520px){#from :is(select,input){font-size:16px}}`;

/** One line of text, or undefined. Anyone who types “Anonymous” means it. */
function clean(text) {
  const words = typeof text === "string" ? [...text.trim().replace(/\s+/g, " ")].slice(0, 100).join("") : "";
  return words.toLowerCase() === anonymous ? anonymous : words || undefined;
}

/** What From's tip says if a site asks for an account. These composers can't sign in to one. */
export function askedBy(identity) {
  return identity && `This site asks who is writing${identity.why ? `: “${identity.why}”` : "."} You can’t sign in from here.`;
}

/**
 * The From line: who a report comes from. It hides itself until it matters.
 * @param {ShadowRoot|Document} root Where the line will be, for its styles.
 * @param {Function} changed Called when the person changes it.
 * @returns {object} element, value for the report's from field, problem if that can't be
 * true at this destination, open() to show the line, disabled, and learns().
 */
export function mountFrom(root, changed) {
  adoptStyles(root, css);
  const element = document.createElement("div");
  element.id = "from";
  element.innerHTML = `<label for="from-kind">From</label><select id="from-kind"></select>
    <input id="from-name" aria-label="Name" maxlength="100" placeholder="Such as Sam from the front desk" autocomplete="off">
    <small role="status"></small>`;
  const select = element.querySelector("select"), input = element.querySelector("input"), note = element.querySelector("small");
  let kind = "", opened = false, shown = false, known, why;
  const line = {
    element,
    get value() { return kind === "name" ? clean(input.value) : kind || undefined; },
    set value(next) {
      next = clean(next);
      kind = !next ? "" : next === anonymous ? anonymous : "name";
      input.value = kind === "name" ? next : "";
      opened = false;
      render();
    },
    get problem() {
      return known && line.value === anonymous
        ? "This destination learns who you are, so the report can’t be anonymous. Choose something else in From." : undefined;
    },
    open() {
      opened = true;
      render();
      select.focus();
    },
    set disabled(off) { select.disabled = input.disabled = off; },
    /**
     * Say what the destination learns by itself, such as an email address or the
     * account that the page is signed in to, and what its tip says.
     * Only surprising should bring the line up without being asked.
     */
    learns(account, { reason, surprising = false } = {}) {
      known = account;
      why = reason;
      shown = surprising;
      render();
    },
  };
  function render() {
    const choices = known ? [["", known], ["name", known + ", as…"]] : [["", "No name"], ["name", "A name…"]];
    // Never offer a promise that the destination would break.
    if (!known || kind === anonymous) choices.push([anonymous, "Anonymous"]);
    select.replaceChildren(...choices.map(([value, text]) => new Option(text, value)));
    select.value = kind;
    input.hidden = kind !== "name";
    note.textContent = line.problem ?? "";
    note.hidden = !note.textContent;
    select.title = why ?? "";
    element.hidden = !(opened || kind || shown);
  }
  select.onchange = () => {
    kind = select.value;
    opened = true;
    render();
    if (kind === "name") input.focus();
    changed();
  };
  input.oninput = () => {
    note.textContent = line.problem ?? "";
    note.hidden = !note.textContent;
    changed();
  };
  render();
  return line;
}
