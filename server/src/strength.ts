// Strength numbers: estimated one-rep max and per-exercise bests.

/** Sets above this many reps don't count toward the estimate: the formula gets unreliable. */
export const E1RM_MAX_REPS = 12;

/**
 * Estimated one-rep max (Epley): weight x (1 + reps / 30). A single is its own weight.
 * Returns null when the set can't give an estimate (no weight, no reps, or too many reps).
 */
export function estimatedOneRepMax(weight: number | null, reps: number | null): number | null {
  if (!weight || weight <= 0 || !reps || reps <= 0 || reps > E1RM_MAX_REPS) return null;
  if (reps === 1) return weight;
  return Math.round(weight * (1 + reps / 30) * 10) / 10;
}

export interface SetRow {
  date: string;
  weight: number | null;
  reps: number | null;
  seconds: number | null;
}

export interface DayPoint {
  date: string;
  /** Best estimated one-rep max that day (weight exercises). */
  e1rm: number | null;
  /** Heaviest weight lifted that day, and the most reps done at it. */
  topWeight: number | null;
  topWeightReps: number | null;
  /** Most reps in one set (bodyweight), longest set in seconds (timed). */
  bestReps: number | null;
  bestSeconds: number | null;
  /** Pounds x reps over the day's sets. */
  volume: number;
  sets: number;
}

/** One point per workout day, oldest first. */
export function dailyPoints(rows: SetRow[]): DayPoint[] {
  const byDay = new Map<string, DayPoint>();
  for (const r of rows) {
    let p = byDay.get(r.date);
    if (!p) {
      p = { date: r.date, e1rm: null, topWeight: null, topWeightReps: null, bestReps: null, bestSeconds: null, volume: 0, sets: 0 };
      byDay.set(r.date, p);
    }
    p.sets += 1;
    const e = estimatedOneRepMax(r.weight, r.reps);
    if (e !== null && (p.e1rm === null || e > p.e1rm)) p.e1rm = e;
    if (r.weight && r.weight > 0) {
      if (p.topWeight === null || r.weight > p.topWeight) {
        p.topWeight = r.weight;
        p.topWeightReps = r.reps;
      } else if (r.weight === p.topWeight && (r.reps ?? 0) > (p.topWeightReps ?? 0)) {
        p.topWeightReps = r.reps;
      }
      p.volume += r.weight * (r.reps ?? 0);
    }
    if (r.reps && (p.bestReps === null || r.reps > p.bestReps)) p.bestReps = r.reps;
    if (r.seconds && (p.bestSeconds === null || r.seconds > p.bestSeconds)) p.bestSeconds = r.seconds;
  }
  return [...byDay.values()].sort((a, b) => a.date.localeCompare(b.date));
}

export interface Summary {
  /** Heaviest weight ever, and the most reps done at it. */
  maxWeight: number | null;
  maxWeightReps: number | null;
  /** Best estimated one-rep max ever, and the day it was set. */
  bestE1rm: number | null;
  bestE1rmDate: string | null;
  /** Best estimated one-rep max in the 30 days up to `since`, to show change ("+15 lb in 90 days"). */
  e1rmThen: number | null;
  bestReps: number | null;
  bestSeconds: number | null;
  lastDate: string | null;
  days: number;
}

/** Bests for one exercise. `since` is the start of the comparison window (e.g. 90 days ago). */
export function summarize(points: DayPoint[], since: string): Summary {
  const s: Summary = {
    maxWeight: null, maxWeightReps: null, bestE1rm: null, bestE1rmDate: null, e1rmThen: null,
    bestReps: null, bestSeconds: null, lastDate: null, days: points.length,
  };
  const windowStart = shiftDate(since, -30);
  for (const p of points) {
    if (p.topWeight !== null && (s.maxWeight === null || p.topWeight > s.maxWeight ||
        (p.topWeight === s.maxWeight && (p.topWeightReps ?? 0) > (s.maxWeightReps ?? 0)))) {
      s.maxWeight = p.topWeight;
      s.maxWeightReps = p.topWeightReps;
    }
    if (p.e1rm !== null && (s.bestE1rm === null || p.e1rm > s.bestE1rm)) {
      s.bestE1rm = p.e1rm;
      s.bestE1rmDate = p.date;
    }
    if (p.e1rm !== null && p.date >= windowStart && p.date <= since && (s.e1rmThen === null || p.e1rm > s.e1rmThen)) {
      s.e1rmThen = p.e1rm;
    }
    if (p.bestReps !== null && (s.bestReps === null || p.bestReps > s.bestReps)) s.bestReps = p.bestReps;
    if (p.bestSeconds !== null && (s.bestSeconds === null || p.bestSeconds > s.bestSeconds)) s.bestSeconds = p.bestSeconds;
    s.lastDate = p.date;
  }
  return s;
}

/** YYYY-MM-DD plus or minus whole days. */
export function shiftDate(date: string, days: number): string {
  const d = new Date(date + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}
