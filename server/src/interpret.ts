// Turning a written workout into exercises.
//
// 1. Lines seen before are matched straight from the alias list (free, instant).
// 2. The rest go to Claude with the exercise list, which matches each to an existing exercise
//    (despite typos, nicknames or a different wording) or names a new one and says what kind it is.
// 3. If Claude isn't set up or can't be reached, simple rules make a best guess.
// Nothing is stored here: the app shows the result, people fix what's wrong, and saving the
// workout stores the exercises and remembers each line (see saveWorkout in index.ts).

import Anthropic from "@anthropic-ai/sdk";
import { betaZodOutputFormat } from "@anthropic-ai/sdk/helpers/beta/zod";
import { z } from "zod/v4";
import type { Env } from "./env";
import { guessKind, KINDS, type Kind, normalize, splitLines, TAGS, tagValue, titleCase } from "./text";

export interface Exercise { id: string; name: string; kind: Kind }

/** Tags Claude suggests for a new exercise. Existing exercises keep their own. */
export interface Tags { bodyPart: string | null; movement: string | null; role: string | null; equipment: string | null }

export interface InterpretedItem {
  line: string;
  prescription: string | null;
  /** An existing exercise, or null for a new one called `name`. */
  exerciseId: string | null;
  name: string;
  kind: Kind;
  /** alias: seen before. ai: read by Claude. guess: simple rules. */
  source: "alias" | "ai" | "guess";
  /** For a new exercise, Claude's suggested tags. */
  tags?: Tags;
}

const MODEL = "claude-opus-5-5";

const SYSTEM = `You read workouts written by personal trainers and turn each line into one exercise for a lifting log.

Trainers write fast: misspellings ("courtsey" for curtsy), plurals, nicknames, abbreviations (RDL, DB, KB, SL), and sets or reps mixed in. Work out which exercise each line means.

For each line:
- match_id: the id of the exercise in the list that is the same movement, even if worded differently ("Smith squats" = "Smith Machine Squat", "ham curl" = "Hamstring Curl"). Equipment matters: a dumbbell and a barbell version are different exercises. Use null if nothing in the list is the same movement.
- name: if matched, the listed name exactly. If not, the plain name a gym would use, in Title Case, spelled correctly, without sets/reps ("Curtsy Step-Up", "Cable Leg Pull").
- kind: how the exercise is logged.
  weight: done with added load, logged as sets x reps x pounds (barbell, dumbbell, kettlebell, cable, machine, Smith, weighted vest).
  bodyweight: logged as sets x reps with no load (push-ups, box jumps, most lunges and step-ups unless the line says weighted or names equipment).
  timed: logged in seconds (planks, Copenhagen planks, wall sits, holds, carries for time).
  checkoff: warm-ups, mobility, stretching and activation work that is just done, not measured.
  If matched, use the listed exercise's kind.
- For a new exercise (match_id null), also tag it, using exactly one word from each list:
  body_part: ${TAGS.bodyPart.join(", ")} (the main area worked)
  movement: ${TAGS.movement.join(", ")} (push: presses, push-ups, triceps; pull: rows, pulldowns, curls, face pulls; other: anything that fits none)
  role: ${TAGS.role.join(", ")} (main: the big compound lifts; warmup: activation and mobility; conditioning: jumps, carries, ropes, tabatas)
  equipment: ${TAGS.equipment.join(", ")} (other: med ball, Bosu, TRX, ropes, sliders and anything else)
  For a matched exercise these can be anything; they are ignored.
- skip: true only for lines that are not exercises at all (headings like "Superset A", notes like "rest 90s between"). Otherwise false.

Return one entry per line, with the same index.`;

const Output = z.object({
  items: z.array(
    z.object({
      index: z.number().int(),
      // The description keeps this as `anyOf` in the JSON Schema, the form Claude's docs list as supported;
      // zod would otherwise shorten it to `"type": ["string", "null"]`.
      match_id: z.union([z.string().describe("An id from exercise_list"), z.null()]),
      name: z.string(),
      kind: z.enum(["weight", "bodyweight", "timed", "checkoff"]),
      body_part: z.enum(TAGS.bodyPart),
      movement: z.enum(TAGS.movement),
      role: z.enum(TAGS.role),
      equipment: z.enum(TAGS.equipment),
      skip: z.boolean(),
    }),
  ),
});

export async function loadExercises(env: Env): Promise<Exercise[]> {
  const { results } = await env.DB.prepare("SELECT id, name, kind FROM exercises ORDER BY name").all<Exercise>();
  return results;
}

/** `useAI` false: the person said no to sending workouts to Claude, so only the rules read it. */
export async function interpret(env: Env, text: string, useAI = true): Promise<InterpretedItem[]> {
  const lines = splitLines(text).slice(0, 60);
  if (lines.length === 0) return [];
  const exercises = await loadExercises(env);
  const byId = new Map(exercises.map((e) => [e.id, e]));
  const byName = new Map(exercises.map((e) => [normalize(e.name), e]));

  // 1. Seen before.
  const keys = lines.map((l) => normalize(l.name));
  const aliasRows = await env.DB.prepare(
    `SELECT alias, exercise_id FROM exercise_aliases WHERE alias IN (${keys.map(() => "?").join(",")})`,
  ).bind(...keys).all<{ alias: string; exercise_id: string }>();
  const aliases = new Map(aliasRows.results.map((r) => [r.alias, r.exercise_id]));

  const items: (InterpretedItem | null | undefined)[] = lines.map((l, i) => {
    const ex = byId.get(aliases.get(keys[i]) ?? "") ?? byName.get(keys[i]);
    return ex
      ? { line: l.text, prescription: l.prescription, exerciseId: ex.id, name: ex.name, kind: ex.kind, source: "alias" }
      : undefined;
  });

  // 2. Claude reads the rest.
  const unknown = lines.map((l, i) => ({ l, i })).filter(({ i }) => items[i] === undefined);
  if (unknown.length > 0 && env.ANTHROPIC_API_KEY && useAI) {
    try {
      const answers = await askClaude(env, unknown.map(({ l }) => l.text), exercises);
      for (const a of answers) {
        const u = unknown[a.index];
        if (!u || items[u.i] !== undefined) continue;
        if (a.skip) { items[u.i] = null; continue; }
        const matched = a.match_id ? byId.get(a.match_id) : undefined;
        const sameName = byName.get(normalize(a.name));
        const ex = matched ?? sameName;
        items[u.i] = {
          line: u.l.text, prescription: u.l.prescription,
          exerciseId: ex?.id ?? null,
          name: ex?.name ?? titleCase(a.name.trim() || u.l.name),
          // An existing exercise keeps its kind: it belongs to the exercise, not the line.
          kind: ex ? ex.kind : KINDS.includes(a.kind) ? a.kind : guessKind(a.name),
          source: "ai",
          ...(ex ? {} : {
            tags: {
              bodyPart: tagValue("bodyPart", a.body_part), movement: tagValue("movement", a.movement),
              role: tagValue("role", a.role), equipment: tagValue("equipment", a.equipment),
            },
          }),
        };
      }
    } catch (err) {
      console.error("Claude couldn't read the workout:", err instanceof Error ? err.message : err);
    }
  }

  // 3. Anything still unread: best guess.
  return items.flatMap((it, i): InterpretedItem[] => {
    if (it === null) return [];
    if (it) return [it];
    const l = lines[i];
    return [{ line: l.text, prescription: l.prescription, exerciseId: null, name: titleCase(l.name), kind: guessKind(l.name), source: "guess" }];
  });
}

async function askClaude(env: Env, lines: string[], exercises: Exercise[]) {
  const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY, maxRetries: 1, timeout: 45_000 });
  const list = exercises.length
    ? exercises.map((e) => `${e.id} | ${e.name} | ${e.kind}`).join("\n")
    : "(empty: every exercise is new)";
  const numbered = lines.map((l, i) => `${i}: ${l}`).join("\n");

  const response = await client.beta.messages.parse({
    model: MODEL,
    max_tokens: 8000,
    betas: ["server-side-fallback-2026-07-01"],
    fallbacks: "default",
    output_config: { effort: "low", format: betaZodOutputFormat(Output) },
    system: SYSTEM,
    messages: [{
      role: "user",
      content: `<exercise_list>\nid | name | kind\n${list}\n</exercise_list>\n\n<workout>\n${numbered}\n</workout>`,
    }],
  });
  if (response.stop_reason === "refusal") throw new Error("Claude declined to read this workout");
  if (!response.parsed_output) throw new Error(`No answer (stop reason ${response.stop_reason})`);
  return response.parsed_output.items;
}
