// Edit a message as text with whole pictures between its paragraphs. There is
// always a text field before, between and after pictures, so a person can keep
// writing anywhere without first asking for a new block.
export function mountMessage(container, first, { show, changed, prepareField, typed = () => {}, moved = () => {} }) {
  // Fields and items alternate. The first and last entries are always fields.
  let entries = [{ field: first }];
  let active;
  const grow = !CSS.supports("field-sizing", "content");
  function fit(field) {
    if (!grow) return;
    field.style.height = "auto";
    field.style.height = field.scrollHeight + "px";
  }
  function adopt(field) {
    field.addEventListener("input", () => {
      fit(field);
      typed();
      changed();
    });
    field.addEventListener("focus", () => { active = field; });
    prepareField(field);
  }
  adopt(first);

  const sequence = () => entries.map(entry => entry.field ? { text: entry.field.value } : entry);
  const join = (a, b) => [a.trimEnd(), b.replace(/^\n+/, "")].filter(Boolean).join("\n\n");

  function build(next) {
    const texts = [""], items = [];
    let joining = false;
    for (const entry of next) {
      if (entry.item) {
        items.push(entry.item);
        texts.push("");
        joining = false;
      } else {
        const last = texts.length - 1;
        texts[last] = joining ? join(texts[last], entry.text) : entry.text;
        joining = true;
      }
    }
    const spare = entries.filter(entry => entry.field && entry.field !== first).map(entry => entry.field);
    entries = [];
    texts.forEach((text, i) => {
      let field = i ? spare.shift() : first;
      if (!field) {
        field = document.createElement("textarea");
        field.rows = 1;
        field.maxLength = 16384;
        field.autocomplete = "off";
        adopt(field);
      }
      if (i) {
        field.className = "continuation";
        field.setAttribute("aria-label", "Message after " + items[i - 1].file.name);
        field.placeholder = i === items.length ? "Keep writing" : "Add text";
      }
      if (field.value !== text) field.value = text;
      entries.push({ field });
      if (items[i]) entries.push({ item: items[i] });
    });
    if (!entries.some(entry => entry.field === active)) active = undefined;
    draw();
  }

  function draw() {
    const root = container.getRootNode();
    const focused = root.activeElement;
    container.replaceChildren(...entries.map(entry => {
      if (entry.field) return entry.field;
      entry.node = show(entry.item);
      return entry.node;
    }));
    for (const { field } of entries) if (field) fit(field);
    if (container.contains(focused) && root.activeElement !== focused) focused.focus();
    moved();
  }

  // Moving steps over one paragraph at a time, so moving back undoes it.
  function paragraphs() {
    return sequence().flatMap(entry => entry.item ? entry
      : entry.text.split(/\n(?:[^\S\n]*\n)+/).filter(text => text.trim()).map(text => ({ text })));
  }
  function neighbor(item, step) {
    const list = paragraphs();
    const from = list.findIndex(entry => entry.item === item);
    const to = from + step;
    return from >= 0 && to >= 0 && to < list.length ? { list, from, to } : undefined;
  }

  const api = {
    /** Every word the person wrote, without references to files. */
    get text() {
      return entries.filter(entry => entry.field && entry.field.value.trim())
        .map(entry => entry.field.value).join("\n\n");
    },
    /** Every text field, in reading order. */
    get fields() { return entries.flatMap(entry => entry.field ?? []); },
    get items() { return entries.filter(entry => entry.item).map(entry => entry.item); },
    /** Text and files in the form that ReportBuilder accepts as a message. */
    blocks() {
      return entries.map(entry => entry.field ? entry.field.value : { file: entry.item.file });
    },
    has(item) { return entries.some(entry => entry.item === item); },
    set(blocks) {
      build(blocks.map(block => typeof block === "string" ? { text: block } : { item: block }));
    },
    refresh: draw,
    /** Insert after the line with the cursor, or at the end. */
    insert(item) {
      const at = active ? entries.findIndex(entry => entry.field === active) : -1;
      const index = at < 0 ? entries.length - 1 : at;
      const { value, selectionEnd } = entries[index].field;
      const next = sequence();
      let cut = value.length;
      if (at >= 0) {
        const lineStart = !selectionEnd || value[selectionEnd - 1] === "\n";
        const end = value.indexOf("\n", selectionEnd);
        cut = lineStart ? selectionEnd : end < 0 ? value.length : end;
      }
      next.splice(index, 1, { text: value.slice(0, cut).trimEnd() }, { item },
        { text: value.slice(cut).replace(/^\n+/, "") });
      build(next);
    },
    /** Take an item out and join the words around it. */
    remove(item) { build(sequence().filter(entry => entry.item !== item)); },
    canMove(item, step) { return Boolean(neighbor(item, step)); },
    move(item, step) {
      const found = neighbor(item, step);
      if (!found) return;
      const { list, from, to } = found;
      [list[from], list[to]] = [list[to], list[from]];
      build(list);
    },
    /** Drop an item before or after the block that holds a page element. */
    drop(item, element, after) {
      const target = entries.findIndex(entry => (entry.field ?? entry.node).contains(element));
      if (target < 0 || entries[target].item === item) return;
      const next = sequence();
      const block = next[target];
      const rest = next.filter(entry => entry.item !== item);
      rest.splice(rest.indexOf(block) + Number(after), 0, { item });
      build(rest);
    },
    focusAfter(item) {
      const index = entries.findIndex(entry => entry.item === item);
      entries[index + 1].field.focus();
    },
    focus() { (active ?? first).focus(); },
  };
  return api;
}
