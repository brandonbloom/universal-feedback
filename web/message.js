/** @module message */

/** The line that ends an email. */
export const credit = "Sent with UFB: https://ufb.brandonbloom.name/";

const fence = /^ {0,3}(`{3,}|~{3,})/;
const reference = /^!?\[((?:\\.|[^\\\[\]])*)\]\((?:<([^<>]*)>|([^\s<>()]+))\)[ \t]*$/;

/**
 * Write a run of text and files as one Markdown message.
 * Each file becomes a paragraph of its own, so the order survives in the text.
 * @param {(string|{file: File})[]} blocks Text and files in reading order.
 * @param {Function} place Returns the paragraph that stands for a File.
 * @returns {string} The message, or an empty string if nobody wrote any text.
 */
export function joinMessage(blocks, place) {
  const parts = blocks.map(block => typeof block === "string"
    ? block.replace(/^(?:[^\S\n]*\n)+|\s+$/g, "") : block);
  if (!parts.some(part => typeof part === "string" && part)) return "";
  return parts.filter(Boolean)
    .map(part => typeof part === "string" ? part : place(part.file)).join("\n\n").trim();
}

/**
 * Split a message into text and the files placed between its paragraphs.
 * Anything that doesn't match a listed file, repeats one or sits in a code
 * block stays text. Never fetch a target.
 * @param {string} message Markdown message.
 * @param {string[]} files Paths in the report, such as attachments/photo.png.
 * @returns {object[]} Blocks with either text or a file path and its label.
 */
export function splitMessage(message, files) {
  const remaining = new Set(files);
  const lines = message.replace(/\r\n?/g, "\n").split("\n");
  const blocks = [];
  let text = [], open;
  function flush() {
    const value = text.join("\n").replace(/^(?:[^\S\n]*\n)+|\s+$/g, "");
    if (value) blocks.push({ text: value });
    text = [];
  }
  lines.forEach((line, i) => {
    const mark = line.match(fence)?.[1];
    if (open) {
      if (mark && mark[0] === open[0] && mark.length >= open.length && !line.trim().slice(mark.length))
        open = undefined;
    } else if (mark) open = mark;
    else if (!lines[i - 1]?.trim() && !lines[i + 1]?.trim()) {
      const match = line.match(reference);
      let file;
      try {
        file = match && decodeURIComponent(match[2] ?? match[3]);
      } catch { /* A stray percent sign is text. */ }
      if (file && remaining.delete(file)) {
        flush();
        blocks.push({ file, label: match[1].replace(/\\(.)/g, "$1") });
        return;
      }
    }
    text.push(line);
  });
  flush();
  return blocks;
}

/** Write a message for a place that can't show files, such as an email. */
export function plainText(message, files) {
  return splitMessage(message, files)
    .map(({ text, file }) => text ?? `[${file.split("/").at(-1)}]`).join("\n\n");
}
