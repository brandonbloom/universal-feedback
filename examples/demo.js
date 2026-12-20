import { present } from "./web/embed.js";
import { breadcrumbs, outline } from "./web/collect.js";

const $ = (s) => document.querySelector(s);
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
    app: "Little List",
    component: "Tasks",
    collectors: [
      { label: "Activity log", collect: log.collect },
      { label: "Page outline", collect: () => outline($("#tasks")) },
    ],
  });
draw();

async function history() {
  const { Client } = await import("./web/client.js");
  const client = new Client();
  const target = $("#reports");
  target.textContent = "Loading…";
  try {
    const reports = await client.history();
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
      target.append(card);
    }
  } catch {
    target.textContent =
      "Start the local receiver to see submissions. Offline bundle export works without it.";
  }
}
$("#sent").onclick = () => {
  $("#tasks").hidden = true;
  $("#history").hidden = false;
  history();
};
$("#back").onclick = () => {
  $("#history").hidden = true;
  $("#tasks").hidden = false;
};
