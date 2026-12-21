/** @module privacy */

import { validateSubject } from "./client.js";

const limit = 4 * 1024 ** 2;

/**
 * Determine whether a media type is eligible for local text review.
 * @param {string} type File media type.
 * @returns {boolean} True for text and JSON, pending UTF-8 and size checks.
 */
export function isText(type) {
  return /^(text\/[^;]+|application\/(?:json|[^;]+\+json))(;|$)/i.test(type);
}

/**
 * Prepare a separate editable copy for review. No network, hashing or mutation.
 * Match literally and case-sensitively. Letters, marks, numbers and underscore
 * on either side prevent a match. No normalization or JSON unescaping.
 * @param {object} draft Input to compose, before hashing.
 * @param {string} [draft.subject] Editable subject, up to 120 characters.
 * @param {"generated"} [draft.subjectSource] Only for unedited generated subjects.
 * @param {string} [draft.message] Note.
 * @param {object[]} [draft.files] File descriptors in display order.
 * @param {string} identifier Whole identifier of up to 128 UTF-16 code units.
 * @returns {Promise<object>} Subject, message, files, total count, subjectCount, messageCount and
 * per-file changes (nameCount, bodyCount, excerpt and metadataRemoved).
 * App, reporting app and version, component, trace and file sources are omitted.
 * Pass the reviewed result
 * directly to compose to generate fresh IDs and digests.
 * @throws {Error} Rejects the entire operation for unsupported or unreadable files.
 */
export async function scrub({ message = "", subject, subjectSource, files = [] }, identifier) {
  if (!identifier.trim() || identifier.length > 128)
    throw Error("Enter an identifier of up to 128 characters.");
  if (files.length > 16) throw Error("Choose up to 16 files.");
  const literal = identifier.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const word = "[\\p{L}\\p{N}\\p{M}_]";
  const pattern = new RegExp(
    "(?<!" + word + ")" + literal + "(?!" + word + ")",
    "gu",
  );
  const replacement =
    identifier === "removed" || identifier === "[removed]"
      ? "[hidden]"
      : "[removed]";
  function replace(text, max) {
    let count = 0,
      first;
    const value = text.replace(pattern, (_, offset) => {
      first ??= offset;
      count++;
      if (
        text.length + count * (replacement.length - identifier.length) > max &&
        replacement.length >= identifier.length
      )
        throw Error(
          "Replacement would exceed the size limit. Shorten the note or remove the file.",
        );
      return replacement;
    });
    if (value.length > max)
      throw Error("Shorten the note or filename before scrubbing.");
    const start = Math.max(0, (first ?? 0) - 80);
    const excerpt =
      (start ? "…" : "") +
      value.slice(start, start + 240) +
      (value.length > start + 240 ? "…" : "");
    return { value, count, excerpt };
  }

  const note = replace(message, 16384);
  const heading = replace(subject ?? "", 240);
  const metadata = {
    subject: subject === undefined ? undefined : heading.value,
    subjectSource: heading.count ? undefined : subjectSource,
  };
  validateSubject(metadata);
  let count = note.count + heading.count;
  const next = [],
    changes = [];
  for (const { file, profile = "file", source } of files) {
    if (!isText(file.type) || file.size > limit)
      throw Error("Remove binary files and files over 4 MiB before scrubbing.");
    let text;
    try {
      text = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(
        await file.arrayBuffer(),
      );
      if (text.includes("\0")) throw Error();
    } catch {
      throw Error("Remove files that are not UTF-8 text before scrubbing.");
    }
    const name = replace(file.name, 128);
    const body = replace(text, limit);
    count += name.count + body.count;
    // Do not claim a collector schema for edited evidence or retain a
    // reporter's identifier in a custom profile or media type.
    const plain = Boolean(
      name.count ||
      body.count ||
      profile.match(pattern) ||
      file.type.match(pattern),
    );
    const copy = plain
      ? new File([body.value], name.value, { type: "text/plain" })
      : file;
    if (copy.size > limit) throw Error("Replacement would exceed 4 MiB.");
    next.push({ file: copy, profile: plain ? "file" : profile });
    changes.push({
      nameCount: name.count,
      bodyCount: body.count,
      excerpt: body.excerpt,
      metadataRemoved: source != null || plain,
    });
  }
  return {
    message: note.value,
    ...metadata,
    subjectCount: heading.count,
    files: next,
    count,
    messageCount: note.count,
    changes,
  };
}
