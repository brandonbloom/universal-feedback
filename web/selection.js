// The browser serializes this function into the active tab's isolated world.
// Do not close over popup data or read form values, the clipboard or markup.
export function selectedPageText() {
  const selection = window.getSelection();
  if (!selection || selection.isCollapsed || selection.rangeCount !== 1) return;
  const privateArea = "input, textarea, select, iframe, [data-ufb-private], [contenteditable], [role=textbox], [hidden], [aria-hidden=true]";
  if (document.activeElement?.closest(privateArea)) return;
  const range = selection.getRangeAt(0);
  const node = range.commonAncestorContainer;
  const container = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
  if (!container || container.closest(privateArea) || container.getRootNode() !== document) return;
  for (const child of container.querySelectorAll(privateArea)) {
    if (range.intersectsNode(child)) return;
  }
  if (!range.getClientRects().length) return;
  const text = selection.toString();
  if (text.length <= 16384 && text.trim()) return text;
}
