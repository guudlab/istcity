/**
 * Binary chunk format (TECHNICAL_ARCHITECTURE.md §13.2). Little-endian. Schema 3 added
 * ground areas and point features after the roads; schema 4 adds a landmark spec per building.
 *
 *   magic "ICK2" | u16 schema=4 | i16 i | i16 j | u16 chunk_size_m
 *   u32 string_count | per string: u16 byte_len, UTF-8 bytes   (string 0 is always "")
 *   u32 building_count | per building:
 *     u32 id | u32 cat | u16 height_dm | u8 levels (0 = unknown) | u32 name | u32 addr | u32 form | u32 landmark
 *     u8 ring_count (outer first, then holes) | per ring: u16 n, n × (i16 x_cm, i16 z_cm)
 *   u32 road_count | per road:
 *     u32 id | u32 cls | u16 width_cm | u32 name | u16 n, n × (i16 x_cm, i16 z_cm)
 *   u32 area_count | per area: u32 id | u32 kind | u16 n, n × (i16 x_cm, i16 z_cm)
 *   u32 point_count | per point: u32 kind | i16 x_cm | i16 z_cm | u16 angle_mrad | u8 width_dm
 *
 * Strings are indices into the string table. Coordinates are centimetres relative to the
 * chunk centre, so ±327 m is representable (a building may overhang its chunk).
 */
import type { ChunkDoc } from "./pipeline.ts";
import type { Pt } from "./geometry.ts";

export const BINARY_SCHEMA = 5;
export const MAGIC = "ICK2";
const I16_MAX = 32767;

/** Chunk centre in local metres; the origin of the quantised coordinates. */
export function chunkCentre(chunk: [number, number], size: number): Pt {
  return [(chunk[0] + 0.5) * size, (chunk[1] + 0.5) * size];
}

/** Quantises one coordinate (metres) to int16 centimetres relative to `centre`. Throws if out of range. */
export function quantise(v: number, centre: number): number {
  const q = Math.round((v - centre) * 100);
  if (q > I16_MAX || q < -I16_MAX) throw new RangeError(`coordinate ${v} is ${(v - centre).toFixed(1)} m from the chunk centre (max ±327 m)`);
  return q;
}

export class Writer {
  private buf = Buffer.alloc(4096);
  private len = 0;
  private ensure(n: number) {
    if (this.len + n <= this.buf.length) return;
    const next = Buffer.alloc(Math.max(this.buf.length * 2, this.len + n));
    this.buf.copy(next, 0, 0, this.len);
    this.buf = next;
  }
  u8(v: number) { this.ensure(1); this.buf.writeUInt8(v, this.len); this.len += 1; }
  u16(v: number) { this.ensure(2); this.buf.writeUInt16LE(v, this.len); this.len += 2; }
  i16(v: number) { this.ensure(2); this.buf.writeInt16LE(v, this.len); this.len += 2; }
  u32(v: number) { this.ensure(4); this.buf.writeUInt32LE(v, this.len); this.len += 4; }
  bytes(b: Buffer) { this.ensure(b.length); b.copy(this.buf, this.len); this.len += b.length; }
  done(): Buffer { return this.buf.subarray(0, this.len); }
}

const clampU16 = (v: number) => Math.max(0, Math.min(65535, Math.round(v)));

/** Encodes one chunk document. Deterministic: the string table follows first use order. */
export function encodeChunk(doc: ChunkDoc, size: number): Buffer {
  const strings: string[] = [""];
  const index = new Map<string, number>([["", 0]]);
  const s = (v: string | undefined) => {
    const k = v ?? "";
    let i = index.get(k);
    if (i === undefined) { i = strings.length; strings.push(k); index.set(k, i); }
    return i;
  };
  // Intern every string first so the table can be written before the records.
  for (const b of doc.buildings) { s(b.id); s(b.cat); s(b.name); s(b.addr); s(b.form); s(b.lm); s(b.use); }
  for (const r of doc.roads) { s(r.id); s(r.cls); s(r.name); }
  for (const a of doc.areas) { s(a.id); s(a.kind); }
  for (const p of doc.points) s(p.kind);

  const [cx, cz] = chunkCentre(doc.chunk, size);
  const w = new Writer();
  const points = (pts: Pt[]) => {
    if (pts.length > 65535) throw new RangeError("too many points in one ring");
    w.u16(pts.length);
    for (const [x, z] of pts) { w.i16(quantise(x, cx)); w.i16(quantise(z, cz)); }
  };

  w.bytes(Buffer.from(MAGIC, "ascii"));
  w.u16(BINARY_SCHEMA);
  w.i16(doc.chunk[0]); w.i16(doc.chunk[1]);
  w.u16(size);
  w.u32(strings.length);
  for (const str of strings) {
    const b = Buffer.from(str, "utf8");
    if (b.length > 65535) throw new RangeError("string too long");
    w.u16(b.length); w.bytes(b);
  }
  w.u32(doc.buildings.length);
  for (const b of doc.buildings) {
    w.u32(s(b.id)); w.u32(s(b.cat));
    w.u16(clampU16(b.h * 10));
    w.u8(b.lv == null ? 0 : Math.max(1, Math.min(255, Math.round(b.lv))));
    w.u32(s(b.name)); w.u32(s(b.addr)); w.u32(s(b.form)); w.u32(s(b.lm));
    // Schema 5 (§13.8): use, frontage (dm), landmark distance (m, 65535 = none), flags (bit 0 eligible).
    w.u32(s(b.use)); w.u16(clampU16(b.fr * 10)); w.u16(b.ld == null ? 65535 : Math.min(65534, b.ld)); w.u8(b.el ? 1 : 0);
    const rings = [b.outer, ...(b.holes ?? [])];
    if (rings.length > 255) throw new RangeError(`${b.id}: too many holes`);
    w.u8(rings.length);
    for (const r of rings) points(r);
  }
  w.u32(doc.roads.length);
  for (const r of doc.roads) {
    w.u32(s(r.id)); w.u32(s(r.cls));
    w.u16(clampU16(r.w * 100));
    w.u32(s(r.name));
    points(r.pts);
  }
  w.u32(doc.areas.length);
  for (const a of doc.areas) {
    w.u32(s(a.id)); w.u32(s(a.kind));
    points(a.ring);
  }
  w.u32(doc.points.length);
  for (const p of doc.points) {
    w.u32(s(p.kind));
    w.i16(quantise(p.p[0], cx)); w.i16(quantise(p.p[1], cz));
    w.u16(clampU16((p.a ?? 0) * 1000));
    w.u8(Math.max(0, Math.min(255, Math.round((p.w ?? 0) * 10))));
  }
  return w.done();
}

/** Decodes a v2 chunk back into a document (metres, rounded to cm). Used by tests and tools. */
export function decodeChunk(buf: Buffer): ChunkDoc {
  let o = 0;
  const u8 = () => buf.readUInt8(o++);
  const u16 = () => { const v = buf.readUInt16LE(o); o += 2; return v; };
  const i16 = () => { const v = buf.readInt16LE(o); o += 2; return v; };
  const u32 = () => { const v = buf.readUInt32LE(o); o += 4; return v; };
  if (buf.toString("ascii", 0, 4) !== MAGIC) throw new Error("not an ICK2 chunk");
  o = 4;
  const schema = u16();
  if (schema !== BINARY_SCHEMA) throw new Error(`unsupported schema ${schema}`);
  const chunk: [number, number] = [i16(), i16()];
  const size = u16();
  const [cx, cz] = chunkCentre(chunk, size);
  const strings: string[] = [];
  for (let n = u32(); n > 0; n--) { const len = u16(); strings.push(buf.toString("utf8", o, o + len)); o += len; }
  const r2 = (v: number) => Math.round(v * 100) / 100;
  const points = (): Pt[] => {
    const out: Pt[] = [];
    for (let n = u16(); n > 0; n--) { const x = i16(), z = i16(); out.push([r2(cx + x / 100), r2(cz + z / 100)]); }
    return out;
  };
  const doc: ChunkDoc = { schema, chunk, buildings: [], roads: [], areas: [], points: [] };
  for (let n = u32(); n > 0; n--) {
    const id = strings[u32()], cat = strings[u32()] as ChunkDoc["buildings"][number]["cat"];
    const h = u16() / 10, lvRaw = u8(), name = strings[u32()], addr = strings[u32()];
    const form = strings[u32()] as ChunkDoc["buildings"][number]["form"];
    const lm = strings[u32()];
    const use = strings[u32()] as ChunkDoc["buildings"][number]["use"], fr = u16() / 10, ldRaw = u16(), el = (u8() & 1) === 1;
    const rings: Pt[][] = [];
    for (let k = u8(); k > 0; k--) rings.push(points());
    const b: ChunkDoc["buildings"][number] = { id, cat, h, lv: lvRaw === 0 ? null : lvRaw, outer: rings[0], use, fr, ld: ldRaw === 65535 ? null : ldRaw, el };
    if (rings.length > 1) b.holes = rings.slice(1);
    if (name) b.name = name;
    if (addr) b.addr = addr;
    if (form) b.form = form;
    if (lm) b.lm = lm;
    doc.buildings.push(b);
  }
  for (let n = u32(); n > 0; n--) {
    const id = strings[u32()], cls = strings[u32()], w = u16() / 100, name = strings[u32()];
    const r: ChunkDoc["roads"][number] = { id, cls, w, pts: points() };
    if (name) r.name = name;
    doc.roads.push(r);
  }
  for (let n = u32(); n > 0; n--) {
    const id = strings[u32()], kind = strings[u32()] as ChunkDoc["areas"][number]["kind"];
    doc.areas.push({ id, kind, ring: points() });
  }
  for (let n = u32(); n > 0; n--) {
    const kind = strings[u32()] as ChunkDoc["points"][number]["kind"];
    const x = i16(), z = i16(), a = u16(), wdm = u8();
    const pt: ChunkDoc["points"][number] = { kind, p: [r2(cx + x / 100), r2(cz + z / 100)] };
    if (kind === "crossing") { pt.a = a / 1000; pt.w = wdm / 10; }
    doc.points.push(pt);
  }
  if (o !== buf.length) throw new Error(`trailing bytes: ${buf.length - o}`);
  return doc;
}
