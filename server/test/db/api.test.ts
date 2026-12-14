import { after, before, test } from "node:test";
import assert from "node:assert/strict";
import type { Sql } from "../../src/db/client.ts";
import { createApp } from "../../src/app.ts";
import { loadConfig } from "../../src/config.ts";
import { parseExport } from "../../src/import/parse.ts";
import { loadExport } from "../../src/import/load.ts";
import { assignProperties } from "../../src/identity/apply.ts";
import { curateRegion } from "../../src/curation/apply.ts";
import { claims, makeKey, NOW, signToken, staticResolver, type TestKey } from "../helpers.ts";
import { fixtureExport } from "./fixture.ts";
import { freshDatabase, REQUIRE_DB, testDatabaseUrl } from "./pg.ts";

const skip = testDatabaseUrl() === null && !REQUIRE_DB ? "TEST_DATABASE_URL not set (runs in CI)" : false;
const config = loadConfig((n) => ({ SUPABASE_URL: "https://example.supabase.co", API_VERSION: "t" } as Record<string, string>)[n]);
const USER = "00000000-0000-4000-8000-000000000001";

let db: Awaited<ReturnType<typeof freshDatabase>>;
let sql: Sql;
let key: TestKey;
let app: (r: Request) => Promise<Response>;
let auth: Record<string, string>;

before(async () => {
  if (skip) return;
  db = await freshDatabase("api");
  sql = db.sql;
  const text = fixtureExport();
  await loadExport(sql, parseExport(text), text, "t", (tx, sid, prev) => assignProperties(tx, "test", sid, prev));
  await curateRegion(sql, "test", [{ zone_id: "z", region: "test", name: "Sultanahmet", state: "open", opened_at: "2026-12-14", target_share: 0.49, mahalle_keys: ["SULTANAHMET"] }], new Map());
  await sql`insert into auth.users (id) values (${USER})`;
  key = await makeKey("ES256", "k");
  app = createApp({ config, keys: staticResolver([key]), db: sql, now: () => NOW });
  auth = { authorization: `Bearer ${await signToken(key, claims())}` };
});
after(async () => { if (!skip) await db.drop(); });

const get = (path: string, headers: Record<string, string> = auth) => app(new Request(`http://x/api${path}`, { headers }));

test("health reports the current snapshot without a token", { skip }, async () => {
  const r = await get("/v1/health", {});
  const body = await r.json() as { db: boolean; snapshots: Array<{ region: string; osm_timestamp: string }> };
  assert.equal(body.db, true);
  assert.deepEqual(body.snapshots.map((s) => [s.region, s.osm_timestamp]), [["test", "2026-12-01T00:00:00.000Z"]]);
});

test("/v1/me creates the player once and then only updates last_seen_at", { skip }, async () => {
  const a = await (await get("/v1/me")).json() as { user_id: string; is_anonymous: boolean; created_at: string };
  assert.deepEqual([a.user_id, a.is_anonymous], [USER, true]);
  const b = await (await get("/v1/me")).json() as { created_at: string };
  assert.equal(b.created_at, a.created_at);
  const [n] = await sql`select count(*)::int as n from game.players`;
  assert.equal(n.n, 1);
  const c = await (await get("/v1/me")).json() as { online: number; online_window_s: number };
  assert.deepEqual([c.online, c.online_window_s], [1, 300]);
  await sql`update game.players set last_seen_at = now() - interval '10 minutes'`;
  const [stale] = await sql`select count(*)::int as n from game.players where last_seen_at > now() - interval '5 minutes'`;
  assert.equal(stale.n, 0, "an old heartbeat no longer counts");
});

test("zones list counts", { skip }, async () => {
  const body = await (await get("/v1/zones")).json() as { zones: Array<{ zone_id: string; state: string; buildings: number; for_sale: number }> };
  assert.equal(body.zones.length, 1);
  assert.equal(body.zones[0].zone_id, "z");
  assert.ok(body.zones[0].buildings >= 2 && body.zones[0].for_sale >= 1);
});

test("chunk overlay maps building ids to property ids and listings, with ETag / 304", { skip }, async () => {
  const r = await get("/v1/regions/test/chunks/0_-1");
  assert.equal(r.status, 200);
  const body = await r.json() as { items: Array<{ building_id: string; property_id: string; listing: string }> };
  const w101 = body.items.find((x) => x.building_id === "w101")!;
  assert.match(w101.property_id, /^[0-9a-f-]{36}$/);
  assert.ok(["for_sale", "not_for_sale"].includes(w101.listing));
  const etag = r.headers.get("etag")!;
  assert.match(etag, /^"\d+-\d+-\d+\.[0-9a-z]+-0_-1"$/);
  assert.equal((await get("/v1/regions/test/chunks/0_-1", { ...auth, "if-none-match": etag })).status, 304);
  const empty = await (await get("/v1/regions/test/chunks/40_40")).json() as { items: unknown[] };
  assert.deepEqual(empty.items, []);
  assert.equal((await get("/v1/regions/nowhere/chunks/0_0")).status, 404);
});

test("property info: server listing and facts, owner and price null; unknown ids 404", { skip }, async () => {
  const overlay = await (await get("/v1/regions/test/chunks/0_-1")).json() as { items: Array<{ building_id: string; property_id: string; listing: string }> };
  const item = overlay.items.find((x) => x.building_id === "w101")!;
  const info = await (await get(`/v1/properties/${item.property_id.toUpperCase()}`)).json() as Record<string, unknown>;
  assert.equal(info.property_id, item.property_id);
  assert.equal(info.building_id, "w101");
  assert.equal(info.listing, item.listing);
  assert.equal(info.owner, null);
  assert.equal(info.price, null);
  assert.deepEqual(info.zone, { id: "z", name: "Sultanahmet", state: "open" });
  assert.deepEqual(info.mahalle, { key: "SULTANAHMET", name: "Sultanahmet Mahallesi" });
  assert.equal((info.facts as { use: string }).use, "residential");
  assert.equal((await get("/v1/properties/00000000-0000-4000-8000-00000000dead")).status, 404);
});

test("expired tokens are refused", { skip }, async () => {
  const r = await get("/v1/zones", { authorization: `Bearer ${await signToken(key, claims({ exp: NOW - 120 }))}` });
  assert.equal(r.status, 401);
});
