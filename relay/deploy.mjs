/** Deploy a tested checkout over the running tracker, keeping its settings and secrets. */
import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const here = new URL("./", import.meta.url);
const variables = ["ACCESS_TEAM", "ACCESS_AUD", "SYNC_AUD"];
// Without APP_TEAM, phones have to sign in. Without APP_BUNDLES, only UFB's own app does without. Without APP_AUDS and APP_SERVICES, other apps can't pass reports on.
// Without MCP_AUD, agents can't sign in.
const optional = ["APP_TEAM", "APP_BUNDLES", "APP_AUDS", "APP_SERVICES", "MCP_AUD"];
const secrets = ["SERVICE_ID", "HOUSEHOLD_EMAILS"];
// Without TEAM_EMAILS, nobody's agent works on other people's reports.
const optionalSecrets = ["TEAM_EMAILS"];

/** Build the Wrangler configuration from what the live Worker already uses. */
export function configure(name, account, bindings) {
  const find = (type, key) => {
    const found = bindings.find((b) => b.type === type && b.name === key);
    if (!found) throw new Error(`The live Worker has no ${type} binding named ${key}`);
    return found;
  };
  for (const key of secrets) find("secret_text", key);
  for (const { name, type } of bindings)
    if (optionalSecrets.includes(name) && type !== "secret_text") throw new Error(`${name} must be a secret`);
  const database = find("d1", "DB");
  const id = database.database_id ?? database.id;
  if (!id) throw new Error("The live DB binding has no database ID");
  const known = new Set([...variables, ...optional, ...secrets, ...optionalSecrets, "DB", "FILES"]);
  const extra = bindings.filter((b) => !known.has(b.name)).map((b) => b.name);
  if (extra.length) throw new Error(`Deploying would drop these bindings: ${extra.join(", ")}`);
  // Leaving out routes keeps the custom domain, and Access in front of it, as they are.
  return {
    name, account_id: account, main: "worker.mjs",
    compatibility_date: "2026-12-01", compatibility_flags: ["nodejs_compat"],
    workers_dev: false, preview_urls: false,
    vars: Object.fromEntries([...variables, ...bindings.map((b) => b.name).filter((name) => optional.includes(name))]
      .map((key) => [key, find("plain_text", key).text])),
    d1_databases: [{ binding: "DB", database_name: name, database_id: id, migrations_dir: "migrations" }],
    r2_buckets: [{ binding: "FILES", bucket_name: find("r2_bucket", "FILES").bucket_name }],
    triggers: { crons: ["0 * * * *"] },
  };
}

/** Name the statements in a migration that could lose or rewrite stored reports. */
export function risks(sql) {
  const code = sql.replace(/--.*$/gm, "").replace(/\/\*[\s\S]*?\*\//g, "");
  return [...new Set((code.match(/\b(DROP|DELETE|UPDATE|REPLACE|RENAME)\b/gi) ?? []).map((s) => s.toUpperCase()))];
}

/** Stop unless every pending migration only adds, or says in its own file why the rest is safe. */
export function review(pending) {
  for (const { name, sql } of pending) {
    const reviewed = Array.from(sql.matchAll(/^-- Reviewed ([A-Z, ]+): *\S/gm), ([, words]) => words.split(/[, ]+/)).flat();
    const found = risks(sql).filter((word) => !reviewed.includes(word));
    if (found.length) {
      throw new Error(`${name} uses ${found.join(", ")}. Nothing was deployed. If that can't lose reports, ` +
        `add a line to the file that says why, starting with "-- Reviewed ${found.join(", ")}: ".`);
    }
  }
}

async function main() {
  const { CLOUDFLARE_API_TOKEN: token, WORKERS_CI_BRANCH: branch } = process.env;
  if (!token) throw new Error("Set CLOUDFLARE_API_TOKEN");
  if (branch && branch !== "main") throw new Error(`Only main deploys, not ${branch}`);
  const name = process.env.WORKER_NAME || "ufb-relay";
  const api = async (path, body) => {
    const response = await fetch("https://api.cloudflare.com/client/v4" + path, {
      method: body ? "POST" : "GET",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
      body: body && JSON.stringify(body),
    });
    const data = await response.json().catch(() => ({}));
    if (!response.ok || !data.success) {
      const why = (data.errors ?? []).map((e) => e.message).join("; ");
      throw new Error(`Cloudflare answered ${response.status} for ${path.replace(/[0-9a-f-]{32,}/g, "…")}: ${why}`);
    }
    return data.result;
  };

  let account = process.env.CLOUDFLARE_ACCOUNT_ID;
  if (!account) {
    const accounts = await api("/accounts");
    if (accounts.length !== 1) throw new Error("Set CLOUDFLARE_ACCOUNT_ID. The token does not reach exactly one account");
    account = accounts[0].id;
  }
  const settings = await api(`/accounts/${account}/workers/scripts/${name}/settings`);
  const config = configure(name, account, settings.bindings);
  const file = fileURLToPath(new URL("wrangler.json", here));
  writeFileSync(file, JSON.stringify(config, null, 2));
  const wrangler = (...args) => execFileSync("npx", ["--no-install", "wrangler", ...args, "--config", file],
    { cwd: fileURLToPath(here), stdio: "inherit" });

  // Find any problem before changing the database.
  wrangler("deploy", "--dry-run");
  const [done] = await api(`/accounts/${account}/d1/database/${config.d1_databases[0].database_id}/query`,
    { sql: "SELECT name FROM d1_migrations" });
  const applied = new Set(done.results.map((row) => row.name));
  const folder = new URL("migrations/", here);
  const pending = readdirSync(folder).filter((f) => f.endsWith(".sql") && !applied.has(f)).sort()
    .map((f) => ({ name: f, sql: readFileSync(new URL(f, folder), "utf8") }));
  review(pending);
  if (pending.length) {
    console.log("Recovery point, before", pending.map((m) => m.name).join(", "));
    wrangler("d1", "time-travel", "info", "DB");
    wrangler("d1", "migrations", "apply", "DB", "--remote");
  }
  const commit = process.env.WORKERS_CI_COMMIT_SHA ||
    execFileSync("git", ["rev-parse", "HEAD"], { cwd: fileURLToPath(here), encoding: "utf8" }).trim();
  wrangler("deploy", "--tag", commit.slice(0, 12), "--message", `universal-feedback ${commit}`);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  await main().catch((error) => { console.error(`deploy: ${error.message}`); process.exitCode = 1; });
}
