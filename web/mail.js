/** @module mail */

const mailbox = /^(?=.{1,64}@)[A-Za-z0-9_+-]+(?:\.[A-Za-z0-9_+-]+)*@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$/;

/** Require one ASCII mailbox with no display name or header syntax. */
export function validateMailbox(email) {
  if (typeof email !== "string" || email.length > 254 || !mailbox.test(email))
    throw Error("Invalid feedback email address.");
  return email;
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
  if (typeof subject !== "string" || /[\p{Cc}\p{Cs}\u2028\u2029]/u.test(subject))
    throw Error("Invalid email subject.");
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

/** Prepare a local .eml draft with the reviewed bundle attached. Sends nothing. */
export async function emailDraft({ email, subject, message = "", bundle }) {
  if (!(bundle instanceof Blob) || !bundle.size || bundle.size > 16 * 1024 * 1024)
    throw Error("Email drafts need a bundle up to 16 MiB. Save the bundle separately.");
  const headers = [
    "To: " + validateMailbox(email),
    "X-Unsent: 1",
    "MIME-Version: 1.0",
  ];
  if (subject) headers.push("Subject: " + encodeSubject(subject));
  // Neither base64 part can contain the boundary prefix.
  const boundary = "ufb-draft";
  return new Blob([[
    ...headers,
    'Content-Type: multipart/mixed; boundary="' + boundary + '"',
    "",
    "--" + boundary,
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: base64",
    "",
    lines(encoder.encode(message.replace(/\r\n?|\n/g, "\r\n"))),
    "--" + boundary,
    "Content-Type: application/octet-stream",
    'Content-Disposition: attachment; filename="feedback.ufb"',
    "Content-Transfer-Encoding: base64",
    "",
    lines(new Uint8Array(await bundle.arrayBuffer())),
    "--" + boundary + "--",
    "",
  ].join("\r\n")], { type: "message/rfc822" });
}
