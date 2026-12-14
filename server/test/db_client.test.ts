import { test } from "node:test";
import assert from "node:assert/strict";
import { sslFor } from "../src/db/client.ts";

test("sslFor: TLS for Supabase hosts, none for local, explicit sslmode wins", () => {
  assert.equal(sslFor("postgresql://postgres.abc:pw@aws-0-eu-central-1.pooler.supabase.com:5432/postgres"), "require");
  assert.equal(sslFor("postgresql://postgres:pw@db.abc.supabase.co:5432/postgres"), "require");
  assert.equal(sslFor("postgres://postgres:pw@localhost:5432/postgres"), false);
  assert.equal(sslFor("postgres://u:p@db.example.com/x?sslmode=verify-full"), undefined);
  assert.equal(sslFor("postgres://u:p@evilsupabase.com/x"), false);
});
