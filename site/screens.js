function preview(trigger, picture) {
  const dialog = document.createElement("dialog");
  dialog.className = "screen-viewer";
  dialog.setAttribute("aria-label", "Screenshot");
  const close = document.createElement("button");
  close.type = "button";
  close.autofocus = true;
  close.setAttribute("aria-label", "Close screenshot — " + picture.querySelector("img").alt);
  close.append(picture.cloneNode(true));
  dialog.append(close);
  dialog.onclick = () => dialog.close();
  dialog.onclose = () => {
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
