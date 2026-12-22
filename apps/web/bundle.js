import { readReport } from "../web/report.js";

// Only types that Studio previews, or shows as text, need a name here.
const types = {
  png: "image/png", jpg: "image/jpeg", jpeg: "image/jpeg", webp: "image/webp", gif: "image/gif",
  mp4: "video/mp4", webm: "video/webm", mov: "video/quicktime",
  txt: "text/plain", log: "text/plain", md: "text/markdown", csv: "text/csv", json: "application/json",
};

/** Open a saved report, and give its files the names and types they lost. */
export async function openReport(source) {
  const report = await readReport(source);
  const listed = new Map((report.fields.files ?? []).map(({ path, type }) => [path, type]));
  for (const [path, blob] of report.files) {
    const name = path.split("/").at(-1);
    const type = listed.get(path) ?? types[name.split(".").at(-1).toLowerCase()] ?? "application/octet-stream";
    report.files.set(path, new File([blob], name, { type }));
  }
  return report;
}

/** Turn a report into a draft's text blocks and items. */
export function reportItems(report, split) {
  const items = new Map([...report.files].map(([path, file]) =>
    [path, { file, ...(path.startsWith("data/") && { data: path.slice(5) }) }]));
  return {
    items: [...items.values()],
    blocks: split(report.message, [...items.keys()]).map(({ text, file }) => file ? items.get(file) : text),
  };
}
