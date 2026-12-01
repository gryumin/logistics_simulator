class_name MiniChart
extends Control

## Live dual time-series chart Control for queue pressure (vs Q_crit) and V_fact speed.

var queue_series: PackedFloat32Array = PackedFloat32Array()
var speed_series: PackedFloat32Array = PackedFloat32Array()
var q_crit_ref: float = 35.0
var max_points: int = 90
var _font: Font = ThemeDB.fallback_font


func _init() -> void:
	custom_minimum_size = Vector2(320, 128)


func clear_series() -> void:
	queue_series.clear()
	speed_series.clear()
	queue_redraw()


func push_sample(max_q: float, v_fact: float, p_q_crit: float) -> void:
	q_crit_ref = maxf(1.0, p_q_crit)
	queue_series.append(max_q)
	speed_series.append(maxf(0.0, v_fact))
	if queue_series.size() > max_points:
		queue_series = queue_series.slice(queue_series.size() - max_points, queue_series.size())
	if speed_series.size() > max_points:
		speed_series = speed_series.slice(speed_series.size() - max_points, speed_series.size())
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w < 40.0 or h < 40.0:
		return

	draw_rect(Rect2(Vector2.ZERO, size), Color("#0B1120"), true)
	draw_rect(Rect2(Vector2.ZERO, size), Color("#334155"), false, 1.0)

	var half_h := (h - 14.0) * 0.5
	var top_rect := Rect2(8.0, 6.0, w - 16.0, half_h)
	var bot_rect := Rect2(8.0, 10.0 + half_h, w - 16.0, half_h)

	_draw_single_chart(
		top_rect,
		queue_series,
		maxf(q_crit_ref * 1.15, _max_val(queue_series) * 1.1),
		Color("#F59E0B"),
		"Макс. очередь (порог %d)" % int(q_crit_ref),
		q_crit_ref
	)
	_draw_single_chart(
		bot_rect,
		speed_series,
		maxf(25.0, _max_val(speed_series) * 1.15),
		Color("#38BDF8"),
		"Vфакт (км/ч)",
		-1.0
	)


func _draw_single_chart(
	rect: Rect2,
	data: PackedFloat32Array,
	y_max: float,
	col: Color,
	title: String,
	ref_line: float
) -> void:
	draw_rect(rect, Color("#0F172A"), true)
	draw_rect(rect, Color("#1E293B"), false, 1.0)

	if ref_line > 0.0 and ref_line <= y_max:
		var ry := rect.position.y + rect.size.y * (1.0 - ref_line / y_max)
		draw_dashed_line(Vector2(rect.position.x, ry), Vector2(rect.end.x, ry), Color("#EF4444AA"), 1.2, 4.0)

	if data.size() >= 2:
		var pts := PackedVector2Array()
		var fill_pts := PackedVector2Array()
		fill_pts.append(Vector2(rect.position.x, rect.end.y))
		for i in range(data.size()):
			var tx := float(i) / float(data.size() - 1)
			var ty := clampf(data[i] / maxf(1e-4, y_max), 0.0, 1.0)
			var p := Vector2(rect.position.x + tx * rect.size.x, rect.end.y - ty * (rect.size.y - 12.0))
			pts.append(p)
			fill_pts.append(p)
		fill_pts.append(Vector2(rect.end.x, rect.end.y))
		var fill_col := col
		fill_col.a = 0.18
		draw_colored_polygon(fill_pts, fill_col)
		draw_polyline(pts, col, 1.8, true)

	draw_string(_font, rect.position + Vector2(5.0, 12.0), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color("#94A3B8"))
	if not data.is_empty():
		var cur_txt := "%.1f" % data[data.size() - 1]
		draw_string(_font, Vector2(rect.end.x - 38.0, rect.position.y + 12.0), cur_txt, HORIZONTAL_ALIGNMENT_RIGHT, 34.0, 10, col)


static func _max_val(arr: PackedFloat32Array) -> float:
	var m := 0.0
	for v in arr:
		if v > m:
			m = v
	return m
