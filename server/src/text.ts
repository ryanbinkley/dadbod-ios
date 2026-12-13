// Reading workout text: one exercise per line, written however the trainer writes it.

export type Kind = "weight" | "bodyweight" | "timed" | "checkoff";
export const KINDS: Kind[] = ["weight", "bodyweight", "timed", "checkoff"];

/** The fixed words each exercise tag can take, for sorting and filtering the exercise list. */
export const TAGS = {
  bodyPart: ["legs", "glutes", "chest", "back", "shoulders", "arms", "core", "full_body"],
  movement: ["push", "pull", "squat", "hinge", "lunge", "carry", "rotation", "other"],
  role: ["warmup", "main", "accessory", "conditioning"],
  equipment: ["barbell", "dumbbell", "kettlebell", "cable", "machine", "smith", "landmine", "band", "bodyweight", "other"],
} as const;
export type TagName = keyof typeof TAGS;
export const TAG_COLUMNS: Record<TagName, string> = { bodyPart: "body_part", movement: "movement", role: "role", equipment: "equipment" };

/** A tag value if it's one of the allowed words, else null. */
export function tagValue(name: TagName, v: unknown): string | null {
  return typeof v === "string" && (TAGS[name] as readonly string[]).includes(v) ? v : null;
}

export interface Line {
  /** The line as written, trimmed. */
  text: string;
  /** The exercise part, without numbering or sets/reps ("Smith Squat"). */
  name: string;
  /** Sets/reps/time if the line gave them ("3x10", "30s"), else null. */
  prescription: string | null;
}

// "3x10", "3 x 10-12", "4x8 @ 135", "x10", "3 sets of 10", "30s", "45 sec", "1 min", "2 rounds"
const PRESCRIPTION =
  /(\d+\s*[x×]\s*\d+(\s*[-–]\s*\d+)?(\s*(reps?|each( side| leg| arm)?|\/side|\/leg|e\/s))?(\s*@\s*\d+(\.\d+)?\s*(lbs?|#|kg)?)?|[x×]\s*\d+(\s*(reps?|each( side| leg| arm)?))?|\d+\s*sets?\s*(of\s*)?\d+(\s*reps?)?|\d+\s*(s|sec|secs|seconds|min|mins|minutes)\b(\s*(each( side| leg| arm)?|hold))?|\d+\s*rounds?|\d+\s*reps?(\s*each( side| leg| arm)?)?)/i;

/** Splits pasted text into exercise lines, dropping blanks and section headings like "Warm up:". */
export function splitLines(text: string): Line[] {
  const out: Line[] = [];
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trim();
    if (!line) continue;
    const name = cleanName(line);
    if (!name) continue;
    const m = stripNumbering(line).match(PRESCRIPTION);
    out.push({ text: line, name, prescription: m ? m[0].trim().replace(/\s+/g, " ") : null });
  }
  return out;
}

/** "A1. Bench Press" -> "Bench Press"; "* band walk" -> "band walk"; "1) Squat" -> "Squat". */
export function stripNumbering(s: string): string {
  return s
    .trim()
    .replace(/^[*\-•–—►▶·]+\s*/, "")
    .replace(/^\d+\s*[.):\-]\s*/, "")
    .replace(/^[a-z]\d*\s*[.):\-]\s*/i, "")
    .trim();
}

/** The exercise part of a line: numbering, sets/reps and trailing notes in brackets removed. */
export function cleanName(line: string): string {
  return stripNumbering(line)
    .replace(new RegExp(PRESCRIPTION.source, "gi"), " ")
    .replace(/\(.*?\)/g, " ")
    .replace(/[,;:]+\s*$/, "")
    .replace(/\s+[-–—]\s*$/, "")
    .replace(/\s+/g, " ")
    .trim();
}

/**
 * The key used to remember how a line was read: lowercase, no punctuation, plural "s" dropped
 * from each word ("Courtesy Step-Ups" -> "courtesy step up"). Spelling mistakes are left for the AI.
 */
export function normalize(name: string): string {
  return cleanName(name)
    .toLowerCase()
    .replace(/['’`]/g, "")
    .replace(/[^a-z0-9]+/g, " ")
    .trim()
    .split(" ")
    .map((w) => (w.length >= 3 && w.endsWith("s") && !w.endsWith("ss") && !KEEP_S.has(w) ? w.slice(0, -1) : w))
    .join(" ");
}

const KEEP_S = new Set(["abs"]);

/** "smith squat" -> "Smith Squat", keeping short abbreviations like RDL and DB in capitals. */
export function titleCase(name: string): string {
  const lower = new Set(["a", "an", "the", "and", "of", "in", "on", "to", "or", "with"]);
  return name
    .trim()
    .split(/\s+/)
    .map((w, i) => {
      if (/^[A-Z0-9]{2,4}$/.test(w)) return w; // RDL, DB, KB, TRX
      const l = w.toLowerCase();
      if (i > 0 && lower.has(l)) return l;
      return l.split("-").map((part) => part.charAt(0).toUpperCase() + part.slice(1)).join("-"); // Step-Up
    })
    .join(" ");
}

/**
 * A best guess at the kind of exercise from its name alone. Used when the AI isn't available;
 * the AI's answer (and anyone's correction) wins.
 */
export function guessKind(name: string): Kind {
  const n = normalize(name);
  if (/\b(warm ?up|mobility|stretch|foam roll|activation|cool ?down|band pull ?apart)\b/.test(n)) return "checkoff";
  if (/\b(plank|hold|wall sit|hang|dead bug hold|hollow|copenhagen|l sit|carry|bike|row erg|run|jog|sled)\b/.test(n))
    return "timed";
  if (/\b(barbell|dumbbell|db|kb|kettlebell|smith|cable|machine|press|deadlift|rdl|curl|squat|row|bench|weighted|ham curl|leg press|extension)\b/.test(n))
    return "weight";
  if (/\b(push ?up|pull ?up|chin ?up|dip|burpee|box jump|jump|sit ?up|crunch|lunge|step ?up|bridge|glute bridge|mountain climber|bird dog|dead bug)\b/.test(n))
    return "bodyweight";
  return "weight";
}
