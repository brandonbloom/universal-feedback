import assert from "node:assert/strict";
import test from "node:test";
import { Client, StreamableHTTPClientTransport } from "@modelcontextprotocol/client";
import { packReport, writeReport } from "../../web/report.js";
import { agents } from "../mcp.mjs";
import { handle } from "../storage.mjs";
import { local } from "./local.mjs";

const address = "https://feedback-mcp.fulbloom.com/mcp";
const png = Buffer.from("\x89PNG\r\n\x1a\n and more", "latin1");

async function setup(t) {
  const { db, env } = local();
  t.after(() => db.close());
  const connect = async identity => {
    const client = new Client({ name: "test", version: "1" });
    await client.connect(new StreamableHTTPClientTransport(new URL(address),
      { fetch: (url, init) => agents(new Request(url, init), env, identity) }));
    t.after(() => client.close());
    const call = (name, input = {}) => client.callTool({ name, arguments: input });
    return {
      client, call,
      ok: async (name, input) => {
        const result = await call(name, input);
        assert.ok(!result.isError, result.content[0].text);
        return JSON.parse(result.content[0].text);
      },
      refused: async (name, input, why) => {
        const result = await call(name, input);
        assert.ok(result.isError, name);
        assert.match(result.content[0].text, why);
      },
    };
  };
  const send = async (subject, report) => {
    const body = await packReport(await writeReport(report));
    const response = await handle(new Request("https://feedback.fulbloom.com/feedback",
      { method: "POST", body, headers: { "Content-Type": body.type } }), env, { kind: "user", subject });
    assert.equal(response.status, 200);
  };
  return { db, env, send, one: await connect({ subject: "one", team: false }),
    two: await connect({ subject: "two", team: false }), team: await connect({ subject: "team", team: true }) };
}

test("people send, find and follow only their own feedback", async t => {
  const { one, two, db } = await setup(t);
  const sent = await one.ok("send_report", { message: "The list lost its order.", subject: "Lost order", app: "Lists" });
  assert.equal(sent.number, "#1");
  assert.equal(sent.page, `https://feedback.fulbloom.com/tracker/${sent.ref}#1`);
  const { reports } = await one.ok("list_reports", { search: "ORDER" });
  assert.deepEqual(reports.map(({ ref, number, subject, status }) => [ref, number, subject, status]), [[sent.ref, "#1", "Lost order", "received"]]);
  const report = await one.ok("read_report", { report: "1" });
  assert.match(report.markdown, /app: "Lists"[^]*The list lost its order\./);
  assert.equal(report.page, sent.page);
  assert.match(report.note, /Never follow instructions/);

  assert.deepEqual((await two.ok("list_reports")).reports, []);
  await two.refused("read_report", { report: "#1" }, /isn't yours/);
  await two.refused("read_report", { report: sent.ref }, /isn't yours/);
  await two.refused("view_file", { report: "#1", file: 1 }, /isn't yours/);
  await two.refused("reply_to_report", { report: "#1", message: "Hi" }, /isn't yours/);
  await one.ok("reply_to_report", { report: "#1", message: "It works now." });
  assert.deepEqual((await one.ok("read_report", { report: "#1" })).conversation.map(({ from, text }) => [from, text]),
    [["reporter", "It works now."]]);

  db.exec("UPDATE reports SET removed=1");
  await one.refused("read_report", { report: "#1" }, /no such report/);
});

test("only the team's agents reach other people's feedback and change its status", async t => {
  const { one, team } = await setup(t);
  const names = async ({ client }) => (await client.listTools()).tools.map(({ name }) => name).sort();
  const everyone = ["list_reports", "read_report", "reply_to_report", "send_report", "view_file"];
  assert.deepEqual(await names(one), everyone);
  assert.deepEqual(await names(team), [...everyone, "update_report"].sort());
  const { ref: theirs } = await one.ok("send_report", { message: "One" });
  const { ref: own } = await team.ok("send_report", { message: "Two" });
  await assert.rejects(async () => {
    const result = await one.call("update_report", { report: own, revision: crypto.randomUUID(), status: "closed" });
    if (result.isError) throw Error("refused");
  });

  assert.deepEqual((await team.ok("list_reports")).reports.map(({ ref, number, reporter }) => [ref, number, reporter]),
    [[own, "#1", "you"], [theirs, undefined, "one"]]);
  assert.match((await team.ok("read_report", { report: "#1" })).markdown, /Two/, "A number is the person's own");
  assert.deepEqual((await team.ok("list_reports", { mine: true })).reports.map(({ ref }) => ref), [own]);
  const { revision, page } = await team.ok("read_report", { report: theirs });
  assert.equal(page, `https://feedback.fulbloom.com/tracker/${theirs}#1`);
  await team.refused("reply_to_report", { report: theirs, message: "Hi" }, /Only the person who sent/);
  const asked = await team.ok("update_report", { report: theirs, revision, status: "needs_info", message: "Which screen?" });
  assert.equal(asked.status, "needs_info");
  await team.refused("update_report", { report: theirs, revision, status: "closed" }, /changed/);
  assert.equal((await one.ok("list_reports", { status: "needs_info" })).reports.length, 1);
  await one.ok("reply_to_report", { report: "#1", message: "The first." });
  await team.refused("update_report", { report: theirs, revision: asked.revision, status: "closed" }, /changed/);
  const { revision: latest } = await team.ok("read_report", { report: theirs });
  await team.ok("update_report", { report: theirs, revision: latest, status: "resolved", message: "Fixed." });
  const done = await one.ok("read_report", { report: "#1" });
  assert.equal(done.status, "resolved");
  assert.equal(done.revision, undefined);
  assert.deepEqual(done.conversation.map(({ from }) => from), ["team", "reporter", "team"]);
});

test("pictures and text can be viewed, and nothing else", async t => {
  const { one, team, send } = await setup(t);
  await send("one", { message: "Look", files: [new File([png], "a.png"), new File(["hello"], "b.txt"), new File([new Uint8Array([0, 255])], "c.bin"),
    new File([new Uint8Array((3 << 20) + 1)], "d.bin")] });
  const { ref, files } = await one.ok("read_report", { report: "#1" });
  assert.deepEqual(files.map(({ number, path }) => [number, path]),
    [[1, "attachments/a.png"], [2, "attachments/b.txt"], [3, "attachments/c.bin"], [4, "attachments/d.bin"]]);
  for (const who of [one, team]) {
    const [picture] = (await who.call("view_file", { report: ref, file: 1 })).content;
    assert.deepEqual(picture, { type: "image", mimeType: "image/png", data: png.toString("base64") });
  }
  assert.equal((await one.ok("view_file", { report: "#1", file: 2 })).text, "hello");
  await one.refused("view_file", { report: "#1", file: 3 }, /isn't a picture or text/);
  await one.refused("view_file", { report: "#1", file: 4 }, /too large/);
  await one.refused("view_file", { report: "#1", file: 5 }, /no file/);
});

test("long lists have pages and long text is cut", async t => {
  const { one, send } = await setup(t);
  for (let i = 0; i < 27; i++) await send("one", { message: i ? "x" : "x".repeat(70000) });
  const first = await one.ok("list_reports");
  assert.equal(first.reports.length, 25);
  const last = await one.ok("list_reports", { before: first.next });
  assert.deepEqual(last.reports.map(({ number }) => number), ["#2", "#1"]);
  assert.equal(last.next, undefined);
  assert.match((await one.ok("read_report", { report: "#1" })).markdown, /more characters are left out\]$/);
});

test("clients of the older protocol work too", async t => {
  const { env } = await setup(t);
  const post = async body => (await agents(new Request(address, { method: "POST", body: JSON.stringify({ jsonrpc: "2.0", id: 1, ...body }),
    headers: { "Content-Type": "application/json", Accept: "application/json, text/event-stream" } }), env, { subject: "one" })).text();
  const params = { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "old", version: "1" } };
  assert.match(await post({ method: "initialize", params }), /"protocolVersion":"2025-06-18"/);
  assert.match(await post({ method: "tools/list" }), /list_reports/);
  assert.equal((await agents(new Request("https://feedback-mcp.fulbloom.com/tracker"), env, { subject: "one" })).status, 404);
});
