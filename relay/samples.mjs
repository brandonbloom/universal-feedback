// Open the tracker's pages with made-up reports: npm run samples
// To see them as an operator, who has everyone's: OPERATOR=1 npm run samples
// Everything stays in memory, and restarting brings the samples back.
import { createServer } from "node:http";
import { crc32, deflateSync } from "node:zlib";
import { pathToFileURL } from "node:url";
import { packReport, writeReport } from "../web/report.js";
import { handle } from "./storage.mjs";
import { local } from "./test/local.mjs";

const hour = 36e5, day = 24 * hour;

/** Draw rectangles, [x, y, width, height, color], as a PNG that looks like a screenshot. */
function draw(width, height, shapes) {
  const row = 1 + width * 3;
  const pixels = Buffer.alloc(row * height);
  for (const [left, top, wide, high, color] of [[0, 0, width, height, 0xffffff], ...shapes])
    for (let y = top; y < top + high; y++)
      for (let x = left; x < left + wide; x++) pixels.writeUIntBE(color, y * row + 1 + x * 3, 3);
  const chunk = (type, data) => {
    const body = Buffer.concat([Buffer.from(type), data]);
    const ends = Buffer.alloc(8);
    ends.writeUInt32BE(data.length, 0);
    ends.writeUInt32BE(crc32(body), 4);
    return Buffer.concat([ends.subarray(0, 4), body, ends.subarray(4)]);
  };
  const header = Buffer.from([0, 0, 0, 0, 0, 0, 0, 0, 8, 2, 0, 0, 0]);
  header.writeUInt32BE(width, 0);
  header.writeUInt32BE(height, 4);
  return Buffer.concat([Buffer.from("\x89PNG\r\n\x1a\n", "latin1"),
    chunk("IHDR", header), chunk("IDAT", deflateSync(pixels)), chunk("IEND", Buffer.alloc(0))]);
}

const ink = 0x22303f, mint = 0xe1ebe9, slate = 0x8da0b3;
const lines = (x, y, widths) => widths.flatMap((width, i) => [[x, y + i * 60, 24, 24, slate], [x + 44, y + 6 + i * 60, width, 12, ink]]);
const catalog = new File([draw(960, 540, [[0, 0, 230, 540, mint], [30, 40, 110, 14, ink], [30, 100, 80, 14, ink], [30, 160, 60, 14, ink],
  [280, 40, 130, 18, ink], [280, 90, 380, 48, mint], [700, 90, 200, 48, mint], ...lines(290, 190, [180, 240, 160, 210, 190])])], "results.png", { type: "image/png" });
const phone = new File([draw(390, 700, [[0, 0, 390, 90, mint], [24, 44, 140, 16, ink], ...lines(24, 130, [190, 150, 220, 130, 180]),
  [24, 600, 342, 56, ink]])], "checkout.png", { type: "image/png" });

const samples = [
  { age: 20 * 6e4, app: "Library", subject: "Search results appear twice", message: "Every result shows up two times when I search from the home page.", ask: "Which browser are you using?" },
  { age: 3 * hour, app: "Catalog", subject: "Search filters reset on return", status: "in_progress", files: [catalog],
    message: "I filtered the list and opened a result.\n\n![The filtered list](attachments/results.png)\n\nThen I went back, and every result was there again.",
    added: { message: "I tried a few more things tonight. With one filter, the list comes back whole about half the time. With two or more, it happens every time I use the back button.\n\nIt happens with a saved search too, but only on a small screen. If I open the result in a new tab and close it, the filters are still there.", files: [phone] } },
  { age: 4 * hour, by: "other", from: "Robin", app: "Photos", subject: "Photos open upside down", files: [phone], ask: "Which phone took them?",
    message: "Pictures from my old phone are upside down when I open them." },
  { age: 7 * hour, by: "tv", app: "Movie player", message: "The picture froze after I paused, but the sound went on." },
  { age: 2 * day, by: "other", from: "Robin", subject: "Search by color", status: "resolved", message: "I remember the color of the cover, never the title.", more: "You can now." },
  { age: 5 * hour, message: "Can the weekly summary come on Sunday evening instead of Monday morning? I plan the week on Sundays." },
  { age: day, subject: "Checkout button hidden", status: "resolved", message: "On my phone, the button sits under the keyboard until I scroll.",
    files: [phone, new File([JSON.stringify({ sample: "x".repeat(18e3) })], "console.json")],
    ask: "Does it happen in both orientations?", answer: "Only upright.", more: "Thanks! The button now stays above the keyboard." },
  { age: 4 * day, subject: "Add a dark theme to the printable shopping list so that it matches the rest of the app", status: "closed", message: "It’s bright at night." },
  ...["Results scroll position", "Pictures load slowly on the train", "Typo on the welcome screen", "Undo after deleting a list", "Bigger text in the calendar",
    "Sort by last opened", "Notifications arrive twice", "Export to a spreadsheet", "Remember the last tab", "Search ignores accents", "Faster start on older phones",
    "The map forgets where I was"].map((subject, i) => ({ age: (6 + i * 9) * day, subject, status: i % 3 ? "resolved" : "received", message: subject + "." })),
];

/** Fill an empty tracker by sending, asking and answering, as people and agents do. */
export async function fill({ db, env }) {
  const call = (identity, path, type, body, revision) => handle(new Request("http://localhost" + path, { method: "POST", body,
    headers: { "Content-Type": type, ...revision && { "If-Match": `"${revision}"` } } }), env, identity);
  for (const { age, by = "sample", from, subject, app, message, files, status, ask, answer, more, added } of samples.toReversed()) {
    const user = { kind: "user", subject: by };
    const report = await writeReport({ message, fields: { subject, from, app }, files });
    const body = await packReport(report);
    await call(user, "/feedback", body.type, body);
    const { id } = report.fields;
    const agent = async (action, value) => {
      const { revision } = db.prepare("SELECT revision FROM reports WHERE id=?").get(id);
      await call({ kind: "sync" }, `/sync/reports/${id}/${action}`, "application/json", JSON.stringify(value), revision);
    };
    if (ask) await agent("messages", { text: ask });
    if (answer) await call(user, "/reports/" + id, "text/markdown", answer);
    if (added) {
      const reply = await packReport(await writeReport(added));
      await call(user, "/reports/" + id, reply.type, reply);
    }
    if (more) await agent("messages", { text: more });
    if (status) await agent("status", { status });
    const sent = Date.now() - age;
    const { requests } = db.prepare("SELECT requests FROM reports WHERE id=?").get(id);
    const messages = JSON.parse(requests).map((message, i) => ({ ...message, time: new Date(sent + (i + 1) * 6e5).toISOString() }));
    db.prepare("UPDATE reports SET received=?, requests=? WHERE id=?").run(new Date(sent).toISOString(), JSON.stringify(messages), id);
  }
}

export async function serve(port) {
  const store = local();
  await fill(store);
  const server = createServer(async (incoming, outgoing) => {
    const { method, headers, url } = incoming;
    const chunks = [];
    for await (const chunk of incoming) chunks.push(chunk);
    const request = new Request("http://" + headers.host + url, { method, headers, body: chunks.length ? Buffer.concat(chunks) : undefined });
    // Cloudflare says which time zone a visitor is in.
    request.cf = { timezone: Intl.DateTimeFormat().resolvedOptions().timeZone };
    const response = await handle(request, store.env, { kind: "user", subject: "sample", team: Boolean(process.env.OPERATOR) });
    outgoing.writeHead(response.status, Object.fromEntries(response.headers));
    outgoing.end(Buffer.from(await response.arrayBuffer()));
  });
  await new Promise(resolve => server.listen(port, "127.0.0.1", resolve));
  return server;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = Number(process.env.PORT) || 8790;
  await serve(port);
  console.log(`Made-up reports at http://localhost:${port}/tracker`);
}
