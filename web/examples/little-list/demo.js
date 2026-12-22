import { present } from "../../embed.js";
import { breadcrumbs, outline } from "../../collect.js";

const $ = (s) => document.querySelector(s);
const hosted = document.body.hasAttribute("data-static");
if (hosted) {
  $("#sent").remove();
  $("#give").textContent = "Create feedback";
  $("#demo-info").textContent = "Try a sample report. Save a bundle to your device. This demo never submits feedback.";
}
const log = breadcrumbs();
const tasks = [
  "Collect sample notes",
  "Review a screenshot",
  "Try the feedback button",
].map((text, i) => ({ text, done: i === 0 }));
function draw() {
  $("#list").replaceChildren(
    ...tasks.map((task) => {
      const row = document.createElement("label"),
        check = document.createElement("input"),
        span = document.createElement("span");
      check.type = "checkbox";
      check.checked = task.done;
      span.textContent = task.text;
      check.onchange = () => {
        task.done = check.checked;
        log.record("Toggle task");
        draw();
      };
      row.append(check, span);
      return row;
    }),
  );
  $("#total").textContent = tasks.filter((t) => !t.done).length + " remaining";
}
$("#new").onsubmit = (e) => {
  e.preventDefault();
  const field = $("#task");
  if (field.value.trim()) tasks.push({ text: field.value.trim(), done: false });
  field.value = "";
  log.record("Add task");
  draw();
};
$("#give").onclick = () =>
  present({
    exportOnly: hosted,
    app: "Little List",
    component: "Tasks",
    reportingApp: "Little List",
    reportingAppVersion: "0.1.0",
    visualFeedback: true,
    suggestions: [{
      label: "Activity log",
      why: "Shows what you did just before, without your task names.",
      important: true,
      collect: log.collect,
    }],
    form: [{
      label: "Where it happened",
      fields: [
        { name: "platform", label: "Platform" },
        { name: "browser", label: "Browser", when: { platform: ["web"] } },
      ],
    }],
    collectors: [
      { label: "Page outline", collect: () => outline($("#tasks")) },
    ],
  });
draw();

async function history() {
  const { Client } = await import("../../client.js");
  const client = new Client();
  const target = $("#reports");
  target.textContent = "Loading…";
  try {
    const reports = await client.history();
    const features = await client.capabilities().then(c => c.features).catch(() => []);
    target.replaceChildren();
    if (!reports.length)
      target.textContent = "Your first submission will appear here.";
    for (const { id, received, manifest: m, notes, transfers } of reports) {
      const card = document.createElement("article");
      const put = (tag, text) => {
        const el = document.createElement(tag);
        el.textContent = text;
        card.append(el);
        return el;
      };
      put(
        "small",
        (m.app || "Feedback") + " · " + new Date(received).toLocaleString(),
      );
      put("h3", m.message || "Attachment");
      for (const a of m.artifacts) {
        const state = transfers.find((t) => t.id === a.id);
        if (state.complete) {
          const link = put("a", a.name + " ↓");
          link.download = a.name;
          link.href = client.url("download", id, a.id);
        } else
          put(
            "p",
            a.name +
              " · " +
              Math.floor((100 * state.offset) / a.size) +
              "% uploaded",
          );
      }
      for (const note of notes) put("p", note.message);
      const form = put("form", ""),
        input = document.createElement("input"),
        button = document.createElement("button");
      input.placeholder = "Add a note";
      input.required = true;
      input.maxLength = 16384;
      input.setAttribute("aria-label", "Add a note");
      button.textContent = "Append";
      form.append(input, button);
      form.onsubmit = async (e) => {
        e.preventDefault();
        button.disabled = true;
        try {
          await client.note(id, input.value);
          await history();
        } catch {
          button.disabled = false;
          put("p", "Could not save note.");
        }
      };
      if (features.includes("privacy-review")) {
        const review = put("button", "Check privacy");
        review.className = "secondary";
        const notice = put("div", "");
        notice.setAttribute("role", "status");
        review.onclick = async () => {
          review.disabled = true;
          notice.textContent = "Checking the receiver’s copy…";
          try {
            const checks = await client.privacy(id);
            notice.replaceChildren();
            for (const check of checks) {
              const item = document.createElement("p");
              const location = check.location === "manifest" ? "Report details"
                : (check.location === "note" ? "Note " : "Attachment ") + check.index;
              const result = check.status === "pending" ? "Upload pending"
                : check.status === "unchecked" ? "Needs manual review"
                : check.flags.length ? "Possible " + check.flags.join(", ")
                : "No pattern matches";
              item.textContent = location + " · " + result;
              notice.append(item);
            }
            notice.append("The original is still stored. These checks can miss sensitive data.");
            if (features.includes("excision")) {
              const erase = document.createElement("button");
              erase.textContent = "Remove entire submission";
              erase.onclick = async () => {
                if (!confirm("Delete this report, all attachments and notes from the local inbox? This cannot be undone.")) return;
                erase.disabled = true;
                try {
                  await client.excise(id);
                  card.textContent = "Removed from the local inbox. Copies elsewhere are unaffected.";
                } catch {
                  erase.disabled = false;
                  notice.append(" Removal could not be confirmed.");
                }
              };
              notice.append(document.createElement("br"), erase);
            }
          } catch {
            notice.textContent = "Privacy checks unavailable. Review the original files.";
          } finally {
            review.disabled = false;
          }
        };
      }
      target.append(card);
    }
  } catch {
    target.textContent =
      "Start the local receiver to see submissions. Offline bundle export works without it.";
  }
}
if (!hosted) $("#sent").onclick = () => {
  $("#tasks").hidden = true;
  $("#history").hidden = false;
  history();
};
$("#back").onclick = () => {
  $("#history").hidden = true;
  $("#tasks").hidden = false;
};
