import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { normName, parseFloorCsv, floorsFor, districtAt, FLOOR_BANDS, type FloorCounts } from "../src/districts.ts";

test("names match across OSM and İBB spellings", () => {
  assert.equal(normName("Sultanahmet Mahallesi"), normName("SULTAN AHMET"));
  assert.equal(normName("Hırka-i Şerif Mahallesi"), normName("HIRKA-İ ŞERİF"));
  assert.equal(normName("Alemdar Mah."), "ALEMDAR");
  assert.notEqual(normName("Balat"), normName("Ayvansaray"));
});

test("the committed İBB CSV parses: 57 Fatih neighbourhoods", () => {
  const csv = readFileSync(new URL("../data/ibb_mahalle_bina_2017.csv", import.meta.url), "utf8");
  const fatih = parseFloorCsv(csv, "Fatih");
  assert.equal(fatih.size, 57);
  assert.deepEqual(fatih.get(normName("Sultanahmet Mahallesi")), [349, 16, 0]);
  assert.deepEqual(fatih.get(normName("Mimar Kemalettin")), [93, 370, 19]);
});

test("CSV with commas and quotes, other districts left out", () => {
  const csv = 'ilce_adi,mahalle_adi,mahalle_uavt,1-4 kat_arasi,5-9 kat_arasi,9-19 kat_arasi\nFATİH,"BALAT",1,10,0,0\nBEYOĞLU,KARAKÖY,2,1,1,1\n';
  assert.deepEqual([...parseFloorCsv(csv, "FATİH").entries()], [["BALAT", [10, 0, 0]]]);
  assert.throws(() => parseFloorCsv("a,b\n1,2\n", "FATİH"), /header/);
});

test("floors follow the neighbourhood mix, deterministically", () => {
  const counts: FloorCounts = [700, 300, 0];
  const n = 4000;
  let low = 0;
  for (let k = 0; k < n; k++) {
    const f = floorsFor(`w${k}`, counts);
    assert.ok(f >= FLOOR_BANDS[0][0] && f <= FLOOR_BANDS[1][1], `${f}`);
    if (f <= 4) low++;
  }
  assert.ok(Math.abs(low / n - 0.7) < 0.03, `share ${low / n}`);
  assert.equal(floorsFor("w1", counts), floorsFor("w1", counts));
  assert.equal(floorsFor("w1", [0, 0, 0]), 0);
  for (let k = 0; k < 200; k++) assert.ok(floorsFor(`r${k}`, [0, 0, 5]) >= 10);
});

test("districtAt finds the containing outline", () => {
  const d = [{ name: "A", ring: [[0, 0], [10, 0], [10, 10], [0, 10]] as Array<[number, number]> }];
  assert.equal(districtAt([5, 5], d)?.name, "A");
  assert.equal(districtAt([15, 5], d), null);
});
