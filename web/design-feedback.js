// Mark the differing span, leaving unchanged words readable in context.
function showChanges(output, original, suggested) {
  const tokens = text => text.split(/(\s+)/u);
  const before = tokens(original), after = tokens(suggested);
  let start = 0, end = 0;
  const limit = Math.min(before.length, after.length);
  while (start < limit && before[start] === after[start]) start++;
  while (start + end < limit && before.at(-1 - end) === after.at(-1 - end)) end++;
  output.replaceChildren(before.slice(0, start).join(""));
  for (const [tag, words] of [["del", before], ["ins", after]]) {
    const change = words.slice(start, words.length - end).join("");
    if (!change) continue;
    const span = document.createElement(tag);
    span.textContent = change;
    output.append(span);
  }
  output.append(before.slice(before.length - end).join(""));
}

function copySuggestion(original, text) {
  if (!original) return text && "Suggested text: " + text;
  if (text === original) return "";
  // A delimiter in either string would make a CriticMarkup edit ambiguous.
  if (/[{}~\n]/.test(original + text) || !text)
    return "Original text: " + original + "\nSuggested text: " + (text || "(delete)");
  return "Suggested text: {~~" + original + "~>" + text + "~~}";
}

/** Preview a proposal over a target without modifying the page. */
export function designPreview(panel, layer, rect, initial = {}, readOriginal) {
  const controls = document.createElement("fieldset");
  controls.innerHTML = `<legend>Design suggestion</legend>
    <button id="track" type="button">Track changes and include original text</button>
    <small role="status" id="copy-status"></small>
    <label>Suggested text<textarea id="replacement" maxlength="512" rows="2" autocomplete="off"></textarea></label>
    <div id="changes" aria-live="polite" hidden></div>
    <div class="row">
      <label>Text color<input id="color" type="color"></label>
      <label>Padding (px)<input id="padding" type="number" min="0" max="96" placeholder="Auto"></label>
      <button id="reset-design" type="button">Reset</button>
    </div>
    <small>Preview only. The page stays unchanged.</small>`;
  panel.replaceChildren(controls);
  const sample = document.createElement("div");
  sample.className = "sample";
  Object.assign(sample.style, {
    left: rect.left + "px", top: rect.top + "px",
    width: rect.width + "px", minHeight: rect.height + "px",
  });
  layer.append(sample);
  const replacement = controls.querySelector("#replacement");
  const color = controls.querySelector("#color");
  const padding = controls.querySelector("#padding");
  const track = controls.querySelector("#track");
  const changes = controls.querySelector("#changes");
  const status = controls.querySelector("#copy-status");
  let original = initial.original;
  track.onclick = () => {
    original = readOriginal?.();
    if (!original) {
      status.textContent = "Choose a short, visible line of text.";
      return;
    }
    if (!replacement.value) replacement.value = original;
    update();
    replacement.focus();
  };
  replacement.value = initial.text ?? "";
  color.value = initial.color ?? "#162335";
  padding.value = initial.padding ?? "";
  let painted = Boolean(initial.color);
  function value() {
    const text = original ? replacement.value : replacement.value.trim();
    const space = padding.value === "" ? undefined : padding.valueAsNumber;
    const tint = painted ? color.value : undefined;
    const description = [
      copySuggestion(original, text),
      tint && "Text color: " + tint,
      space !== undefined && "Padding: " + space + "px",
    ].filter(Boolean).join("\n");
    return { original, text, color: tint, padding: space, description };
  }
  function update() {
    const proposal = value();
    track.hidden = Boolean(original) || !readOriginal;
    status.textContent = original ? "Original text included. Reset to remove." : "";
    changes.hidden = !original;
    if (original) showChanges(changes, original, proposal.text);
    else changes.replaceChildren();
    sample.hidden = !proposal.description;
    sample.textContent = proposal.text || (original ? "" : "Sample text");
    sample.style.color = proposal.color ?? "#162335";
    sample.style.padding = (proposal.padding ?? 4) + "px";
  }
  color.oninput = () => { painted = true; };
  controls.oninput = update;
  controls.querySelector("#reset-design").onclick = () => {
    original = undefined;
    painted = false;
    replacement.value = padding.value = "";
    color.value = "#162335";
    update();
  };
  update();
  return value;
}
