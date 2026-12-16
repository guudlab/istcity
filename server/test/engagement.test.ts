import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { mergeEconomy } from "../src/economy/config.ts";
import {
  bonusReward, calendarDay, canClaimTier, claimStreak, dailyFaucet, daysBetween, fnv1a, istanbulDay, liveStreak,
  pickTasks, streakReward, taskReward, tiersReached, validateEngagement, type TaskFacts,
} from "../src/economy/engagement.ts";

const read = (f: string) => JSON.parse(readFileSync(new URL(`../economy/${f}`, import.meta.url), "utf8"));
const raw = read("engagement.json");
const cfg = validateEngagement(raw);
const clone = () => JSON.parse(JSON.stringify(raw));

test("engagement config validates, matches the economy version and refuses bad values", () => {
  const merged = mergeEconomy(read("config.json"), read("businesses.json"), raw);
  assert.equal(merged.engagement?.economy_version, merged.economy_version);
  assert.deepEqual(cfg.streak.rewards, [500, 750, 1000, 1500, 2000, 2500, 5000]);
  assert.throws(() => mergeEconomy(read("config.json"), read("businesses.json"), { ...clone(), economy_version: 99 }), /engagement.json has economy_version 99/);
  const bad = (edit: (c: ReturnType<typeof clone>) => void, re: RegExp) => { const c = clone(); edit(c); assert.throws(() => validateEngagement(c), re); };
  bad((c) => { c.streak.rewards = []; }, /streak.rewards/);
  bad((c) => { c.tasks.kinds.push({ ...c.tasks.kinds[0] }); }, /tasks.kinds.collect/);
  bad((c) => { c.tasks.kinds[0].needs = "luck"; }, /tasks.kinds.collect/);
  bad((c) => { c.tasks.per_day = 99; }, /tasks.per_day/);
  bad((c) => { c.tasks.reward_hours = 1.234; }, /tasks.reward/);
  bad((c) => { c.achievements.list[0].targets = [5, 5, 20]; }, /owner.targets/);
  bad((c) => { c.achievements.list[0].targets = [1, 5]; }, /owner.targets/);
  bad((c) => { c.notifications.quiet_start_hour = 24; }, /notifications.hours/);
});

test("Istanbul calendar days", () => {
  assert.equal(istanbulDay(new Date("2026-12-16T20:59:59Z")), "2026-12-16");
  assert.equal(istanbulDay(new Date("2026-12-16T21:00:00Z")), "2026-12-17", "midnight in Istanbul is 21:00 UTC");
  assert.equal(daysBetween("2026-12-31", "2027-01-01"), 1);
  assert.equal(daysBetween("2026-12-16", "2026-12-16"), 0);
});

test("streak grows on consecutive days, restarts after a gap, refuses a second claim", () => {
  let s = claimStreak(null, "2026-12-16")!;
  assert.deepEqual(s, { current: 1, longest: 1, last_day: "2026-12-16" });
  assert.equal(claimStreak(s, "2026-12-16"), null, "same day");
  for (const d of ["2026-12-17", "2026-12-18"]) s = claimStreak(s, d)!;
  assert.deepEqual(s, { current: 3, longest: 3, last_day: "2026-12-18" });
  assert.equal(liveStreak(s, "2026-12-19"), 3, "still alive the next day");
  assert.equal(liveStreak(s, "2026-12-20"), 0, "broken after a missed day");
  s = claimStreak(s, "2026-12-20")!;
  assert.deepEqual(s, { current: 1, longest: 3, last_day: "2026-12-20" });
});

test("streak calendar pays day 7's big reward and repeats", () => {
  assert.deepEqual([1, 2, 7, 8, 14, 15].map((d) => calendarDay(cfg, d)), [1, 2, 7, 1, 7, 1]);
  assert.deepEqual([1, 6, 7, 8, 14].map((d) => streakReward(cfg, d)), [500, 2500, 5000, 500, 5000]);
});

const facts = (o: Partial<TaskFacts> = {}): TaskFacts => ({ buildings: 3, businesses: 2, empty_buildings: 1, max_properties: 20, has_name: true, linked: true, ...o });

test("task picking is stable, distinct and only eligible", () => {
  const a = pickTasks(cfg, "u1", "2026-12-16", facts()).map((k) => k.id);
  assert.equal(a.length, 3);
  assert.equal(new Set(a).size, 3);
  assert.deepEqual(pickTasks(cfg, "u1", "2026-12-16", facts()).map((k) => k.id), a, "same day, same tasks");
  const days = new Set(["2026-12-17", "2026-12-18", "2026-12-19", "2026-12-20"].map((d) => pickTasks(cfg, "u1", d, facts()).map((k) => k.id).join()));
  assert.ok(days.size > 1, "tasks change between days");
  const newcomer = pickTasks(cfg, "u2", "2026-12-16", facts({ buildings: 0, businesses: 0, empty_buildings: 0, has_name: false, linked: false }));
  assert.deepEqual(newcomer.map((k) => k.id), ["buy"]);
  const full = pickTasks(cfg, "u3", "2026-12-16", facts({ buildings: 20, has_name: false, linked: true })).map((k) => k.id);
  for (const id of ["buy", "like", "chat", "offer"]) assert.ok(!full.includes(id), `${id} not eligible`);
});

test("fnv1a matches the reference values", () => {
  assert.equal(fnv1a(""), 0x811c9dc5);
  assert.equal(fnv1a("a"), 0xe40c292c);
  assert.equal(fnv1a("foobar"), 0xbf9cf968);
});

test("task and bonus rewards scale with income above the floor", () => {
  assert.equal(taskReward(cfg, 0), 300);
  assert.equal(taskReward(cfg, 108), 300);
  assert.equal(taskReward(cfg, 1234.4), 1234);
  assert.equal(bonusReward(cfg, 100), 1000);
  assert.equal(bonusReward(cfg, 2500), 5000);
});

test("achievement tiers are reached and claimed in order", () => {
  const owner = cfg.achievements.list.find((a) => a.id === "owner")!;
  assert.deepEqual([0, 1, 4, 5, 19, 20, 99].map((p) => tiersReached(owner, p)), [0, 1, 1, 2, 2, 3, 3]);
  assert.equal(canClaimTier(owner, 6, 0, 0), true);
  assert.equal(canClaimTier(owner, 6, 0, 1), false, "silver before bronze");
  assert.equal(canClaimTier(owner, 6, 1, 1), true);
  assert.equal(canClaimTier(owner, 6, 2, 2), false, "gold not reached");
  assert.equal(canClaimTier(owner, 99, 3, 3), false, "nothing after gold");
});

test("daily faucet", () => {
  assert.deepEqual(dailyFaucet(cfg, 0), { streak_per_day: 1893, tasks_per_day: 1900, total_per_day: 3793 });
  assert.deepEqual(dailyFaucet(cfg, 2000), { streak_per_day: 1893, tasks_per_day: 10000, total_per_day: 11893 });
});
