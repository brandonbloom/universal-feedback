// Keep targets out of serializable annotation data. Read text only on request.
const targets = new WeakMap();
const privateTarget = "input,textarea,select,iframe,[data-ufb-private],[contenteditable],[role=textbox]";

function originalReader(page) {
  const element = targets.get(page);
  if (!(element instanceof HTMLElement) || element.childElementCount) return;
  return () => {
    if (!element.isConnected || element.childElementCount ||
        element.closest(privateTarget + ",[hidden],[aria-hidden=true]") ||
        !element.checkVisibility?.({ opacityProperty: true, visibilityProperty: true })) return;
    const text = element.innerText.trim();
    if (text && text.length <= 512 && !/[\r\n]/.test(text)) return text;
  };
}

/** Edit local page comments. Only comment and page belong in an annotation file. */
export async function editAnnotations(previous = [], { design = false } = {}) {
  const plugin = design ? await import("./design-feedback.js") : null;
  const savedFocus = document.activeElement;
  const entries = [...previous];
  const host = document.createElement("ufb-visual-feedback");
  host.style.cssText = "all:initial;position:fixed;inset:0;width:100%;height:100%;z-index:2147483647;margin:0;border:0;padding:0;background:transparent";
  const root = host.attachShadow({ mode: "open" });
  root.innerHTML = `
    <style>
      * { box-sizing:border-box; font:14px/1.4 system-ui,sans-serif; color:#162335 }
      [hidden] { display:none!important }
      #surface,#layer,#pins { position:absolute; inset:0; touch-action:none }
      #surface { cursor:crosshair; background:#1623350a }
      #layer,#pins,.box,.sample { pointer-events:none }
      .box,.sample,.pin { position:absolute }
      .box { outline:2px solid #526a80; background:#61799329 }
      .sample { background:white; overflow-wrap:anywhere; outline:2px dashed #526a80 }
      .pin { pointer-events:auto; transform:translate(-50%,-50%); border-radius:50%; border:2px solid white; width:34px; height:34px; padding:0; box-shadow:0 1px 5px #2226 }
      aside { position:absolute; right:12px; bottom:12px; max-height:calc(100% - 24px); overflow:auto; overscroll-behavior:contain;
        width:min(360px,calc(100% - 24px)); background:white; padding:14px; border-radius:14px; box-shadow:0 3px 22px #16233538 }
      aside.top { bottom:auto; top:12px }
      .row { display:flex; align-items:center; flex-wrap:wrap; gap:6px }
      strong { font-weight:650; margin-right:auto }
      button,input,textarea { padding:8px; border:1px solid #cccfcf; border-radius:8px; background:white }
      button { cursor:pointer; font-weight:550 }
      button:hover { border-color:#526a80 }
      :focus-visible { outline:3px solid #526a80; outline-offset:2px }
      #surface:focus-visible { outline-offset:-3px }
      .pin,#done,#save { background:#162335; color:white }
      small { display:block; color:#536170; font-size:13px; margin:6px 0 }
      textarea,#replacement { width:100%; margin:5px 0; resize:vertical }
      input[type=color],input[type=number] { display:block; width:84px; height:36px }
      fieldset { margin:6px 0; border:1px solid #cccfcf; border-radius:8px; min-width:0 }
      #changes { white-space:pre-wrap; overflow-wrap:anywhere; margin:4px 0 10px }
      del,ins { padding:0 2px }
      del { background:#f9dfdc }
      ins { background:#d4eedb }
      #list { max-height:22vh; overflow:auto }
      #list button { width:100%; text-align:left; margin-top:4px; overflow-wrap:anywhere; white-space:pre-wrap }
      #error { color:#9b2432 }
      .box { box-shadow:0 0 0 3px white }
      @media(prefers-color-scheme:dark){
        aside,aside * { color:#f3f1eb }
        aside { background:#162335; color-scheme:dark }
        button,input,textarea { background:#213145; border-color:#475566 }
        small { color:#bcc5cf }
        del { background:#692f35 }
        ins { background:#20503e }
        #done,#save { background:#f3f1eb; color:#162335 }
        #error { color:#ffb6b6 }
        :focus-visible { outline-color:#f3f1eb }
      }
    </style>
    <section role="dialog" aria-modal="true" aria-label="Annotate page">
      <div id="surface" tabindex="0" role="button" aria-label="Choose page target" aria-describedby="help"></div>
      <div id="pins"></div><div id="layer"></div>
      <aside>
        <div class="row"><strong>Page comments</strong><button id="move">Move panel</button></div>
        <div id="review">
          <small id="help">Click an element or drag a region. Use arrow keys and Enter to place a pin.</small>
          <div id="list" role="group" aria-label="Review comments"></div>
          <small>Includes the position and element path. Page text is included only when you choose to track changes.</small>
          <div class="row"><button id="cancel">Cancel</button><button id="done">Done</button></div>
        </div>
        <form hidden>
          <label>Comment<textarea id="note" maxlength="4096" rows="3"></textarea></label>
          <div id="design"></div>
          <div class="row"><button id="discard" type="button">Back</button><button id="remove" type="button">Remove comment</button><button id="save">Add comment</button></div>
        </form>
        <small id="error" role="alert"></small>
      </aside>
    </section>`;
  const $ = selector => root.querySelector(selector);
  const surface = $("#surface"), layer = $("#layer"), form = $("form");
  if (host.showPopover) host.popover = "manual";
  document.body.append(host);
  host.showPopover?.();
  let finish;
  const result = new Promise(resolve => { finish = resolve; });
  const center = () => ({ x: Math.floor(innerWidth / 2), y: Math.floor(innerHeight / 2) });
  let cursor = center(), start;
  function outline(rect, container = layer) {
    const box = document.createElement("div");
    box.className = "box";
    for (const key of ["top", "left", "width", "height"]) box.style[key] = rect[key] + "px";
    container.append(box);
  }
  function review() {
    form.hidden = true;
    form.onsubmit = null;
    $("#design").replaceChildren();
    $("#review").hidden = false;
    $("#error").textContent = "";
    $("#list").replaceChildren();
    $("#pins").replaceChildren();
    layer.replaceChildren();
    surface.tabIndex = 0;
    entries.forEach((entry, index) => {
      const row = document.createElement("button");
      row.textContent = (index + 1) + ". " + entry.comment;
      row.onclick = () => edit(index, entry);
      $("#list").append(row);
      const point = entry.page.viewport;
      if (!point) return;
      const pin = document.createElement("button");
      pin.className = "pin";
      pin.setAttribute("aria-label", "Edit comment " + (index + 1));
      pin.textContent = index + 1;
      pin.style.left = `clamp(17px, ${100 * point.x / point.width}%, 100% - 17px)`;
      pin.style.top = `clamp(17px, ${100 * point.y / point.height}%, 100% - 17px)`;
      pin.onclick = row.onclick;
      if (entry.local?.region) outline(entry.local.rect, $("#pins"));
      $("#pins").append(pin);
    });
    $("#pins").hidden = false;
    surface.focus();
  }
  function edit(index, entry) {
    const fresh = index === entries.length;
    const local = entry.local ?? { note: entry.comment };
    surface.tabIndex = -1;
    $("#pins").hidden = $("#review").hidden = true;
    $("#error").textContent = "";
    form.hidden = false;
    $("#note").value = local.note;
    $("#save").textContent = fresh ? "Add comment" : "Update comment";
    $("#remove").hidden = fresh;
    $("#remove").onclick = () => { entries.splice(index, 1); review(); };
    layer.replaceChildren();
    if (local.rect) outline(local.rect);
    const preview = plugin && local.rect && plugin.designPreview($("#design"), layer, local.rect, local.proposal, originalReader(entry.page));
    form.onsubmit = event => {
      event.preventDefault();
      const note = $("#note").value.trim();
      const proposal = preview ? preview() : local.proposal;
      const comment = [note, proposal?.description, local.region].filter(Boolean).join("\n");
      if ((!note && !proposal?.description) || [...comment].length > 4096) {
        $("#error").textContent = "Add a comment or suggestion. Keep the entire entry within 4,096 characters.";
        return;
      }
      const page = { ...entry.page };
      if (local.proposal?.original) delete page.quote;
      if (proposal?.original) page.quote = proposal.original;
      if (targets.has(entry.page)) targets.set(page, targets.get(entry.page));
      entries[index] = { page, comment, local: { ...local, note, proposal } };
      review();
    };
    $("#note").focus();
  }
  function box(a, b) {
    return {
      left: Math.min(a.x, b.x), top: Math.min(a.y, b.y),
      width: Math.abs(a.x - b.x), height: Math.abs(a.y - b.y),
    };
  }
  function target(point) {
    const element = document.elementsFromPoint(point.x, point.y).find(el => el !== host);
    if (!element || element.closest(privateTarget)) return;
    return element;
  }
  function select(a, b) {
    if (entries.length >= 256) {
      $("#error").textContent = "Remove a comment before adding another.";
      return;
    }
    const bounds = box(a, b);
    const region = bounds.width >= 5 && bounds.height >= 5;
    const point = region ? { x: bounds.left + bounds.width / 2, y: bounds.top + bounds.height / 2 } : b;
    const page = { viewport: { width: innerWidth, height: innerHeight, ...point } };
    const local = { note: "" };
    if (region) {
      local.rect = bounds;
      local.region = `Viewport region: ${bounds.width} × ${bounds.height} px at (${bounds.left}, ${bounds.top}).`;
    } else {
      const element = target(point);
      if (!element) {
        $("#error").textContent = "Choose a target outside private or editable content.";
        return;
      }
      local.rect = element.getBoundingClientRect().toJSON();
      if (plugin) targets.set(page, element);
      // The generated selector contains only numeric positions.
      const path = [];
      for (let el = element; el.parentElement && path.length < 100; el = el.parentElement)
        path.unshift(":nth-child(" + (Array.prototype.indexOf.call(el.parentElement.children, el) + 1) + ")");
      if (path.length < 100) page.selector = [":root", ...path].join(" > ");
    }
    $("aside").classList.toggle("top", point.y > innerHeight / 2);
    edit(entries.length, { page, local });
  }
  const point = e => ({
    x: Math.max(0, Math.min(innerWidth - 1, Math.round(e.clientX))),
    y: Math.max(0, Math.min(innerHeight - 1, Math.round(e.clientY))),
  });
  surface.onpointerdown = e => {
    if (!form.hidden || !e.isPrimary || e.button !== 0) return;
    surface.setPointerCapture(e.pointerId);
    start = point(e);
  };
  surface.onpointermove = e => {
    if (!form.hidden || !e.isPrimary) return;
    layer.replaceChildren();
    const end = point(e);
    const rect = start ? box(start, end) : target(end)?.getBoundingClientRect();
    if (rect) outline(rect);
  };
  surface.onpointercancel = () => { start = undefined; layer.replaceChildren(); };
  surface.onpointerup = e => {
    if (!e.isPrimary || !start) return;
    const a = start;
    start = undefined;
    select(a, point(e));
  };
  surface.onwheel = e => e.preventDefault();
  $("#move").onclick = () => $("aside").classList.toggle("top");
  $("#cancel").onclick = () => finish(null);
  $("#done").onclick = () => finish(entries);
  $("#discard").onclick = review;
  root.addEventListener("keydown", e => {
    e.stopPropagation();
    if (e.key === "Escape") {
      e.preventDefault();
      if (form.hidden) finish(null);
      else review();
    } else if (e.key === "Tab") {
      e.preventDefault();
      const controls = [...root.querySelectorAll("button,input,textarea,[tabindex='0']")].filter(el => el.getClientRects().length);
      const index = controls.indexOf(root.activeElement);
      controls[(index + (e.shiftKey ? -1 : 1) + controls.length) % controls.length].focus();
    } else if (e.target === surface) {
      e.preventDefault();
      if (e.key === "Enter" || e.key === " ") select(cursor, cursor);
      if (e.key.startsWith("Arrow")) {
        const step = e.shiftKey ? 1 : 12;
        cursor = point({
          clientX: cursor.x + step * ((e.key === "ArrowRight") - (e.key === "ArrowLeft")),
          clientY: cursor.y + step * ((e.key === "ArrowDown") - (e.key === "ArrowUp")),
        });
        layer.replaceChildren();
        outline({ left: cursor.x - 3, top: cursor.y - 3, width: 6, height: 6 });
      }
    }
  });
  review();
  try {
    return await result;
  } finally {
    host.remove();
    savedFocus?.focus?.({ preventScroll: true });
  }
}
