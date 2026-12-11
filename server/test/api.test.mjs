// End-to-end test of the API on a local copy of the Worker and database (wrangler dev).
// Signs in as Ryan, Alisha and Sabrina with test-only sign-in, links them with invite codes,
// writes Alisha's workout, does it together and checks last time, max weight and estimated 1-rep max.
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
  const alisha = await signIn("Alisha");
  const sabrina = await signIn("Sabrina");
  assert.equal(ryan.data, undefined);
  assert.match(ryan.token, /^[0-9a-f]{64}$/);

  // Ryan invites Alisha as his trainer; Alisha invites Sabrina as a client.
  const inv = await call(ryan.token, "POST", "/invites", { kind: "trainer" });
  assert.match(inv.data.code, /^[A-Z2-9]{6}$/);
  const own = await call(ryan.token, "POST", "/invites/accept", { code: inv.data.code });
  assert.equal(own.status, 400);
  const acc = await call(alisha.token, "POST", "/invites/accept", { code: inv.data.code.toLowerCase() });
  assert.equal(acc.status, 200);
  assert.deepEqual(acc.data.clients.map((c) => c.name), ["Ryan"]);
  assert.equal((await call(sabrina.token, "POST", "/invites/accept", { code: inv.data.code })).status, 404, "codes work once");
  const inv2 = await call(alisha.token, "POST", "/invites", { kind: "client" });
  await call(sabrina.token, "POST", "/invites/accept", { code: inv2.data.code });
  const meA = await call(alisha.token, "GET", "/me");
  assert.deepEqual(meA.data.clients.map((c) => c.name), ["Ryan", "Sabrina"]);
  const meR = await call(ryan.token, "GET", "/me");
  assert.deepEqual(meR.data.trainers.map((c) => c.name), ["Alisha"]);

  // Clients can't see each other.
  assert.equal((await call(ryan.token, "GET", `/progress?user=${sabrina.user.id}`)).status, 403);

  // Alisha writes the workout. Without the AI, simple rules read it.
  const text = "Wall squat warmup\nwall mobility\nSmith Squat 3x10\nRDL\nLunges\nbox jumps\ncopenhagens\ncable leg pulls\ncourtsey step ups\nHam curl";
  const read = await call(alisha.token, "POST", "/interpret", { text });
  assert.equal(read.status, 200);
  assert.equal(read.data.items.length, 10);
  const squat = read.data.items[2];
  assert.equal(squat.name, "Smith Squat");
  assert.equal(squat.prescription, "3x10");
  assert.equal(squat.kind, "weight");
  assert.equal(squat.source, "guess");
  // Alisha fixes the spelling of one before saving.
  read.data.items[8].name = "Curtsy Step-Up";

  const saved = await call(alisha.token, "POST", "/workouts", { title: "Leg day A", text, saved: true, items: read.data.items });
  assert.equal(saved.status, 200);
  assert.equal(saved.data.items.length, 10);
  assert.equal(saved.data.items[8].exercise.name, "Curtsy Step-Up");

  // The same lines are now recognized without any AI, including the corrected one.
  const again = await call(ryan.token, "POST", "/interpret", { text: "smith squats\ncourtsey step ups\nHam Curls" });
  assert.deepEqual(again.data.items.map((i) => [i.name, i.source]), [
    ["Smith Squat", "alias"], ["Curtsy Step-Up", "alias"], ["Ham Curl", "alias"],
  ]);

  // Ryan sees Alisha's saved workout in his library.
  const lib = await call(ryan.token, "GET", "/workouts");
  assert.deepEqual(lib.data.map((w) => w.title), ["Leg day A"]);

  // A client can't start a session for someone else.
  const bad = await call(ryan.token, "POST", "/sessions", { workoutId: saved.data.id, people: [sabrina.user.id] });
  assert.equal(bad.status, 403);

  // Last week: Ryan alone.
  const s1 = await call(alisha.token, "POST", "/sessions", { workoutId: saved.data.id, date: "2026-12-03", people: [ryan.user.id] });
  assert.equal(s1.status, 200);
  await call(ryan.token, "PUT", `/sessions/${s1.data.id}/sets`, {
    userId: ryan.user.id, position: 2,
    sets: [{ weight: 135, reps: 10 }, { weight: 155, reps: 8 }, { weight: 155, reps: 8 }],
  });
  await call(ryan.token, "POST", `/sessions/${s1.data.id}/finish`);

  // Today: Ryan and Sabrina together.
  const s2 = await call(alisha.token, "POST", "/sessions", { workoutId: saved.data.id, date: "2026-12-10", people: [ryan.user.id, sabrina.user.id] });
  assert.equal(s2.status, 200);
  const squatToday = s2.data.items[2];
  const ryanSquat = squatToday.people.find((p) => p.userId === ryan.user.id);
  assert.equal(ryanSquat.lastTime.date, "2026-12-03");
  assert.equal(ryanSquat.lastTime.sets.length, 3);
  assert.equal(ryanSquat.maxWeight, 155);
  assert.equal(ryanSquat.maxWeightReps, 8);
  assert.equal(ryanSquat.bestE1rm, 196.3);
  assert.equal(squatToday.people.find((p) => p.userId === sabrina.user.id).lastTime, null);

  // Ryan logs his own and Sabrina's sets (they train together); Sabrina logs a plank.
  assert.equal((await call(ryan.token, "PUT", `/sessions/${s2.data.id}/sets`, {
    userId: ryan.user.id, position: 2, sets: [{ weight: 165, reps: 8 }, { weight: 175, reps: 6 }],
  })).status, 200);
  assert.equal((await call(ryan.token, "PUT", `/sessions/${s2.data.id}/sets`, {
    userId: sabrina.user.id, position: 2, sets: [{ weight: 95, reps: 10 }],
  })).status, 200);
  await call(sabrina.token, "PUT", `/sessions/${s2.data.id}/sets`, { userId: sabrina.user.id, position: 6, sets: [{ seconds: 30 }, { seconds: 40 }] });

  // Add an exercise mid-session.
  const added = await call(alisha.token, "POST", `/sessions/${s2.data.id}/items`, { name: "farmer carry", kind: "timed" });
  assert.equal(added.data.items.at(-1).exercise.name, "Farmer Carry");

  // Progress: Ryan's Smith squat went up.
  const prog = await call(ryan.token, "GET", "/progress");
  const sq = prog.data.find((p) => p.exercise.name === "Smith Squat");
  assert.equal(sq.maxWeight, 175);
  assert.equal(sq.bestE1rm, 210);   // 175 x 6
  assert.equal(sq.days, 2);
  // Alisha sees Ryan's and Sabrina's progress; Sabrina's plank counts in seconds.
  assert.equal((await call(alisha.token, "GET", `/progress?user=${ryan.user.id}`)).status, 200);
  const sp = await call(alisha.token, "GET", `/progress?user=${sabrina.user.id}`);
  assert.equal(sp.data.find((p) => p.exercise.kind === "timed").bestSeconds, 40);

  const hist = await call(ryan.token, "GET", `/progress/${sq.exercise.id}`);
  assert.deepEqual(hist.data.points.map((p) => p.e1rm), [196.3, 210]);
  assert.equal(hist.data.sessions[0].date, "2026-12-10");

  const list = await call(ryan.token, "GET", "/sessions");
  assert.deepEqual(list.data.map((s) => s.date), ["2026-12-10", "2026-12-03"]);
  assert.equal(list.data[0].people, "Ryan, Sabrina");

  // Strangers see nothing.
  const stranger = await signIn("Stranger");
  assert.equal((await call(stranger.token, "GET", `/sessions/${s2.data.id}`)).status, 404);
  assert.equal((await call(stranger.token, "GET", `/workouts/${saved.data.id}`)).status, 404);
  assert.deepEqual((await call(stranger.token, "GET", "/workouts")).data, []);

  // Deleting an account.
  assert.equal((await call(stranger.token, "DELETE", "/me")).status, 200);
  assert.equal((await call(stranger.token, "GET", "/me")).status, 401);
});
