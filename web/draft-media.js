import { isText } from "./draft.js";
import { icon } from "./icons.js";
import { mountMessage } from "./message-editor.js";
import { mountMarks } from "./message-marks.js";

/** Whether an attachment shows as a picture or video instead of a file. */
export const isMedia = ({ file }) =>
  /^(image\/(png|jpeg|webp|gif)|video\/(mp4|webm|quicktime))$/.test(file.type.split(";")[0]);

/** Create a quiet button. The label names it for assistive technology. */
export function action(label, caption, click) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "plain";
  if (label !== caption) button.setAttribute("aria-label", label);
  button.textContent = caption;
  button.onclick = click;
  return button;
}

/** Create a square button that shows only an icon. */
export function iconAction(label, name, click, size) {
  const button = action(label, "", click);
  button.classList.add("icon-button");
  button.title = label;
  button.innerHTML = icon(name, size);
  return button;
}

/** Open a popover beside its button, over the draft. */
export function bindPopover(trigger, popup, locked = () => false, end = false) {
  popup.popover = "auto";
  trigger.popoverTargetElement = popup;
  popup.addEventListener("beforetoggle", event => {
    if (event.newState !== "open") return;
    if (locked()) return event.preventDefault();
    requestAnimationFrame(() => {
      if (!popup.matches(":popover-open")) return;
      const box = trigger.getBoundingClientRect();
      const left = end ? box.right - popup.offsetWidth : box.left;
      popup.style.left = Math.max(6, Math.min(innerWidth - popup.offsetWidth - 6, left)) + "px";
      popup.style.top = Math.max(6, box.bottom + popup.offsetHeight < innerHeight
        ? box.bottom + 4 : box.top - popup.offsetHeight - 4) + "px";
    });
  });
}

/** Open a menu that closes once someone picks from it. */
export function bindMenu(trigger, menu, locked, end) {
  bindPopover(trigger, menu, locked, end);
  menu.addEventListener("click", event => {
    if (event.target.closest("button")) menu.hidePopover();
  });
}

/** Show the beginning of a text file. */
export function excerpt(file) {
  const pre = document.createElement("pre");
  pre.tabIndex = 0;
  pre.setAttribute("aria-label", "Preview of " + file.name);
  file.slice(0, 4096).text().then(
    t => pre.textContent = t + (file.size > 4096 ? "… (preview truncated)" : ""),
    () => pre.textContent = "Preview unavailable.");
  return pre;
}

const sheets = new Map();

/** Adopt styles once, without an inline style element, which a host's policy may forbid. */
export function adoptStyles(root, css) {
  if (!sheets.has(css)) {
    sheets.set(css, new CSSStyleSheet());
    sheets.get(css).replaceSync(css);
  }
  const sheet = sheets.get(css);
  if (!root.adoptedStyleSheets.includes(sheet)) root.adoptedStyleSheets = [...root.adoptedStyleSheets, sheet];
}

/**
 * Show a draft's pictures, videos and files, in the message and below it.
 * An item is an object with a file and optional notes, field and data, and
 * keepsLocation once the person decides about a photo. See prepareReport. To swap its file, set item.file, then call refresh(item).
 * @param {object} options
 * @param {HTMLElement} options.surface The draft. It gets the wide and moving classes.
 * @param {HTMLTextAreaElement} options.first The first message field.
 * @param {HTMLElement} options.shelves Container for the gallery and files.
 * @param {Function} options.changed Called after any edit to the message or files.
 * @param {Function} options.rendered Called after the draft is drawn again.
 * @param {Function} options.hold Runs an async edit with the draft locked. Takes
 * the edit and the text to show if it fails.
 * @param {Function} [options.locked] Whether edits are paused.
 * @param {Function} [options.readOnly] Whether the draft can only be inspected.
 * @param {Function} [options.detached] Called with an item after its removal.
 * @param {Function} [options.prepareField] Called with each message field.
 * @param {Function} [options.locationRule] Whether photos keep the place they were taken: always, ask or never.
 */
export function mountMedia({
  surface, first, shelves, changed, rendered = () => {}, hold,
  locked = () => false, readOnly = () => false, detached = () => {}, prepareField = () => {}, locationRule = () => "never",
}) {
  const root = surface.getRootNode();
  const overlay = root === document ? document.body : root;
  const files = [], urls = new Set(), located = new WeakMap(), cleaned = new WeakMap();
  shelves.id = "items";
  const story = document.createElement("div");
  story.id = "story";
  first.before(story);
  const marks = mountMarks(story.parentNode, { fields: () => editor.fields, locked: () => locked() || readOnly() });
  const editor = mountMessage(story, first, {
    show: item => mediaBlock(item, true), changed, prepareField, typed: marks.typed, moved: marks.moved,
  });
  adoptStyles(root, styles);

  // Most people don't expect a photo to say where it was taken.
  const mayHaveLocation = ({ type }) => /^(?:image|video)\//.test(type);
  /** Whether a file says where it was taken, once it has been read. The draft is drawn again then. */
  function saysWhere({ file }) {
    if (!mayHaveLocation(file)) return false;
    if (!located.has(file)) {
      located.set(file, undefined);
      import("./location.js").then(({ hasLocation }) => hasLocation(file)).catch(() => false).then(found => {
        located.set(file, found);
        if (found && files.some(item => item.file === file)) render();
      });
    }
    return Boolean(located.get(file));
  }
  const keepsLocation = item => item.keepsLocation ?? locationRule() === "always";

  function locationMark(item) {
    const keeps = keepsLocation(item), title = keeps ? "Location included" : "Location removed";
    const button = iconAction(title, "place", null, 14), popup = document.createElement("div");
    button.classList.add("location-mark");
    if (!keeps) button.replaceChildren(document.createElement("b"));
    popup.className = "tool-menu location";
    popup.append(title, action(keeps ? "Remove" : "Put back", keeps ? "Remove" : "Put back", () => {
      item.keepsLocation = !keeps;
      update();
    }));
    bindPopover(button, popup, locked);
    return [button, popup];
  }

  function release(item) {
    if (!item.element) return;
    URL.revokeObjectURL(item.element.src);
    urls.delete(item.element.src);
    delete item.element;
  }

  const api = {
    editor,
    marks,
    /** Files that say where they were taken, if the person still has to decide about that. */
    async undecided() {
      if (locationRule() !== "ask") return [];
      const { hasLocation } = await import("./location.js");
      const open = files.filter(item => item.keepsLocation === undefined && mayHaveLocation(item.file));
      const found = await Promise.all(open.map(({ file }) => hasLocation(file)));
      return open.filter((_, index) => found[index]);
    },
    /** The message and items as they leave this device, for prepareReport. The draft keeps its originals. */
    async outgoing() {
      const copies = new Map();
      for (const item of files) {
        if (!mayHaveLocation(item.file) || keepsLocation(item)) continue;
        const { hasLocation, withoutLocation } = await import("./location.js");
        if (!cleaned.has(item.file)) cleaned.set(item.file, await hasLocation(item.file) ? await withoutLocation(item.file) : item.file);
        copies.set(item.file, cleaned.get(item.file));
      }
      const swap = file => copies.get(file) ?? file;
      return {
        message: editor.blocks().map(block => block.file ? { file: swap(block.file) } : block),
        items: api.items.map(item => ({ ...item, file: swap(item.file) })),
      };
    },
    /** Every attached item, in the order it was added. */
    files,
    /** Every attached item, starting with the ones in the message. */
    get items() { return [...editor.items, ...files.filter(item => !editor.has(item))]; },
    /** Attach an item, in the message if it's a single picture or video. */
    add(item, place = true) {
      files.push(item);
      if (place && isMedia(item)) editor.insert(item);
    },
    detach(item) {
      files.splice(files.indexOf(item), 1);
      if (editor.has(item)) editor.remove(item);
      release(item);
      detached(item);
      update();
    },
    /** Replace the whole draft. Blocks are text and items from the list. */
    set(blocks, items) {
      files.forEach(release);
      files.splice(0, files.length, ...items);
      editor.set(blocks);
      marks.reset();
      api.render();
    },
    /** Show an item again after its file changed. */
    refresh(item) {
      release(item);
      update();
    },
    /** Draw the draft again without counting it as an edit. */
    render,
    /** Record an edit and draw the draft again. */
    update,
    /** The picture or video element for an item or offer. */
    picture: mediaElement,
    preview,
    /** Release previews once the draft is gone. */
    clear() {
      for (const url of urls) URL.revokeObjectURL(url);
      urls.clear();
    },
  };

  let moving, movingTo;
  const clearMark = () => {
    for (const marked of story.querySelectorAll(".before, .after")) marked.classList.remove("before", "after");
    movingTo = undefined;
  };
  const clearMove = () => {
    moving = undefined;
    clearMark();
    surface.classList.remove("moving");
  };
  surface.addEventListener("dragend", clearMove);
  story.addEventListener("dragover", event => {
    if (!moving) return;
    event.preventDefault();
    clearMark();
    const block = event.target.closest(".attachment, textarea");
    if (!block) return;
    const box = block.getBoundingClientRect();
    movingTo = { block, after: event.clientY > box.top + box.height / 2 };
    block.classList.add(movingTo.after ? "after" : "before");
  });
  shelves.addEventListener("dragover", event => {
    if (!moving) return;
    event.preventDefault();
    clearMark();
  });
  story.addEventListener("drop", event => {
    if (!moving || locked()) return;
    event.preventDefault();
    if (movingTo) editor.drop(moving, movingTo.block, movingTo.after);
    clearMove();
    update();
  });
  shelves.addEventListener("drop", event => {
    if (!moving || locked()) return;
    event.preventDefault();
    if (editor.has(moving)) editor.remove(moving);
    clearMove();
    update();
  });

  function preview(el, name) {
    const viewer = document.createElement("dialog");
    viewer.className = "lightbox";
    viewer.setAttribute("aria-label", name);
    viewer.innerHTML = '<header><strong></strong></header><div tabindex="0"></div>';
    viewer.querySelector("strong").textContent = name;
    viewer.querySelector("header").append(iconAction("Close preview", "close", () => viewer.close()));
    viewer.onclose = () => viewer.remove();
    if (el.tagName === "VIDEO") el.pause();
    viewer.querySelector("div").append(el.cloneNode());
    overlay.append(viewer);
    viewer.showModal();
  }

  // One element per file, so moving a video between places keeps its position.
  function mediaElement(item) {
    if (item.element) return item.element;
    const { file } = item;
    const el = document.createElement(file.type.startsWith("image") ? "img" : "video");
    if (el.tagName === "VIDEO") el.controls = true;
    else el.alt = file.name;
    el.setAttribute("aria-label", file.name);
    el.onload = fitWidth;
    el.src = URL.createObjectURL(file);
    urls.add(el.src);
    return item.element = el;
  }

  // Give a large placed picture more room.
  function fitWidth() {
    surface.classList.toggle("wide", editor.items.some(({ element }) =>
      element?.tagName === "IMG" && element.naturalWidth >= 700 &&
      element.naturalWidth > element.naturalHeight));
  }

  function mediaBlock(item, placed) {
    const { file } = item;
    const el = mediaElement(item);
    const block = document.createElement("div");
    block.className = placed ? "attachment placed" : "attachment";
    const enlarge = () => preview(el, file.name);
    if (el.tagName === "IMG") {
      const open = action("Enlarge " + file.name, "", enlarge);
      open.className = "thumbnail";
      open.append(el);
      block.append(open);
    } else block.append(el);
    if (!readOnly()) {
      if (saysWhere(item)) block.append(...locationMark(item));
      block.append(...mediaMenu(item, el, placed, enlarge));
    }
    if (!placed) block.append(caption(item));
    if (item.notes?.length) {
      const badge = document.createElement("span");
      badge.className = "comments";
      badge.textContent = item.notes.length + (item.notes.length === 1 ? " comment" : " comments");
      const notes = document.createElement("ol");
      for (const note of item.notes) {
        const li = document.createElement("li");
        li.textContent = (note.time ? [note.time.start, note.time.end].filter(Boolean).join(" – ") + " · " : "") + note.comment;
        notes.append(li);
      }
      block.append(badge, notes);
    }
    describe(item, block);
    return block;
  }

  function mediaMenu(item, el, placed, enlarge) {
    const { file } = item;
    const popup = document.createElement("div");
    popup.className = "tool-menu";
    const handle = item.handle = iconAction("Actions for " + file.name, "more", null);
    handle.classList.add("handle");
    handle.title = "Actions · Drag to move";
    handle.draggable = true;
    handle.ondragstart = event => {
      event.dataTransfer.setData("application/x-ufb-move", "");
      event.dataTransfer.effectAllowed = "move";
      moving = item;
      // Changing the page during dragstart cancels the drag in Chromium.
      requestAnimationFrame(() => { if (moving) surface.classList.add("moving"); });
    };
    const edit = async () => {
      await hold(annotate, "Couldn’t open annotations. Your draft is unchanged.");
      item.handle.focus();
    };
    const annotate = async () => {
      const { editMedia } = await import("./media-editor.js");
      if (!surface.isConnected) return;
      const notes = await editMedia(overlay, el, file.name, item.notes || []);
      if (!notes) return;
      item.notes = notes;
      update();
    };
    // The covered copy replaces the original everywhere the draft could offer it.
    const cover = async () => {
      await hold(maskPicture, "Couldn’t open this picture to cover details. Your draft is unchanged.");
      item.handle.focus();
    };
    const maskPicture = async () => {
      const { coverDetails } = await import("./mask-editor.js");
      if (!surface.isConnected) return;
      const covered = await coverDetails(overlay, item.file);
      if (!covered) return;
      item.file = covered;
      if (item.suggestion) {
        release(item.suggestion);
        item.suggestion.file = covered;
      }
      api.refresh(item);
    };
    const change = (caption, run) => action(caption, caption, () => {
      run();
      update();
      item.handle.focus();
    });
    popup.append(action("Annotate", "Annotate…", edit), action("Preview", "Preview…", enlarge));
    if (/^image\/(png|jpeg|webp)/.test(file.type))
      popup.append(action("Cover details", "Cover details…", cover));
    if (placed) {
      const up = change("Move up", () => editor.move(item, -1));
      const down = change("Move down", () => editor.move(item, 1));
      popup.addEventListener("beforetoggle", () => {
        up.disabled = !editor.canMove(item, -1);
        down.disabled = !editor.canMove(item, 1);
      });
      popup.append(up, down, change("Move to gallery", () => editor.remove(item)),
        action("Remove " + file.name, "Remove", () => {
          api.detach(item);
          editor.focus();
        }));
    } else popup.append(change("Put in message", () => editor.insert(item)));
    bindMenu(handle, popup, locked, true);
    return [handle, popup];
  }

  function describe({ field }, block) {
    if (!field) return;
    const metadata = document.createElement("small");
    metadata.textContent = "For " + field;
    block.append(metadata);
  }

  function caption(item) {
    const { file } = item;
    const row = document.createElement("div");
    row.className = "line";
    const label = document.createElement("bdi");
    label.textContent = file.name;
    const size = document.createElement("small");
    const unit = file.size >= 1e6 ? 2 : file.size >= 1000 ? 1 : 0;
    size.textContent = (file.size / 1000 ** unit).toLocaleString(undefined,
      { maximumFractionDigits: 1 }) + [" B", " KB", " MB"][unit];
    size.title = file.size.toLocaleString() + " B";
    row.append(label, size);
    if (!readOnly()) row.append(iconAction("Remove " + file.name, "close", () => api.detach(item), 14));
    return row;
  }

  function fileBlock(item) {
    const { file } = item;
    const block = document.createElement("div");
    block.className = "attachment";
    const row = caption(item);
    row.insertAdjacentHTML("afterbegin", icon("file"));
    if (!readOnly() && saysWhere(item)) row.lastChild.before(...locationMark(item));
    block.append(row);
    if (isText(file.type)) block.append(excerpt(file));
    describe(item, block);
    return block;
  }

  function update() {
    changed();
    render();
  }

  function render() {
    const collapsed = new Set([...shelves.querySelectorAll("details:not([open])")].map(section => section.id));
    shelves.replaceChildren();
    editor.refresh();
    const fixed = readOnly();
    for (const field of story.querySelectorAll("textarea")) {
      field.readOnly = fixed;
      field.hidden = fixed && !field.value.trim();
    }
    fitWidth();
    const loose = files.filter(item => !editor.has(item));
    const gallery = document.createElement("div");
    gallery.className = "gallery";
    gallery.append(...loose.filter(isMedia).map(item => mediaBlock(item, false)));
    const others = loose.filter(item => !isMedia(item)).map(fileBlock);
    for (const [title, contents, count] of [
      ["Media", [gallery], gallery.childElementCount], ["Files", others, others.length],
    ]) {
      if (!count) continue;
      const section = document.createElement("details");
      section.id = "shelf-" + title.toLowerCase();
      section.open = !collapsed.has(section.id);
      const summary = document.createElement("summary");
      summary.textContent = title + " · " + count;
      section.append(summary, ...contents);
      shelves.append(section);
    }
    rendered();
  }
  return api;
}

const styles = `
  .icon{flex:none;display:block}
  .icon-button{min-width:36px;min-height:36px;padding:0;border-radius:8px;color:var(--muted)}
  .icon-button:hover:enabled{color:var(--ink)}
  summary{display:flex;align-items:center;gap:6px;list-style:none}
  summary::-webkit-details-marker{display:none}
  summary::before{content:"";flex:none;width:5px;height:5px;margin:0 3px 0 2px;border:solid currentColor;border-width:0 1.5px 1.5px 0;transform:rotate(-45deg);transition:transform .15s}
  details[open]>summary::before{transform:rotate(45deg)}
  @media(prefers-reduced-motion:reduce){summary::before{transition:none}}

  #story{padding:8px 0;display:flow-root}
  #message-box #story textarea{font-size:16px;line-height:1.5;min-height:0;padding:6px 0;border-radius:0;resize:none;field-sizing:content;background:transparent}
  #message-box #message{min-height:66px}
  #message-box #message:not(:last-child){min-height:0}
  #story .continuation::placeholder{color:var(--muted)}

  .attachment{position:relative;min-width:0}
  .placed{margin:6px 0;width:fit-content;min-width:96px;min-height:44px;max-width:100%}
  .placed :is(img,video){max-height:min(64dvh,560px)}
  .placed .thumbnail{border-radius:9px;box-shadow:0 0 0 1px var(--edge)}
  .attachment ol{margin:6px 0;padding-left:22px;font-size:13px}
  .attachment.before{box-shadow:0 -3px var(--brand)}.attachment.after{box-shadow:0 3px var(--brand)}
  #story textarea.before{box-shadow:inset 0 3px var(--brand)}#story textarea.after{box-shadow:inset 0 -3px var(--brand)}
  :where(.attachment,.lightbox,.media-editor) :is(img,video){display:block;max-width:100%;max-height:min(46dvh,420px);border-radius:9px}
  .thumbnail{cursor:zoom-in;padding:0;background:transparent;min-width:0;max-width:100%}
  .handle{position:absolute;top:8px;right:8px;cursor:grab;min-width:34px;min-height:28px;border-radius:14px;color:var(--ink);background:var(--paper);box-shadow:0 0 0 1px var(--edge),0 1px 4px #0002}
  .handle:hover:enabled{background:var(--tint)}
  .moving #items,.moving #story{outline:1px dashed var(--muted);outline-offset:3px;border-radius:9px}
  .moving #items:empty{display:block;padding:14px;text-align:center;color:var(--muted)}
  .moving #items:empty::after{content:"Drop here to move it below the message"}

  #items>details,#items>div{border-top:1px solid var(--edge)}
  #items{font-size:14px}
  #items>details,#items>div{padding:6px 0 10px}
  #items summary{padding:6px 0;font-size:13px;color:var(--muted)}
  #items .line{margin-top:0;justify-content:space-between;font-size:14px;gap:8px;flex-wrap:nowrap}
  #items .line>.icon{color:var(--muted)}
  #items .attachment bdi{flex:1;min-width:0}
  #items .attachment small{flex:none;margin:0;font-size:12px}
  .gallery{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(200px,100%),1fr));gap:12px;padding-top:4px}
  .gallery .thumbnail{display:block;width:100%}
  .gallery .thumbnail,.gallery video{width:100%;aspect-ratio:16/10;background:var(--soft);border:1px solid var(--edge);border-radius:9px;overflow:hidden}
  .gallery img{width:100%;height:100%;max-height:none;object-fit:contain;border-radius:0}
  .location-mark{min-width:26px;min-height:20px;border-radius:6px;background:#101a28da!important;color:white!important}
  .location-mark b{width:16px;height:6px;border-radius:2px;background:white}
  .attachment>.location-mark{position:absolute;top:8px;left:8px;z-index:1}
  .attachment>.location-mark::after{content:"";position:absolute;inset:-8px}
  .location-mark~.comments{left:42px}
  .tool-menu.location:popover-open{display:flex;align-items:center;gap:4px;padding-left:12px;font-size:13px}
  .comments{position:absolute;top:8px;left:8px;background:#101a28da;color:white;font-size:12px;border-radius:6px;padding:3px 8px;pointer-events:none}
  #items pre{white-space:pre-wrap;max-height:115px;overflow:auto;font-size:12px;line-height:1.5;margin:0 0 10px 26px;padding:8px 10px;border-radius:8px;background:var(--soft);color:var(--muted)}

  .lightbox{width:96vw;max-height:96dvh}
  .lightbox div{overflow:auto;max-height:74dvh}
  .lightbox img{max-width:none;max-height:none}
  .lightbox video{width:100%;max-height:74dvh}
  .media-editor{width:min(800px,96vw)}
  :is(.lightbox,.media-editor){padding:12px 20px 16px}
  :is(.lightbox,.media-editor) header{margin:0 -8px 8px 0}
  .media-editor .stage{position:relative;width:fit-content;margin:10px auto}
  .media-editor .stage :is(img,video){box-shadow:0 0 0 1px var(--edge)}
  .media-editor footer{justify-content:flex-end;margin-top:12px}
  .media-editor ol{padding-left:22px}
  .media-editor img{cursor:crosshair}
  .stage button{position:absolute;transform:translate(-50%,-50%);border-radius:50%;padding:0;min-width:30px;min-height:30px;background:var(--brand);color:var(--on-brand)}
  .media-editor textarea{width:calc(100% - 50px);margin-right:6px;vertical-align:middle;resize:none;field-sizing:content}
  .media-editor li{margin-top:8px}
  .tool-menu{position:fixed;inset:auto;margin:0;background:var(--paper);color:var(--ink);box-shadow:0 8px 28px #0003;border:1px solid var(--edge);border-radius:12px;padding:5px;max-height:65dvh;overflow:auto}
  .tool-menu:popover-open{display:grid}
  .tool-menu button{justify-content:start;min-height:34px;padding:6px 12px;border-radius:7px;font-weight:400;color:var(--ink);background:none}
  @media(pointer:coarse){.tool-menu button{min-height:44px}.icon-button{min-width:42px;min-height:42px}.handle{min-height:34px}}
  .tool-menu button:hover:enabled{background:var(--tint)}
`;
