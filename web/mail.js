/** @module mail */
import { credit, plainText } from "./message.js";

const mailbox = /^(?=.{1,64}@)[A-Za-z0-9_+-]+(?:\.[A-Za-z0-9_+-]+)*@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$/;
const commentsPath = "data/annotations.json";

/** Mail services often refuse more than this. */
export const mailBytes = 20 * 1000 ** 2;

/** Require one ASCII mailbox with no display name or header syntax. */
export function validateMailbox(email) {
  if (typeof email !== "string" || email.length > 254 || !mailbox.test(email))
    throw Error("Enter an email address, such as sam@example.org.");
  return email;
}

/**
 * Write a report as an ordinary email. Whoever gets it needs nothing from UFB.
 * @param {object} report From writeReport or readReport.
 * @param {object} [options]
 * @param {string} [options.signature] Ends the email. It says that UFB sent it unless you pass other words, or none.
 * @returns {Promise<object>} The subject and text.
 */
export async function emailText(report, { signature = credit } = {}) {
  const { subject, ufb, id, files, via, ...details } = report.fields;
  const message = plainText(report.message, [...report.files.keys()]).trim();
  const lines = Object.entries(details).map(([name, value]) => {
    const label = name.replace(/([a-z0-9])([A-Z])/g, "$1 $2").replace(/[-_]+/g, " ").toLowerCase();
    return (label === "url" ? "URL" : label === "os" ? "OS" : label[0].toUpperCase() + label.slice(1)) +
      ": " + (typeof value === "string" ? value : JSON.stringify(value));
  });
  const comments = report.files.has(commentsPath)
    ? JSON.parse(await report.files.get(commentsPath).text()).comments.map(commentText) : [];
  const opening = message.split("\n").find(line => line.trim() && !line.startsWith("[")) ?? "Feedback";
  const heading = typeof subject === "string" ? subject
    : opening.length > 70 ? opening.slice(0, 70).toWellFormed().replace(/\s+\S*$/, "") + "…" : opening;
  return {
    subject: heading.replace(/[\p{Cc}\p{Cs}\u2028\u2029]+/gu, " ").trim(),
    text: [message, comments.join("\n"), lines.join("\n"), signature.trim()].filter(Boolean).join("\n\n") + "\n",
  };
}

// Comments on files read as text, so nobody needs to open a JSON file.
function commentText({ comment, file, region, time, page }) {
  const place = [];
  if (file) place.push(file.split("/").at(-1));
  else if (page) place.push(page.quote ? `“${page.quote}”` : page.url ?? "On the page");
  if (region) {
    const x = region.x + (region.width ?? 0) / 2, y = region.y + (region.height ?? 0) / 2;
    const third = (n, names) => names[Math.min(2, Math.floor(n * 3))];
    const spot = [third(y, ["top", "", "bottom"]), third(x, ["left", "", "right"])].filter(Boolean).join(" ");
    place.push("near the " + (spot || "middle"));
  }
  if (time) place.push(time.end ? `from ${time.start} to ${time.end}` : "at " + time.start);
  return place.join(", ") + ": " + comment;
}

/** The files someone would attach by hand, with their names. */
export function attached(report) {
  return [...report.files].filter(([path]) => path !== commentsPath)
    .map(([path, file]) => ({ name: path.split("/").at(-1), file }));
}

const encoder = new TextEncoder();
function base64(bytes) {
  let text = "";
  for (let i = 0; i < bytes.length; i += 8192)
    text += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(text);
}

// Keep each encoded word under 75 characters without splitting UTF-8 sequences.
function encodeSubject(subject) {
  const words = [];
  let chunk = "";
  for (const char of subject) {
    if (encoder.encode(chunk + char).length > 42) {
      words.push(chunk);
      chunk = "";
    }
    chunk += char;
  }
  words.push(chunk);
  return words.map(word => "=?UTF-8?B?" + base64(encoder.encode(word)) + "?=").join("\r\n ");
}

function lines(bytes) {
  return base64(bytes).replace(/.{76}(?=.)/g, "$&\r\n");
}

/** Prepare a local .eml draft with the report's files attached. Sends nothing. */
export async function emailDraft({ to, report, signature }) {
  const { subject, text } = await emailText(report, { signature });
  // No base64 part can contain the boundary.
  const boundary = "ufb-draft";
  const parts = [[
    "To: " + validateMailbox(to),
    "Subject: " + encodeSubject(subject),
    "X-Unsent: 1",
    "MIME-Version: 1.0",
    `Content-Type: multipart/mixed; boundary="${boundary}"`,
    "",
    "--" + boundary,
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: base64",
    "",
    lines(encoder.encode(text.replace(/\r\n?|\n/g, "\r\n"))),
    "",
  ].join("\r\n")];
  for (const { name, file } of attached(report)) {
    const type = /^[\w.+-]+\/[\w.+-]+$/.test(file.type) ? file.type : "application/octet-stream";
    // Older mail apps read the plain name, newer ones the encoded name.
    parts.push([
      "--" + boundary,
      "Content-Type: " + type,
      `Content-Disposition: attachment; filename="${name.replace(/[^ -~]|["\\]/g, "_")}";`,
      " filename*=UTF-8''" + encodeURIComponent(name).replace(/[!'()*]/g, c => "%" + c.charCodeAt(0).toString(16)),
      "Content-Transfer-Encoding: base64",
      "",
      lines(new Uint8Array(await file.arrayBuffer())),
      "",
    ].join("\r\n"));
  }
  return new Blob([...parts, `--${boundary}--\r\n`], { type: "message/rfc822" });
}

/**
 * Hand a report to the person's mail app. They still have to send it.
 * @param {object} options
 * @param {string} options.to One email address.
 * @param {object} options.report From writeReport or readReport.
 * @param {string} [options.signature] Ends the email. Pass an empty string to leave out the line about UFB.
 * @returns {Promise<string>} What to tell the person.
 */
export async function openEmail({ to, report, signature }) {
  const { subject, text } = await emailText(report, { signature });
  const link = document.createElement("a");
  link.hidden = true;
  const address = `mailto:${encodeURIComponent(validateMailbox(to)).replace("%40", "@")}?subject=${
    encodeURIComponent(subject)}&body=${encodeURIComponent(text.replace(/\r\n?|\n/g, "\r\n"))}`;
  // A mailto link opens in any mail app, but can't carry files. Windows cuts long ones.
  const names = attached(report).map(({ name }) => name);
  const simple = !names.length && address.length <= 2000;
  if (simple) link.href = address;
  else {
    link.href = URL.createObjectURL(await emailDraft({ to, report, signature }));
    link.download = "feedback.eml";
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  }
  document.body.append(link);
  link.click();
  link.remove();
  if (simple) return "Opening your mail app. Send the email from there.";
  return "Email draft downloaded. Open it in your mail app to send it." + (names.length
    ? " If its files are missing, attach " + names.join(", ") + " by hand." : "");
}
