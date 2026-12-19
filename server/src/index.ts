// DadBod's server: a Cloudflare Worker in front of a D1 database.
// The iPhone app talks JSON to these routes; every route but sign-in needs a Bearer token.

import { authenticate, inviteCode, issueToken, sha256, verifyAppleToken } from "./auth";
import type { Env } from "./env";
import { type Exercise, interpret } from "./interpret";
import { privacyPage, supportPage } from "./pages";
import { dailyPoints, type SetRow, shiftDate, summarize } from "./strength";
import { guessKind, KINDS, type Kind, normalize, TAG_COLUMNS, type TagName, TAGS, tagValue, titleCase } from "./text";

/** 'warmup' for the warm-up part of a workout; null for the working sets. */
const sectionOf = (v: unknown): "warmup" | null => (v === "warmup" ? "warmup" : null);
const kindOrNull = (v: unknown): Kind | null => ((KINDS as string[]).includes(v as string) ? (v as Kind) : null);

class HttpError extends Error {
  constructor(public status: number, message: string) { super(message); }
}

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "Content-Type": "application/json" } });

const now = () => new Date().toISOString();
const newId = () => crypto.randomUUID();
const isDate = (s: unknown): s is string => typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s);
const today = () => new Date().toISOString().slice(0, 10);

async function body<T>(req: Request): Promise<T> {
  try { return (await req.json()) as T; } catch { throw new HttpError(400, "Expected JSON"); }
}

function str(v: unknown, field: string, max = 200): string {
  if (typeof v !== "string" || !v.trim()) throw new HttpError(400, `${field} is required`);
  return v.trim().slice(0, max);
}

function num(v: unknown): number | null {
  if (v === null || v === undefined || v === "") return null;
  const n = Number(v);
  return Number.isFinite(n) && n >= 0 && n < 100_000 ? n : null;
}

// ---------- people and who can see whom ----------

interface Person { id: string; name: string }

async function clientsOf(env: Env, me: string): Promise<Person[]> {
  const { results } = await env.DB.prepare(
    "SELECT u.id, u.name FROM coaching c JOIN users u ON u.id = c.client_id WHERE c.trainer_id = ? ORDER BY u.name",
  ).bind(me).all<Person>();
  return results;
}

async function trainersOf(env: Env, me: string): Promise<Person[]> {
  const { results } = await env.DB.prepare(
    "SELECT u.id, u.name FROM coaching c JOIN users u ON u.id = c.trainer_id WHERE c.client_id = ? ORDER BY u.name",
  ).bind(me).all<Person>();
  return results;
}

/** I can see someone's lifts if it's me or I'm their trainer. */
async function canSee(env: Env, me: string, userId: string): Promise<boolean> {
  if (me === userId) return true;
  const row = await env.DB.prepare("SELECT 1 FROM coaching WHERE trainer_id = ? AND client_id = ?").bind(me, userId).first();
  return row !== null;
}

async function mustSee(env: Env, me: string, userId: string) {
  if (!(await canSee(env, me, userId))) throw new HttpError(403, "Not one of your people");
}

/** In a session, anyone taking part (or a trainer of anyone taking part) can view it and log for everyone in it. */
async function sessionAccess(env: Env, me: string, sessionId: string): Promise<{ people: string[]; date: string; created_by: string | null }> {
  const s = await env.DB.prepare("SELECT date, created_by FROM sessions WHERE id = ?").bind(sessionId).first<{ date: string; created_by: string | null }>();
  if (!s) throw new HttpError(404, "No such session");
  const { results } = await env.DB.prepare("SELECT user_id FROM session_people WHERE session_id = ?").bind(sessionId).all<{ user_id: string }>();
  const people = results.map((r) => r.user_id);
  if (s.created_by === me || people.includes(me)) return { people, ...s };
  for (const p of people) if (await canSee(env, me, p)) return { people, ...s };
  throw new HttpError(404, "No such session");
}

async function me(env: Env, userId: string) {
  const user = await env.DB.prepare("SELECT id, name FROM users WHERE id = ?").bind(userId).first<Person>();
  if (!user) throw new HttpError(401, "Signed out");
  return { user, trainers: await trainersOf(env, userId), clients: await clientsOf(env, userId) };
}

// ---------- exercises and workouts ----------

/** Finds an exercise by name or makes it. */
async function exerciseFor(env: Env, userId: string, item: { exerciseId?: string | null; name?: string; kind?: string; tags?: Record<string, unknown> }): Promise<Exercise> {
  if (item.exerciseId) {
    const ex = await env.DB.prepare("SELECT id, name, kind FROM exercises WHERE id = ?").bind(item.exerciseId).first<Exercise>();
    if (!ex) throw new HttpError(400, "Unknown exercise");
    return ex;
  }
  const name = titleCase(str(item.name, "Exercise name", 80));
  // No kind given (a name typed into a workout): a best guess from the name, fixable later.
  const kind = (KINDS as string[]).includes(item.kind ?? "") ? (item.kind as Kind) : guessKind(name);
  const existing = await env.DB.prepare("SELECT id, name, kind FROM exercises WHERE lower(name) = lower(?)").bind(name).first<Exercise>();
  if (existing) return existing;
  const ex: Exercise = { id: newId(), name, kind };
  const t = item.tags ?? {};
  await env.DB.prepare("INSERT INTO exercises (id, name, kind, created_by, created_at, body_part, movement, role, equipment) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)")
    .bind(ex.id, ex.name, ex.kind, userId, now(), tagValue("bodyPart", t.bodyPart), tagValue("movement", t.movement), tagValue("role", t.role), tagValue("equipment", t.equipment)).run();
  await remember(env, ex.name, ex.id);
  return ex;
}

/** Remembers that a line (or a name) means this exercise. A later correction replaces it. */
async function remember(env: Env, text: string, exerciseId: string) {
  const alias = normalize(text);
  if (!alias) return;
  await env.DB.prepare("INSERT INTO exercise_aliases (alias, exercise_id) VALUES (?, ?) ON CONFLICT(alias) DO UPDATE SET exercise_id = excluded.exercise_id")
    .bind(alias, exerciseId).run();
}

interface ItemIn { line?: string; prescription?: string | null; exerciseId?: string | null; name?: string; kind?: string; tags?: Record<string, unknown>; section?: string }

async function workoutJson(env: Env, id: string) {
  const w = await env.DB.prepare(
    "SELECT w.id, w.title, w.text, w.saved, w.author_id, u.name AS author_name, w.created_at, w.updated_at FROM workouts w JOIN users u ON u.id = w.author_id WHERE w.id = ?",
  ).bind(id).first<Record<string, unknown>>();
  if (!w) throw new HttpError(404, "No such workout");
  const { results } = await env.DB.prepare(
    "SELECT i.position, i.line, i.prescription, i.kind AS line_kind, i.section, e.id AS exercise_id, e.name, e.kind FROM workout_items i JOIN exercises e ON e.id = i.exercise_id WHERE i.workout_id = ? ORDER BY i.position",
  ).bind(id).all<Record<string, unknown>>();
  return {
    id: w.id, title: w.title, text: w.text, saved: w.saved === 1,
    author: { id: w.author_id, name: w.author_name }, createdAt: w.created_at, updatedAt: w.updated_at,
    items: results.map((r) => ({
      position: r.position, line: r.line, prescription: r.prescription,
      // kind: how this line is logged, which can differ from the exercise's usual kind.
      kind: (r.line_kind ?? r.kind) as Kind, lineKind: (r.line_kind ?? null) as Kind | null,
      section: r.section === "warmup" ? "warmup" : "work",
      exercise: { id: r.exercise_id, name: r.name, kind: r.kind },
    })),
  };
}

/** Workouts I can use: ones I wrote, and ones shared with me. */
async function canUseWorkout(env: Env, userId: string, workoutId: string) {
  const w = await env.DB.prepare("SELECT author_id FROM workouts WHERE id = ?").bind(workoutId).first<{ author_id: string }>();
  if (!w) throw new HttpError(404, "No such workout");
  if (w.author_id === userId) return w;
  const shared = await env.DB.prepare("SELECT 1 FROM workout_shares WHERE workout_id = ? AND user_id = ?").bind(workoutId, userId).first();
  if (!shared) throw new HttpError(404, "No such workout");
  return w;
}

/** Who a workout is shared with: only its author is told. */
async function sharedWith(env: Env, workoutId: string): Promise<string[]> {
  const { results } = await env.DB.prepare("SELECT user_id FROM workout_shares WHERE workout_id = ? ORDER BY created_at")
    .bind(workoutId).all<{ user_id: string }>();
  return results.map((r) => r.user_id);
}

async function workoutFor(env: Env, viewer: string, workoutId: string) {
  const w = await workoutJson(env, workoutId);
  return { ...w, sharedWith: w.author.id === viewer ? await sharedWith(env, workoutId) : [] };
}

/**
 * When a workout's author does it with other people, it's shared with them too, so it's in their
 * Workouts to do again. (Someone it was shared with can't pass it on this way.)
 */
function shareWithPeopleDoingIt(env: Env, starter: string, workoutId: string | null, people: string[]) {
  if (!workoutId) return [];
  return people.filter((p) => p !== starter).map((p) => env.DB.prepare(
    "INSERT OR IGNORE INTO workout_shares (workout_id, user_id, created_at) SELECT id, ?, ? FROM workouts WHERE id = ? AND author_id = ?",
  ).bind(p, now(), workoutId, starter));
}

async function saveWorkout(env: Env, userId: string, b: { title?: string; text?: string; saved?: boolean; items?: ItemIn[] }) {
  // Warm-up first, then the working sets, each in the order written.
  const all = Array.isArray(b.items) ? b.items.slice(0, 60) : [];
  const items = [...all.filter((i) => sectionOf(i.section)), ...all.filter((i) => !sectionOf(i.section))];
  if (items.length === 0) throw new HttpError(400, "A workout needs at least one exercise");
  const text = typeof b.text === "string" ? b.text.slice(0, 10_000) : items.map((i) => i.line ?? i.name ?? "").join("\n");
  const title = typeof b.title === "string" && b.title.trim() ? b.title.trim().slice(0, 80) : defaultTitle(items);
  const id = newId();
  const t = now();
  await env.DB.prepare("INSERT INTO workouts (id, author_id, title, text, saved, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?)")
    // Every workout is kept in Workouts unless it's explicitly saved: false (removed later with PATCH).
    .bind(id, userId, title, text, b.saved === false ? 0 : 1, t, t).run();
  let position = 0;
  for (const item of items) {
    const ex = await exerciseFor(env, userId, item);
    const line = typeof item.line === "string" && item.line.trim() ? item.line.trim().slice(0, 200) : ex.name;
    const wanted = kindOrNull(item.kind);
    await env.DB.prepare("INSERT INTO workout_items (workout_id, position, exercise_id, line, prescription, kind, section) VALUES (?, ?, ?, ?, ?, ?, ?)")
      .bind(id, position++, ex.id, line, typeof item.prescription === "string" ? item.prescription.slice(0, 40) : null,
        wanted && wanted !== ex.kind ? wanted : null, sectionOf(item.section)).run();
    await remember(env, line, ex.id);
  }
  return workoutJson(env, id);
}

function defaultTitle(items: ItemIn[]): string {
  const names = items.slice(0, 2).map((i) => titleCase(i.name ?? i.line ?? "")).filter(Boolean);
  return names.join(", ") + (items.length > 2 ? "…" : "") || "Workout";
}

// ---------- sessions ----------

/** Does a past session again: same exercises, parts and ways of logging, today (or the date given). */
async function repeatSession(env: Env, userId: string, fromId: string, b: { date?: string; people?: string[] }) {
  const access = await sessionAccess(env, userId, fromId);
  const src = await env.DB.prepare("SELECT workout_id, title FROM sessions WHERE id = ?").bind(fromId).first<{ workout_id: string | null; title: string }>();
  if (!src) throw new HttpError(404, "No such session");
  const date = isDate(b.date) ? b.date : today();
  // The same people by default, keeping only those I can log for.
  const wanted = Array.isArray(b.people) && b.people.length ? b.people : access.people;
  const people: string[] = [];
  for (const p of new Set(wanted)) if (await canSee(env, userId, p)) people.push(p);
  if (people.length === 0) people.push(userId);
  const id = newId();
  await env.DB.batch([
    env.DB.prepare("INSERT INTO sessions (id, workout_id, title, date, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?)")
      .bind(id, src.workout_id, src.title, date, userId, now()),
    env.DB.prepare(
      `INSERT INTO session_items (session_id, position, exercise_id, line, prescription, kind, section)
       SELECT ?, position, exercise_id, line, prescription, kind, section FROM session_items WHERE session_id = ?`,
    ).bind(id, fromId),
    ...people.slice(0, 20).map((p) => env.DB.prepare("INSERT INTO session_people (session_id, user_id) VALUES (?, ?)").bind(id, p)),
    ...shareWithPeopleDoingIt(env, userId, src.workout_id, people.slice(0, 20)),
  ]);
  return sessionJson(env, id);
}

async function startSession(env: Env, userId: string, b: { workoutId?: string; date?: string; people?: string[]; title?: string }) {
  if (!b.workoutId) return startEmptySession(env, userId, b);
  const workoutId = str(b.workoutId, "workoutId", 64);
  await canUseWorkout(env, userId, workoutId);
  const date = isDate(b.date) ? b.date : today();
  const people = [...new Set(Array.isArray(b.people) && b.people.length ? b.people : [userId])].slice(0, 20);
  for (const p of people) await mustSee(env, userId, p);
  const w = await workoutJson(env, workoutId);

  const id = newId();
  const title = typeof b.title === "string" && b.title.trim() ? b.title.trim().slice(0, 80) : String(w.title);
  const stmts = [
    env.DB.prepare("INSERT INTO sessions (id, workout_id, title, date, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?)")
      .bind(id, workoutId, title, date, userId, now()),
    ...w.items.map((i) => env.DB.prepare("INSERT INTO session_items (session_id, position, exercise_id, line, prescription, kind, section) VALUES (?, ?, ?, ?, ?, ?, ?)")
      .bind(id, i.position, i.exercise.id, i.line, i.prescription, i.lineKind, sectionOf(i.section))),
    ...people.map((p) => env.DB.prepare("INSERT INTO session_people (session_id, user_id) VALUES (?, ?)").bind(id, p)),
    ...shareWithPeopleDoingIt(env, userId, workoutId, people),
  ];
  await env.DB.batch(stmts);
  return sessionJson(env, id);
}

interface SetOut { setNo: number; weight: number | null; reps: number | null; seconds: number | null; done: boolean }

/** A whole session: each exercise, and for each person their sets, last time and bests. */
async function sessionJson(env: Env, id: string) {
  const s = await env.DB.prepare("SELECT id, workout_id, title, date, created_by, created_at, finished_at FROM sessions WHERE id = ?")
    .bind(id).first<Record<string, unknown>>();
  if (!s) throw new HttpError(404, "No such session");
  const people = (await env.DB.prepare(
    "SELECT u.id, u.name FROM session_people p JOIN users u ON u.id = p.user_id WHERE p.session_id = ? ORDER BY u.name",
  ).bind(id).all<Person>()).results;
  const items = (await env.DB.prepare(
    "SELECT i.position, i.line, i.prescription, i.kind AS line_kind, i.section, e.id AS exercise_id, e.name, e.kind FROM session_items i JOIN exercises e ON e.id = i.exercise_id WHERE i.session_id = ? ORDER BY i.position",
  ).bind(id).all<{ position: number; line: string; prescription: string | null; line_kind: Kind | null; section: string | null; exercise_id: string; name: string; kind: Kind }>()).results;
  const sets = (await env.DB.prepare(
    "SELECT user_id, position, set_no, weight, reps, seconds, done FROM sets WHERE session_id = ? ORDER BY position, set_no",
  ).bind(id).all<{ user_id: string; position: number; set_no: number; weight: number | null; reps: number | null; seconds: number | null; done: number }>()).results;

  // Everyone's other sets for these exercises, for "last time" and bests.
  const exIds = [...new Set(items.map((i) => i.exercise_id))];
  const history = people.length && exIds.length ? (await env.DB.prepare(
    `SELECT session_id, user_id, exercise_id, date, set_no, weight, reps, seconds FROM sets
     WHERE session_id != ? AND user_id IN (${people.map(() => "?").join(",")}) AND exercise_id IN (${exIds.map(() => "?").join(",")})
       AND date <= ? AND done = 1
     ORDER BY date DESC, session_id, set_no`,
  ).bind(id, ...people.map((p) => p.id), ...exIds, s.date).all<{
    session_id: string; user_id: string; exercise_id: string; date: string; set_no: number;
    weight: number | null; reps: number | null; seconds: number | null;
  }>()).results : [];

  const stats = new Map<string, { lastTime: { date: string; sets: SetOut[] } | null; best: ReturnType<typeof summarize> }>();
  for (const p of people) {
    for (const exId of exIds) {
      const mine = history.filter((h) => h.user_id === p.id && h.exercise_id === exId);
      let lastTime: { date: string; sets: SetOut[] } | null = null;
      if (mine.length) {
        const sid = mine[0].session_id;
        lastTime = {
          date: mine[0].date,
          sets: mine.filter((h) => h.session_id === sid).sort((a, b) => a.set_no - b.set_no)
            .map((h) => ({ setNo: h.set_no, weight: h.weight, reps: h.reps, seconds: h.seconds, done: true })),
        };
      }
      const best = summarize(dailyPoints(mine as SetRow[]), String(s.date));
      stats.set(`${p.id}|${exId}`, { lastTime, best });
    }
  }

  return {
    id: s.id, workoutId: s.workout_id, title: s.title, date: s.date, createdBy: s.created_by,
    createdAt: s.created_at, finishedAt: s.finished_at, people,
    items: items.map((i) => ({
      position: i.position, line: i.line, prescription: i.prescription,
      kind: i.line_kind ?? i.kind, lineKind: i.line_kind,
      section: i.section === "warmup" ? "warmup" : "work",
      exercise: { id: i.exercise_id, name: i.name, kind: i.kind },
      people: people.map((p) => {
        const st = stats.get(`${p.id}|${i.exercise_id}`);
        return {
          userId: p.id,
          sets: sets.filter((x) => x.user_id === p.id && x.position === i.position)
            .map((x) => ({ setNo: x.set_no, weight: x.weight, reps: x.reps, seconds: x.seconds, done: x.done === 1 })),
          lastTime: st?.lastTime ?? null,
          maxWeight: st?.best.maxWeight ?? null,
          maxWeightReps: st?.best.maxWeightReps ?? null,
          bestE1rm: st?.best.bestE1rm ?? null,
          bestReps: st?.best.bestReps ?? null,
          bestSeconds: st?.best.bestSeconds ?? null,
        };
      }),
    })),
  };
}

/** Replaces one person's sets for one exercise in a session. Sending the whole list keeps it simple and safe to retry. */
async function putSets(env: Env, me: string, sessionId: string, b: { userId?: string; position?: number; sets?: unknown[] }) {
  const access = await sessionAccess(env, me, sessionId);
  const userId = str(b.userId, "userId", 64);
  if (!access.people.includes(userId)) throw new HttpError(400, "That person isn't in this session");
  const position = Number(b.position);
  const item = await env.DB.prepare("SELECT exercise_id FROM session_items WHERE session_id = ? AND position = ?")
    .bind(sessionId, position).first<{ exercise_id: string }>();
  if (!item) throw new HttpError(400, "No such exercise in this session");
  const list = (Array.isArray(b.sets) ? b.sets : []).slice(0, 30) as Record<string, unknown>[];
  const t = now();
  await env.DB.batch([
    env.DB.prepare("DELETE FROM sets WHERE session_id = ? AND user_id = ? AND position = ?").bind(sessionId, userId, position),
    ...list.map((x, i) => env.DB.prepare(
      "INSERT INTO sets (session_id, user_id, position, set_no, exercise_id, date, weight, reps, seconds, done, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    ).bind(sessionId, userId, position, i + 1, item.exercise_id, access.date, num(x.weight), num(x.reps), num(x.seconds), x.done === false ? 0 : 1, t)),
  ]);
  return { ok: true };
}

/**
 * A workout with no exercises yet, built as it goes. It has no saved workout behind it until it's
 * logged, when it becomes one (see the finish route), so it can be done again like any other.
 */
async function startEmptySession(env: Env, userId: string, b: { date?: string; people?: string[]; title?: string }) {
  const date = isDate(b.date) ? b.date : today();
  const people = [...new Set(Array.isArray(b.people) && b.people.length ? b.people : [userId])].slice(0, 20);
  for (const p of people) await mustSee(env, userId, p);
  const id = newId();
  const title = typeof b.title === "string" && b.title.trim() ? b.title.trim().slice(0, 80) : "Workout";
  await env.DB.batch([
    env.DB.prepare("INSERT INTO sessions (id, workout_id, title, date, created_by, created_at) VALUES (?, NULL, ?, ?, ?, ?)")
      .bind(id, title, date, userId, now()),
    ...people.map((p) => env.DB.prepare("INSERT INTO session_people (session_id, user_id) VALUES (?, ?)").bind(id, p)),
  ]);
  return sessionJson(env, id);
}

/** Saves a workout that was built as it went (no workout behind it) as a workout, to do again. */
async function saveAsWorkout(env: Env, userId: string, sessionId: string) {
  const s = await env.DB.prepare("SELECT workout_id, title, created_by FROM sessions WHERE id = ?")
    .bind(sessionId).first<{ workout_id: string | null; title: string; created_by: string | null }>();
  if (!s || s.workout_id) return;
  const { results: items } = await env.DB.prepare(
    "SELECT exercise_id, line, prescription, kind, section FROM session_items WHERE session_id = ? ORDER BY (section IS NULL), position",
  ).bind(sessionId).all<{ exercise_id: string; line: string; prescription: string | null; kind: string | null; section: string | null }>();
  if (items.length === 0) return;
  const id = newId();
  const t = now();
  await env.DB.batch([
    env.DB.prepare("INSERT INTO workouts (id, author_id, title, text, saved, created_at, updated_at) VALUES (?, ?, ?, ?, 1, ?, ?)")
      .bind(id, s.created_by ?? userId, s.title, items.map((i) => i.line).join("\n"), t, t),
    ...items.map((i, n) => env.DB.prepare(
      "INSERT INTO workout_items (workout_id, position, exercise_id, line, prescription, kind, section) VALUES (?, ?, ?, ?, ?, ?, ?)",
    ).bind(id, n, i.exercise_id, i.line, i.prescription, i.kind, i.section)),
    env.DB.prepare("UPDATE sessions SET workout_id = ? WHERE id = ?").bind(id, sessionId),
    // Everyone who did it has it to do again.
    env.DB.prepare(
      "INSERT OR IGNORE INTO workout_shares (workout_id, user_id, created_at) SELECT ?, user_id, ? FROM session_people WHERE session_id = ? AND user_id != ?",
    ).bind(id, t, sessionId, s.created_by ?? userId),
  ]);
}

async function addSessionItem(env: Env, me: string, sessionId: string, b: ItemIn) {
  await sessionAccess(env, me, sessionId);
  const ex = await exerciseFor(env, me, b);
  const row = await env.DB.prepare("SELECT COALESCE(MAX(position), -1) + 1 AS next FROM session_items WHERE session_id = ?").bind(sessionId).first<{ next: number }>();
  const line = typeof b.line === "string" && b.line.trim() ? b.line.trim().slice(0, 200) : ex.name;
  const wanted = kindOrNull(b.kind);
  await env.DB.prepare("INSERT INTO session_items (session_id, position, exercise_id, line, prescription, kind, section) VALUES (?, ?, ?, ?, ?, ?, ?)")
    .bind(sessionId, row?.next ?? 0, ex.id, line, typeof b.prescription === "string" ? b.prescription.slice(0, 40) : null,
      wanted && wanted !== ex.kind ? wanted : null, sectionOf(b.section)).run();
  // Typed as something else and matched by hand ("glute thrusters" is Hip Thrust): remember it.
  if (b.exerciseId && normalize(line) !== normalize(ex.name)) await remember(env, line, ex.id);
  return sessionJson(env, sessionId);
}

async function listSessions(env: Env, me: string, userId: string, limit: number) {
  await mustSee(env, me, userId);
  const { results } = await env.DB.prepare(
    `SELECT s.id, s.title, s.date, s.finished_at,
            (SELECT COUNT(*) FROM session_items i WHERE i.session_id = s.id) AS exercises,
            (SELECT COUNT(*) FROM sets x WHERE x.session_id = s.id AND x.user_id = ? AND x.done = 1) AS sets,
            (SELECT GROUP_CONCAT(name, ', ') FROM (SELECT u.name FROM session_people sp JOIN users u ON u.id = sp.user_id WHERE sp.session_id = s.id ORDER BY u.name)) AS people
     FROM sessions s JOIN session_people p ON p.session_id = s.id
     WHERE p.user_id = ? ORDER BY s.date DESC, s.created_at DESC LIMIT ?`,
  ).bind(userId, userId, limit).all<Record<string, unknown>>();
  return results.map((r) => ({
    id: r.id, title: r.title, date: r.date, finishedAt: r.finished_at,
    exercises: r.exercises, sets: r.sets, people: r.people,
  }));
}

// ---------- progress ----------

async function progress(env: Env, me: string, userId: string) {
  await mustSee(env, me, userId);
  const { results } = await env.DB.prepare(
    `SELECT x.exercise_id, e.name, e.kind, x.date, x.weight, x.reps, x.seconds
     FROM sets x JOIN exercises e ON e.id = x.exercise_id
     WHERE x.user_id = ? AND x.done = 1 ORDER BY x.date`,
  ).bind(userId).all<{ exercise_id: string; name: string; kind: Kind } & SetRow>();
  const since = shiftDate(today(), -90);
  const byExercise = new Map<string, { name: string; kind: Kind; rows: SetRow[] }>();
  for (const r of results) {
    let e = byExercise.get(r.exercise_id);
    if (!e) byExercise.set(r.exercise_id, (e = { name: r.name, kind: r.kind, rows: [] }));
    e.rows.push(r);
  }
  return [...byExercise.entries()]
    .filter(([, e]) => e.kind !== "checkoff")
    .map(([id, e]) => {
      const points = dailyPoints(e.rows);
      const s = summarize(points, since);
      return {
        exercise: { id, name: e.name, kind: e.kind },
        ...s,
        e1rmChange: s.bestE1rm !== null && s.e1rmThen !== null ? Math.round((s.bestE1rm - s.e1rmThen) * 10) / 10 : null,
        recent: points.slice(-12).map((p) => ({ date: p.date, e1rm: p.e1rm, bestReps: p.bestReps, bestSeconds: p.bestSeconds })),
      };
    })
    .sort((a, b) => (b.lastDate ?? "").localeCompare(a.lastDate ?? ""));
}

async function exerciseHistory(env: Env, me: string, userId: string, exerciseId: string) {
  await mustSee(env, me, userId);
  const ex = await env.DB.prepare("SELECT id, name, kind FROM exercises WHERE id = ?").bind(exerciseId).first<Exercise>();
  if (!ex) throw new HttpError(404, "No such exercise");
  const { results } = await env.DB.prepare(
    "SELECT session_id, date, set_no, weight, reps, seconds FROM sets WHERE user_id = ? AND exercise_id = ? AND done = 1 ORDER BY date, session_id, set_no",
  ).bind(userId, exerciseId).all<{ session_id: string } & SetRow & { set_no: number }>();
  const points = dailyPoints(results);
  const sessions: { sessionId: string; date: string; sets: SetOut[] }[] = [];
  for (const r of results) {
    let s = sessions.find((x) => x.sessionId === r.session_id);
    if (!s) sessions.push((s = { sessionId: r.session_id, date: r.date, sets: [] }));
    s.sets.push({ setNo: r.set_no, weight: r.weight, reps: r.reps, seconds: r.seconds, done: true });
  }
  return { exercise: ex, summary: summarize(points, shiftDate(today(), -90)), points, sessions: sessions.reverse() };
}

// ---------- routing ----------

type Handler = (req: Request, env: Env, params: string[], userId: string) => Promise<unknown>;
const routes: [string, RegExp, Handler][] = [];
const route = (method: string, path: string, h: Handler) =>
  routes.push([method, new RegExp("^" + path.replace(/:\w+/g, "([^/]+)") + "/?$"), h]);

route("GET", "/me", async (_r, env, _p, u) => me(env, u));
route("PATCH", "/me", async (r, env, _p, u) => {
  const b = await body<{ name?: string }>(r);
  await env.DB.prepare("UPDATE users SET name = ? WHERE id = ?").bind(str(b.name, "Name", 60), u).run();
  return me(env, u);
});
route("DELETE", "/me", async (_r, env, _p, u) => {
  // Deleting an account removes the person, their sets and sign-ins. Workouts they wrote go too;
  // sessions others did from them keep their own copy of the exercises.
  await env.DB.batch([
    env.DB.prepare("DELETE FROM sets WHERE user_id = ?").bind(u),
    env.DB.prepare("DELETE FROM session_people WHERE user_id = ?").bind(u),
    env.DB.prepare("DELETE FROM workout_shares WHERE user_id = ? OR workout_id IN (SELECT id FROM workouts WHERE author_id = ?)").bind(u, u),
    env.DB.prepare("DELETE FROM workout_items WHERE workout_id IN (SELECT id FROM workouts WHERE author_id = ?)").bind(u),
    env.DB.prepare("UPDATE sessions SET workout_id = NULL WHERE workout_id IN (SELECT id FROM workouts WHERE author_id = ?)").bind(u),
    env.DB.prepare("DELETE FROM workouts WHERE author_id = ?").bind(u),
    env.DB.prepare("DELETE FROM users WHERE id = ?").bind(u),
  ]);
  return { ok: true };
});
route("POST", "/auth/signout", async (r, env) => {
  const t = (r.headers.get("Authorization") ?? "").replace(/^Bearer /, "");
  await env.DB.prepare("DELETE FROM auth_tokens WHERE token_hash = ?").bind(await sha256(t)).run();
  return { ok: true };
});

route("POST", "/invites", async (r, env, _p, u) => {
  const b = await body<{ kind?: string }>(r);
  const kind = b.kind === "trainer" ? "trainer" : "client";
  const code = inviteCode();
  const expires = new Date(Date.now() + 7 * 86400_000).toISOString();
  await env.DB.prepare("INSERT INTO invites (code, from_user, kind, created_at, expires_at) VALUES (?, ?, ?, ?, ?)")
    .bind(code, u, kind, now(), expires).run();
  return { code, kind, expiresAt: expires };
});
route("POST", "/invites/accept", async (r, env, _p, u) => {
  const b = await body<{ code?: string }>(r);
  const code = str(b.code, "Code", 12).toUpperCase().replace(/[^A-Z0-9]/g, "");
  const inv = await env.DB.prepare("SELECT from_user, kind, expires_at, used_by FROM invites WHERE code = ?")
    .bind(code).first<{ from_user: string; kind: string; expires_at: string; used_by: string | null }>();
  if (!inv) {
    const claim = await env.DB.prepare("SELECT user_id FROM claims WHERE code = ?").bind(code).first<{ user_id: string }>();
    if (claim) { await takeOver(env, u, claim.user_id); return me(env, u); }
  }
  if (!inv || inv.used_by || inv.expires_at < now()) throw new HttpError(404, "That code isn't valid. Ask for a new one.");
  if (inv.from_user === u) throw new HttpError(400, "That's your own code. Send it to the other person.");
  const [trainer, client] = inv.kind === "client" ? [inv.from_user, u] : [u, inv.from_user];
  await env.DB.batch([
    env.DB.prepare("INSERT OR IGNORE INTO coaching (trainer_id, client_id, created_at) VALUES (?, ?, ?)").bind(trainer, client, now()),
    env.DB.prepare("UPDATE invites SET used_by = ?, used_at = ? WHERE code = ?").bind(u, now(), code),
  ]);
  return me(env, u);
});
/**
 * Moves everything of a placeholder account (no Apple ID, made by an import) into the signed-in
 * user's account: their sets, sessions, workouts and coaching links. The placeholder is deleted.
 */
async function takeOver(env: Env, u: string, placeholder: string) {
  const p = await env.DB.prepare("SELECT name, apple_sub FROM users WHERE id = ?").bind(placeholder).first<{ name: string; apple_sub: string | null }>();
  if (!p || p.apple_sub !== null || placeholder === u) throw new HttpError(404, "That code isn't valid. Ask for a new one.");
  const q = (sql: string, ...args: unknown[]) => env.DB.prepare(sql).bind(...args);
  await env.DB.batch([
    // OR IGNORE + DELETE: where both accounts already had the same row, keep the user's own.
    q("UPDATE OR IGNORE coaching SET trainer_id = ? WHERE trainer_id = ?", u, placeholder),
    q("UPDATE OR IGNORE coaching SET client_id = ? WHERE client_id = ?", u, placeholder),
    q("DELETE FROM coaching WHERE trainer_id = ? OR client_id = ? OR trainer_id = client_id", placeholder, placeholder),
    q("UPDATE OR IGNORE session_people SET user_id = ? WHERE user_id = ?", u, placeholder),
    q("UPDATE OR IGNORE sets SET user_id = ? WHERE user_id = ?", u, placeholder),
    q("UPDATE workouts SET author_id = ? WHERE author_id = ?", u, placeholder),
    q("UPDATE OR IGNORE workout_shares SET user_id = ? WHERE user_id = ?", u, placeholder),
    q("DELETE FROM workout_shares WHERE user_id = ? OR (user_id = ? AND workout_id IN (SELECT id FROM workouts WHERE author_id = ?))", placeholder, u, u),
    q("UPDATE sessions SET created_by = ? WHERE created_by = ?", u, placeholder),
    q("UPDATE exercises SET created_by = ? WHERE created_by = ?", u, placeholder),
    q("UPDATE invites SET from_user = ? WHERE from_user = ?", u, placeholder),
    q("UPDATE invites SET used_by = ? WHERE used_by = ?", u, placeholder),
    q("UPDATE users SET name = ? WHERE id = ? AND name = ''", p.name, u),
    q("DELETE FROM users WHERE id = ?", placeholder), // its leftover rows and claim codes go with it
  ]);
}

route("DELETE", "/people/:id", async (_r, env, p, u) => {
  await env.DB.batch([
    env.DB.prepare("DELETE FROM coaching WHERE (trainer_id = ? AND client_id = ?) OR (trainer_id = ? AND client_id = ?)")
      .bind(u, p[0], p[0], u),
    // Unlinked, they stop seeing each other's workouts too.
    env.DB.prepare(
      `DELETE FROM workout_shares WHERE (user_id = ? AND workout_id IN (SELECT id FROM workouts WHERE author_id = ?))
                                     OR (user_id = ? AND workout_id IN (SELECT id FROM workouts WHERE author_id = ?))`,
    ).bind(p[0], u, u, p[0]),
  ]);
  return me(env, u);
});

const EXERCISE_COLUMNS = "id, name, kind, body_part, movement, role, equipment";
const exerciseOut = (e: Record<string, unknown>) => ({
  id: e.id, name: e.name, kind: e.kind,
  tags: { bodyPart: e.body_part ?? null, movement: e.movement ?? null, role: e.role ?? null, equipment: e.equipment ?? null },
});

/** The shared exercise list, with nicknames (for search) and how much each is used. */
route("GET", "/exercises", async (_r, env, _p, u) => {
  const { results } = await env.DB.prepare(
    `SELECT ${EXERCISE_COLUMNS},
            (SELECT GROUP_CONCAT(alias, '|') FROM exercise_aliases a WHERE a.exercise_id = e.id) AS aliases,
            (SELECT COUNT(*) FROM sets x WHERE x.exercise_id = e.id AND x.done = 1) AS uses,
            (SELECT MAX(date) FROM sets x WHERE x.exercise_id = e.id AND x.user_id = ? AND x.done = 1) AS last_done
     FROM exercises e ORDER BY name`,
  ).bind(u).all<Record<string, unknown>>();
  return results.map((e) => ({
    ...exerciseOut(e),
    aliases: typeof e.aliases === "string" ? e.aliases.split("|") : [],
    uses: e.uses ?? 0, lastDone: e.last_done ?? null,
  }));
});
route("GET", "/exercises/tags", async () => TAGS);

/** Folds one exercise into another: its sets, workouts and nicknames move over, and it's deleted. */
route("POST", "/exercises/:id/merge", async (r, env, p) => {
  const b = await body<{ into?: string }>(r);
  const into = str(b.into, "into", 64);
  if (into === p[0]) throw new HttpError(400, "Pick a different exercise to merge into");
  const from = await env.DB.prepare("SELECT id, name, kind FROM exercises WHERE id = ?").bind(p[0]).first<Exercise>();
  const target = await env.DB.prepare("SELECT id, name, kind FROM exercises WHERE id = ?").bind(into).first<Exercise>();
  if (!from || !target) throw new HttpError(404, "No such exercise");
  const q = (sql: string, ...args: unknown[]) => env.DB.prepare(sql).bind(...args);
  const keepKind = from.kind !== target.kind ? from.kind : null;
  await env.DB.batch([
    // Lines logged the old exercise's way stay that way.
    q("UPDATE session_items SET kind = ? WHERE exercise_id = ? AND kind IS NULL AND ? IS NOT NULL", keepKind, from.id, keepKind),
    q("UPDATE workout_items SET kind = ? WHERE exercise_id = ? AND kind IS NULL AND ? IS NOT NULL", keepKind, from.id, keepKind),
    q("UPDATE session_items SET exercise_id = ? WHERE exercise_id = ?", target.id, from.id),
    q("UPDATE workout_items SET exercise_id = ? WHERE exercise_id = ?", target.id, from.id),
    q("UPDATE sets SET exercise_id = ? WHERE exercise_id = ?", target.id, from.id),
    q("UPDATE OR IGNORE exercise_aliases SET exercise_id = ? WHERE exercise_id = ?", target.id, from.id),
    q("INSERT INTO exercise_aliases (alias, exercise_id) VALUES (?, ?) ON CONFLICT(alias) DO UPDATE SET exercise_id = excluded.exercise_id", normalize(from.name), target.id),
    q("DELETE FROM exercise_aliases WHERE exercise_id = ?", from.id),
    q("DELETE FROM exercises WHERE id = ?", from.id),
  ]);
  return exerciseOut((await env.DB.prepare(`SELECT ${EXERCISE_COLUMNS} FROM exercises WHERE id = ?`).bind(target.id).first<Record<string, unknown>>())!);
});

route("PATCH", "/exercises/:id", async (r, env, p) => {
  const b = await body<{ name?: string; kind?: string; tags?: Record<string, unknown> }>(r);
  const ex = await env.DB.prepare("SELECT id FROM exercises WHERE id = ?").bind(p[0]).first();
  if (!ex) throw new HttpError(404, "No such exercise");
  if (b.name !== undefined) {
    const name = titleCase(str(b.name, "Name", 80));
    const clash = await env.DB.prepare("SELECT id FROM exercises WHERE lower(name) = lower(?) AND id != ?").bind(name, p[0]).first();
    if (clash) throw new HttpError(409, "There's already an exercise with that name");
    await env.DB.prepare("UPDATE exercises SET name = ? WHERE id = ?").bind(name, p[0]).run();
    await remember(env, name, p[0]);
  }
  if (b.kind !== undefined) {
    if (!(KINDS as string[]).includes(b.kind)) throw new HttpError(400, "Unknown kind");
    await env.DB.prepare("UPDATE exercises SET kind = ? WHERE id = ?").bind(b.kind, p[0]).run();
  }
  if (b.tags && typeof b.tags === "object") {
    for (const name of Object.keys(TAG_COLUMNS) as TagName[]) {
      if (!(name in b.tags)) continue;
      const v = b.tags[name];
      if (v !== null && tagValue(name, v) === null) throw new HttpError(400, `Unknown ${name}`);
      await env.DB.prepare(`UPDATE exercises SET ${TAG_COLUMNS[name]} = ? WHERE id = ?`).bind(v, p[0]).run();
    }
  }
  return exerciseOut((await env.DB.prepare(`SELECT ${EXERCISE_COLUMNS} FROM exercises WHERE id = ?`).bind(p[0]).first<Record<string, unknown>>())!);
});

route("POST", "/interpret", async (r, env) => {
  const b = await body<{ text?: string; ai?: boolean }>(r);
  return { items: await interpret(env, str(b.text, "Workout", 10_000), b.ai !== false) };
});

route("GET", "/workouts", async (_r, env, _p, u) => {
  const { results } = await env.DB.prepare(
    `SELECT w.id, w.title, w.updated_at, u.id AS author_id, u.name AS author_name,
            (SELECT COUNT(*) FROM workout_items i WHERE i.workout_id = w.id) AS exercises,
            -- When I last did it (or ran it for someone), not when anyone else did.
            (SELECT MAX(s.date) FROM sessions s WHERE s.workout_id = w.id AND (s.created_by = ?
               OR EXISTS (SELECT 1 FROM session_people sp WHERE sp.session_id = s.id AND sp.user_id = ?))) AS last_done,
            CASE WHEN w.author_id = ? THEN (SELECT group_concat(k.user_id) FROM workout_shares k WHERE k.workout_id = w.id) END AS shared_with
     FROM workouts w JOIN users u ON u.id = w.author_id
     WHERE w.saved = 1 AND (w.author_id = ?
       OR w.id IN (SELECT workout_id FROM workout_shares WHERE user_id = ?))
     ORDER BY w.updated_at DESC`,
  ).bind(u, u, u, u, u).all<Record<string, unknown>>();
  return results.map((w) => ({
    id: w.id, title: w.title, updatedAt: w.updated_at, author: { id: w.author_id, name: w.author_name },
    exercises: w.exercises, lastDone: w.last_done,
    sharedWith: typeof w.shared_with === "string" && w.shared_with ? w.shared_with.split(",") : [],
  }));
});
route("POST", "/workouts", async (r, env, _p, u) => saveWorkout(env, u, await body(r)));
route("GET", "/workouts/:id", async (_r, env, p, u) => { await canUseWorkout(env, u, p[0]); return workoutFor(env, u, p[0]); });
route("PATCH", "/workouts/:id", async (r, env, p, u) => {
  const w = await canUseWorkout(env, u, p[0]);
  const b = await body<{ title?: string; saved?: boolean }>(r);
  if (w.author_id !== u) {
    // Someone it was shared with can take it out of their own Workouts, and change nothing else.
    if (b.saved === false && b.title === undefined) {
      await env.DB.prepare("DELETE FROM workout_shares WHERE workout_id = ? AND user_id = ?").bind(p[0], u).run();
      return workoutFor(env, u, p[0]);
    }
    throw new HttpError(403, "Only the person who wrote this workout can change it");
  }
  if (b.title !== undefined) await env.DB.prepare("UPDATE workouts SET title = ?, updated_at = ? WHERE id = ?").bind(str(b.title, "Title", 80), now(), p[0]).run();
  if (b.saved !== undefined) await env.DB.prepare("UPDATE workouts SET saved = ?, updated_at = ? WHERE id = ?").bind(b.saved ? 1 : 0, now(), p[0]).run();
  return workoutFor(env, u, p[0]);
});
/** Who sees a workout besides its author: any of their trainers and clients. Replaces the list. */
route("PUT", "/workouts/:id/shares", async (r, env, p, u) => {
  const w = await canUseWorkout(env, u, p[0]);
  if (w.author_id !== u) throw new HttpError(403, "Only the person who wrote this workout can share it");
  const b = await body<{ people?: unknown }>(r);
  const wanted = Array.isArray(b.people) ? [...new Set(b.people.filter((x): x is string => typeof x === "string"))] : [];
  const linked = new Set([...(await clientsOf(env, u)), ...(await trainersOf(env, u))].map((x) => x.id));
  const people = wanted.filter((x) => linked.has(x)).slice(0, 200);
  await env.DB.batch([
    env.DB.prepare("DELETE FROM workout_shares WHERE workout_id = ?").bind(p[0]),
    ...people.map((x) => env.DB.prepare("INSERT INTO workout_shares (workout_id, user_id, created_at) VALUES (?, ?, ?)").bind(p[0], x, now())),
  ]);
  return workoutFor(env, u, p[0]);
});

route("GET", "/sessions", async (r, env, _p, u) => {
  const url = new URL(r.url);
  return listSessions(env, u, url.searchParams.get("user") || u, Math.min(Number(url.searchParams.get("limit")) || 30, 200));
});
route("POST", "/sessions", async (r, env, _p, u) => startSession(env, u, await body(r)));
route("GET", "/sessions/:id", async (_r, env, p, u) => { await sessionAccess(env, u, p[0]); return sessionJson(env, p[0]); });
route("PUT", "/sessions/:id/sets", async (r, env, p, u) => putSets(env, u, p[0], await body(r)));
route("POST", "/sessions/:id/items", async (r, env, p, u) => addSessionItem(env, u, p[0], await body(r)));
/** Switches how one line of a session is logged (weighted, timed...). null goes back to the exercise's usual kind. */
route("PATCH", "/sessions/:id/items/:position", async (r, env, p, u) => {
  await sessionAccess(env, u, p[0]);
  const b = await body<{ kind?: string | null }>(r);
  const item = await env.DB.prepare("SELECT e.kind FROM session_items i JOIN exercises e ON e.id = i.exercise_id WHERE i.session_id = ? AND i.position = ?")
    .bind(p[0], Number(p[1])).first<{ kind: Kind }>();
  if (!item) throw new HttpError(404, "No such exercise in this session");
  if (b.kind !== null && kindOrNull(b.kind) === null) throw new HttpError(400, "Unknown kind");
  const kind = b.kind === item.kind ? null : b.kind ?? null;
  await env.DB.prepare("UPDATE session_items SET kind = ? WHERE session_id = ? AND position = ?").bind(kind, p[0], Number(p[1])).run();
  return sessionJson(env, p[0]);
});
route("POST", "/sessions/:id/repeat", async (r, env, p, u) => repeatSession(env, u, p[0], await body(r)));
/**
 * Logs a workout as done. Exercises nobody did (no ticked set from anyone) are taken off it,
 * and sets left unticked are dropped: what's left is what was performed.
 */
route("POST", "/sessions/:id/finish", async (_r, env, p, u) => {
  await sessionAccess(env, u, p[0]);
  await env.DB.batch([
    env.DB.prepare("DELETE FROM sets WHERE session_id = ? AND done = 0").bind(p[0]),
    env.DB.prepare(
      `DELETE FROM session_items WHERE session_id = ? AND NOT EXISTS
         (SELECT 1 FROM sets x WHERE x.session_id = session_items.session_id AND x.position = session_items.position)`,
    ).bind(p[0]),
    env.DB.prepare("UPDATE sessions SET finished_at = COALESCE(finished_at, ?) WHERE id = ?").bind(now(), p[0]),
  ]);
  await saveAsWorkout(env, u, p[0]);
  return sessionJson(env, p[0]);
});
/** Takes an exercise off a session, with everyone's sets for it. */
route("DELETE", "/sessions/:id/items/:position", async (_r, env, p, u) => {
  await sessionAccess(env, u, p[0]);
  await env.DB.batch([
    env.DB.prepare("DELETE FROM sets WHERE session_id = ? AND position = ?").bind(p[0], Number(p[1])),
    env.DB.prepare("DELETE FROM session_items WHERE session_id = ? AND position = ?").bind(p[0], Number(p[1])),
  ]);
  return sessionJson(env, p[0]);
});
route("PATCH", "/sessions/:id", async (r, env, p, u) => {
  const access = await sessionAccess(env, u, p[0]);
  const b = await body<{ date?: string; title?: string; finished?: boolean }>(r);
  if (b.date !== undefined) {
    if (!isDate(b.date)) throw new HttpError(400, "Date should be YYYY-MM-DD");
    await env.DB.batch([
      env.DB.prepare("UPDATE sessions SET date = ? WHERE id = ?").bind(b.date, p[0]),
      env.DB.prepare("UPDATE sets SET date = ? WHERE session_id = ?").bind(b.date, p[0]),
    ]);
  }
  if (b.title !== undefined) await env.DB.prepare("UPDATE sessions SET title = ? WHERE id = ?").bind(str(b.title, "Title", 80), p[0]).run();
  if (b.finished === false) await env.DB.prepare("UPDATE sessions SET finished_at = NULL WHERE id = ?").bind(p[0]).run();
  void access;
  return sessionJson(env, p[0]);
});
route("DELETE", "/sessions/:id", async (_r, env, p, u) => {
  await sessionAccess(env, u, p[0]);
  await env.DB.prepare("DELETE FROM sessions WHERE id = ?").bind(p[0]).run();
  return { ok: true };
});

route("GET", "/progress", async (r, env, _p, u) => progress(env, u, new URL(r.url).searchParams.get("user") || u));
route("GET", "/progress/:exerciseId", async (r, env, p, u) =>
  exerciseHistory(env, u, new URL(r.url).searchParams.get("user") || u, p[0]));

async function signIn(req: Request, env: Env, path: string): Promise<Response> {
  if (path === "/auth/apple") {
    const b = await body<{ identityToken?: string; name?: string }>(req);
    let identity;
    try {
      identity = await verifyAppleToken(str(b.identityToken, "identityToken", 4000), env);
    } catch (err) {
      throw new HttpError(401, `Sign in with Apple didn't check out: ${err instanceof Error ? err.message : err}`);
    }
    let user = await env.DB.prepare("SELECT id, name FROM users WHERE apple_sub = ?").bind(identity.sub).first<Person>();
    const name = typeof b.name === "string" ? b.name.trim().slice(0, 60) : "";
    if (!user) {
      user = { id: newId(), name };
      await env.DB.prepare("INSERT INTO users (id, apple_sub, name, created_at) VALUES (?, ?, ?, ?)").bind(user.id, identity.sub, name, now()).run();
    } else if (!user.name && name) {
      await env.DB.prepare("UPDATE users SET name = ? WHERE id = ?").bind(name, user.id).run();
    }
    return json({ token: await issueToken(env, user.id), ...(await me(env, user.id)) });
  }
  if (path === "/auth/dev" && env.DEV_AUTH === "1") {
    const b = await body<{ name?: string }>(req);
    const name = str(b.name, "Name", 60);
    const sub = `dev:${name.toLowerCase()}`;
    let user = await env.DB.prepare("SELECT id, name FROM users WHERE apple_sub = ?").bind(sub).first<Person>();
    if (!user) {
      user = { id: newId(), name };
      await env.DB.prepare("INSERT INTO users (id, apple_sub, name, created_at) VALUES (?, ?, ?, ?)").bind(user.id, sub, name, now()).run();
    }
    return json({ token: await issueToken(env, user.id), ...(await me(env, user.id)) });
  }
  throw new HttpError(404, "Not found");
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const path = new URL(req.url).pathname;
    try {
      if (req.method === "GET" && path === "/") return new Response("DadBod server\n");
      if (req.method === "GET" && path === "/privacy") return privacyPage(env);
      if (req.method === "GET" && path === "/support") return supportPage(env);
      if (req.method === "POST" && path.startsWith("/auth/") && path !== "/auth/signout") return await signIn(req, env, path);
      const userId = await authenticate(req, env);
      if (!userId) throw new HttpError(401, "Signed out");
      for (const [method, re, handler] of routes) {
        const m = path.match(re);
        if (m && method === req.method) return json(await handler(req, env, m.slice(1).map(decodeURIComponent), userId));
      }
      throw new HttpError(404, "Not found");
    } catch (err) {
      if (err instanceof HttpError) return json({ error: err.message }, err.status);
      console.error(err);
      return json({ error: "Something went wrong on the server" }, 500);
    }
  },
} satisfies ExportedHandler<Env>;
