import { icon } from "./icons.js";
// A detached draft keeps edits and removals reversible until Done.
export function editMedia(root, media, name, initial) {
  const entries = structuredClone(initial);
  const video = media.tagName === "VIDEO";
  const panel = document.createElement("dialog");
  panel.className = "media-editor";
  panel.setAttribute("aria-label", "Annotate " + name);
  panel.innerHTML = `
    <header><strong></strong><button type="button" class="plain">Cancel</button></header>
    <div class="stage"></div>
    <div class="line tools"><button type="button"></button><button type="button">Start range</button></div>
    <div role="status"></div><ol></ol>
    <footer><button type="button" class="send">Done</button></footer>`;
  const find = selector => panel.querySelector(selector);
  find("strong").textContent = name;
  find("header button").onclick = () => panel.close();
  const stage = find(".stage");
  const view = media.cloneNode();
  stage.append(view);
  const [add, range] = panel.querySelectorAll(".tools button");
  const message = find("[role=status]");
  const list = find("ol");
  let start;
  function draw() {
    list.replaceChildren();
    for (const pin of stage.querySelectorAll("button")) pin.remove();
    entries.forEach((entry, i) => {
      const row = document.createElement("li");
      const note = document.createElement("textarea");
      note.rows = 2;
      note.maxLength = 4096;
      note.setAttribute("aria-label", "Comment " + (i + 1));
      note.value = entry.comment;
      note.oninput = () => { entry.comment = note.value; };
      if (entry.time) {
        const jump = document.createElement("button");
        jump.type = "button";
        jump.textContent = [entry.time.start, entry.time.end].filter(Boolean).join(" – ");
        jump.onclick = () => {
          view.pause();
          view.currentTime = parseFloat(entry.time.start);
        };
        row.append(jump);
      } else {
        const pin = document.createElement("button");
        pin.type = "button";
        pin.textContent = i + 1;
        pin.style.left = entry.region.x * 100 + "%";
        pin.style.top = entry.region.y * 100 + "%";
        pin.onclick = () => note.focus();
        stage.append(pin);
      }
      const remove = document.createElement("button");
      remove.type = "button";
      remove.className = "plain";
      remove.className = "plain icon-button";
      remove.innerHTML = icon("close", 14);
      remove.setAttribute("aria-label", "Remove comment " + (i + 1));
      remove.onclick = () => {
        entries.splice(i, 1);
        draw();
        add.focus();
      };
      row.append(note, remove);
      list.append(row);
    });
  }
  function insert(target) {
    entries.push({ ...target, comment: "" });
    message.textContent = "";
    draw();
    list.lastChild.querySelector("textarea").focus();
  }
  range.hidden = !video;
  if (video) {
    media.pause();
    range.disabled = add.disabled = true;
    view.onloadedmetadata = () => {
      view.currentTime = media.currentTime;
      range.disabled = add.disabled = false;
    };
    view.onerror = () => { message.textContent = "Video preview unavailable."; };
    add.textContent = "Comment here";
    const now = () => Math.floor(view.currentTime * 1000) / 1000;
    add.onclick = () => {
      view.pause();
      if (start === undefined) insert({ time: { start: now() + "s" } });
      else resetRange();
    };
    function resetRange() {
      start = undefined;
      range.textContent = "Start range";
      add.textContent = "Comment here";
      message.textContent = "";
    }
    range.onclick = () => {
      view.pause();
      if (start === undefined) {
        start = now();
        range.textContent = "End range";
        add.textContent = "Cancel range";
        message.textContent = "From " + start + "s · Choose a later frame.";
      } else if (now() > start) {
        insert({ time: { start: start + "s", end: now() + "s" } });
        resetRange();
      } else message.textContent = "Choose a frame after " + start + "s.";
    };
  } else {
    add.textContent = "Add center pin";
    add.onclick = () => insert({ region: { x: .5, y: .5 } });
    view.onclick = event => {
      const rect = view.getBoundingClientRect();
      const fraction = value => Math.max(0, Math.min(.999999, value));
      insert({ region: {
        x: fraction((event.clientX - rect.left) / rect.width),
        y: fraction((event.clientY - rect.top) / rect.height),
      } });
    };
  }
  find("footer button").onclick = () => {
    if (start !== undefined) {
      message.textContent = "Finish or cancel the range.";
      range.focus();
      return;
    }
    const blank = entries.findIndex(entry => !entry.comment.trim());
    if (blank >= 0) {
      message.textContent = "Write or remove the empty comment.";
      list.children[blank].querySelector("textarea").focus();
      return;
    }
    panel.close("save");
  };
  draw();
  root.append(panel);
  return new Promise(resolve => {
    panel.onclose = () => {
      if (video) view.pause();
      panel.remove();
      resolve(panel.returnValue === "save" ? entries : null);
    };
    panel.showModal();
  });
}
