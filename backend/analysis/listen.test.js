import { test } from "node:test";
import assert from "node:assert/strict";
import { timingSafeEqual } from "node:crypto";
import worker from "./worker.js";

crypto.subtle.timingSafeEqual = timingSafeEqual;
const env = {
  IMPORT_TOKEN: "beta",
  ELEVENLABS_API_KEY: "mock-key",
  LISTEN_LIMIT: { limit: async () => ({ success: true }) }
};

function call({ body = "{}", method = "POST", headers = {}, bindings = {} } = {}) {
  return worker.fetch(new Request("https://local.test/v1/listen", {
    method, body: method === "POST" ? body : undefined,
    headers: {
      "Authorization": "Bearer beta",
      "Content-Type": "application/json",
      "Content-Length": String(Buffer.byteLength(body)),
      ...headers
    }
  }), { ...env, ...bindings });
}

test("listen requires authentication, a small empty JSON object and its own rate budget", async t => {
  const fetch = t.mock.method(globalThis, "fetch", () => { throw Error("unexpected upstream call"); });
  assert.equal((await call({ method: "GET" })).status, 405);
  assert.equal((await call({ headers: { Authorization: "Bearer nope" } })).status, 401);
  assert.equal((await call({ headers: { "Content-Type": "text/plain" } })).status, 415);
  assert.equal((await call({ body: " ".repeat(64) + "{}" })).status, 413);
  for (const name of ["IMPORT_TOKEN", "ELEVENLABS_API_KEY", "LISTEN_LIMIT"]) {
    assert.equal((await call({ bindings: { [name]: undefined } })).status, 503);
  }
  const blocked = { limit: async () => ({ success: false }) };
  assert.equal((await call({ bindings: { LISTEN_LIMIT: blocked } })).status, 429);
  for (const body of ["null", "[]", "false", "3", '"text"', "{", '{"token_type":"tts_websocket"}',
                      '{"max_session_duration_seconds":99999}', '{"audio":"base64"}']) {
    assert.equal((await call({ body })).status, 400);
  }
  assert.equal(fetch.mock.callCount(), 0);
});

test("listen mints a fresh duration-limited Scribe token on every turn without forwarding private fields", async t => {
  const calls = [];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    calls.push({ url, options });
    return Response.json({ token: "sutkn_" + calls.length, other: "private" });
  });
  for (let i = 1; i <= 2; i++) {
    const response = await call();
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("Cache-Control"), "no-store");
    assert.deepEqual(await response.json(), { token: "sutkn_" + i });
  }
  assert.equal(calls.length, 2);
  for (const { url, options } of calls) {
    assert.equal(url, "https://api.elevenlabs.io/v1/single-use-token/realtime_scribe?max_session_duration_seconds=600");
    assert.equal(options.method, "POST");
    assert.equal(options.redirect, "manual");
    assert.equal(options.body, "{}");
    const headers = new Headers(options.headers);
    assert.equal(headers.get("xi-api-key"), "mock-key");
    assert.equal(headers.has("Authorization"), false);
  }
});

test("listen never returns provider errors, empty or malformed tokens, or credentials", async t => {
  let reply;
  t.mock.method(globalThis, "fetch", async () => {
    if (reply instanceof Error) throw reply;
    return reply;
  });
  const cases = [
    new Error("private"), new Response("malformed"), Response.json(null), Response.json({}),
    ...["", " ", 33, "mock-key", "beta"].map(token => Response.json({ token }))
  ];
  for (const item of cases) {
    reply = item;
    const response = await call();
    assert.equal(response.status, 502);
    assert.equal(await response.text(), "");
  }
  for (const status of [401, 402, 429, 500]) {
    reply = new Response("private", { status });
    const response = await call();
    assert.equal(response.status, status === 402 || status === 429 ? status : 502);
    assert.equal(await response.text(), "");
  }
});
