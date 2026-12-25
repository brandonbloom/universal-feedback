/** @module security */
import { adoptStyles } from "./draft-media.js";

const styled = new WeakSet();
function style(root) {
  if (styled.has(root)) return;
  styled.add(root);
  adoptStyles(root, css);
}

const css = `
  .security{margin:8px 20px;padding:10px 12px;font-size:14px;border-radius:10px;background:var(--soft,var(--tint));flex:none}
  .security p{margin:0 0 6px}
  .security .choices{display:flex;flex-wrap:wrap;align-items:center;gap:6px 12px}
  .security a{color:inherit}
  .security .choices :is(a,button){font-size:13px}
  .private-instead{margin-top:10px}`;

/**
 * Decide where a security report goes. Nothing is sent.
 * @param {object} known
 * @param {string} [known.typed] An email address the person typed. It always wins.
 * @param {object} [known.contact] The contact the site gives.
 * @param {string} [known.visibility] Who can read reports at the site's usual destination.
 * @returns {object} kind, one of typed, email, page, phone, usual or none, and say, for the person.
 */
export function securityRoute({ typed, contact, visibility }) {
  const from = contact?.from ? `, from ${contact.from === "GitHub" ? "GitHub" : "the site’s " + contact.from}` : "";
  const late = contact?.expired ? " That file has expired, so the contact may be out of date." : "";
  if (typed) return { kind: "typed", say: "Marked as a security problem. It goes only to the address you typed." };
  if (contact?.email) return { kind: "email", contact, say: `This goes to ${contact.email}${from}.${late}` };
  if (contact?.page) return { kind: "page", contact,
    say: `Security problems go through a web page${from}. Open it and paste your message.${late}` };
  if (contact?.phone) return { kind: "phone", contact, say: `The only security contact is a phone number: ${contact.phone}.${late}` };
  if (visibility === "private") return { kind: "usual",
    say: "No security contact was found. This goes to the usual private address." };
  return { kind: "none", say: "No private contact was found. Type an email address you trust, or save a copy. " +
    "You could also undo this and send a short note that asks for a private contact, without the details." };
}

/**
 * Show where a security report goes, above the message.
 * @param {ShadowRoot|Document} root Where the panel will be, for its styles.
 * @param {object} route From securityRoute. Leave it out during a lookup. Add file, the address of a
 * security.txt that couldn't be read here, to link to it.
 * @param {object} actions
 * @param {Function} actions.undo Take the mark off.
 * @param {Function} actions.message Returns the text to copy.
 */
export function securityPanel(root, route, { undo, message }) {
  style(root);
  const panel = document.createElement("section");
  panel.className = "security";
  panel.setAttribute("aria-label", "Security problem");
  const say = document.createElement("p"), choices = document.createElement("div"), parts = [say];
  say.textContent = route ? route.say : "Looking for a private contact…";
  say.setAttribute("role", "status");
  choices.className = "choices";
  const button = (text, act) => {
    const el = document.createElement("button");
    el.type = "button";
    el.textContent = text;
    el.onclick = act;
    choices.append(el);
    return el;
  };
  const link = (text, href) => {
    const el = document.createElement("a");
    Object.assign(el, { textContent: text, href, target: "_blank", rel: "noopener noreferrer" });
    choices.append(el);
  };
  const contact = route?.contact;
  if (route?.kind === "page") {
    const copy = button("Copy message", async () => {
      try {
        await navigator.clipboard.writeText(message());
        copy.textContent = "Copied";
      } catch {
        copy.textContent = "Couldn’t copy";
      }
    });
    link("Open " + new URL(contact.page).host, contact.page);
  }
  if (contact?.policy) link("Their policy", contact.policy);
  if (route?.file) link("Check their security.txt", route.file);
  if (contact?.encryption) link("Their encryption key", contact.encryption);
  if (route?.kind === "email" && contact.encryption) {
    const note = document.createElement("p");
    note.textContent = "They offer a key for encrypted email. UFB doesn’t encrypt, so use another tool if that matters.";
    parts.push(note);
  }
  button("Not a security problem", undo).className = "plain";
  panel.append(...parts, choices);
  return panel;
}

/** Offer the private way in the panel that a public report shows before it is sent. */
export function offerPrivate(root, dialog, mark) {
  style(root);
  const button = document.createElement("button");
  button.type = "button";
  button.className = "private-instead";
  button.textContent = "It’s a security problem. Report it privately";
  button.onclick = () => {
    dialog.close();
    mark();
  };
  dialog.querySelector(".line.end").before(button);
}
