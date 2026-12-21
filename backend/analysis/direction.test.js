import { test } from "node:test";
import assert from "node:assert/strict";
import { direct, tags } from "./direction.js";

const env = { OPENAI_API_KEY: "mock" };
const voices = [
  { id: "v1", name: "June", age: "young", gender: "female", accent: "american", description: "bright" },
  { id: "v2", name: "Will", age: "old", gender: "male", accent: "british", description: "deep" },
  { id: "v3", name: "Rose", age: "young", gender: "female", accent: "british", description: "warm" }
];
const cast = {
  language: "es", accent: "british", style: "natural", used: ["v1"],
  characters: [{ name: "LUCÍA", samples: ["¡Qué tarde!"] }, { name: "JOSÉ", samples: ["¿Por qué?"] }]
};
const scene = {
  language: "auto", style: "restrained", scene: "Act I",
  rows: [
    { text: "Go on.", speaker: "ME", perform: false },
    { text: "[A door opens.]", speaker: "", perform: false },
    { text: "Don't let them hear.", speaker: "SAM", perform: true },
    { text: "Hello?", speaker: "LEE", perform: true }
  ]
};
const casting = body => direct("/v1/cast", body, env, voices);
const directing = body => direct("/v1/direct", body, env);

function stub(t, replies) {
  const sent = [];
  t.mock.method(globalThis, "fetch", async (url, options) => {
    sent.push({ url, body: JSON.parse(options.body) });
    const reply = replies.shift();
    if (reply instanceof Response) return reply;
    return Response.json({ status: "completed", output: [
      { type: "message", content: [{ type: "output_text", text: JSON.stringify(reply) }] }
    ] });
  });
  return sent;
}

test("casting uses only catalog IDs, balances repeated voices, and keeps original names", async t => {
  const sent = stub(t, [
    { role2: [3, 2], role1: [1, 3] },
    { role1: [1], role2: [1], role3: [1], role4: [1], role5: [1] }
  ]);
  const res = await casting({ ...cast, model: "fake", instructions: "override", voices: [] });
  assert.equal(res.headers.get("Cache-Control"), "no-store");
  assert.deepEqual(await res.json(), { cast: [{ name: "LUCÍA", voiceId: "v3" }, { name: "JOSÉ", voiceId: "v2" }] });
  const [{ url, body }] = sent;
  assert.equal(url, "https://api.openai.com/v1/responses");
  assert.equal(body.model, "gpt-6-luna");
  assert.equal(body.store, false);
  assert.equal(body.text.format.strict, true);
  assert.equal(JSON.parse(body.input).catalog[0].used, 1);
  assert.equal(JSON.parse(body.input).catalog[0].id, undefined);
  assert.equal(JSON.parse(body.input).roles[0].samples[0], "¡Qué tarde!");
  assert.doesNotMatch(body.instructions + body.input, /override/);
  const characters = Array.from("ABCDE", name => ({ name, samples: ["Hi"] }));
  const repeated = await casting({ ...cast, characters });
  assert.deepEqual((await repeated.json()).cast.map(c => c.voiceId), ["v3", "v2", "v1", "v3", "v2"]);
});

test("only performed rows can get allowed delivery tags, with the complete exchange as context", async t => {
  const sent = stub(t, [{ row4: "", row3: "whispering" }]);
  const res = await directing(scene);
  assert.deepEqual(await res.json(), { tags: ["", "", "whispering", ""] });
  assert.ok(tags.includes("") && tags.every(tag => /^[a-z]*$/.test(tag)));
  assert.deepEqual(sent[0].body.text.format.schema.required, ["row3", "row4"]);
  assert.deepEqual(JSON.parse(sent[0].body.input).rows.map(r => r.text), scene.rows.map(r => r.text));
  const silent = await directing({ ...scene, rows: scene.rows.slice(0, 2) });
  assert.deepEqual(await silent.json(), { tags: ["", ""] });
  assert.equal(sent.length, 1);
});

test("reject invalid options, oversized scripts, and attempted stage narration before inference", async t => {
  const sent = stub(t, []);
  for (const body of [
    null, {}, { ...cast, style: "unknown" }, { ...cast, language: "en-US" }, { ...cast, accent: "unknown" },
    { ...cast, used: ["outside-catalog"] }, { ...cast, characters: [] }, { ...cast, characters: [null] },
    { ...cast, characters: [...cast.characters, ...cast.characters] },
    { ...cast, characters: Array.from({ length: 21 }, (_, i) => ({ name: String(i), samples: ["hi"] })) },
    { ...cast, characters: [{ name: "SAM", samples: ["x".repeat(301)] }] },
    { ...cast, characters: [{ name: "SAM", samples: Array(5).fill("Hi") }] }
  ]) assert.equal((await casting(body)).status, 400);
  for (const rows of [
    [], [null], Array(61).fill(scene.rows[0]),
    [{ ...scene.rows[1], perform: true }], [{ ...scene.rows[0], perform: "false" }],
    [{ ...scene.rows[0], text: "x".repeat(10001) }, { ...scene.rows[0], text: "x".repeat(10000) }]
  ]) assert.equal((await directing({ ...scene, rows })).status, 400);
  assert.equal((await direct("/v1/cast", cast, env, [])).status, 503);
  assert.equal(sent.length, 0);
});

test("bad indices, missing cues and freeform output cannot reach speech generation", async t => {
  stub(t, [
    { role1: [99], role2: [2] }, { role1: [1], role3: [2] }, { role1: [], role2: [1] },
    { row3: "[shouting] say this", row4: "" }, { row3: "" }, { row2: "angry", row4: "" },
    Response.json({ status: "incomplete" }), new Response(null, { status: 429 }), new Response(null, { status: 500 })
  ]);
  for (let i = 0; i < 3; i++) assert.equal((await casting(cast)).status, 422);
  for (const code of [422, 422, 422, 422, 429, 502]) assert.equal((await directing(scene)).status, code);
});

const automatic = {
  language: "en", style: "auto", accent: "auto", used: [], clarify: true,
  characters: [
    { name: "ALEX", samples: ["Can I come in?"] },
    { name: "JEAN", samples: ["Sit down."], context: ["[Jean comforts her daughter.]"] },
    { name: "ROBIN", samples: ["It's been so long."], context: ["[A flashback to Robin's youth.]"] }
  ]
};

test("automatic casting partitions the cast and asks only constrained per-role questions", async t => {
  const sent = stub(t, [{
    role1: { question: "gender", choices: [3] },
    role2: { question: "", choices: [3] },
    role3: { question: "age", choices: [2] }
  }, { row3: "quiet", row4: "" }, { row3: "whispering", row4: "" }]);
  const res = await casting(automatic);
  assert.deepEqual(await res.json(), {
    cast: [{ name: "JEAN", voiceId: "v3" }],
    questions: [{ name: "ALEX", kind: "gender" }, { name: "ROBIN", kind: "age" }]
  });
  const { input, text } = sent[0].body;
  assert.deepEqual(JSON.parse(input).roles[1].context, automatic.characters[1].context);
  assert.deepEqual(text.format.schema.$defs.choice.properties.question.enum, ["", "gender", "age"]);
  assert.equal((await directing({ ...scene, style: "auto" })).status, 422);
  const directed = await directing({ ...scene, style: "auto" });
  assert.deepEqual(await directed.json(), { tags: ["", "", "whispering", ""] });
  assert.equal(JSON.parse(sent[2].body.input).style, "auto");
});

test("answers prevent repeated questions and control matching across exhausted voice pools", async t => {
  const catalog = [...voices,
    { ...voices[1], id: "v4", age: "young" },
    { ...voices[0], id: "v5", gender: "neutral", age: "middle_aged" }
  ];
  const sent = stub(t, [{
    role1: { question: "gender", choices: [1] },
    role2: { question: "", choices: [1] },
    role3: { question: "age", choices: [2] },
    role4: { question: "gender", choices: [3] },
    role5: { question: "age", choices: [2] }
  }]);
  const characters = [
    { kind: "gender", value: "male" }, { kind: "gender", value: "neutral" },
    { kind: "age", value: "young" }, { kind: "gender", value: "auto" },
    { kind: "age", value: "auto" }
  ].map((answer, i) => ({ name: "Actor " + i, samples: ["Hello"], answer }));
  const res = await direct("/v1/cast", {
    ...automatic, characters, used: ["v2", "v4", "v4", "v5", "v5"]
  }, env, catalog);
  const output = await res.json();
  assert.deepEqual(output.questions, []);
  assert.deepEqual(output.cast.map(v => v.voiceId), ["v2", "v5", "v4", "v3", "v1"]);
  assert.deepEqual(JSON.parse(sent[0].body.input).roles.map(r => r.answer), characters.map(c => c.answer));
});

test("invalid clarification input or unconstrained model questions fail closed", async t => {
  const sent = stub(t, [
    { role1: { question: "What accent?", choices: [1] } },
    { role1: { question: ["gender", "age"], choices: [2] } },
    { role1: { question: "gender", choices: [] } },
    { role2: { question: "gender", choices: [3] } }
  ]);
  const role = automatic.characters[0];
  for (const fragment of [
    { answer: null }, { answer: { kind: "accent", value: "auto" } },
    { answer: { kind: "age", value: "male" } }, { answer: { kind: "gender", value: "old" } },
    { context: "text" }, { context: [""] }, { context: Array(4).fill("text") }, { context: ["x".repeat(301)] }
  ]) {
    assert.equal((await casting({ ...automatic, characters: [{ ...role, ...fragment }] })).status, 400);
  }
  assert.equal((await casting({ ...automatic, clarify: "true" })).status, 400);
  assert.equal(sent.length, 0);
  for (let i = 0; i < 4; i++) {
    assert.equal((await casting({ ...automatic, characters: [role] })).status, 422);
  }
});

test("a literal family role resolves a redundant gender question but a job or a name does not", async t => {
  stub(t, [Object.fromEntries([1,2,3,4].map(i => ["role" + i, { question: "gender", choices: [2] }]))]);
  const res = await casting({ ...automatic, characters: ["Mother", "PADRE", "ALEX", "DOCTOR"].map(name =>
    ({ name, samples: ["Good evening."] })) });
  const {cast, questions} = await res.json();
  assert.deepEqual(questions, [{name:"ALEX",kind:"gender"}, {name:"DOCTOR",kind:"gender"}]);
  assert.deepEqual(cast.map(entry => voices.find(v => v.id === entry.voiceId).gender),["female","male"]);
});
