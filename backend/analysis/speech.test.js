import { test } from "node:test";
import assert from "node:assert/strict";
import { timingSafeEqual } from "node:crypto";
import worker from "./worker.js";
import { voices } from "./speech.js";
import { tags } from "./direction.js";

crypto.subtle.timingSafeEqual = timingSafeEqual;
const allow = {limit: async () => ({success:true})};
const env = {IMPORT_TOKEN:"test", ELEVENLABS_API_KEY:"mock", SPEECH_LIMIT:allow};
const line = {voiceId:voices[0].id,text:"Stay here.",language:"en",tag:"whispering"};
function call(body, props = {}, token = "test") {
  const json = JSON.stringify(body);
  return worker.fetch(new Request("https://local.test/v1/speech", {
    method:"POST", headers:{"Content-Type":"application/json","Content-Length":String(Buffer.byteLength(json)),
      Authorization:"Bearer "+token}, body:json
  }), {...env,...props});
}

test("speech gates access, rate and input before synthesis", async t => {
  t.mock.method(globalThis, "fetch", () => { throw Error("unexpected inference"); });
  assert.equal(new Set(voices.map(v => v.id)).size, voices.length);
  assert.equal((await call(line, {}, "wrong")).status, 401);
  assert.equal((await call(line, {ELEVENLABS_API_KEY:undefined})).status, 503);
  assert.equal((await call(line, {SPEECH_LIMIT:{limit:async () => ({success:false})}})).status, 429);
  for (const diff of [{voiceId:"private"}, {text:" "}, {text:"x".repeat(2001)}, {language:"english"},
    {tag:"[evil]"}, {tag:null}, {text:"[][]"}]) {
    assert.equal((await call({...line,...diff})).status,400);
  }
  assert.equal(globalThis.fetch.mock.callCount(),0);
});

test("speech uses only a catalog voice, v4, validated direction and MP3 with no caching", async t => {
  const clip = new Uint8Array([73,68,51,4,0,1]);
  let sent;
  t.mock.method(globalThis,"fetch", async (url,init) => {
    assert.equal(String(url),"https://api.elevenlabs.io/v1/text-to-speech/"+line.voiceId+"?output_format=mp3_44100_64");
    assert.equal(new Headers(init.headers).get("xi-api-key"),"mock");
    sent = JSON.parse(init.body);
    return new Response(clip,{headers:{"Content-Type":"audio/mpeg"}});
  });
  for (const tag of tags) {
    const res = await call({...line,tag,model:"unknown"});
    assert.equal(res.status,200);
    assert.equal(res.headers.get("cache-control"),"no-store");
    assert.equal(res.headers.get("content-type"),"audio/mpeg");
    assert.deepEqual(new Uint8Array(await res.arrayBuffer()),clip);
    assert.deepEqual(sent,{model_id:"eleven_v4",language_code:"en",text:(tag ? "["+tag+"] " : "")+line.text});
  }
  await call({...line,language:"auto",text:"[laughs] Hello.",tag:""});
  assert.equal(sent.language_code,undefined);
  assert.ok(!sent.text.includes("["));
});

test("speech forwards no upstream details or automatic paid retries", async t => {
  let code;
  t.mock.method(globalThis, "fetch", async () => Response.json({detail:{status:"quota_exceeded"}},{status:code}));
  for (const [upstream, expected] of [[200,502],[401,402],[429,429]]) {
    code = upstream;
    const res = await call(line);
    assert.equal(res.status,expected);
    assert.equal(await res.text(),"");
  }
  assert.equal(globalThis.fetch.mock.callCount(),3);
});
