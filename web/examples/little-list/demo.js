import { present } from "../../embed.js";
import { breadcrumbs, outline } from "../../collect.js";
import { shakeToFeedback } from "../../shake.js";

const $ = (s) => document.querySelector(s);
const hosted = document.body.hasAttribute("data-static");
if (hosted) {
  $("#sent").remove();
  $("#give").textContent = "Create feedback";
  $("#demo-info").textContent = "Try a sample report. Save a copy to your device. This demo never submits feedback.";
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
const give = () =>
  present({
    exportOnly: hosted,
    fields: { app: "Little List", version: "0.1.0", component: "Tasks" },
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
$("#give").onclick = give;
const shake = shakeToFeedback(give);
async function startShake() {
  $("#shake").hidden = await shake.start() !== "ask";
}
$("#shake").onclick = startShake;
startShake();
draw();

async function history() {
  const { findSite, listTracked, readTracked, replyTracked, removeTracked } = await import("../../sink.js");
  const { writeReport } = await import("../../report.js");
  const target = $("#reports");
  target.textContent = "Loading…";
  try {
    const { tracker } = await findSite(location.origin);
    const { reports } = await listTracked(tracker.reports);
    target.replaceChildren();
    if (!reports.length)
      target.textContent = "Your first report will appear here.";
    for (const { report, ref, subject, received } of reports) {
      const { missing = [], messages = [], bundle } = await readTracked(report);
      const card = document.createElement("article");
      const put = (tag, text) => {
        const el = document.createElement(tag);
        el.textContent = text;
        card.append(el);
        return el;
      };
      put("small", [ref, new Date(received).toLocaleString()].filter(Boolean).join(" · "));
      put("h3", subject || "Feedback");
      if (bundle) {
        const link = put("a", "Download ↓");
        link.href = bundle;
        link.download = "";
      }
      for (const path of missing) put("p", path.split("/").at(-1) + " · Still to come");
      for (const { from, text } of messages) put("p", (from === "team" ? "Team · " : "") + text);
      const form = put("form", ""),
        input = document.createElement("input"),
        button = document.createElement("button");
      input.placeholder = "Add a note";
      input.required = true;
      input.maxLength = 16384;
      input.setAttribute("aria-label", "Add a note");
      button.textContent = "Send note";
      form.append(input, button);
      // Reuse the reply when retrying, so that a lost answer can't repeat it.
      let reply;
      input.oninput = () => { reply = undefined; };
      form.onsubmit = async (e) => {
        e.preventDefault();
        button.disabled = true;
        try {
          reply ??= await writeReport({ message: input.value });
          await replyTracked(report, reply);
          await history();
        } catch {
          button.disabled = false;
          put("p", "Couldn’t send the note. Try again.");
        }
      };
      const remove = put("button", "Remove report");
      remove.className = "secondary";
      remove.onclick = async () => {
        if (!confirm("Remove this report, its files and its notes? This can’t be undone.")) return;
        remove.disabled = true;
        try {
          await removeTracked(report);
          card.textContent = "Removed. Copies elsewhere are unaffected.";
        } catch {
          remove.disabled = false;
          put("p", "Couldn’t confirm the removal.");
        }
      };
      target.append(card);
    }
  } catch {
    target.textContent =
      "Start the local receiver to see reports. You can save a copy without it.";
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
