// End-to-end test of the API on a local copy of the Worker and database (wrangler dev).
// Signs in as Ryan, Jo and Sam with test-only sign-in, links them with invite codes,
// writes Jo's workout, does it together and checks last time, max weight and estimated 1-rep max.
// Run with: npm test  (no Cloudflare account or API key needed)

import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { spawn, execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const PORT = 8790 + Math.floor(Math.random() * 100);
const BASE = `http://127.0.0.1:${PORT}`;
const persist = mkdtempSync(join(tmpdir(), "dadbod-d1-"));
let server;

before(async () => {
  const cwd = new URL("..", import.meta.url).pathname;
  execFileSync("npx", ["wrangler", "d1", "migrations", "apply", "dadbod", "--local", "--persist-to", persist], {
    cwd, stdio: "ignore", env: { ...process.env, CI: "1" },
  });
  server = spawn("npx", ["wrangler", "dev", "--local", "--port", String(PORT), "--persist-to", persist,
    "--var", "DEV_AUTH:1", "--var", "ANTHROPIC_API_KEY:"], { cwd, stdio: "ignore", detached: true });
  for (let i = 0; i < 120; i++) {
    try { if ((await fetch(BASE + "/")).ok) return; } catch {}
    await new Promise((r) => setTimeout(r, 500));
  }
  throw new Error("wrangler dev didn't start");
});

after(() => {
  try { process.kill(-server.pid); } catch {}
  rmSync(persist, { recursive: true, force: true });
});

async function call(token, method, path, body) {
  const res = await fetch(BASE + path, {
    method,
    headers: { "Content-Type": "application/json", ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const data = await res.json().catch(() => null);
  return { status: res.status, data };
}

const signIn = async (name) => (await call(null, "POST", "/auth/dev", { name })).data;

test("a whole training day", async () => {
  assert.equal((await call(null, "GET", "/me")).status, 401);

  const ryan = await signIn("Ryan");
  const jo = await signIn("Jo");
  const sam = await signIn("Sam");
  assert.equal(ryan.data, undefined);
  assert.match(ryan.token, /^[0-9a-f]{64}$/);

  // Ryan invites Jo as his trainer; Jo invites Sam as a client.
  const inv = await call(ryan.token, "POST", "/invites", { kind: "trainer" });
  assert.match(inv.data.code, /^[A-Z2-9]{6}$/);
  const own = await call(ryan.token, "POST", "/invites/accept", { code: inv.data.code });
  assert.equal(own.status, 400);
  const acc = await call(jo.token, "POST", "/invites/accept", { code: inv.data.code.toLowerCase() });
  assert.equal(acc.status, 200);
  assert.deepEqual(acc.data.clients.map((c) => c.name), ["Ryan"]);
  assert.equal((await call(sam.token, "POST", "/invites/accept", { code: inv.data.code })).status, 404, "codes work once");
  const inv2 = await call(jo.token, "POST", "/invites", { kind: "client" });
  await call(sam.token, "POST", "/invites/accept", { code: inv2.data.code });
  const meA = await call(jo.token, "GET", "/me");
  assert.deepEqual(meA.data.clients.map((c) => c.name), ["Ryan", "Sam"]);
  const meR = await call(ryan.token, "GET", "/me");
  assert.deepEqual(meR.data.trainers.map((c) => c.name), ["Jo"]);

  // Clients can't see each other.
  assert.equal((await call(ryan.token, "GET", `/progress?user=${sam.user.id}`)).status, 403);

  // Jo writes the workout. Without the AI, simple rules read it.
  const text = "Wall squat warmup\nwall mobility\nSmith Squat 3x10\nRDL\nLunges\nbox jumps\ncopenhagens\ncable leg pulls\ncourtsey step ups\nHam curl";
  const read = await call(jo.token, "POST", "/interpret", { text });
  assert.equal(read.status, 200);
  assert.equal(read.data.items.length, 10);
  const squat = read.data.items[2];
  assert.equal(squat.name, "Smith Squat");
  assert.equal(squat.prescription, "3x10");
  assert.equal(squat.kind, "weight");
  assert.equal(squat.source, "guess");
  // Jo fixes the spelling of one before saving.
  read.data.items[8].name = "Curtsy Step-Up";

  const saved = await call(jo.token, "POST", "/workouts", { title: "Leg day A", text, saved: true, items: read.data.items });
  assert.equal(saved.status, 200);
  assert.equal(saved.data.items.length, 10);
  assert.equal(saved.data.items[8].exercise.name, "Curtsy Step-Up");

  // The same lines are now recognized without any AI, including the corrected one.
  const again = await call(ryan.token, "POST", "/interpret", { text: "smith squats\ncourtsey step ups\nHam Curls" });
  assert.deepEqual(again.data.items.map((i) => [i.name, i.source]), [
    ["Smith Squat", "alias"], ["Curtsy Step-Up", "alias"], ["Ham Curl", "alias"],
  ]);

  // Jo's workout is hers until she shares it.
  assert.deepEqual((await call(ryan.token, "GET", "/workouts")).data, []);
  assert.equal((await call(ryan.token, "GET", `/workouts/${saved.data.id}`)).status, 404);
  const shared = await call(jo.token, "PUT", `/workouts/${saved.data.id}/shares`, { people: [ryan.user.id, "someone-else"] });
  assert.deepEqual(shared.data.sharedWith, [ryan.user.id], "only her own people");

  // Ryan sees Jo's shared workout in his library; Sam doesn't.
  const lib = await call(ryan.token, "GET", "/workouts");
  assert.deepEqual(lib.data.map((w) => w.title), ["Leg day A"]);
  assert.deepEqual(lib.data[0].sharedWith, [], "who else has it is Jo's business");
  assert.deepEqual((await call(sam.token, "GET", "/workouts")).data, []);
  assert.equal((await call(ryan.token, "PATCH", `/workouts/${saved.data.id}`, { title: "Mine now" })).status, 403);

  // A client can't start a session for someone else.
  const bad = await call(ryan.token, "POST", "/sessions", { workoutId: saved.data.id, people: [sam.user.id] });
  assert.equal(bad.status, 403);

  // Last week: Ryan alone.
  const s1 = await call(jo.token, "POST", "/sessions", { workoutId: saved.data.id, date: "2026-12-03", people: [ryan.user.id] });
  assert.equal(s1.status, 200);
  await call(ryan.token, "PUT", `/sessions/${s1.data.id}/sets`, {
    userId: ryan.user.id, position: 2,
    sets: [{ weight: 135, reps: 10 }, { weight: 155, reps: 8 }, { weight: 155, reps: 8 }],
  });
  await call(ryan.token, "POST", `/sessions/${s1.data.id}/finish`);

  // Today: Ryan and Sam together.
  const s2 = await call(jo.token, "POST", "/sessions", { workoutId: saved.data.id, date: "2026-12-10", people: [ryan.user.id, sam.user.id] });
  assert.equal(s2.status, 200);
  const squatToday = s2.data.items[2];
  const ryanSquat = squatToday.people.find((p) => p.userId === ryan.user.id);
  assert.equal(ryanSquat.lastTime.date, "2026-12-03");
  assert.equal(ryanSquat.lastTime.sets.length, 3);
  assert.equal(ryanSquat.maxWeight, 155);
  assert.equal(ryanSquat.maxWeightReps, 8);
  assert.equal(ryanSquat.bestE1rm, 196.3);
  assert.equal(squatToday.people.find((p) => p.userId === sam.user.id).lastTime, null);

  // Ryan logs his own and Sam's sets (they train together); Sam logs a plank.
  assert.equal((await call(ryan.token, "PUT", `/sessions/${s2.data.id}/sets`, {
    userId: ryan.user.id, position: 2, sets: [{ weight: 165, reps: 8 }, { weight: 175, reps: 6 }],
  })).status, 200);
  assert.equal((await call(ryan.token, "PUT", `/sessions/${s2.data.id}/sets`, {
    userId: sam.user.id, position: 2, sets: [{ weight: 95, reps: 10 }],
  })).status, 200);
  await call(sam.token, "PUT", `/sessions/${s2.data.id}/sets`, { userId: sam.user.id, position: 6, sets: [{ seconds: 30 }, { seconds: 40 }] });

  // Add an exercise mid-session.
  const added = await call(jo.token, "POST", `/sessions/${s2.data.id}/items`, { name: "farmer carry", kind: "timed" });
  assert.equal(added.data.items.at(-1).exercise.name, "Farmer Carry");

  // Progress: Ryan's Smith squat went up.
  const prog = await call(ryan.token, "GET", "/progress");
  const sq = prog.data.find((p) => p.exercise.name === "Smith Squat");
  assert.equal(sq.maxWeight, 175);
  assert.equal(sq.bestE1rm, 210);   // 175 x 6
  assert.equal(sq.days, 2);
  // Jo sees Ryan's and Sam's progress; Sam's plank counts in seconds.
  assert.equal((await call(jo.token, "GET", `/progress?user=${ryan.user.id}`)).status, 200);
  const sp = await call(jo.token, "GET", `/progress?user=${sam.user.id}`);
  assert.equal(sp.data.find((p) => p.exercise.kind === "timed").bestSeconds, 40);

  const hist = await call(ryan.token, "GET", `/progress/${sq.exercise.id}`);
  assert.deepEqual(hist.data.points.map((p) => p.e1rm), [196.3, 210]);
  assert.equal(hist.data.sessions[0].date, "2026-12-10");

  const list = await call(ryan.token, "GET", "/sessions");
  assert.deepEqual(list.data.map((s) => s.date), ["2026-12-10", "2026-12-03"]);
  assert.equal(list.data[0].people, "Ryan, Sam");

  // Strangers see nothing.
  const stranger = await signIn("Stranger");
  assert.equal((await call(stranger.token, "GET", `/sessions/${s2.data.id}`)).status, 404);
  assert.equal((await call(stranger.token, "GET", `/workouts/${saved.data.id}`)).status, 404);
  assert.deepEqual((await call(stranger.token, "GET", "/workouts")).data, []);

  // Deleting an account.
  assert.equal((await call(stranger.token, "DELETE", "/me")).status, 200);
  assert.equal((await call(stranger.token, "GET", "/me")).status, 401);
});

test("imported history is taken over with a claim code", async () => {
  // A placeholder person with one old set, as an import makes them.
  const t = "2026-06-05T15:00:00Z";
  const sql = [
    `INSERT INTO users (id, apple_sub, name, created_at) VALUES ('old-pat', NULL, 'Pat', '${t}')`,
    `INSERT INTO claims (code, user_id, created_at) VALUES ('PATPAT', 'old-pat', '${t}')`,
    `INSERT INTO exercises (id, name, kind, created_by, created_at) VALUES ('old-ex', 'Old Press', 'weight', NULL, '${t}')`,
    `INSERT INTO sessions (id, workout_id, title, date, created_by, created_at, finished_at) VALUES ('old-s', NULL, 'Old day', '2026-06-05', 'old-pat', '${t}', '${t}')`,
    `INSERT INTO session_items (session_id, position, exercise_id, line, prescription) VALUES ('old-s', 0, 'old-ex', 'Old Press', NULL)`,
    `INSERT INTO session_people (session_id, user_id) VALUES ('old-s', 'old-pat')`,
    `INSERT INTO sets (session_id, user_id, position, set_no, exercise_id, date, weight, reps, seconds, done, updated_at) VALUES ('old-s', 'old-pat', 0, 1, 'old-ex', '2026-06-05', 100, 5, NULL, 1, '${t}')`,
  ].join("; ");
  execFileSync("npx", ["wrangler", "d1", "execute", "dadbod", "--local", "--persist-to", persist, "--command", sql], {
    cwd: new URL("..", import.meta.url).pathname, stdio: "ignore", env: { ...process.env, CI: "1" },
  });

  const pat = await signIn("Patricia");
  const claimed = await call(pat.token, "POST", "/invites/accept", { code: "patpat" });
  assert.equal(claimed.status, 200);
  const prog = await call(pat.token, "GET", "/progress");
  const press = prog.data.find((e) => e.exercise.name === "Old Press");
  assert.ok(press, "the imported lift is now Patricia's");
  assert.equal(press.maxWeight, 100);
  assert.equal((await call(pat.token, "POST", "/invites/accept", { code: "PATPAT" })).status, 404, "claim codes work once");
});

test("exercise tags, merging duplicates and switching a line to timed", async () => {
  const kim = await signIn("Kim");
  const items = [
    { line: "Copenhagens", exerciseId: null, name: "Copenhagen Hold", kind: "weight", tags: { bodyPart: "core", movement: "other", role: "accessory", equipment: "bodyweight" } },
    { line: "Copenhagen plank 30s", exerciseId: null, name: "Copenhagen Plank", kind: "timed" },
  ];
  const w = await call(kim.token, "POST", "/workouts", { title: "Core", items });
  assert.equal(w.status, 200);
  const [hold, plank] = w.data.items.map((i) => i.exercise);

  // New exercises keep the tags they were given; bad tag values are refused.
  let list = (await call(kim.token, "GET", "/exercises")).data;
  assert.deepEqual(list.find((e) => e.id === hold.id).tags, { bodyPart: "core", movement: "other", role: "accessory", equipment: "bodyweight" });
  assert.equal((await call(kim.token, "PATCH", `/exercises/${plank.id}`, { tags: { bodyPart: "elbows" } })).status, 400);
  const tagged = await call(kim.token, "PATCH", `/exercises/${plank.id}`, { tags: { bodyPart: "core", role: null } });
  assert.equal(tagged.data.tags.bodyPart, "core");

  // Log the plank for time, then fold it into the hold.
  const s = await call(kim.token, "POST", "/sessions", { workoutId: w.data.id, date: "2026-12-12" });
  await call(kim.token, "PUT", `/sessions/${s.data.id}/sets`, { userId: kim.user.id, position: 1, sets: [{ seconds: 30 }] });
  const merged = await call(kim.token, "POST", `/exercises/${plank.id}/merge`, { into: hold.id });
  assert.equal(merged.status, 200);
  list = (await call(kim.token, "GET", "/exercises")).data;
  assert.ok(!list.some((e) => e.id === plank.id), "the duplicate is gone");
  assert.ok(list.find((e) => e.id === hold.id).aliases.includes("copenhagen plank"), "its name still finds the exercise");

  // The plank line is now the hold, still logged for time; it can be switched to weighted and back.
  let session = (await call(kim.token, "GET", `/sessions/${s.data.id}`)).data;
  assert.equal(session.items[1].exercise.id, hold.id);
  assert.equal(session.items[1].kind, "timed");
  assert.equal(session.items[1].people[0].sets[0].seconds, 30);
  session = (await call(kim.token, "PATCH", `/sessions/${s.data.id}/items/1`, { kind: "weight" })).data;
  assert.equal(session.items[1].kind, "weight");
  assert.equal(session.items[1].lineKind, null);
  session = (await call(kim.token, "PATCH", `/sessions/${s.data.id}/items/0`, { kind: "timed" })).data;
  assert.equal(session.items[0].kind, "timed");
  assert.equal((await call(kim.token, "PATCH", `/sessions/${s.data.id}/items/0`, { kind: "sideways" })).status, 400);
});

test("warm-up and working sections", async () => {
  const lee = await signIn("Lee");
  const items = [
    { line: "Goblet squat 3x10", exerciseId: null, name: "Goblet Squat", kind: "weight" },
    { line: "90/90", exerciseId: null, name: "90/90", kind: "checkoff", section: "warmup" },
    { line: "RDL", exerciseId: null, name: "Romanian Deadlift", kind: "weight", section: "work" },
  ];
  const w = await call(lee.token, "POST", "/workouts", { title: "Legs", items });
  assert.equal(w.status, 200);
  // Warm-up first, then the working sets in the order written.
  assert.deepEqual(w.data.items.map((i) => [i.exercise.name, i.section]),
    [["90/90", "warmup"], ["Goblet Squat", "work"], ["Romanian Deadlift", "work"]]);
  const s = await call(lee.token, "POST", "/sessions", { workoutId: w.data.id });
  assert.deepEqual(s.data.items.map((i) => i.section), ["warmup", "work", "work"]);
  const added = await call(lee.token, "POST", `/sessions/${s.data.id}/items`, { name: "Band Walk", kind: "checkoff", section: "warmup" });
  assert.equal(added.data.items.at(-1).section, "warmup");
});

test("every workout is saved, and a past one can be repeated", async () => {
  const max = await signIn("Max");
  const w = await call(max.token, "POST", "/workouts", { title: "Pull day", items: [
    { line: "Rows", exerciseId: null, name: "Cable Row", kind: "weight" },
    { line: "Band walks", exerciseId: null, name: "Band Walk", kind: "checkoff", section: "warmup" },
  ] });
  const listed = (await call(max.token, "GET", "/workouts")).data;
  assert.ok(listed.some((x) => x.id === w.data.id), "written workouts are in Workouts without saving them");

  const s = await call(max.token, "POST", "/sessions", { workoutId: w.data.id, date: "2026-12-01" });
  await call(max.token, "PUT", `/sessions/${s.data.id}/sets`, { userId: max.user.id, position: 1, sets: [{ weight: 100, reps: 10 }] });
  await call(max.token, "PATCH", `/sessions/${s.data.id}/items/1`, { kind: "timed" });
  await call(max.token, "PUT", `/sessions/${s.data.id}/sets`, { userId: max.user.id, position: 0, sets: [{ done: true }] });
  await call(max.token, "POST", `/sessions/${s.data.id}/finish`);

  const again = await call(max.token, "POST", `/sessions/${s.data.id}/repeat`, { date: "2026-12-08" });
  assert.equal(again.status, 200);
  assert.notEqual(again.data.id, s.data.id);
  assert.equal(again.data.title, "Pull day");
  assert.equal(again.data.date, "2026-12-08");
  assert.equal(again.data.finishedAt, null);
  assert.deepEqual(again.data.items.map((i) => [i.exercise.name, i.section, i.kind]),
    [["Band Walk", "warmup", "checkoff"], ["Cable Row", "work", "timed"]]);
  assert.deepEqual(again.data.items[1].people[0].sets, [], "a repeat starts with no sets logged");
  assert.equal(again.data.items[1].people[0].lastTime.sets[0].weight, 100, "and shows last time");
  assert.equal((await call((await signIn("Stranger")).token, "POST", `/sessions/${s.data.id}/repeat`, {})).status, 404);
});

test("finishing logs only what was done", async () => {
  const ana = await signIn("Ana");
  const w = await call(ana.token, "POST", "/workouts", { title: "Mix", items: [
    { line: "Squat", exerciseId: null, name: "Goblet Squat", kind: "weight" },
    { line: "Lunges", exerciseId: null, name: "Walking Lunge", kind: "bodyweight" },
    { line: "Plank", exerciseId: null, name: "Plank", kind: "timed" },
    { line: "Curl", exerciseId: null, name: "DB Curl", kind: "weight" },
  ] });
  const s = (await call(ana.token, "POST", "/sessions", { workoutId: w.data.id })).data;
  const put = (position, sets) => call(ana.token, "PUT", `/sessions/${s.id}/sets`, { userId: ana.user.id, position, sets });
  await put(0, [{ weight: 50, reps: 10 }, { weight: 50, reps: 10, done: false }]); // one done, one not
  await put(1, [{ reps: 12, done: false }]); // opened but never ticked
  await put(3, [{ weight: 25, reps: 10 }]);
  const del = await call(ana.token, "DELETE", `/sessions/${s.id}/items/3`);
  assert.deepEqual(del.data.items.map((i) => i.exercise.name), ["Goblet Squat", "Walking Lunge", "Plank"]);
  const done = (await call(ana.token, "POST", `/sessions/${s.id}/finish`)).data;
  assert.ok(done.finishedAt);
  assert.deepEqual(done.items.map((i) => i.exercise.name), ["Goblet Squat"], "only what was done is kept");
  assert.equal(done.items[0].people[0].sets.length, 1, "unticked sets are dropped");
});

test("an empty workout built as it goes is saved as a workout when it's logged", async () => {
  const bo = await signIn("Bo");
  const s = (await call(bo.token, "POST", "/sessions", { title: "Tuesday, Dec 15", date: "2026-12-15" })).data;
  assert.equal(s.workoutId, null);
  assert.deepEqual(s.items, []);
  assert.equal(s.title, "Tuesday, Dec 15");

  // A new exercise with no kind gets a guess from its name.
  const a = (await call(bo.token, "POST", `/sessions/${s.id}/items`, { name: "glute thrusters", section: "work" })).data;
  assert.equal(a.items[0].exercise.name, "Glute Thrusters");
  // Matched by hand to an existing exercise: the typed name is remembered as its nickname.
  const plank = (await call(bo.token, "POST", `/sessions/${s.id}/items`, { name: "Plank", kind: "timed" })).data.items[1].exercise;
  await call(bo.token, "POST", `/sessions/${s.id}/items`, { exerciseId: plank.id, line: "front hold", name: "Plank" });
  const read = (await call(bo.token, "POST", "/interpret", { text: "front hold" })).data.items[0];
  assert.equal(read.exerciseId, plank.id, "the typed name is now a nickname");

  const put = (position, sets) => call(bo.token, "PUT", `/sessions/${s.id}/sets`, { userId: bo.user.id, position, sets });
  await put(0, [{ weight: 40, reps: 10 }]);
  await put(2, [{ seconds: 45 }]);
  const done = (await call(bo.token, "POST", `/sessions/${s.id}/finish`)).data;
  assert.ok(done.workoutId, "logging it makes it a workout");
  const w = (await call(bo.token, "GET", `/workouts/${done.workoutId}`)).data;
  assert.equal(w.title, "Tuesday, Dec 15");
  assert.deepEqual(w.items.map((i) => i.exercise.name), ["Glute Thrusters", "Plank"]);
  const list = (await call(bo.token, "GET", "/workouts")).data;
  assert.ok(list.some((x) => x.id === done.workoutId), "it's in Workouts, ready to do again");
});

test("the privacy and support pages are public", async () => {
  for (const [path, words] of [["/privacy", "Privacy policy"], ["/support", "support"]]) {
    const res = await fetch(BASE + path);
    assert.equal(res.status, 200);
    assert.match(res.headers.get("content-type") ?? "", /text\/html/);
    const html = await res.text();
    assert.ok(html.includes(words), path);
    assert.ok(html.includes("Anthropic") || path === "/support");
  }
});

test("a workout can be read without the AI", async () => {
  const me = await signIn("NoAI");
  const r = await call(me.token, "POST", "/interpret", { text: "zercher carry 3x20m", ai: false });
  assert.equal(r.status, 200);
  assert.equal(r.data.items.length, 1);
  assert.equal(r.data.items[0].source, "guess");
});

test("workouts are shared by the person who wrote them", async () => {
  const kim = await signIn("Coach Wren");
  const ann = await signIn("Client Ida");
  const bo = await signIn("Client Otto");
  for (const client of [ann, bo]) {
    const inv = await call(kim.token, "POST", "/invites", { kind: "client" });
    await call(client.token, "POST", "/invites/accept", { code: inv.data.code });
  }
  const items = [{ line: "Rows", exerciseId: null, name: "Cable Row", kind: "weight" }];
  const w = (await call(kim.token, "POST", "/workouts", { title: "Back day", items })).data;
  const titles = async (who) => (await call(who.token, "GET", "/workouts")).data.map((x) => x.title);

  // Doing it with Ann shares it with her, not with Bo.
  await call(kim.token, "POST", "/sessions", { workoutId: w.id, date: "2026-12-01", people: [ann.user.id] });
  assert.deepEqual(await titles(ann), ["Back day"]);
  assert.deepEqual(await titles(bo), []);
  const mine = (await call(kim.token, "GET", "/workouts")).data.find((x) => x.id === w.id);
  assert.deepEqual(mine.sharedWith, [ann.user.id]);
  assert.equal(mine.lastDone, "2026-12-01");

  // Ann's own workouts stay hers: Kim doesn't see them unless Ann shares.
  const annsOwn = (await call(ann.token, "POST", "/workouts", { title: "Ann's arms", items })).data;
  assert.deepEqual(await titles(kim), ["Back day"]);
  await call(ann.token, "PUT", `/workouts/${annsOwn.id}/shares`, { people: [kim.user.id] });
  assert.deepEqual((await titles(kim)).sort(), ["Ann's arms", "Back day"]);

  // Someone it was shared with can't pass it on, but can start it for themselves.
  assert.equal((await call(ann.token, "PUT", `/workouts/${w.id}/shares`, { people: [kim.user.id] })).status, 403);
  const solo = await call(ann.token, "POST", "/sessions", { workoutId: w.id, date: "2026-12-02" });
  assert.equal(solo.status, 200);

  // Kim shares it with Bo too, then takes it back from Ann.
  await call(kim.token, "PUT", `/workouts/${w.id}/shares`, { people: [bo.user.id] });
  assert.deepEqual(await titles(bo), ["Back day"]);
  assert.deepEqual(await titles(ann), ["Ann's arms"]);
  assert.equal((await call(ann.token, "GET", `/workouts/${w.id}`)).status, 404);
  assert.ok((await call(ann.token, "GET", `/sessions/${solo.data.id}`)).status === 200, "what Ann already did stays hers");

  // Bo takes it out of his own Workouts: it's still Kim's, and still shared with nobody else.
  const removed = await call(bo.token, "PATCH", `/workouts/${w.id}`, { saved: false });
  assert.equal(removed.status, 200);
  assert.deepEqual(await titles(bo), []);
  assert.ok((await titles(kim)).includes("Back day"));

  // Unlinking stops the sharing both ways.
  await call(kim.token, "PUT", `/workouts/${w.id}/shares`, { people: [bo.user.id] });
  await call(kim.token, "DELETE", `/people/${bo.user.id}`);
  assert.deepEqual(await titles(bo), []);
  const after = (await call(kim.token, "GET", "/workouts")).data.find((x) => x.id === w.id);
  assert.deepEqual(after.sharedWith, []);
});
