/** Preview a proposal over a target without modifying or copying the page. */
export function designPreview(panel, layer, rect, initial = {}) {
  const controls = document.createElement("fieldset");
  controls.innerHTML = `<legend>Design suggestion</legend>
    <label>Suggested text<input id="replacement" maxlength="512" autocomplete="off"></label>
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
  replacement.value = initial.text ?? "";
  color.value = initial.color ?? "#28243f";
  padding.value = initial.padding ?? "";
  let painted = Boolean(initial.color);
  function value() {
    const text = replacement.value.trim();
    const space = padding.value === "" ? undefined : padding.valueAsNumber;
    const tint = painted ? color.value : undefined;
    const description = [
      text && "Suggested text: " + text,
      tint && "Text color: " + tint,
      space !== undefined && "Padding: " + space + "px",
    ].filter(Boolean).join("\n");
    return { text, color: tint, padding: space, description };
  }
  function update() {
    const proposal = value();
    sample.hidden = !proposal.description;
    sample.textContent = proposal.text || "Sample text";
    sample.style.color = proposal.color ?? "#28243f";
    sample.style.padding = (proposal.padding ?? 4) + "px";
  }
  color.oninput = () => { painted = true; };
  controls.oninput = update;
  controls.querySelector("#reset-design").onclick = () => {
    painted = false;
    replacement.value = padding.value = "";
    color.value = "#28243f";
    update();
  };
  update();
  return value;
}
