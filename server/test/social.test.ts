import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { validateEconomy } from "../src/economy/config.ts";
import { cleanChat, cleanDisplayName, guestName, levelOf, likeTip, priceBounds, tradeFee, validateSocial, xpForLevel } from "../src/economy/social.ts";

const cfg = validateEconomy(JSON.parse(readFileSync(new URL("../economy/config.json", import.meta.url), "utf8")));
const s = cfg.social!;
const blocked = ["amk", "fuck"];

test("social config validates and refuses bad values", () => {
  assert.equal(s.trade_fee, 0.05);
  assert.throws(() => validateSocial({ ...s, trade_fee: 0.9 }), /trade_fee/);
  assert.throws(() => validateSocial({ ...s, chat_channels: ["Genel!"] }), /chat_channels/);
});

test("level formula", () => {
  assert.deepEqual([0, 49, 50, 199, 200, 800, 4050, 18050].map(levelOf), [1, 1, 2, 2, 3, 5, 10, 20]);
  for (const l of [1, 2, 5, 10, 20]) assert.equal(levelOf(xpForLevel(l)), l);
});

test("display names", () => {
  assert.equal(cleanDisplayName("  Kaan   Ayyıldız ", blocked), "Kaan Ayyıldız");
  assert.equal(cleanDisplayName("ab", blocked), null);
  assert.equal(cleanDisplayName("123", blocked), null, "needs a letter");
  assert.equal(cleanDisplayName("kaan<3", blocked), null);
  assert.equal(cleanDisplayName("AMK kral", blocked), null);
  assert.equal(guestName("00000000-0000-4000-8000-000000004821"), "Misafir 4821");
});

test("chat filter replaces blocked words", () => {
  assert.equal(cleanChat("  selam   amk! ", blocked), "selam ***");
  assert.equal(cleanChat("Fuck", blocked), "***");
  assert.equal(cleanChat("   ", blocked), null);
  assert.equal(cleanChat("x".repeat(201), blocked), null);
  assert.equal(cleanChat("a\u0000b", blocked), "a b");
});

test("bounds, fee and tip", () => {
  assert.deepEqual(priceBounds(s, 21_600), { min: 10_800, max: 216_000 });
  assert.equal(tradeFee(s, 15_000), 750);
  assert.equal(tradeFee(s, 31_010), 1551);
  assert.equal(likeTip(s, 50), 1);
  assert.equal(likeTip(s, 3_100), 31);
});
