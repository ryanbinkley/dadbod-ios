// Unit tests for the text reader and strength math. Run with: npm test
import { test } from "node:test";
import assert from "node:assert/strict";
import { splitLines, normalize, guessKind, titleCase, cleanName } from "../src/text.ts";
import { estimatedOneRepMax, dailyPoints, summarize } from "../src/strength.ts";

const ALISHA = `Wall squat warmup
wall mobility
Smith Squat
RDL
Lunges
box jumps
copenhagens
cable leg pulls
courtsey step ups
Ham curl`;

test("reads Alisha's workout one exercise per line", () => {
  const lines = splitLines(ALISHA);
  assert.equal(lines.length, 10);
  assert.deepEqual(lines.map((l) => l.name), [
    "Wall squat warmup", "wall mobility", "Smith Squat", "RDL", "Lunges", "box jumps",
    "copenhagens", "cable leg pulls", "courtsey step ups", "Ham curl",
  ]);
  assert.ok(lines.every((l) => l.prescription === null));
});

test("pulls out numbering and sets/reps", () => {
  const [a, b, c, d] = splitLines("A1. Bench Press 3x10\n2) Plank 45s\n- Goblet squat 4 x 8 @ 50lb\nWarm up:\nPush ups x15");
  assert.equal(a.name, "Bench Press");
  assert.equal(a.prescription, "3x10");
  assert.equal(b.name, "Plank");
  assert.equal(b.prescription, "45s");
  assert.equal(c.name, "Goblet squat");
  assert.equal(c.prescription, "4 x 8 @ 50lb");
  assert.equal(d.name, "Warm up");
  assert.equal(cleanName("Push ups x15"), "Push ups");
});

test("normalizes wording so the same line is recognized next time", () => {
  assert.equal(normalize("Courtesy Step-Ups"), "courtesy step up");
  assert.equal(normalize("  smith squats "), "smith squat");
  assert.equal(normalize("Smith Squat"), "smith squat");
  assert.equal(normalize("Box Jumps"), "box jump");
  assert.equal(normalize("Cable Press"), "cable press");
});

test("guesses the kind of exercise when the AI isn't there", () => {
  const kinds = splitLines(ALISHA).map((l) => guessKind(l.name));
  assert.deepEqual(kinds, [
    "checkoff", "checkoff", "weight", "weight", "bodyweight", "bodyweight",
    "timed", "weight", "bodyweight", "weight",
  ]);
});

test("title case keeps abbreviations", () => {
  assert.equal(titleCase("single leg RDL"), "Single Leg RDL");
  assert.equal(titleCase("farmer carry with DB"), "Farmer Carry with DB");
});

test("estimated one-rep max (Epley)", () => {
  assert.equal(estimatedOneRepMax(185, 8), 234.3);
  assert.equal(estimatedOneRepMax(225, 1), 225);
  assert.equal(estimatedOneRepMax(100, 13), null);
  assert.equal(estimatedOneRepMax(null, 10), null);
  assert.equal(estimatedOneRepMax(0, 10), null);
});

test("daily points and summary", () => {
  const rows = [
    { date: "2026-09-01", weight: 135, reps: 10, seconds: null },
    { date: "2026-09-01", weight: 155, reps: 6, seconds: null },
    { date: "2026-12-01", weight: 165, reps: 8, seconds: null },
    { date: "2026-12-01", weight: 165, reps: 10, seconds: null },
  ];
  const pts = dailyPoints(rows);
  assert.equal(pts.length, 2);
  assert.equal(pts[0].e1rm, 186);       // 155 x 6
  assert.equal(pts[1].topWeight, 165);
  assert.equal(pts[1].topWeightReps, 10);
  const s = summarize(pts, "2026-09-10");
  assert.equal(s.maxWeight, 165);
  assert.equal(s.maxWeightReps, 10);
  assert.equal(s.bestE1rm, 220);        // 165 x 10
  assert.equal(s.e1rmThen, 186);
  assert.equal(s.lastDate, "2026-12-01");
});
