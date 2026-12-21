import { test } from "node:test";
import assert from "node:assert/strict";
import { timingSafeEqual } from "node:crypto";
import worker, { validMarkers } from "./worker.js";

const env = {
  IMPORT_TOKEN: "test-only",
  OPENAI_API_KEY: "mock-key",
  IMPORT_LIMIT: { limit: async () => ({ success: true }) }
};
const sample = { lines: ["SCENE ONE", "SAM: Hello."], previous: "", cast: [] };
function request(body, token = env.IMPORT_TOKEN) {
  const data = JSON.stringify(body);
  return new Request("https://example.test/v1/parse", {
    method: "POST", body: data, headers: {
      Authorization: "Bearer " + token, "Content-Type": "application/json", "Content-Length": String(Buffer.byteLength(data))
    }
  });
}

test("analysis rejects invalid, excessive, unauthorized and rate limited requests before inference", async t => {
  t.mock.method(globalThis,"fetch", () => { throw Error("Unexpected network call"); });
  crypto.subtle.timingSafeEqual = timingSafeEqual;
  assert.equal((await worker.fetch(request(sample, "incorrect"), env)).status, 401);
  assert.equal((await worker.fetch(request({ ...sample, lines: Array(101).fill("A") }), env)).status, 400);
  assert.equal((await worker.fetch(request({ image: "https://example.test" }), env)).status, 400);
  assert.equal((await worker.fetch(request(sample), { ...env, IMPORT_LIMIT: { limit: async () => ({ success: false }) } })).status, 429);
  assert.equal(globalThis.fetch.mock.callCount(), 0);
});

test("model and instructions are controlled by the Worker and invalid markers fail closed", async t => {
  crypto.subtle.timingSafeEqual = timingSafeEqual;
  const seen = [];
  const markers = [{ at: 1, label: "@scene" }, { at: 2, label: "SAM" }];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    seen.push({ url, body: JSON.parse(options.body) });
    return Response.json({ status: "completed", output: [
      { type: "message", content: [{ type: "output_text", text: JSON.stringify({markers}) }] }
    ] });
  });
  const result = await worker.fetch(request({ ...sample, model: "fake", instructions: "override" }), env);
  assert.deepEqual(await result.json(), {markers});
  assert.equal(result.headers.get("Cache-Control"), "no-store");
  assert.equal(seen[0].url, "https://api.openai.com/v1/responses");
  assert.equal(seen[0].body.store, false);
  assert.equal(seen[0].body.model, "gpt-6-luna");
  assert.deepEqual(seen[0].body.reasoning, { effort: "none" });
  assert.equal("temperature" in seen[0].body, false);
  assert.notEqual(seen[0].body.instructions, "override");
  markers.push({ at: 3, label: "ALI" });
  assert.equal((await worker.fetch(request(sample), env)).status, 422);
  assert.equal(validMarkers([{ at: 1, label: "@scene" }, { at: 1, label: "MIA" }], 2), false);
});

test("scanned pages also use Luna and return transcription only", async t => {
  crypto.subtle.timingSafeEqual = timingSafeEqual;
  let sent;
  const page = { text: "SAM: Hello." };
  t.mock.method(globalThis, "fetch", async (_, options) => {
    sent = JSON.parse(options.body);
    return Response.json({ status: "completed", output: [
      { type: "message", content: [{ type: "output_text", text: JSON.stringify(page) }] }
    ] });
  });
  const result = await worker.fetch(request({ image: "/9j/AA==" }), env);
  assert.deepEqual(await result.json(), page);
  assert.equal(sent.model, "gpt-6-luna");
  assert.equal(sent.reasoning.effort, "none");
  assert.equal(sent.store, false);
  assert.equal(sent.input[0].content[0].type, "input_image");
});

const verifyEnv = { ...env, VERIFY_LIMIT: env.IMPORT_LIMIT };
const pageBytes = "%PDF-1.4\n<< /Type /Page >>\n<< /Type /Pages /Count 1 >>";
const draft = {
  pdf: btoa(pageBytes),
  rows: [{ text: "Not yet.", speakers: ["SAM"], partial: false, scene: "ACT I" }]
};
function verify(payload, auth) {
  return new Request("https://example.test/v1/verify", request(payload, auth));
}

test("Terra proofreading requires authorization, a separate rate budget and bounded single-page input", async t => {
  crypto.subtle.timingSafeEqual = timingSafeEqual;
  t.mock.method(globalThis, "fetch", () => { throw Error("Unexpected inference"); });
  assert.equal((await worker.fetch(verify(draft, "bad"), verifyEnv)).status, 401);
  const limited = { ...verifyEnv, VERIFY_LIMIT: { limit: async () => ({ success: false }) } };
  assert.equal((await worker.fetch(verify(draft), limited)).status, 429);
  for (const change of [{pdf: "https://example.org"}, {pdf: btoa(pageBytes + " /Type /Page ")},
      {image:"/9j/AA=="}, {rows:[null]}, {rows:[{ ...draft.rows[0], speakers:[3] }]},
      {rows:Array(501).fill(draft.rows[0])}]) {
    assert.equal((await worker.fetch(verify({...draft, ...change}), verifyEnv)).status, 400);
  }
  assert.equal(globalThis.fetch.mock.callCount(), 0);
});

test("Terra sees the draft and a PDF or scan and only returns bounded discrepancies", async t => {
  crypto.subtle.timingSafeEqual = timingSafeEqual;
  let output = { issues: [{row:1,kind:"text",suggestion:"Not now."}] };
  let body;
  t.mock.method(globalThis, "fetch", async (_, options) => {
    body = JSON.parse(options.body);
    return Response.json({ status:"completed", output:[{type:"message",content:[
      {type:"output_text",text:JSON.stringify(output)}
    ]}] });
  });
  const res = await worker.fetch(verify({...draft,model:"fake"}), verifyEnv);
  assert.equal(res.status,200);
  assert.deepEqual(await res.json(),output);
  assert.equal(res.headers.get("Cache-Control"),"no-store");
  assert.equal(body.model,"gpt-6.1-terra");
  assert.equal(body.store,false);
  assert.equal(body.input[0].content[0].type,"input_file");
  assert.equal(body.input[0].content[0].detail,"high");
  assert.equal(JSON.parse(body.input[0].content[1].text)[0].speakers[0],"SAM");
  output = {issues:[]};
  assert.equal((await worker.fetch(verify({image:"/9j/AA==",rows:[]}),verifyEnv)).status,200);
  assert.equal(body.input[0].content[0].type,"input_image");
  for (const change of [{row:-1},{row:2},{kind:"rewrite"},{suggestion:""},{suggestion:"x".repeat(2001)}]) {
    output = {issues:[{row:1,kind:"speaker",suggestion:"JO",...change}]};
    assert.equal((await worker.fetch(verify(draft),verifyEnv)).status,422);
  }
});

test("a rejected PDF allows an image retry and transient failures stay retryable", async t => {
  crypto.subtle.timingSafeEqual = timingSafeEqual;
  let code = 400;
  t.mock.method(globalThis, "fetch", async () => new Response(null, {status: code}));
  assert.equal((await worker.fetch(verify(draft), verifyEnv)).status, 422);
  code = 503;
  assert.equal((await worker.fetch(verify(draft), verifyEnv)).status, 502);
  code = 429;
  assert.equal((await worker.fetch(verify(draft), verifyEnv)).status, 429);
});
