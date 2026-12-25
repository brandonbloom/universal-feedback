/** @module form */
import { icon } from "./icons.js";

const name = /^[A-Za-z][A-Za-z0-9_-]{0,63}$/;
const reserved = new Set(["ufb", "id", "files"]);

const isObject = value => value && typeof value === "object" && !Array.isArray(value);
const isLine = value => typeof value === "string" && value.length <= 400 && value.trim() !== "" &&
  !/[\x00-\x1f\x7f\u0085\u2028\u2029]/.test(value);

function isWhen(when) {
  return when === undefined || isObject(when) && Object.keys(when).length > 0 &&
    Object.entries(when).every(([key, values]) => name.test(key) && Array.isArray(values) &&
      values.length > 0 && values.every(value => typeof value === "string"));
}

function isField(field) {
  if (!isObject(field) || !name.test(field.name) || reserved.has(field.name) || !isLine(field.label) ||
      !isWhen(field.when) || (field.why !== undefined && !isLine(field.why))) return false;
  if (field.file !== undefined)
    return Array.isArray(field.file) && field.file.length > 0 &&
      field.file.every(type => typeof type === "string" && /^[^\s/]+\/[^\s/]+$/.test(type)) &&
      ["value", "options", "multiline"].every(key => field[key] === undefined);
  return (field.value === undefined || typeof field.value === "string" && field.value.length <= 4096) &&
    (field.options === undefined || Array.isArray(field.options) && field.options.length > 0 &&
      field.options.every(isLine));
}

/** Keep the parts of a form this composer can use. The first use of a name wins. */
export function validateForm(form) {
  const names = new Set();
  if (!Array.isArray(form)) return [];
  return form.slice(0, 32).flatMap(group => {
    if (!isObject(group) || !Array.isArray(group.fields) || !isWhen(group.when)) return [];
    const fields = group.fields.slice(0, 64).filter(field => {
      if (!isField(field) || names.has(field.name)) return false;
      names.add(field.name);
      return true;
    });
    return fields.length ? [{ ...group, label: isLine(group.label) ? group.label : undefined, fields }] : [];
  });
}

/**
 * Choose the fields to show. A condition sees known details and earlier
 * answers. A field that isn't shown has no answer.
 * @param {object[]} form Groups of fields.
 * @param {object} answers Answers by name. An empty answer replaces a value.
 * @returns {object[]} Shown fields, in order.
 */
export function shownFields(form, answers) {
  const declared = new Set(form.flatMap(group => group.fields.map(field => field.name)));
  const seen = new Map(Object.entries(answers).filter(([key]) => !declared.has(key)));
  const applies = when => !when ||
    Object.entries(when).every(([key, values]) => values.includes(seen.get(key)));
  return form.flatMap(group => !applies(group.when) ? [] : group.fields.filter(field => {
    if (!applies(field.when)) return false;
    const answer = Object.hasOwn(answers, field.name) ? answers[field.name] : field.value;
    if (answer) seen.set(field.name, answer);
    return true;
  }));
}

/** Whether a media type fits a file field, such as image/png for image/*. */
export function fitsField(field, type) {
  type = type.split(";")[0].trim().toLowerCase();
  return field.file.some(wanted => {
    wanted = wanted.toLowerCase();
    return wanted === "*/*" || wanted === type ||
      wanted.endsWith("/*") && type.startsWith(wanted.slice(0, -1));
  });
}

/** Details a web composer can fill in, used only for fields a form asks for. */
export function detectDetails(agent = navigator.userAgent) {
  const browser = [["Edge", /Edg\/(\d+)/], ["Firefox", /Firefox\/(\d+)/], ["Chrome", /Chrome\/(\d+)/],
    ["Safari", /Version\/(\d+(?:\.\d+)?).*Safari\//]].find(([, pattern]) => pattern.test(agent));
  return {
    platform: "web",
    ...(browser && { browser: browser[0] + " " + agent.match(browser[1])[1] }),
  };
}

/**
 * Show a form inside the draft and hold the answers. A field that isn't
 * important and has no answer stays out of the draft until open() adds it.
 */
export function mountForm(container, input, { known = {}, changed, removed, chooseFile }) {
  const detected = detectDetails();
  const form = validateForm(input).map(group => ({ ...group, fields: group.fields.map(field => {
    const value = field.value ??
      (!field.file && (!field.options || field.options.includes(detected[field.name]))
        ? detected[field.name] : undefined);
    return { ...field, value };
  }) }));
  // A known answer to an important field waits for the person to include it.
  const offered = field => field.important && field.value;
  const answers = { ...known };
  for (const { fields } of form)
    for (const field of fields)
      if (offered(field) && !Object.hasOwn(known, field.name)) answers[field.name] = "";
  const attached = new Set();
  // Fields the person added. Clearing the text of one doesn't take it away.
  const opened = new Set();
  const answer = field => Object.hasOwn(answers, field.name) ? answers[field.name] : field.value ?? "";
  const shown = () => shownFields(form, answers);
  const implied = field => !field.file && !offered(field) && Boolean(field.value);
  // A question that depends on one the person added comes up with it.
  const follows = field => form.some(group => group.fields.includes(field) &&
    Object.keys({ ...group.when, ...field.when }).some(key => opened.has(key)));
  const present = field => field.important || field.value || answer(field) || opened.has(field.name) || follows(field);
  const wanted = () => shown().filter(field => !attached.has(field.name));
  let drawn = "", summaries = [];

  function summarize() {
    for (const { element, fields } of summaries) {
      const values = fields.map(answer).filter(Boolean);
      element.textContent = values.join(", ") || "Left out";
    }
  }
  function update(field, value) {
    answers[field.name] = value;
    opened.add(field.name);
    draw();
    changed();
  }
  function control(field) {
    const row = document.createElement("div");
    row.className = "detail";
    if (field.file) {
      const pick = document.createElement("button");
      pick.type = "button";
      pick.className = "plain";
      pick.dataset.field = field.name;
      pick.innerHTML = icon("attach", 16);
      pick.append(field.label);
      pick.onclick = () => chooseFile(field);
      row.append(pick);
    } else {
      const label = document.createElement("label");
      const caption = document.createElement("span");
      caption.textContent = field.label;
      let input;
      if (field.options) {
        input = document.createElement("select");
        input.append(new Option("Choose", ""), ...field.options.map(value => new Option(value, value)));
        if (answer(field) && !field.options.includes(answer(field)))
          input.append(new Option(answer(field), answer(field)));
      } else {
        input = document.createElement(field.multiline ? "textarea" : "input");
        input.autocomplete = "off";
        input.maxLength = 4096;
        input.placeholder = "Optional";
        if (field.multiline) input.rows = 2;
      }
      input.value = answer(field);
      input.dataset.field = field.name;
      input.oninput = () => update(field, input.value);
      label.append(caption, input);
      row.append(label);
    }
    if (!field.file && !field.important && !field.value && !follows(field)) {
      const remove = document.createElement("button");
      remove.type = "button";
      remove.className = "plain icon-button";
      remove.innerHTML = icon("close", 14);
      remove.title = "Remove " + field.label;
      remove.setAttribute("aria-label", remove.title);
      remove.onclick = () => {
        opened.delete(field.name);
        answers[field.name] = "";
        draw();
        changed();
        removed?.();
      };
      row.classList.add("optional");
      row.append(remove);
    }
    if (field.why) {
      row.title = field.why;
      row.querySelector("[data-field]").setAttribute("aria-description", field.why);
    }
    return row;
  }
  function draw() {
    const visible = wanted().filter(present);
    const key = visible.map(field => field.name).join();
    if (key === drawn) return summarize();
    drawn = key;
    const root = container.getRootNode();
    const focused = root.activeElement?.dataset?.field;
    const open = new Set([...container.querySelectorAll("details[open]")].map(el => el.dataset.group));
    container.replaceChildren();
    summaries = [];
    form.forEach((group, index) => {
      const fields = group.fields.filter(field => visible.includes(field));
      if (!fields.length) return;
      const known = fields.filter(implied), asked = fields.filter(field => !implied(field));
      const section = document.createElement("section");
      section.className = "details-group";
      const title = group.label || "Details";
      section.setAttribute("aria-label", title);
      if (asked.length) {
        const heading = document.createElement("strong");
        heading.textContent = title;
        section.append(heading, ...asked.map(control));
      }
      if (known.length) {
        const details = document.createElement("details");
        details.dataset.group = index;
        details.open = open.has(String(index));
        const summary = document.createElement("summary");
        const values = document.createElement("small");
        summary.append(asked.length ? "Filled in for you" : title, values);
        summaries.push({ element: values, fields: known });
        details.append(summary, ...known.map(control));
        const omit = document.createElement("button");
        omit.type = "button";
        omit.className = "plain icon-button omit";
        omit.innerHTML = icon("close", 14);
        omit.setAttribute("aria-label", "Leave out " + title);
        omit.onclick = () => {
          for (const field of known) {
            answers[field.name] = "";
            const input = details.querySelector(`[data-field="${field.name}"]`);
            if (input) input.value = "";
          }
          draw();
          changed();
          summary.focus();
        };
        const filled = document.createElement("div");
        filled.className = "filled";
        filled.append(details, omit);
        section.append(filled);
      }
      container.append(section);
    });
    container.hidden = !container.childElementCount;
    summarize();
    if (focused) container.querySelector(`[data-field="${focused}"]`)?.focus();
  }
  draw();
  return {
    /** Answers to the fields on show. */
    values() {
      return Object.fromEntries(shown().filter(field => !field.file && answer(field).trim())
        .map(field => [field.name, answer(field).trim()]));
    },
    /** Whether the person typed or changed anything. */
    get edited() {
      return shown().some(field => !field.file && !offered(field) && answer(field) !== (field.value ?? ""));
    },
    /**
     * What the person typed, changed, cleared or accepted, to carry into another
     * form. Each has the field, the value and whether the field is on show.
     */
    given() {
      const visible = new Set(shown());
      return form.flatMap(group => group.fields).filter(field => !field.file &&
        Object.hasOwn(answers, field.name) &&
        (offered(field) ? answers[field.name] : answers[field.name] !== (field.value ?? "")))
        .map(field => ({ field, value: answers[field.name], shown: visible.has(field) }));
    },
    shown,
    /** Fields the person can still add. */
    waiting: () => wanted().filter(field => !present(field)),
    /** Add a field to the draft, or choose the file it asks for. */
    open(field) {
      if (field.file) return chooseFile(field);
      opened.add(field.name);
      draw();
      this.focus(field.name);
    },
    offers: () => form.flatMap(group => group.fields).filter(field => offered(field) && !answers[field.name]),
    label: key => form.flatMap(group => group.fields).find(field => field.name === key)?.label ?? key,
    set(key, value) {
      answers[key] = value;
      drawn = "";
      draw();
    },
    /** Hide a file field while a file answers it. */
    attach(key, present) {
      attached[present ? "add" : "delete"](key);
      draw();
    },
    focus(key) {
      const input = container.querySelector(`[data-field="${key}"]`);
      const details = input?.closest("details");
      if (details) details.open = true;
      input?.focus();
    },
  };
}
