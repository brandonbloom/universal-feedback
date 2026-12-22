import { maskScreenshot } from "./extension.js";

// Cover parts of a picture with black boxes. The boxes stay movable until
// Done, which writes a new picture. The new file never holds what was covered.
export async function coverDetails(root, file) {
  const source = document.createElement("img");
  source.src = URL.createObjectURL(file);
  try {
    await source.decode();
  } catch {
    URL.revokeObjectURL(source.src);
    throw Error("This picture can’t be edited.");
  }
  const panel = document.createElement("dialog");
  panel.className = "media-editor";
  panel.setAttribute("aria-label", "Cover details in " + file.name);
  panel.innerHTML = `
    <header><strong>Cover private details</strong><button type="button" class="plain">Cancel</button></header>
    <small>Drag across anything you don’t want to share.</small>
    <div class="stage"></div>
    <div class="line"><button type="button">Add a box</button><button type="button">Undo</button></div>
    <small role="status"></small>
    <footer><button type="button" class="send">Done</button></footer>`;
  const find = selector => panel.querySelector(selector);
  const stage = find(".stage");
  source.alt = file.name;
  source.draggable = false;
  source.style.touchAction = "none";
  stage.append(source);
  const [add, undo] = panel.querySelectorAll(".line button");
  const done = find("footer button"), status = find("[role=status]");
  const boxes = [];
  const clamp = value => Math.max(0, Math.min(1, value));
  function draw(box) {
    box.element.style.inset =
      `${box.top * 100}% ${(1 - box.right) * 100}% ${(1 - box.bottom) * 100}% ${box.left * 100}%`;
  }
  function sync() { undo.disabled = done.disabled = !boxes.length; }
  function remove(box) {
    boxes.splice(boxes.indexOf(box), 1);
    box.element.remove();
    sync();
    add.focus();
  }
  function insert(bounds) {
    const element = document.createElement("div");
    const box = { ...bounds, element };
    element.className = "cover";
    element.style.cssText = "position:absolute;background:#000;touch-action:none";
    element.tabIndex = 0;
    element.setAttribute("role", "group");
    element.setAttribute("aria-label", "Box " + (boxes.length + 1) +
      ". Arrow keys move it. Shift and arrow keys resize it. Delete removes it.");
    element.onkeydown = event => {
      if (["Delete", "Backspace"].includes(event.key)) {
        event.preventDefault();
        return remove(box);
      }
      const step = { ArrowLeft: [-.02, 0], ArrowRight: [.02, 0], ArrowUp: [0, -.02], ArrowDown: [0, .02] }[event.key];
      if (!step) return;
      event.preventDefault();
      if (event.shiftKey) {
        box.right = Math.max(box.left + .01, clamp(box.right + step[0]));
        box.bottom = Math.max(box.top + .01, clamp(box.bottom + step[1]));
      } else {
        const x = Math.max(-box.left, Math.min(1 - box.right, step[0]));
        const y = Math.max(-box.top, Math.min(1 - box.bottom, step[1]));
        box.left += x;
        box.right += x;
        box.top += y;
        box.bottom += y;
      }
      draw(box);
    };
    boxes.push(box);
    stage.append(element);
    draw(box);
    sync();
    return box;
  }
  add.onclick = () => insert({ left: .35, right: .65, top: .4, bottom: .6 }).element.focus();
  undo.onclick = () => remove(boxes.at(-1));

  let drag;
  const point = event => {
    const rect = stage.getBoundingClientRect();
    return { x: clamp((event.clientX - rect.left) / rect.width), y: clamp((event.clientY - rect.top) / rect.height) };
  };
  stage.onpointerdown = event => {
    if (drag || !event.isPrimary || event.button !== 0) return;
    const { x, y } = point(event);
    stage.setPointerCapture(event.pointerId);
    drag = { x, y, id: event.pointerId };
  };
  stage.onpointermove = event => {
    if (event.pointerId !== drag?.id) return;
    const { x, y } = point(event);
    const bounds = { left: Math.min(x, drag.x), right: Math.max(x, drag.x),
      top: Math.min(y, drag.y), bottom: Math.max(y, drag.y) };
    if (bounds.left === bounds.right || bounds.top === bounds.bottom) return;
    drag.box ??= insert(bounds);
    Object.assign(drag.box, bounds);
    draw(drag.box);
  };
  stage.onpointerup = stage.onpointercancel = event => {
    if (event.pointerId === drag?.id) drag = undefined;
  };

  let result = null;
  find("header button").onclick = () => panel.close();
  done.onclick = async () => {
    done.disabled = true;
    const canvas = document.createElement("canvas");
    canvas.width = source.naturalWidth;
    canvas.height = source.naturalHeight;
    canvas.getContext("2d").drawImage(source, 0, 0);
    for (const box of boxes) maskScreenshot(canvas, box);
    const png = await new Promise(resolve => canvas.toBlob(resolve, "image/png"));
    if (!png) {
      status.textContent = "Couldn’t cover this picture. Leave it out, or try again.";
      done.disabled = false;
      return;
    }
    result = new File([png], file.name.replace(/\.[^.]*$/, "") + ".png", { type: "image/png" });
    panel.close();
  };
  sync();
  root.append(panel);
  return new Promise(resolve => {
    panel.onclose = () => {
      URL.revokeObjectURL(source.src);
      panel.remove();
      resolve(result);
    };
    panel.showModal();
  });
}
