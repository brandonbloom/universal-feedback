/**
 * Short codes for reports, such as 7K3M-9QXR, in Crockford's base 32
 * (https://www.crockford.com/base32.html). A code is the first 40 bits of the
 * report's random `storage_id`, so it needs no storage and says nothing about
 * other reports.
 */
const alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";

export function codeOf(storageID) {
  const bits = BigInt("0x" + storageID.replaceAll("-", "").slice(0, 10));
  const text = Array.from({ length: 8 }, (_, i) => alphabet[Number(bits >> BigInt(35 - 5 * i) & 31n)]).join("");
  return text.slice(0, 4) + "-" + text.slice(4);
}

/** Read a code as people type it. Returns how its report's `storage_id` starts, or undefined. */
export function readCode(text) {
  const plain = text.trim().toUpperCase().replaceAll("-", "").replaceAll("O", "0").replace(/[IL]/g, "1");
  if (!/^[0-9A-HJKMNP-TV-Z]{8}$/.test(plain)) return;
  const hex = Array.from(plain).reduce((bits, letter) => bits << 5n | BigInt(alphabet.indexOf(letter)), 0n).toString(16).padStart(10, "0");
  return hex.slice(0, 8) + "-" + hex.slice(8);
}
