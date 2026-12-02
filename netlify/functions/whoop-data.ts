// FuelForm mock WHOOP — deterministic dataset generator.
//
// Generates WHOOP Developer API v2 shaped records for a fictional demo
// persona (30-year-old female) for ANY requested date range, on demand.
// There is no database: every record is derived from a seeded PRNG whose
// seed comes from the date string (plus a per-stream label), so the same
// date range always produces byte-identical output across calls, cold
// starts, and deploys.
//
// Timeline anchor: day 0 = 2026-09-03. Deliberate edge cases are keyed to
// day indexes from that anchor — see netlify/MOCK-WHOOP.md for the table.
//
// Units mirror the real API: energy is always kilojoules, durations are
// milliseconds where the field name says so, keys are snake_case.

export const EPOCH_DATE = "2026-09-03";
export const MOCK_USER_ID = 1234567;
export const HOME_TIMEZONE_OFFSET = "-05:00";
export const TRAVEL_TIMEZONE_OFFSET = "+01:00";

// Access tokens issued for the special "mock-code-expired" code carry a
// numeric part >= this base, so whoop-api.ts can recognize them as expired
// server-side without a shared token store (each Netlify function runs in
// its own process). See whoop-oauth.ts.
export const EXPIRED_TOKEN_BASE = 900_000;

const DAY_MS = 86_400_000;

// ---------------------------------------------------------------------------
// Record shapes (WHOOP Developer API v2)
// ---------------------------------------------------------------------------

export interface WhoopCycle {
  id: number;
  user_id: number;
  created_at: string;
  updated_at: string;
  start: string;
  end: string;
  timezone_offset: string;
  score_state: string;
  score: {
    strain: number;
    kilojoules: number;
    average_heart_rate: number;
    max_heart_rate: number;
  } | null;
}

export interface WhoopRecovery {
  cycle_id: number;
  sleep_id: string;
  user_id: number;
  created_at: string;
  updated_at: string;
  score_state: string;
  score: {
    user_calibrating: boolean;
    recovery_score: number;
    resting_heart_rate: number;
    hrv_rmssd_milli: number;
    spo2_percentage: number;
    skin_temp_celsius: number;
  } | null;
}

export interface WhoopWorkout {
  id: string;
  user_id: number;
  created_at: string;
  updated_at: string;
  start: string;
  end: string;
  timezone_offset: string;
  sport_name: string;
  score_state: string;
  score: {
    strain: number;
    average_heart_rate: number;
    max_heart_rate: number;
    kilojoules: number;
    percent_recorded: number;
    distance_meter: number | null;
    altitude_gain_meter: number | null;
    zone_duration: {
      zone_zero_milli: number;
      zone_one_milli: number;
      zone_two_milli: number;
      zone_three_milli: number;
      zone_four_milli: number;
      zone_five_milli: number;
    };
  } | null;
}

export interface WhoopSleep {
  id: string;
  cycle_id: number;
  user_id: number;
  created_at: string;
  updated_at: string;
  start: string;
  end: string;
  timezone_offset: string;
  nap: boolean;
  score_state: string;
  score: {
    stage_summary: {
      total_in_bed_time_milli: number;
      total_awake_time_milli: number;
      total_no_data_time_milli: number;
      total_light_sleep_time_milli: number;
      total_slow_wave_sleep_time_milli: number;
      total_rem_sleep_time_milli: number;
      disturbance_count: number;
    };
    sleep_needed: {
      baseline_milli: number;
      need_from_sleep_debt_milli: number;
      need_from_recent_strain_milli: number;
      need_from_recent_nap_milli: number;
    };
    respiratory_rate: number;
    sleep_performance_percentage: number;
    sleep_consistency_percentage: number;
    sleep_efficiency_percentage: number;
  } | null;
}

export interface WhoopBody {
  height_meter: number;
  weight_kilogram: number;
  max_heart_rate: number;
}

export interface DayRecords {
  date: string;
  day_index: number;
  cycles: WhoopCycle[];
  recoveries: WhoopRecovery[];
  workouts: WhoopWorkout[];
  sleeps: WhoopSleep[];
}

// ---------------------------------------------------------------------------
// Seeded PRNG (mulberry32) + date helpers
// ---------------------------------------------------------------------------

function hashSeed(text: string): number {
  // FNV-1a 32-bit.
  let h = 2166136261 >>> 0;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

export function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) | 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** Independent deterministic stream per (date, record kind). */
function rngFor(dateStr: string, stream: string): () => number {
  return mulberry32(hashSeed(`${dateStr}|${stream}`));
}

function range(rng: () => number, min: number, max: number): number {
  return min + rng() * (max - min);
}

function intRange(rng: () => number, min: number, max: number): number {
  return Math.floor(range(rng, min, max + 1));
}

function round1(x: number): number {
  return Math.round(x * 10) / 10;
}

export function dateToIndex(dateStr: string): number {
  const ms = Date.parse(`${dateStr}T00:00:00.000Z`) - Date.parse(`${EPOCH_DATE}T00:00:00.000Z`);
  return Math.round(ms / DAY_MS);
}

export function indexToDate(dayIndex: number): string {
  const d = new Date(Date.parse(`${EPOCH_DATE}T00:00:00.000Z`) + dayIndex * DAY_MS);
  return d.toISOString().slice(0, 10);
}

/** "YYYY-MM-DD" (UTC) of an ISO8601 instant — used to bound generation. */
export function utcDateOf(iso: string): string {
  return new Date(iso).toISOString().slice(0, 10);
}

function offsetToMs(offset: string): number {
  const sign = offset.startsWith("-") ? -1 : 1;
  const [h, m] = offset.slice(1).split(":").map((s) => parseInt(s, 10));
  return sign * (h * 3_600_000 + m * 60_000);
}

/** ISO8601 (Z) instant for a wall-clock time on `dateStr` in `offset`. */
function localToISO(dateStr: string, hour: number, minute: number, offset: string): string {
  const [y, mo, d] = dateStr.split("-").map((s) => parseInt(s, 10));
  const utcMs = Date.UTC(y, mo - 1, d, hour, minute) - offsetToMs(offset);
  return new Date(utcMs).toISOString();
}

function addMs(iso: string, ms: number): string {
  return new Date(Date.parse(iso) + ms).toISOString();
}

function uuidFrom(rng: () => number): string {
  const bytes: number[] = [];
  for (let i = 0; i < 16; i++) bytes.push(Math.floor(rng() * 256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
  bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant 10xx
  const hex = bytes.map((b) => b.toString(16).padStart(2, "0")).join("");
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
}

// ---------------------------------------------------------------------------
// Day classification (edge cases)
// ---------------------------------------------------------------------------

function isGapDay(dayIndex: number): boolean {
  // Days 12–13: device NOT WORN — no records of any kind.
  return dayIndex === 12 || dayIndex === 13;
}

function timezoneOffsetFor(dayIndex: number): string {
  // Days 30–32: TRAVEL — persona is in a +01:00 timezone.
  if (dayIndex >= 30 && dayIndex <= 32) return TRAVEL_TIMEZONE_OFFSET;
  return HOME_TIMEZONE_OFFSET;
}

function cycleIdFor(dayIndex: number): number {
  return 9_400_000 + dayIndex;
}

function sleepIdFor(dateStr: string): string {
  return uuidFrom(rngFor(dateStr, "sleep-id"));
}

// ---------------------------------------------------------------------------
// Workout planning — 4–6 per week, rotating types
// ---------------------------------------------------------------------------

const WORKOUT_TYPES = ["Lifting", "Running", "HIIT", "Walking"] as const;
type WorkoutType = (typeof WORKOUT_TYPES)[number];

const WORKOUT_DURATION_MIN: Record<WorkoutType, [number, number]> = {
  Lifting: [45, 75],
  Running: [25, 55],
  HIIT: [20, 35],
  Walking: [30, 60],
};

interface WorkoutPlan {
  type: WorkoutType;
  startMinuteOfDay: number;
  durationMin: number;
}

function workoutPlanFor(dayIndex: number, dateStr: string): WorkoutPlan[] {
  if (isGapDay(dayIndex)) return [];

  if (dayIndex === 20) {
    // EDGE CASE (day 20): a 07:00–07:45 local Running workout that
    // duplicates a typical Apple Watch entry. Tests pair this record with
    // a manual HealthKit-side twin to exercise dedupe. It is the ONLY
    // workout this day so the pairing is unambiguous.
    return [{ type: "Running", startMinuteOfDay: 7 * 60, durationMin: 45 }];
  }

  const weekIndex = Math.floor(dayIndex / 7);
  const dayInWeek = dayIndex - weekIndex * 7;
  const weekStartDate = indexToDate(weekIndex * 7);
  const weekRng = rngFor(weekStartDate, "week-workouts");

  // The week's workout days are drawn from days the device is worn, so
  // the 4–6/week count holds even in the gap week (days 12–13).
  const pool = [0, 1, 2, 3, 4, 5, 6].filter((d) => !isGapDay(weekIndex * 7 + d));
  const count = Math.min(intRange(weekRng, 4, 6), pool.length);
  const shuffled = [...pool];
  for (let i = shuffled.length - 1; i > 0; i--) {
    const j = Math.floor(weekRng() * (i + 1));
    [shuffled[i], shuffled[j]] = [shuffled[j], shuffled[i]];
  }
  const chosen = shuffled.slice(0, count).sort((a, b) => a - b);
  // Days that must carry a workout for edge-case tests (20 and 55) join
  // the chosen set by swapping out a non-forced day, keeping the count.
  const forced = [20, 55]
    .filter((idx) => Math.floor(idx / 7) === weekIndex)
    .map((idx) => idx - weekIndex * 7);
  for (const f of forced) {
    if (!chosen.includes(f)) {
      const replaceAt = chosen.findIndex((d) => !forced.includes(d));
      if (replaceAt >= 0) chosen[replaceAt] = f;
      else chosen.push(f);
      chosen.sort((a, b) => a - b);
    }
  }
  const rotationBase = intRange(weekRng, 0, 3);

  const position = chosen.indexOf(dayInWeek);
  if (position === -1) {
    if (dayIndex === 55) {
      // Day 55 must carry a workout so its corrupt record exists even if
      // the weekly draw left the day empty.
      return [{ type: "Lifting", startMinuteOfDay: 17 * 60, durationMin: 60 }];
    }
    return [];
  }

  const type = WORKOUT_TYPES[(rotationBase + position) % WORKOUT_TYPES.length];
  const rng = rngFor(dateStr, "workout");
  const [dMin, dMax] = WORKOUT_DURATION_MIN[type];
  const durationMin = intRange(rng, dMin, dMax);
  // Morning or early-evening start.
  const startMinuteOfDay =
    rng() < 0.6 ? intRange(rng, 6 * 60, 8 * 60 + 30) : intRange(rng, 17 * 60, 19 * 60);
  return [{ type, startMinuteOfDay, durationMin }];
}

function buildWorkout(
  plan: WorkoutPlan,
  dateStr: string,
  dayIndex: number,
  corrupt: boolean
): WhoopWorkout {
  const offset = timezoneOffsetFor(dayIndex);
  const rng = rngFor(dateStr, `workout-${plan.type}-${plan.startMinuteOfDay}`);
  const start = localToISO(
    dateStr,
    Math.floor(plan.startMinuteOfDay / 60),
    plan.startMinuteOfDay % 60,
    offset
  );
  const durationMs = plan.durationMin * 60_000;
  // EDGE CASE (day 55): the corrupt workout ends BEFORE it starts.
  const end = corrupt ? addMs(start, -30 * 60_000) : addMs(start, durationMs);

  const intensity: Record<WorkoutType, [number, number]> = {
    Lifting: [105, 130],
    Running: [140, 165],
    HIIT: [135, 160],
    Walking: [85, 105],
  };
  const avgHr = intRange(rng, intensity[plan.type][0], intensity[plan.type][1]);
  const maxHr = Math.min(188, avgHr + intRange(rng, 15, 35));

  const kjPerMin: Record<WorkoutType, [number, number]> = {
    Lifting: [22, 30],
    Running: [48, 58],
    HIIT: [42, 52],
    Walking: [20, 26],
  };
  const kilojoules = Math.round(
    Math.min(3200, Math.max(900, plan.durationMin * range(rng, kjPerMin[plan.type][0], kjPerMin[plan.type][1])))
  );

  let distance: number | null = null;
  let altitude: number | null = null;
  if (plan.type === "Running") {
    distance = Math.round(plan.durationMin * 60 * range(rng, 2.6, 3.4));
    altitude = round1(range(rng, 10, 120));
  } else if (plan.type === "Walking") {
    distance = Math.round(plan.durationMin * 60 * range(rng, 1.2, 1.6));
    altitude = round1(range(rng, 5, 60));
  }

  // Zone durations split the workout and sum exactly to its duration.
  const cuts = [range(rng, 0.05, 0.15), range(rng, 0.15, 0.25), range(rng, 0.2, 0.3), range(rng, 0.15, 0.25), range(rng, 0.05, 0.15)];
  const cutSum = cuts.reduce((a, b) => a + b, 0);
  const zones = cuts.map((c) => Math.round((c / (cutSum + 0.1)) * durationMs));
  const zoneFive = durationMs - zones.reduce((a, b) => a + b, 0);

  return {
    id: uuidFrom(rngFor(dateStr, `workout-id-${plan.startMinuteOfDay}`)),
    user_id: MOCK_USER_ID,
    created_at: addMs(corrupt ? start : end, 5 * 60_000),
    updated_at: addMs(corrupt ? start : end, 5 * 60_000),
    start,
    end,
    timezone_offset: offset,
    sport_name: plan.type,
    score_state: "SCORED",
    score: {
      strain: round1(range(rng, 8, 17)),
      average_heart_rate: avgHr,
      max_heart_rate: maxHr,
      kilojoules,
      percent_recorded: 100,
      distance_meter: distance,
      altitude_gain_meter: altitude,
      zone_duration: {
        zone_zero_milli: zones[0],
        zone_one_milli: zones[1],
        zone_two_milli: zones[2],
        zone_three_milli: zones[3],
        zone_four_milli: zones[4],
        zone_five_milli: zoneFive,
      },
    },
  };
}

// ---------------------------------------------------------------------------
// Per-day generation
// ---------------------------------------------------------------------------

export function generateDay(dateStr: string): DayRecords {
  const dayIndex = dateToIndex(dateStr);
  const empty: DayRecords = {
    date: dateStr,
    day_index: dayIndex,
    cycles: [],
    recoveries: [],
    workouts: [],
    sleeps: [],
  };
  if (isGapDay(dayIndex)) return empty; // Days 12–13: not worn, nothing at all.

  const offset = timezoneOffsetFor(dayIndex);
  const plans = workoutPlanFor(dayIndex, dateStr);
  const hasWorkout = plans.length > 0;

  // --- Workouts -------------------------------------------------------------
  const workouts = plans.map((plan, i) =>
    buildWorkout(plan, dateStr, dayIndex, dayIndex === 55 && i === 0)
  );

  // --- Cycle ----------------------------------------------------------------
  const cycleRng = rngFor(dateStr, "cycle");
  const isPendingDay = dayIndex === 41; // EDGE CASE: PENDING_SCORE, score null.
  // Days 55 and 70 are forced scored: day 55's corrupt values and day 70's
  // scored-cycle/missing-recovery pairing must exist regardless of the draw.
  const scored =
    !isPendingDay &&
    (dayIndex === 55 || dayIndex === 70 || cycleRng() < 0.85); // scored ~85% of days
  const cycles: WhoopCycle[] = [];
  let cycleStrain = 0;
  if (isPendingDay || scored) {
    const startMinute = intRange(cycleRng, 3 * 60, 4 * 60 + 30);
    const start = localToISO(dateStr, Math.floor(startMinute / 60), startMinute % 60, offset);
    const end = addMs(start, range(cycleRng, 23.5, 24.5) * 3_600_000);
    let score: WhoopCycle["score"] = null;
    if (scored) {
      cycleStrain = round1(
        hasWorkout ? range(cycleRng, 12, 19) : range(cycleRng, 7, 14)
      );
      // Kilojoules scale with strain across 7500–13500.
      let kj = 7500 + (cycleStrain - 7) * 500 + range(cycleRng, -400, 400);
      kj = Math.min(13500, Math.max(7500, kj));
      if (dayIndex === 55) kj = -450; // EDGE CASE (day 55): corrupt negative kJ.
      score = {
        strain: cycleStrain,
        kilojoules: Math.round(kj),
        average_heart_rate: intRange(cycleRng, 68, 82),
        max_heart_rate: hasWorkout
          ? intRange(cycleRng, 150, 185)
          : intRange(cycleRng, 130, 160),
      };
    }
    cycles.push({
      id: cycleIdFor(dayIndex),
      user_id: MOCK_USER_ID,
      created_at: addMs(end, 10 * 60_000),
      updated_at: addMs(end, 10 * 60_000),
      start,
      end,
      timezone_offset: offset,
      score_state: scored ? "SCORED" : "PENDING_SCORE",
      score,
    });
  }

  // --- Sleep (nightly; ends the morning of dateStr) --------------------------
  const sleepRng = rngFor(dateStr, "sleep");
  const inBedMs = Math.round(range(sleepRng, 6.2, 9.1) * 3_600_000);
  const sleepEnd = localToISO(dateStr, 6, intRange(sleepRng, 0, 50), offset);
  const sleepStart = addMs(sleepEnd, -inBedMs);
  const awakeMs = Math.round(inBedMs * range(sleepRng, 0.03, 0.08));
  const noDataMs = 0;
  const asleepMs = inBedMs - awakeMs - noDataMs;
  // Draw each stage inside its target band (light ≈45–55%, SWS ≈15–22%,
  // REM ≈18–25% of asleep time), then normalize so the three stages sum
  // exactly to the asleep time — stage totals always reconcile.
  const lightShare = range(sleepRng, 0.5, 0.55);
  const swsShare = range(sleepRng, 0.19, 0.22);
  const remShare = range(sleepRng, 0.22, 0.25);
  const shareTotal = lightShare + swsShare + remShare;
  const swsMs = Math.round(asleepMs * (swsShare / shareTotal));
  const remMs = Math.round(asleepMs * (remShare / shareTotal));
  const lightMs = asleepMs - swsMs - remMs;
  const sleeps: WhoopSleep[] = [
    {
      id: sleepIdFor(dateStr),
      cycle_id: cycleIdFor(dayIndex),
      user_id: MOCK_USER_ID,
      created_at: addMs(sleepEnd, 8 * 60_000),
      updated_at: addMs(sleepEnd, 8 * 60_000),
      start: sleepStart,
      end: sleepEnd,
      timezone_offset: offset,
      nap: false,
      score_state: "SCORED",
      score: {
        stage_summary: {
          total_in_bed_time_milli: inBedMs,
          total_awake_time_milli: awakeMs,
          total_no_data_time_milli: noDataMs,
          total_light_sleep_time_milli: lightMs,
          total_slow_wave_sleep_time_milli: swsMs,
          total_rem_sleep_time_milli: remMs,
          disturbance_count: intRange(sleepRng, 3, 16),
        },
        sleep_needed: {
          baseline_milli: Math.round(range(sleepRng, 7.1, 8.1) * 3_600_000),
          need_from_sleep_debt_milli: Math.round(range(sleepRng, 0, 75) * 60_000),
          need_from_recent_strain_milli: Math.round(range(sleepRng, 0, 3) * 3_600_000),
          need_from_recent_nap_milli: 0,
        },
        respiratory_rate: round1(range(sleepRng, 13.5, 15.5)),
        sleep_performance_percentage: intRange(sleepRng, 62, 99),
        sleep_consistency_percentage: intRange(sleepRng, 68, 98),
        sleep_efficiency_percentage: round1((asleepMs / inBedMs) * 100),
      },
    },
  ];

  // --- Recovery (most scored days) -------------------------------------------
  const recoveries: WhoopRecovery[] = [];
  const recoveryRng = rngFor(dateStr, "recovery");
  // EDGE CASE (day 70): cycle is scored but recovery is missing entirely.
  // EDGE CASE (day 55): recovery always present so its corrupt HRV lands.
  if (scored && dayIndex !== 70 && (dayIndex === 55 || recoveryRng() < 0.97)) {
    recoveries.push({
      cycle_id: cycleIdFor(dayIndex),
      sleep_id: sleepIdFor(dateStr),
      user_id: MOCK_USER_ID,
      created_at: addMs(sleepEnd, 12 * 60_000),
      updated_at: addMs(sleepEnd, 12 * 60_000),
      score_state: "SCORED",
      score: {
        user_calibrating: false,
        recovery_score: intRange(recoveryRng, 34, 97),
        resting_heart_rate: intRange(recoveryRng, 52, 63),
        // EDGE CASE (day 55): corrupt HRV of exactly 0.
        hrv_rmssd_milli: dayIndex === 55 ? 0 : round1(range(recoveryRng, 55, 115)),
        spo2_percentage: round1(range(recoveryRng, 96, 100)),
        skin_temp_celsius: round1(range(recoveryRng, 32.8, 34.2)),
      },
    });
  }

  return { date: dateStr, day_index: dayIndex, cycles, recoveries, workouts, sleeps };
}

/** All records for an inclusive day-index range, merged per collection. */
export function generateRange(fromIndex: number, toIndex: number): {
  cycles: WhoopCycle[];
  recoveries: WhoopRecovery[];
  workouts: WhoopWorkout[];
  sleeps: WhoopSleep[];
} {
  const out = {
    cycles: [] as WhoopCycle[],
    recoveries: [] as WhoopRecovery[],
    workouts: [] as WhoopWorkout[],
    sleeps: [] as WhoopSleep[],
  };
  for (let i = fromIndex; i <= toIndex; i++) {
    const day = generateDay(indexToDate(i));
    out.cycles.push(...day.cycles);
    out.recoveries.push(...day.recoveries);
    out.workouts.push(...day.workouts);
    out.sleeps.push(...day.sleeps);
  }
  return out;
}

export function getBody(): WhoopBody {
  return { height_meter: 1.68, weight_kilogram: 64.5, max_heart_rate: 188 };
}
