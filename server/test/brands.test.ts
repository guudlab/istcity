import { test } from "node:test";
import assert from "node:assert/strict";
import { BRAND_NAMES, brandIn } from "../src/economy/brands.ts";

test("brandIn finds real brands as whole words, spaced or run together (§22.2)", () => {
  assert.equal(brandIn("Starbucks Sirkeci"), "Starbucks");
  assert.equal(brandIn("burger king"), "Burger King");
  assert.equal(brandIn("BurgerKing Kafe"), "Burger King");
  assert.equal(brandIn("McDonald's Kafe"), "McDonald's");
  assert.equal(brandIn("İŞ BANKASI"), "İş Bankası");
  assert.equal(brandIn("a101"), "A101");
  assert.equal(brandIn("Bim Market"), "BİM");
});

test("brandIn lets ordinary names through", () => {
  for (const n of ["Sur Kahvesi", "Divanyolu Kafe", "Kaan & Elif'in Yeri", "Hiltonia", "Garanti Döner", "Mavi Pansiyon", "Şok Kafe", "Misafir 4821", ""]) {
    assert.equal(brandIn(n), null, n);
  }
});

test("every listed brand is found in its own name", () => {
  for (const b of BRAND_NAMES) assert.equal(brandIn(b), b);
});
