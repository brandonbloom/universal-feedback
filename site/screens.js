function preview(trigger, picture) {
  const dialog = document.createElement("dialog");
  dialog.className = "screen-viewer";
  dialog.setAttribute("aria-label", "Screenshot");
  dialog.innerHTML = `
    <div>
      <button type="button">Actual size</button>
      <button type="button" autofocus>Close</button>
    </div>
    <section tabindex="0" aria-label="Image"></section>`;
  const [size, close] = dialog.querySelectorAll("button");
  const frame = dialog.querySelector("section");
  frame.append(picture.cloneNode(true));
  const image = frame.querySelector("img");
  const updateSize = () => {
    size.hidden = image.naturalWidth <= frame.clientWidth && image.naturalHeight <= frame.clientHeight;
  };
  image.onload = updateSize;
  const observer = new ResizeObserver(updateSize);
  observer.observe(frame);
  size.onclick = () => {
    const actual = frame.classList.toggle("actual");
    size.textContent = actual ? "Fit to window" : "Actual size";
    frame.scrollTo(0, 0);
  };
  close.onclick = () => dialog.close();
  dialog.onclick = event => {
    if (event.target === dialog || event.target === frame) dialog.close();
  };
  dialog.onclose = () => {
    observer.disconnect();
    dialog.remove();
    trigger.focus({ preventScroll: true });
  };
  document.body.append(dialog);
  dialog.showModal();
}

for (const image of document.querySelectorAll(".copy picture > img.screen")) {
  const picture = image.parentElement;
  const trigger = document.createElement("button");
  trigger.type = "button";
  trigger.className = "screen-preview";
  trigger.setAttribute("aria-label", "Enlarge screenshot — " + image.alt);
  trigger.setAttribute("aria-haspopup", "dialog");
  trigger.onclick = () => preview(trigger, picture);
  picture.replaceWith(trigger);
  trigger.append(picture);
}
