extends GutTest
## AccountSheet text helpers and layout (TECHNICAL_ARCHITECTURE.md §14.7).


func test_status_text_for_guest_and_linked() -> void:
	assert_eq(AccountSheet.status_text(null), "Henüz giriş yapılmadı.")
	var s := AuthSession.new()
	s.is_anonymous = true
	assert_string_starts_with(AccountSheet.status_text(s), "Misafir hesap")
	s.is_anonymous = false
	s.email = "a@b.co"
	assert_eq(AccountSheet.status_text(s), "Bağlı e-posta: a@b.co")


func test_error_text_known_and_unknown() -> void:
	assert_eq(AccountSheet.error_text("otp_expired"), "Kod geçersiz ya da süresi dolmuş.")
	assert_eq(AccountSheet.error_text("weird"), "Bir sorun oldu (weird).")


func test_looks_like_email() -> void:
	assert_true(AccountSheet.looks_like_email(" ali@ornek.com "))
	assert_false(AccountSheet.looks_like_email("ali"))
	assert_false(AccountSheet.looks_like_email("@ornek.com"))
	assert_false(AccountSheet.looks_like_email("ali@ornek"))
	assert_false(AccountSheet.looks_like_email("ali@ornek."))
	assert_false(AccountSheet.looks_like_email("a li@ornek.com"))


func test_builds_hidden_card_that_blocks_map_taps() -> void:
	var sheet := AccountSheet.new()
	add_child_autofree(sheet)
	var card: Control = sheet.get_node("AccountCard")
	assert_false(card.visible)
	assert_true(card.is_in_group(MapInputBlockers.GROUP))
	assert_true(sheet.get_node("AccountButton").is_in_group(MapInputBlockers.GROUP))
	sheet.toggle()
	assert_true(card.visible)
