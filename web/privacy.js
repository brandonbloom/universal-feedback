/** @module privacy */

/**
 * Replace a whole identifier in the message and UTF-8 text files locally.
 * Reject unsupported files so a partially scrubbed draft cannot look complete.
 * @param {object} draft Editable message and file descriptors.
 * @param {string} identifier Exact, case-sensitive text to replace.
 * @returns {Promise<object>} A replacement draft and count, without app context.
 */
export async function scrub({ message, files }, identifier) {
  if (!identifier.trim()) throw Error("Enter an identifier to remove.");
  const literal = identifier.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const word = "[\\p{L}\\p{N}\\p{M}_]";
  const pattern = new RegExp("(?<!" + word + ")" + literal + "(?!" + word + ")", "gu");
  let count = 0;
  const replace = (text) => text.replace(pattern, () => {
    count++;
    return "[removed]";
  });
  const next = [];
  for (const item of files) {
    const { file } = item;
    if (!/^(text\/[^;]+|application\/(?:json|[^;]+\+json))(;|$)/i.test(file.type) ||
        file.size > 4 * 1024 ** 2)
      throw Error("Remove binary files and files over 4 MiB before scrubbing.");
    let text;
    try {
      text = new TextDecoder("utf-8", { fatal: true }).decode(await file.arrayBuffer());
      if (text.includes("\0")) throw Error();
    } catch {
      throw Error("Remove files that are not UTF-8 text before scrubbing.");
    }
    const name = replace(file.name);
    const body = replace(text);
    // An edited JSON payload may no longer satisfy its collector schema.
    next.push(body === text && name === file.name ? item : {
      file: new File([body], name, { type: "text/plain" }),
      profile: "file",
    });
  }
  return { message: replace(message), files: next, count };
}
