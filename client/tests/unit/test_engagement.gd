extends GutTest
## Phase 7 client (architecture §20.8): EngagementService answers, EngagementView texts, the
## Günlük, Başarımlar and Bildirimler pages and the top bar's dots. HTTP goes through
## MockHttpTransport; every amount shown comes from a server answer.

const STORE := "user://test_engagement_auth.cfg"

const DAILY := {"result": "ok", "day": "2026-12-16",
	"streak": {"current": 2, "longest": 5, "claimed_today": false, "calendar_day": 3, "rewards": [500, 750, 1000, 1500, 2000, 2500, 5000], "xp": 10},
	"tasks": [
		{"slot": 1, "kind": "collect", "target": 3, "progress": 3, "reward": 300, "xp": 15, "claimed": false},
		{"slot": 2, "kind": "like", "target": 3, "progress": 1, "reward": 300, "xp": 15, "claimed": false},
		{"slot": 3, "kind": "buy", "target": 1, "progress": 1, "reward": 300, "xp": 15, "claimed": true}],
	"bonus": {"ready": false, "claimed": false, "reward": 1000, "xp": 40}}


func before_each() -> void:
	UiFx.reduce_motion = true


func after_each() -> void:
	UiFx.reduce_motion = false
	if FileAccess.file_exists(STORE):
		DirAccess.remove_absolute(STORE)


func _transport() -> MockHttpTransport:
	var t := MockHttpTransport.new()
	add_child_autofree(t)
	return t


func _service(t: MockHttpTransport) -> EngagementService:
	var cfg := BackendConfig.from_json_text('{"supabase_url": "https://abc.supabase.co", "publishable_key": "k"}')
	var a := AuthService.new()
	a.config = cfg
	a.transport = t
	a.store_path = STORE
	a.clock = func() -> int: return 1_800_000_000
	add_child_autofree(a)
	a.clear()
	t.answer("/auth/v1/signup", HttpResult.new(200, JSON.stringify({"access_token": "tok", "refresh_token": "r", "expires_in": 3600, "user": {"id": "u", "is_anonymous": false}})))
	return EngagementService.new(ApiClient.new(cfg, a, t))


func test_view_texts() -> void:
	assert_eq(EngagementView.task_title("collect", 3), "3 kez gelir topla")
	assert_eq(EngagementView.task_title("open", 1), "Yeni bir işletme aç")
	assert_eq(EngagementView.progress_text(5, 3), "3 / 3")
	assert_eq(EngagementView.reward_text(1200), "+1.200 Akçe")
	assert_eq(EngagementView.tier_name(2), "Gümüş")
	assert_eq(EngagementView.tier_name(0), "")
	assert_eq(EngagementView.achievement_line({"id": "owner", "claimed": 1, "progress": 3, "next_target": 5}), "Bronz · 3 / 5 bina")
	assert_eq(EngagementView.achievement_line({"id": "rich", "claimed": 0, "progress": 50000, "next_target": 100000}), "Rozet yok · 50.000 / 100.000 Akçe")
	assert_eq(EngagementView.achievement_line({"id": "owner", "claimed": 3, "progress": 25, "next_target": null}), "Altın · tamamlandı")
	assert_almost_eq(EngagementView.achievement_fill({"progress": 3, "next_target": 5}), 0.6, 0.001)
	var offer := {"kind": "offer_received", "from_name": "Ayşe", "amount": 20000}
	assert_eq(EngagementView.notification_title(offer), "Ayşe teklif verdi")
	assert_eq(EngagementView.notification_detail(offer), "Binana 20.000 Akçe")
	var likes := {"kind": "likes", "from_name": null, "count": 4}
	assert_eq(EngagementView.notification_title(likes), "Binan bugün 4 beğeni aldı")
	assert_eq(EngagementView.notification_detail(likes), "Son beğenen bir oyuncu")
	assert_eq(EngagementView.notification_detail({"kind": "offer_rejected", "amount": 15000}), "15.000 Akçe cüzdanına döndü")
	assert_eq(EngagementView.notification_target("offer_rejected"), "offers")
	assert_eq(EngagementView.notification_target("likes"), "")
	var now: int = SocialView.unix_of("2026-12-16T12:00:00Z")
	assert_eq(EngagementView.time_ago("2026-12-16T11:58:00Z", now), "2 dk")
	assert_eq(EngagementView.time_ago("2026-12-14T11:00:00Z", now), "2 gün")
	assert_eq(EngagementView.istanbul_day(SocialView.unix_of("2026-12-16T20:59:00Z")), "2026-12-16")
	assert_eq(EngagementView.istanbul_day(SocialView.unix_of("2026-12-16T21:00:00Z")), "2026-12-17")


func test_streak_row_states() -> void:
	var s: Dictionary = DAILY["streak"]
	var days: Array = EngagementView.streak_days(s)
	assert_eq(days.size(), 7)
	assert_eq(days.map(func(d: Dictionary) -> String: return d["state"]), ["done", "done", "today", "next", "next", "next", "next"])
	assert_eq(EngagementView.streak_button(s), "Al: 1.000 Akçe")
	assert_eq(EngagementView.streak_title(s), "2 günlük seri")
	var claimed := {"current": 7, "claimed_today": true, "calendar_day": 7, "rewards": s["rewards"]}
	assert_eq(EngagementView.streak_days(claimed)[6]["state"], "claimed")
	assert_eq(EngagementView.streak_button(claimed), "Yarın gel: 500 Akçe", "after day 7 the calendar starts again")
	assert_eq(EngagementView.streak_title({"current": 0}), "Seriye başla")


func test_service_parses_not_ready_and_claims() -> void:
	var t := _transport()
	var e := _service(t)
	var fired: Array = []
	e.claimed.connect(func() -> void: fired.append(true))
	t.answer("/tasks/2/claim", HttpResult.new(409, '{"error": {"code": "not_ready", "progress": 1, "target": 3, "message": "x"}}'))
	var r: Dictionary = await e.claim_task(2)
	assert_eq(r["result"], "not_ready")
	assert_eq(EngagementService.message_for(r), "Henüz tamamlanmadı (1 / 3).")
	assert_eq(fired.size(), 0)
	t.answer("/daily/streak", HttpResult.new(200, '{"amount": 1000, "xp": 10, "balance": 51000, "replayed": false, "wallet": {"balance": 51000}}'))
	var s: Dictionary = await e.claim_streak()
	assert_eq(s["result"], "ok")
	assert_eq(s["balance"], 51000)
	assert_eq(fired.size(), 1)
	t.answer("/v1/me/daily", HttpResult.new(503, '{"error": {"code": "economy_unavailable", "message": "x"}}'))
	var d: Dictionary = await e.daily()
	assert_eq(d["result"], "economy_unavailable")
	assert_string_contains(EngagementService.message_for(d), "henüz")
	assert_eq(EngagementService.message_for({"result": "offline"}), EngagementService.MESSAGES["offline"])


func test_daily_page_renders_and_claims() -> void:
	var t := _transport()
	var e := _service(t)
	var page := DailyPage.new()
	page.service = e
	add_child_autofree(page)
	page.open()
	page.show_daily(DAILY)
	assert_eq((page.find_child("StreakTitle", true, false) as Label).text, "2 günlük seri")
	assert_eq((page.find_child("ClaimStreak", true, false) as Button).text, "Al: 1.000 Akçe")
	assert_eq((page.find_child("Day_7", true, false).find_child("Amount", true, false) as Label).text, "5.000")
	var c1: Button = page.find_child("Task_1", true, false).find_child("Claim", true, false)
	assert_false(c1.disabled, "3 / 3 can be claimed")
	assert_true((page.find_child("Task_2", true, false).find_child("Claim", true, false) as Button).disabled, "1 / 3 cannot")
	assert_eq((page.find_child("Task_3", true, false).find_child("Claim", true, false) as Button).text, "Alındı")
	assert_true((page.find_child("Bonus", true, false).find_child("Claim", true, false) as Button).disabled)
	t.answer("/tasks/1/claim", HttpResult.new(200, '{"amount": 300, "xp": 15, "wallet": {"balance": 51300}}'))
	var after: Dictionary = DAILY.duplicate(true)
	after["tasks"][0]["claimed"] = true
	t.answer("/v1/me/daily", HttpResult.new(200, JSON.stringify(after)))
	await page._on_task(1)
	await wait_process_frames(1)
	assert_eq(t.calls("/tasks/1/claim").size(), 1)
	assert_eq((page.find_child("Task_1", true, false).find_child("Claim", true, false) as Button).text, "Alındı")
	assert_eq((page.find_child("Note", true, false) as Label).text, "+300 Akçe ve 15 XP kazandın.")
	page.show_daily({"result": "offline"})
	assert_false((page.find_child("ClaimStreak", true, false) as Button).visible, "no rewards shown offline")


func test_achievements_and_inbox_pages() -> void:
	var t := _transport()
	var e := _service(t)
	var ach := AchievementsPage.new()
	ach.service = e
	add_child_autofree(ach)
	ach.open()
	ach.show_achievements({"result": "ok", "achievements": [
		{"id": "owner", "name": "Emlakçı", "targets": [1, 5, 20], "progress": 6, "claimed": 1, "next_target": 5, "claimable": true},
		{"id": "loyal", "name": "Sadık", "targets": [7, 30, 100], "progress": 2, "claimed": 0, "next_target": 7, "claimable": false}]})
	assert_not_null(ach.find_child("Ach_owner", true, false).find_child("Claim", true, false))
	assert_null(ach.find_child("Ach_loyal", true, false).find_child("Claim", true, false))
	assert_eq((ach.find_child("Ach_owner", true, false).find_child("Line", true, false) as Label).text, "Bronz · 5 / 5 bina")
	assert_string_contains((ach.find_child("Note", true, false) as Label).text, "1 rozet")
	var inbox := NotificationsPage.new()
	inbox.service = e
	inbox.clock = func() -> int: return SocialView.unix_of("2026-12-16T12:00:00Z")
	add_child_autofree(inbox)
	inbox.open()
	inbox.show_notifications({"result": "ok", "unread": 1, "notifications": [
		{"id": 9, "kind": "offer_received", "amount": 20000, "from_name": "Ayşe", "created_at": "2026-12-16T11:55:00Z", "read": false},
		{"id": 8, "kind": "likes", "count": 2, "from_name": "Kaan", "created_at": "2026-12-16T09:00:00Z", "read": true}]})
	var row: Button = inbox.find_child("Note_9", true, false)
	assert_eq((row.find_child("Title", true, false) as Label).text, "Ayşe teklif verdi")
	assert_eq((row.find_child("Subtitle", true, false) as Label).text, "Binana 20.000 Akçe · 5 dk")
	var went: Array = []
	inbox.navigate.connect(func(to: String) -> void: went.append(to))
	row.pressed.emit()
	assert_eq(went, ["offers"])
	inbox.show_notifications({"result": "offline"})
	assert_string_contains((inbox.find_child("Note", true, false) as Label).text, "ulaşılamadı")


func test_top_bar_dots() -> void:
	var hud := TopHud.new()
	add_child_autofree(hud)
	await wait_process_frames(1)
	var daily: Control = hud.find_child("Daily", true, false)
	var inbox: Control = hud.find_child("Inbox", true, false)
	assert_not_null(daily)
	assert_not_null(inbox)
	var seen: Array = []
	hud.counts_changed.connect(func(u: int, c: int) -> void: seen.append([u, c]))
	hud.set_counts(2, 0)
	assert_true((inbox.find_child("Dot", true, false) as Control).visible)
	assert_false((daily.find_child("Dot", true, false) as Control).visible)
	hud.set_counts(0, 3)
	assert_false((inbox.find_child("Dot", true, false) as Control).visible)
	assert_true((daily.find_child("Dot", true, false) as Control).visible)
	assert_eq(seen, [[2, 0], [0, 3]])
