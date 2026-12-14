class_name PerfStats
extends RefCounted
## Pure aggregation of frame times and render counters for the on-device
## benchmark, plus a check against the Phase 1 budgets (TECHNICAL_ARCHITECTURE.md §11).

## Frames slower than this count as hitches.
const HITCH_MS: float = 50.0

## Budgets from §11. FPS floor applies to the 1% low.
const BUDGET_FPS_TARGET: float = 60.0
const BUDGET_FPS_FLOOR: float = 30.0
const BUDGET_DRAW_CALLS: int = 100
const BUDGET_TRIANGLES: int = 300000
const BUDGET_CHUNKS: int = 45  # PoC only, decided by Kaan 2026-12-14; back to 25 with far LOD in Phase 2
const BUDGET_BUILD_MS: float = 8.0
const BUDGET_ATTACH_MS: float = 2.0
const BUDGET_MEMORY_MB: float = 150.0

var frame_ms := PackedFloat32Array()
var max_draw_calls: int = 0
var max_triangles: int = 0
var max_chunks: int = 0
var max_build_ms: float = 0.0
var max_attach_ms: float = 0.0
## Peak memory in MB, or -1 when the platform does not report it.
var peak_memory_mb: float = -1.0


## Records one frame duration in seconds.
func add_frame(delta_s: float) -> void:
	frame_ms.append(delta_s * 1000.0)


## Records per-frame render counters (keeps maxima).
func add_counters(draw_calls: int, triangles: int, chunks: int) -> void:
	max_draw_calls = maxi(max_draw_calls, draw_calls)
	max_triangles = maxi(max_triangles, triangles)
	max_chunks = maxi(max_chunks, chunks)


## Average FPS over all frames (0 when empty).
func average_fps() -> float:
	if frame_ms.is_empty():
		return 0.0
	var total: float = 0.0
	for f in frame_ms:
		total += f
	return 1000.0 * frame_ms.size() / total


## FPS of the slowest 1% of frames (the "1% low").
func low_1pct_fps() -> float:
	if frame_ms.is_empty():
		return 0.0
	var sorted := frame_ms.duplicate()
	sorted.sort()
	var n: int = maxi(1, ceili(sorted.size() * 0.01))
	var total: float = 0.0
	for i in n:
		total += sorted[sorted.size() - 1 - i]
	return 1000.0 * n / total


## Slowest frame in ms.
func worst_frame_ms() -> float:
	var w: float = 0.0
	for f in frame_ms:
		w = maxf(w, f)
	return w


## Frames slower than [constant HITCH_MS].
func hitch_count() -> int:
	var n: int = 0
	for f in frame_ms:
		if f > HITCH_MS:
			n += 1
	return n


## Rows of [label, measured text, budget text, ok]. Memory is skipped when unknown.
func budget_rows() -> Array:
	var rows: Array = []
	var avg: float = average_fps()
	var low: float = low_1pct_fps()
	rows.append(["Ortalama FPS", "%.0f" % avg, ">= %d" % BUDGET_FPS_TARGET, avg >= BUDGET_FPS_TARGET - 3.0])
	rows.append(["En düşük %1 FPS", "%.0f" % low, ">= %d" % BUDGET_FPS_FLOOR, low >= BUDGET_FPS_FLOOR])
	rows.append(["En yavaş kare", "%.0f ms" % worst_frame_ms(), "takılma < %d ms" % HITCH_MS, hitch_count() == 0])
	rows.append(["Draw call", str(max_draw_calls), "<= %d" % BUDGET_DRAW_CALLS, max_draw_calls <= BUDGET_DRAW_CALLS])
	rows.append(["Üçgen (ekranda)", "%dk" % (max_triangles / 1000), "<= %dk" % (BUDGET_TRIANGLES / 1000), max_triangles <= BUDGET_TRIANGLES])
	rows.append(["Yüklü chunk", str(max_chunks), "<= %d" % BUDGET_CHUNKS, max_chunks <= BUDGET_CHUNKS])
	rows.append(["Chunk hazırlama", "%.1f ms" % max_build_ms, "<= %d ms" % BUDGET_BUILD_MS, max_build_ms <= BUDGET_BUILD_MS])
	rows.append(["Chunk ekleme", "%.1f ms" % max_attach_ms, "<= %d ms" % BUDGET_ATTACH_MS, max_attach_ms <= BUDGET_ATTACH_MS])
	if peak_memory_mb >= 0.0:
		rows.append(["Bellek (tepe)", "%.0f MB" % peak_memory_mb, "<= %d MB" % BUDGET_MEMORY_MB, peak_memory_mb <= BUDGET_MEMORY_MB])
	return rows


## Plain-text report for copying into chat; [param device] is a header line.
func report_text(device: String) -> String:
	var lines: PackedStringArray = [device, "%d kare, %d takılma" % [frame_ms.size(), hitch_count()]]
	for r in budget_rows():
		lines.append("%s %s: %s (hedef %s)" % ["✓" if r[3] else "✗", r[0], r[1], r[2]])
	return "\n".join(lines)
