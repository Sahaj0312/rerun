import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import test from "node:test";
import worker from "./worker.js";

const endpoint = "https://example.test/v1/users";

function registration(id) {
  return new Request(endpoint, { method: "POST", headers: { "Idempotency-Key": id } });
}

test("retries create one guest and distinct installations create different guests", async (t) => {
  const db = new DatabaseSync(":memory:");
  t.after(() => db.close());
  db.exec(readFileSync(new URL("./migrations/0001_users.sql", import.meta.url), "utf8"));
  const env = {
    DB: { prepare: (sql) => ({ bind: (id) => ({ run: () => db.prepare(sql).run(id) }) }) },
    REGISTRATIONS: { limit: async () => ({ success: true }) },
  };
  const first = crypto.randomUUID();
  const second = crypto.randomUUID();
  for (const id of [first, first.toUpperCase(), second]) {
    const response = await worker.fetch(registration(id), env);
    assert.equal(response.status, 204);
    assert.equal(response.body, null);
  }
  const rows = db.prepare("SELECT id, created_at FROM users").all();
  assert.deepEqual(rows.map(row => row.id).sort(), [first, second].sort());
  assert.ok(rows.every(row => row.created_at));
});

test("no read endpoint and no writes without a valid ID or rate limit allowance", async () => {
  assert.equal((await worker.fetch(new Request(endpoint), {})).status, 405);
  assert.equal((await worker.fetch(new Request(endpoint + "/other"), {})).status, 404);
  assert.equal((await worker.fetch(new Request(endpoint, { method: "POST" }), {})).status, 400);
  assert.equal((await worker.fetch(registration("invalid"), {})).status, 400);
  const limited = { REGISTRATIONS: { limit: async () => ({ success: false }) } };
  const response = await worker.fetch(registration(crypto.randomUUID()), limited);
  assert.equal(response.status, 429);
  assert.equal(response.headers.get("Retry-After"), "60");
});
