import { action, adoptStyles } from "./draft-media.js";
import { findMarks, findSecrets, followMarks, mark as removed, moveMarks } from "./secrets.js";

const css = `
  #message-box{position:relative}
  #marks,.mirror{position:absolute;pointer-events:none}
  #marks{inset:0;overflow:clip}
  .mirror{color:transparent;user-select:none;box-sizing:border-box;border:0 solid transparent}
  .mirror i,.mirror b{font:inherit;box-decoration-break:clone;-webkit-box-decoration-break:clone}
  .mirror i{text-decoration:underline wavy light-dark(#d3222c,#ff7b7b) 1.5px;text-decoration-skip-ink:none;text-underline-offset:3px;
    background:light-dark(#d3222c14,#ff7b7b26);border-radius:3px}
  /* Cover the words, so the bar is the same everywhere. */
  .mirror b{background:linear-gradient(var(--ink),var(--ink)) center/calc(100% - 2px) 62% no-repeat,var(--paper)}
  .mark-stop{position:absolute;width:1px;height:1px;min-height:0;padding:0;overflow:hidden;clip-path:inset(50%)}
  .mark-tip:popover-open{display:flex}
  @media(forced-colors:active){.mirror b{background:CanvasText;forced-color-adjust:none}}`;

/**
 * Underline likely passwords and draw removed text as a bar, over the message's
 * own text fields, which only ever hold its words. Pointing at a mark, tapping it
 * or tabbing to it offers what to do.
 * @param {HTMLElement} box Contains the fields.
 * @param {object} options
 * @param {Function} options.fields Returns the text fields in reading order.
 * @param {Function} options.locked Whether edits are paused or not allowed.
 * @returns {object}
 */
export function mountMarks(box, { fields, locked }) {
  const root = box.getRootNode();
  adoptStyles(root, css);
  const layer = document.createElement("div"), stops = document.createElement("div"), tip = document.createElement("div");
  layer.id = "marks";
  layer.setAttribute("aria-hidden", "true");
  tip.className = "tool-menu mark-tip";
  tip.popover = "manual";
  tip.setAttribute("role", "group");
  box.append(layer, stops);

  // What the person decided stays in memory, so a removed value is gone once the draft closes.
  let kept = new Set(), originals = [], seen = "";
  let marks = [], shown, pause, typing = false, waiting;
  const words = () => fields().map(field => field.value).join("\n");
  const follow = (rule = followMarks) => {
    const now = words();
    if (now !== seen) originals = rule(seen, now, originals);
    seen = now;
  };

  function draw() {
    let count = 0;
    marks = [];
    const caret = field => typing && root.activeElement === field ? field.selectionStart : -1;
    const off = locked();
    layer.replaceChildren(...fields().flatMap(field => {
      if (field.hidden) return [];
      const text = field.value;
      const secrets = off ? [] : findSecrets(text).filter(({ start, end }) =>
        !kept.has(text.slice(start, end)) && !(caret(field) >= start && caret(field) <= end));
      const found = [
        ...secrets.map(range => ({ ...range, field, secret: text.slice(range.start, range.end) })),
        ...findMarks(text).map(range => ({ ...range, field, original: originals[count++] })),
      ].sort((a, b) => a.start - b.start);
      if (!found.length) return [];
      const mirror = document.createElement("div");
      mirror.className = "mirror";
      place(mirror, field);
      let at = 0;
      for (const item of found) {
        item.element = document.createElement(item.secret === undefined ? "b" : "i");
        item.element.textContent = text.slice(item.start, item.end);
        mirror.append(text.slice(at, item.start), item.element);
        at = item.end;
      }
      mirror.append(text.slice(at) + "\u200b"); // A last empty line has height too.
      marks.push(...found);
      return mirror;
    }));
    const focused = stops.contains(root.activeElement) || tip.contains(root.activeElement);
    if (!focused) hide();
    stops.replaceChildren(...marks.flatMap(item => {
      if (!choices(item).length) return [];
      const stop = action(item.secret === undefined ? "Removed text" : `Looks like a password or key: “${item.secret}”`, "", () => open(item, true));
      stop.className = "mark-stop";
      stop.onfocus = () => open(item);
      stop.onblur = leave;
      item.stop = stop;
      return stop;
    }), tip);
  }

  function place(mirror, field) {
    const style = getComputedStyle(field), outer = box.getBoundingClientRect(), inner = field.getBoundingClientRect();
    for (const name of ["font", "letterSpacing", "wordSpacing", "lineHeight", "padding", "borderWidth", "tabSize", "textAlign",
      "whiteSpace", "wordBreak", "overflowWrap", "direction"]) mirror.style[name] = style[name];
    Object.assign(mirror.style, {
      left: inner.left - outer.left + "px", top: inner.top - outer.top + "px", width: inner.width + "px", minHeight: inner.height + "px",
    });
  }

  /** Change part of a field as if the person had typed it, so Undo works. */
  function change(field, start, end, text) {
    field.focus({ preventScroll: true });
    field.setSelectionRange(start, end);
    if (!document.execCommand("insertText", false, text)) {
      field.setRangeText(text, start, end, "end");
      field.dispatchEvent(new Event("input", { bubbles: true }));
    }
    clearTimeout(pause);
    typing = false;
  }
  const indexOf = (field, start) => fields().slice(0, fields().indexOf(field))
    .reduce((sum, { value }) => sum + findMarks(value).length, findMarks(field.value.slice(0, start)).length);

  function choices(item) {
    if (locked()) return [];
    const { field, start, end, secret, original } = item;
    if (secret !== undefined) return [
      ["Remove", () => {
        change(field, start, end, removed);
        originals[indexOf(field, start)] = secret;
      }],
      ["Keep", () => {
        kept.add(secret);
        field.focus({ preventScroll: true });
      }],
    ];
    return original === undefined ? [] : [["Put back", () => change(field, start, end, original)]];
  }

  function hide() {
    clearTimeout(waiting);
    shown = undefined;
    if (tip.matches(":popover-open")) tip.hidePopover();
  }
  /** Give the pointer or focus time to reach the tip. */
  function leave() {
    clearTimeout(waiting);
    waiting = setTimeout(() => {
      if (!tip.matches(":hover") && !tip.contains(root.activeElement)) hide();
    }, 300);
  }
  function open(item, into = false) {
    clearTimeout(waiting);
    const list = choices(item);
    if (!list.length) return;
    if (shown !== item || !tip.matches(":popover-open")) {
      shown = item;
      tip.setAttribute("aria-label", item.secret === undefined ? "Removed text" : "Looks like a password or key");
      tip.replaceChildren(...list.map(([name, run]) => action(name, name, () => {
        hide();
        run();
        draw();
      })));
      if (!tip.matches(":popover-open")) tip.showPopover();
      const [first] = item.element.getClientRects();
      tip.style.left = Math.max(6, Math.min(first.left, innerWidth - tip.offsetWidth - 6)) + "px";
      tip.style.top = (first.top > tip.offsetHeight + 8 ? first.top - tip.offsetHeight - 4 : first.bottom + 6) + "px";
    }
    if (into) tip.firstChild.focus();
  }
  tip.onpointerleave = leave;
  tip.addEventListener("focusout", leave);
  tip.onkeydown = event => {
    if (event.key !== "Escape") return;
    event.preventDefault();
    event.stopPropagation();
    const { field } = shown;
    hide();
    field.focus();
  };

  const under = ({ clientX: x, clientY: y }, reach = 0) => marks.find(({ element }) => [...element.getClientRects()].some(rect =>
    x >= rect.left - reach && x <= rect.right + reach && y >= rect.top - reach && y <= rect.bottom + reach));
  box.addEventListener("pointermove", event => {
    if (event.pointerType !== "mouse" || event.buttons) return;
    const item = under(event);
    if (item === shown) {
      if (item) clearTimeout(waiting);
      return;
    }
    if (!item) return leave();
    clearTimeout(waiting);
    waiting = setTimeout(() => open(item), 200);
  });
  box.addEventListener("pointerleave", leave);
  box.addEventListener("click", event => {
    if (event.target.tagName !== "TEXTAREA") return;
    const item = under(event, event.pointerType === "mouse" ? 0 : 6);
    if (item) open(item);
    else hide();
    snap(event.target);
  });
  root.addEventListener("scroll", hide, { capture: true, passive: true });

  // Carets don't stop inside a bar, and Backspace takes all of it.
  function snap(field) {
    if (field.selectionStart !== field.selectionEnd) return;
    const at = field.selectionStart, bar = findMarks(field.value).find(({ start, end }) => at > start && at < end);
    if (bar) field.setSelectionRange(...Array(2).fill(at - bar.start < bar.end - at ? bar.start : bar.end));
  }
  box.addEventListener("keydown", event => {
    const field = event.target, { selectionStart: at, selectionEnd } = field;
    if (field.tagName !== "TEXTAREA" || at !== selectionEnd || event.isComposing) return;
    const back = ["Backspace", "ArrowLeft"].includes(event.key);
    if (!back && !["Delete", "ArrowRight"].includes(event.key)) return;
    const bar = findMarks(field.value).find(({ start, end }) => at === (back ? end : start));
    if (!bar || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
    if (event.key.startsWith("Arrow")) {
      event.preventDefault();
      field.setSelectionRange(...Array(2).fill(back ? bar.start : bar.end));
    } else field.setSelectionRange(bar.start, bar.end);
  });
  box.addEventListener("keyup", event => {
    if (event.target.tagName === "TEXTAREA" && /^(?:Arrow|Home|End|Page)/.test(event.key)) snap(event.target);
  });

  new ResizeObserver(() => draw()).observe(box);
  document.fonts?.addEventListener("loadingdone", draw);

  return {
    /** The person typed. A value isn’t worth a mark until they pause. */
    typed() {
      follow();
      typing = true;
      clearTimeout(pause);
      pause = setTimeout(() => {
        typing = false;
        draw();
      }, 700);
      draw();
    },
    /** Blocks came, went or changed places. */
    moved() {
      follow(moveMarks);
      draw();
    },
    draw,
    kept: value => kept.has(value),
    keep(value) {
      kept.add(value);
      draw();
    },
    /** Take a value out of every field. */
    remove(value) {
      for (const field of fields()) for (let start; (start = field.value.indexOf(value)) >= 0;) {
        field.setRangeText(removed, start, start + value.length, "end");
        follow();
        originals[indexOf(field, start)] = value;
      }
      draw();
    },
    /** Another draft is in the fields. */
    reset() {
      kept = new Set();
      seen = words();
      originals = Array(findMarks(seen).length).fill();
      draw();
    },
  };
}
