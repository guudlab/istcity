extends GutTest
## TapClassifier: tap vs drag vs multi-finger vs long press.

var _t: TapClassifier


func before_each() -> void:
	_t = TapClassifier.new()


func test_quick_still_press_is_tap() -> void:
	_t.press(Vector2(100, 100), 1000)
	_t.move(Vector2(104, 103))
	assert_true(_t.release(Vector2(105, 102), 1200))


func test_drag_is_not_tap() -> void:
	_t.press(Vector2(100, 100), 1000)
	_t.move(Vector2(160, 100))
	_t.move(Vector2(101, 100))  # came back, still a drag
	assert_false(_t.release(Vector2(101, 100), 1100))


func test_long_press_is_not_tap() -> void:
	_t.press(Vector2(10, 10), 0)
	assert_false(_t.release(Vector2(10, 10), 2000))


func test_second_finger_cancels() -> void:
	_t.press(Vector2(10, 10), 0)
	_t.cancel()
	assert_false(_t.release(Vector2(10, 10), 100))


func test_release_without_press_is_not_tap() -> void:
	assert_false(_t.release(Vector2.ZERO, 0))


func test_next_press_resets_state() -> void:
	_t.press(Vector2(0, 0), 0)
	_t.cancel()
	_t.release(Vector2(0, 0), 10)
	_t.press(Vector2(0, 0), 100)
	assert_true(_t.release(Vector2(1, 1), 150))
