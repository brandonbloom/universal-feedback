import { isText } from "./draft.js";
import { action, adoptStyles, excerpt, iconAction } from "./draft-media.js";
import { icon } from "./icons.js";

const isPicture = ({ file }) => /^image\/(png|jpeg|webp|gif)$/.test(file?.type);

/**
 * Show suggestions below a draft, and load the details an app or site asks for.
 * An offer has a label and one of file, collect or answer. An undecided offer
 * is left out. Its state becomes "in" or "out" once the person decides.
 * @param {object} options
 * @param {HTMLElement} options.section Container for the suggestions.
 * @param {HTMLElement} options.form Container for the detail fields.
 * @param {HTMLElement} options.menu Where dismissed suggestions and optional fields stay in reach.
 * @param {HTMLElement} options.trigger Button that opens that menu. The first fields go before it.
 * @param {object} options.media The draft's files, from mountMedia.
 * @param {Function} options.gather Runs a collector. Resolves to nothing if it fails.
 * @param {Function} options.attach Attaches files the person chose. Returns the new items.
 * @param {Function} options.changed Called after a detail changes.
 * @param {Function} options.report Shows a problem.
 */
export function mountSuggestions({
  section, form, menu, trigger, media, gather, attach, changed, report,
}) {
  let offers = [], details, loading = 0, carrying;
  section.id = "suggestions";
  section.setAttribute("aria-label", "Suggestions");
  section.innerHTML = `<div class="line end"><strong>Suggested</strong>
    <button type="button" class="plain" id="include-all">Add all</button></div><div id="offers"></div>`;
  const list = section.querySelector("#offers"), all = section.querySelector("#include-all");
  adoptStyles(section.getRootNode(), styles);

  // Hide the request for a file while a file or a suggestion already covers it.
  const answered = name => media.files.some(item => item.field === name) ||
    offers.some(offer => offer.field?.name === name);
  const relevant = offer => !offer.field || details.shown().some(field => field.name === offer.field.name);
  const usable = () => offers.filter(offer => offer.label && (offer.answer || offer.file || offer.collect) && relevant(offer));
  const undecided = () => usable().filter(offer => !offer.state);

  async function include(offer) {
    if (offer.state === "in" || offer.pending) return;
    if (offer.answer) details.set(offer.field.name, offer.answer);
    else {
      offer.pending = true;
      const item = offer.file ? { file: offer.file, data: offer.data }
        : await gather(offer.collect);
      offer.pending = false;
      if (!item) return;
      if (media.files.length >= 16) {
        report("Remove a file to make room for this one.");
        return;
      }
      item.suggestion = offer;
      if (offer.field) item.field = offer.field.name;
      media.add(item);
    }
    offer.state = "in";
    media.update();
  }
  function exclude(offer) {
    if (offer.state === "in") {
      const item = media.files.find(item => item.suggestion === offer);
      if (item) media.detach(item);
      if (offer.answer) details.set(offer.field.name, "");
    }
    const taken = offer.state === "in";
    offer.state = "out";
    if (taken) media.update();
    else render();
  }

  function returnFocus(next = undefined) {
    if (next) next.focus();
    else if ([...menu.children].every(item => item.hidden)) media.editor.focus();
    else trigger.focus();
  }

  function render() {
    const open = undecided();
    section.hidden = !open.length;
    all.hidden = open.length < 2;
    list.replaceChildren(...open.map(offer => {
      const row = document.createElement("div");
      row.className = "suggestion";
      if (isPicture(offer)) {
        const look = action("Enlarge " + offer.label, "", () => media.preview(picture, offer.label));
        const picture = media.picture(offer);
        look.className = "thumbnail";
        look.append(picture);
        row.append(look);
      } else {
        const kind = document.createElement("span");
        kind.className = "kind";
        kind.innerHTML = icon(offer.quote ? "quote" : "file");
        row.append(kind);
      }
      const text = document.createElement("div");
      const name = document.createElement("bdi");
      name.dir = "auto";
      name.textContent = offer.label;
      text.append(name);
      if (offer.quote) {
        const quote = document.createElement("bdi");
        quote.className = "quote";
        quote.dir = "auto";
        quote.textContent = offer.quote;
        const line = document.createElement("small");
        line.append(quote);
        text.append(line);
      }
      if (offer.why) {
        const why = document.createElement("small");
        why.textContent = offer.why;
        text.append(why);
      }
      const settle = run => async () => {
        await run(offer);
        returnFocus(list.querySelector("button"));
      };
      row.append(text, iconAction("Include " + offer.label, "plus", settle(include)),
        iconAction("Leave out " + offer.label, "close", settle(exclude), 16));
      return row;
    }));
    // Optional fields and dismissed suggestions are added like anything else.
    // Two fields fit in the row on a wide screen, and the menu has them on a narrow one.
    for (const button of menu.parentNode.querySelectorAll(".ask, .offer")) button.remove();
    const last = menu.querySelector("#add-signature");
    (details?.waiting() ?? []).forEach((field, index) => {
      const open = () => {
        details.open(field);
        render();
      };
      const button = action(field.label, field.label, open);
      button.className = index < 2 ? "ask" : "offer";
      menu.insertBefore(button, last);
      if (index > 1) return;
      const short = action("Add " + field.label, "", open);
      const text = document.createElement("span");
      text.textContent = field.label;
      short.append(text);
      short.className = "ask";
      short.disabled = trigger.disabled;
      trigger.before(short);
    });
    for (const offer of usable().filter(offer => offer.state === "out")) {
      const button = action(offer.label, offer.label, () => include(offer));
      button.classList.add("offer");
      menu.insertBefore(button, last);
    }
  }
  all.onclick = async () => {
    for (const offer of undecided()) await include(offer);
    returnFocus();
  };

  const api = {
    /** The answers on show, or undefined before a form loads. See mountForm. */
    get details() { return details; },
    /** Answers to carry into another form or a saved draft. See mountForm. */
    given: () => carrying ?? details?.given() ?? [],
    /** Offer something without adding it to the draft. */
    offer(...added) {
      offers.push(...added);
      render();
    },
    /** Update the draft's records after an item leaves it. */
    detached(item) {
      if (item.suggestion) item.suggestion.state = "out";
      if (item.field) details?.attach(item.field, answered(item.field));
    },
    /** Withdraw every offer. */
    clear() {
      const settled = offers;
      offers = [];
      for (const { field } of settled) if (field?.file) details.attach(field.name, answered(field.name));
      render();
    },
    render,
    /**
     * Ask for details, replacing any earlier form. Answers the person gave stay.
     * One that the new form doesn't ask for moves to a group of its own.
     * @param {object[]} [fields] Groups of fields from an app or site.
     * @param {object} [known] Details already in the report, by name.
     * @param {object[]} [answers] Answers from given(), such as a saved draft's.
     */
    async ask(fields, known = {}, answers) {
      const turn = ++loading;
      // Another form can be asked for before this one loads.
      carrying = answers ?? carrying;
      const tools = await import("./form.js");
      if (turn !== loading || !section.isConnected) return;
      const groups = tools.validateForm(fields).slice(0, 31);
      const wanted = groups.flatMap(group => group.fields);
      const asked = new Set(wanted.map(field => field.name));
      const carried = api.given().filter(answer =>
        asked.has(answer.field.name) || answer.shown && answer.value);
      const others = carried.filter(answer => !asked.has(answer.field.name))
        .map(({ field: { name, label, multiline, options } }) => ({ name, label, multiline, options }));
      if (others.length) groups.push({ label: "From your draft", fields: others });
      carrying = undefined;
      known = { ...known, ...Object.fromEntries(carried.map(answer => [answer.field.name, answer.value])) };
      offers = offers.filter(offer => !offer.answer);
      for (const item of media.files) {
        if (!item.field || wanted.some(field => field.name === item.field && field.file)) continue;
        item.field = undefined;
      }
      for (const offer of offers) {
        // Forget what an earlier form said about this offer.
        offer.own ??= { label: offer.label, why: offer.why, important: offer.important };
        Object.assign(offer, offer.own, { field: undefined });
        const field = wanted.find(field => field.name === offer.name && field.file);
        if (!field) continue;
        offer.field = field;
        offer.label ||= field.label;
        offer.why ||= field.why;
        offer.important ??= field.important;
      }
      form.replaceChildren();
      form.hidden = true;
      details = tools.mountForm(form, groups, {
        known,
        changed() {
          changed();
          render();
        },
        removed: () => returnFocus(),
        chooseFile(field) {
          const input = document.createElement("input");
          input.type = "file";
          input.accept = field.file.join();
          input.onchange = async () => {
            for (const item of await attach([...input.files])) item.field = field.name;
            details.attach(field.name, answered(field.name));
            media.update();
          };
          input.click();
        },
      });
      details.fits = tools.fitsField;
      for (const field of details.offers())
        offers.push({ label: field.label, why: field.why, quote: field.value, important: true, field, answer: field.value });
      for (const field of wanted) if (field.file) details.attach(field.name, answered(field.name));
      render();
    },
    /** Include an offer by name, if there is one that isn't in the draft. */
    async take(name) {
      const offer = usable().find(offer => offer.name === name && offer.state !== "in");
      if (offer) await include(offer);
      return offer?.state === "in";
    },
    /**
     * Important offers and fields that still need a yes or no.
     * @param {string} [wanted] Name of an offer the message mentions.
     */
    choices(wanted) {
      const values = details?.values() ?? {};
      const unanswered = (details?.shown() ?? []).filter(field => field.important &&
        !offers.some(offer => offer.field?.name === field.name) &&
        (field.file ? !media.files.some(({ file }) => details.fits(field, file.type)) : !values[field.name]));
      return [...undecided().filter(offer => offer.important || wanted && offer.name === wanted),
        ...unanswered.map(field => ({ label: field.label, why: field.why, ask: field }))];
    },
    showChoices,
  };

  /** Ask about each choice inside a confirmation. The verb is Send or Save. */
  function showChoices(panel, choices, verb) {
    const proceed = [...panel.querySelectorAll("button")].at(-1);
    const relabel = () => {
      proceed.textContent = choices.every(({ state, ask }) => state && !ask) ? verb
        : verb + (choices.length === 1 ? " without it" : " as is");
    };
    const rows = choices.map(choice => {
      const row = document.createElement("div");
      row.className = "choice";
      row.setAttribute("role", "group");
      row.setAttribute("aria-label", choice.label);
      const name = document.createElement("bdi");
      name.textContent = choice.label;
      row.append(name);
      if (choice.why) {
        const why = document.createElement("small");
        why.textContent = choice.why;
        row.append(why);
      }
      const line = document.createElement("div");
      line.className = "line";
      if (choice.ask) {
        line.append(action("Add " + choice.label, "Add it", () => {
          panel.close();
          details.focus(choice.ask.name);
        }));
        line.firstChild.className = "";
      } else {
        const look = document.createElement("details");
        const summary = document.createElement("summary");
        summary.textContent = "See what would be sent";
        look.append(summary);
        look.ontoggle = async () => {
          if (!look.open || look.childElementCount > 1) return;
          let body;
          if (choice.answer) {
            body = document.createElement("pre");
            body.textContent = choice.answer;
          } else {
            // Show and send the same bytes.
            if (!choice.file) {
              const item = await gather(choice.collect);
              if (item) Object.assign(choice, item);
            }
            if (!choice.file) return;
            if (isPicture(choice)) body = media.picture(choice).cloneNode();
            else body = isText(choice.file.type) ? excerpt(choice.file) : document.createElement("small");
            if (body.tagName === "SMALL") body.textContent = choice.file.name + " · " + choice.file.size.toLocaleString() + " B";
          }
          look.append(body);
        };
        const yes = action("Include " + choice.label, "Include", async () => {
          await include(choice);
          problem.textContent = choice.state ? "" : "Couldn’t add this. You can still send without it.";
          mark();
        });
        const no = action("Leave out " + choice.label, "Leave out", () => {
          exclude(choice);
          mark();
        });
        const mark = () => {
          yes.setAttribute("aria-pressed", String(choice.state === "in"));
          no.setAttribute("aria-pressed", String(choice.state === "out"));
          relabel();
        };
        const problem = document.createElement("small");
        problem.setAttribute("role", "status");
        yes.className = no.className = "";
        mark();
        line.append(yes, no, problem);
        row.append(look);
      }
      row.append(line);
      return row;
    });
    panel.querySelector("p").after(...rows);
    relabel();
  }
  render();
  return api;
}

const styles = `
  #form{border-top:1px solid var(--edge);font-size:14px}
  .details-group{position:relative;padding:8px 0}
  .details-group+.details-group{border-top:1px solid var(--edge)}
  .details-group>strong{display:block;font-weight:600;padding:3px 0}
  .detail{padding:3px 0}
  .detail label{display:grid;grid-template-columns:minmax(96px,30%) minmax(0,1fr);align-items:baseline;gap:8px}
  .detail label:has(textarea){grid-template-columns:minmax(0,1fr);gap:4px}
  .detail label span{color:var(--muted);font-size:13px}
  .detail :is(input,textarea,select){width:100%;background:var(--soft);border-color:transparent;border-radius:8px;padding:7px 10px;resize:none}
  .detail.optional{display:flex;align-items:start;gap:4px}
  .detail.optional>label{flex:1;min-width:0}
  .detail.optional>button{margin-right:-8px}
  .detail.optional:has(textarea){position:relative}
  .detail.optional:has(textarea)>button{position:absolute;right:0;top:-6px}
  .detail textarea{min-height:58px;field-sizing:content}
  .detail :is(input,textarea,select):hover{border-color:var(--edge)}
  .detail small{margin:2px 0 4px calc(max(96px,30%) + 8px);font-size:12px}
  .detail:has(textarea) small,.detail>button+small{margin-left:0}
  .filled{position:relative;padding-right:40px}
  .filled summary{min-height:36px}
  .omit{position:absolute;right:-8px;top:0}
  .details-group summary small{display:inline;margin:0 0 0 8px;font-weight:400}
  .details-group details[open]>summary small{display:none}

  #suggestions{margin:8px 0;padding:6px 6px 8px 12px;background:var(--soft);border-radius:12px;font-size:14px}
  #suggestions>.line{margin:0;min-height:32px;flex-wrap:nowrap;justify-content:space-between}
  #suggestions>.line strong{font-weight:500;font-size:13px;color:var(--muted)}
  #include-all{min-height:30px;padding:4px 8px;font-size:13px;color:var(--brand)}
  .suggestion{display:flex;align-items:center;gap:10px;padding:4px 0}
  .suggestion .kind{flex:none;display:grid;place-items:center;width:52px;height:36px;color:var(--muted)}
  .suggestion>div{flex:1;min-width:0}
  .suggestion bdi{display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden;font-weight:500}
  .suggestion .quote{font-weight:400;-webkit-line-clamp:1}
  .suggestion small{margin:0;font-size:12px}
  .suggestion .icon-button+.icon-button{margin-left:-8px}
  .suggestion .thumbnail{flex:none;width:52px;height:36px;min-height:0;padding:0;border:1px solid var(--edge);border-radius:6px;overflow:hidden}
  .suggestion .thumbnail img{border-radius:0;width:100%;height:100%;object-fit:cover;display:block}
  .choice details img{display:block;max-width:100%;max-height:30dvh;border-radius:9px}
  .choice{background:var(--soft);border-radius:12px;padding:12px 14px;margin:12px 0}
  .choice>bdi{font-weight:500}
  .choice .line button{background:var(--paper);border:1px solid var(--edge)}
  .choice .line button[aria-pressed=true]{background:var(--brand);border-color:var(--brand);color:var(--on-brand)}
  .choice .line{margin-top:8px}
  .choice small{margin-top:2px}
  .choice details summary{font-size:13px;padding:4px 0}

  .choice pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:13px;margin:4px 0 10px;color:var(--muted)}
  @media(max-width:520px){
    .detail :is(input,textarea,select){font-size:16px}
  }
`;
