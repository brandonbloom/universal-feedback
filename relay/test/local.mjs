import { DatabaseSync } from "node:sqlite";
import { readdirSync, readFileSync } from "node:fs";

const folder = new URL("../migrations/", import.meta.url);

/** Migrate a database up to a file name, or completely. */
export function migrate(db, from = "", to = "~") {
  for (const name of readdirSync(folder).sort())
    if (name > from && name <= to) db.exec(readFileSync(new URL(name, folder), "utf8"));
}

/** Stand in for the Worker's bindings. */
export function local() {
  const db = new DatabaseSync(":memory:");
  migrate(db);
  const objects = new Map();
  const env = {
    DB: {
      prepare(sql) {
        const statement = db.prepare(sql);
        const bind = (...params) => ({
          run: async () => ({ meta: statement.run(...params) }),
          first: async () => statement.get(...params) ?? null,
          all: async () => ({ results: statement.all(...params) }),
        });
        return { bind, ...bind() };
      },
    },
    FILES: {
      async put(key, value) { objects.set(key, value.slice().buffer); },
      async get(key) { return objects.has(key) ? { arrayBuffer: async () => objects.get(key) } : null; },
      async delete(keys) { for (const key of keys) objects.delete(key); },
    },
  };
  return { db, env, objects };
}
