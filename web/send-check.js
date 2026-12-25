import { isText, missingEvidence } from "./draft.js";
import { action, adoptStyles } from "./draft-media.js";
import { icon } from "./icons.js";
import { findSecrets, mark, secretValues } from "./secrets.js";

const emailAddress = /[\w.+-]@[\w-]+(?:\.[\w-]+)*\.[a-z]{2,}/i;
const digits = /(?<!\d)\d(?:[ -]?\d){12,18}(?!\d)/g;

/** Whether some digits pass the check that payment cards have. Few order numbers do. */
function hasCard(text) {
  return [...text.matchAll(digits)].some(([found]) => [...found.replace(/\D/g, "")].reverse()
    .reduce((sum, digit, i) => sum + (i % 2 ? [0, 2, 4, 6, 8, 1, 3, 5, 7, 9][digit] : Number(digit)), 0) % 10 === 0);
}

/**
 * Describe a remembered place for sendQuestions.
 * @param {object} place name, key, email, visibility and forwards.
 * @param {object} choices From openChoices.
 */
export function rememberedPlace({ name, key, email, visibility, forwards }, choices) {
  const trusted = Boolean(email) || choices.trusts(key);
  return { name, email, visibility, open: !trusted && visibility !== "private", forwards: trusted ? undefined : forwards };
}

/**
 * Everything that only the person can say before a report leaves this device.
 * @param {object} draft
 * @param {string[]} draft.texts Everything the person typed. The message comes first.
 * @param {File[]} draft.files
 * @param {string[]} [draft.types] Media types that count as attached, if not those of the files.
 * @param {string[]} [draft.locations] Names of photos that wait for a decision about where they were taken.
 * @param {Function} [draft.kept] Whether the person already chose to keep a password.
 * @param {boolean} [draft.fixed] The words can't change any more.
 * @param {object} [place] Where it goes. Leave it out for a saved copy.
 * @param {string} place.name
 * @param {string} [place.email]
 * @param {"public"|"private"} [place.visibility]
 * @param {boolean} [place.open] Others may read the report there, and the person hasn't said that this is fine.
 * @param {boolean} [place.quiet] Don't mention who the readers are, only what is private in the report.
 * @param {string} [place.forwards] Another host that gets the report.
 * @param {string} [place.instead] Where the draft was going before.
 * @returns {Promise<object[]>} Questions for askToSend.
 */
export async function sendQuestions({ texts, files, types = files.map(({ type }) => type), locations = [], kept = () => false, fixed }, place) {
  const asked = [];
  const add = (kind, name, text, more) => asked.push({ kind, icon: name, text, ...more });
  const contents = await Promise.all(files.filter(file => isText(file.type) && file.size <= 1 << 18)
    .map(async file => ({ name: file.name, text: await file.text() })));
  if (place?.instead) add("instead", "forward", `This draft was for ${place.instead}.`, { warn: true });
  if (place && !place.quiet && (place.open || place.forwards)) {
    const readers = place.visibility === "public" ? `Anyone can read what you send to ${place.name}.`
      : place.visibility ? "" : `${place.name} doesn’t say who can read what you send.`;
    add("site", !readers ? "forward" : place.visibility ? "globe" : "question",
      [readers, place.forwards && `It goes to ${place.forwards}.`].filter(Boolean).join(" "), { warn: true });
  }
  const missing = missingEvidence(texts.join("\n"), types);
  if (missing.length) add("missing", "camera", missing.length > 1 ? "You mention a screenshot and a video, but neither is attached." : {
    "a screenshot": "You mention a screenshot, but no image is attached.",
    "a video": "You mention a video or screen recording, but no video is attached.",
    "an attachment": "You mention an attachment, but no files are attached.",
  }[missing[0]], { warn: true, screenshot: missing.includes("a screenshot"), alone: missing.length === 1 });
  const secrets = secretValues(texts).filter(value => !kept(value));
  if (fixed) {
    if (secrets.length) add("secret-file", "key", "This report may contain a password or key.", { warn: true });
  } else for (const value of secrets) add("secret", "key", "This looks like a password or key.", { warn: true, value });
  for (const { name, text } of contents) if (findSecrets(text).length)
    add("secret-file", "key", `${name} may contain a password or key.`, { warn: true });
  if (place?.open) {
    const all = [...texts, ...contents.map(({ text }) => text)];
    const found = [all.some(text => emailAddress.test(text)) && "an email address", all.some(hasCard) && "a card number"].filter(Boolean);
    if (found.length) add("address", "at", `Your feedback includes ${found.join(" and ")}.`, { warn: true });
  }
  if (locations.length) add("locations", "place", locations.length === 1 ? `${locations[0]} says where it was taken.`
    : `${locations.length} files say where they were taken.`);
  const size = files.reduce((sum, file) => sum + file.size, 0) * 4 / 3;
  if (place?.email && size > 18e6)
    add("size", "size", `This email is about ${Math.round(size / 1e6)} MB. Many mail services stop at 20 MB.`, { warn: true });
  return asked;
}

/** Let the screenshot at hand answer the question about a missing one. Returns the questions that are left. */
export function matchScreenshot(questions, offers) {
  const offer = offers.find(({ name }) => name === "screenshot"), asked = questions.find(({ screenshot, alone }) => screenshot && alone);
  if (!offer || !asked) return questions;
  offer.mention = asked.text;
  return questions.filter(question => question !== asked);
}

const css = `
  .send-check{width:min(460px,94vw)}
  .send-check>h2{font-size:17px;letter-spacing:-.2px;overflow-wrap:anywhere}
  .question{display:grid;grid-template-columns:20px minmax(0,1fr);gap:0 10px;padding:14px 0}
  .question+.question{border-top:1px solid var(--edge)}
  .question>.icon{margin-top:1px;color:var(--muted)}
  .question.warn>.icon{color:light-dark(#b45f06,#ffb366)}
  .question p{margin:0;color:inherit;font-size:14px}
  .question code{display:block;width:fit-content;max-width:100%;margin-top:6px;padding:2px 7px;border-radius:6px;font:13px/1.5 ui-monospace,monospace;
    color:inherit;background:light-dark(#d3222c14,#ff7b7b26);max-height:4.5em;overflow:auto;white-space:pre-wrap;user-select:all}
  .question label{display:flex;align-items:center;gap:8px;margin-top:10px;font-size:14px;cursor:pointer}
  .segments{display:flex;width:fit-content;margin-top:8px;padding:2px;border-radius:9px;background:var(--tint)}
  .segments button{min-height:30px;padding:4px 14px;border-radius:7px;font-weight:500;font-size:14px;background:none;color:inherit}
  .segments button[aria-pressed=true]{background:var(--paper);color:var(--ink);box-shadow:0 1px 3px #0003}
  .question>div>button{margin-top:8px}
  .send-check>.end{margin-top:10px;justify-content:end}
  @media(pointer:coarse){.segments button{min-height:40px}}
  @media(forced-colors:active){.segments button[aria-pressed=true]{outline:2px solid Highlight;outline-offset:-2px}}`;

/**
 * Ask everything at once before a draft is sent or saved. Resolves to nothing if
 * the person goes back to the draft.
 * @param {ShadowRoot|Document} root
 * @param {object} options
 * @param {string} options.title
 * @param {object[]} options.questions From sendQuestions.
 * @param {string} options.verb What the main button does.
 * @param {string} [options.place] Name of the place, where answers can be remembered.
 * @param {boolean} [options.trusts] Whether the place can be trusted from now on.
 * @param {Function} [options.capture] Takes a screenshot.
 * @param {Function} [options.customize] Adds to the panel. Gets the panel, the questions' container and the main button.
 * @returns {Promise<object|undefined>} kept, a set of passwords to keep; locations, whether to include
 * them; remember, whether that is the rule from now on; trust.
 */
export async function askToSend(root, { title, questions, verb, place, trusts, capture, customize }) {
  adoptStyles(root, css);
  const panel = document.createElement("dialog"), heading = document.createElement("h2"), list = document.createElement("div");
  const answers = { kept: new Set(), locations: false, remember: false, trust: false };
  panel.className = "send-check";
  heading.id = "send-check-title";
  heading.textContent = title;
  panel.setAttribute("aria-labelledby", heading.id);
  list.className = "questions";

  const segments = (label, no, yes, choose) => {
    const group = document.createElement("div");
    group.className = "segments";
    group.setAttribute("role", "group");
    group.setAttribute("aria-label", label);
    const buttons = [no, yes].map((text, i) => {
      const button = action(text, text, () => {
        buttons.forEach((other, n) => other.setAttribute("aria-pressed", String(n === i)));
        choose(Boolean(i));
      });
      button.className = "";
      button.setAttribute("aria-pressed", String(!i));
      return button;
    });
    group.append(...buttons);
    return group;
  };
  const toggle = (text, name) => {
    const label = document.createElement("label"), box = document.createElement("input");
    box.type = "checkbox";
    box.onchange = () => { answers[name] = box.checked; };
    label.append(box, text);
    return label;
  };
  for (const question of questions) {
    const row = document.createElement("div"), body = document.createElement("div"), text = document.createElement("p");
    row.className = question.warn ? "question warn" : "question";
    row.innerHTML = icon(question.icon, 18);
    text.textContent = question.text;
    body.append(text);
    row.append(body);
    if (question.kind === "site" && place && trusts) body.append(toggle(`Trust ${place} from now on`, "trust"));
    if (question.screenshot && capture) {
      const add = action("Add screenshot", "Add screenshot", () => {
        panel.close();
        capture();
      });
      add.className = "";
      body.append(add);
    }
    if (question.kind === "secret") {
      const value = document.createElement("code");
      value.textContent = question.value;
      body.append(value, segments("Password or key", "Remove", "Keep", keep => {
        if (keep) answers.kept.add(question.value);
        else answers.kept.delete(question.value);
      }));
    }
    if (question.kind === "locations") {
      body.append(segments("Photo locations", "Leave out", "Include", include => { answers.locations = include; }));
      if (place) body.append(toggle(`Do this for ${place} from now on`, "remember"));
    }
    list.append(row);
  }
  const buttons = document.createElement("div");
  buttons.className = "line end";
  const back = action("Back to draft", "Back to draft", () => panel.close()), go = action(verb, verb, () => panel.close("go"));
  back.autofocus = true;
  go.className = "send";
  buttons.append(back, go);
  panel.append(heading, list, buttons);
  customize?.(panel, list, go);
  panel.addEventListener("keydown", event => {
    if (event.key !== "Enter" || !(event.metaKey || event.ctrlKey)) return;
    event.preventDefault();
    event.stopPropagation();
    go.click();
  });
  (root.body ?? root).append(panel);
  try {
    const closed = new Promise(resolve => { panel.onclose = resolve; });
    panel.showModal();
    await closed;
    return panel.returnValue === "go" ? answers : undefined;
  } finally {
    panel.remove();
  }
}

/**
 * Take the answers into the draft, and remember what the person asked to.
 * @param {object[]} questions
 * @param {object} answers From askToSend.
 * @param {object} draft
 * @param {object} draft.media From mountMedia.
 * @param {object[]} draft.located Items that waited for a decision about their location.
 * @param {Function} draft.replace Changes everything outside the message that the person typed. Gets a function from text to text.
 * @param {object} [place] key and name, where answers can be remembered.
 * @param {object} [choices] From openChoices.
 */
export function settle(questions, answers, { media, located, replace }, place, choices) {
  let edited = false;
  for (const { kind, value } of questions) {
    if (kind !== "secret") continue;
    if (answers.kept.has(value)) media.marks.keep(value);
    else {
      media.marks.remove(value);
      replace(text => text.replaceAll(value, mark));
      edited = true;
    }
  }
  for (const item of located) item.keepsLocation = answers.locations;
  if (edited || located.length) media.update();
  if (!choices || !place?.key) return;
  if (answers.trust) choices.setTrust(place.key, place.name, true);
  if (answers.remember) choices.setLocation(answers.locations ? "always" : "never", place.key, place.name);
}
