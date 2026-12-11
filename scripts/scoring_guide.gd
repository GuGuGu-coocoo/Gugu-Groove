extends VBoxContainer

const Locale = preload("res://scripts/ui_locale.gd")
## A fixed practice chart lets players change the outcome of a whole run.

const Score = preload("res://scripts/performance_score.gd")
const MODES := ["普通演奏", "等待模式"]
const GRADES := ["PERFECT", "GOOD", "EARLY", "MISS"]
const CAPTIONS := ["Perfect", "Good", "Early / Late", "Miss"]
const NOTE_COUNT := 100
const TECHNIQUE_COUNT := 4
const NOTE_INTERVAL := 0.5
const NOTE_DURATION := 0.25
const NORMAL_SECONDS := NOTE_COUNT * NOTE_INTERVAL

var _grades: Array[HSlider] = []
var _skipped: HSlider
var _wait_time: HSlider
var _wrong: HSlider
var _techniques: HSlider
var _readouts: Array[Dictionary] = []


func _ready() -> void:
	for index in GRADES.size():
		var slider := _add_slider(%NormalSliders, CAPTIONS[index], "%.0f%%", 100, 100 if index == 1 else 0)
		_grades.append(slider)
		slider.value_changed.connect(_rebalance.bind(index))
	_skipped = _add_slider(%WaitInputs, "跳过的音符", "%.0f", NOTE_COUNT, 0)
	_wait_time = _add_slider(%WaitInputs, "额外等待时间", "%.1f 秒", NORMAL_SECONDS, 0, 0.5)
	_wrong = _add_slider(%CommonInputs, "错音次数", "%.0f", NOTE_COUNT, 0)
	_techniques = _add_slider(%CommonInputs, "完成的技巧", "%.0f / %d", TECHNIQUE_COUNT, TECHNIQUE_COUNT)
	for slider in [_skipped, _wait_time, _wrong, _techniques]:
		slider.value_changed.connect(func(_value: float) -> void: _refresh_preview())
	%Scenario.item_selected.connect(func(_index: int) -> void: _refresh_preview())
	_refresh_language()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready(): _refresh_language()


func _add_slider(parent: GridContainer, caption: String, unit: String, maximum: float,
		initial: float, step_size := 1.0) -> HSlider:
	var name_label := Label.new()
	name_label.custom_minimum_size.x = 156
	name_label.set_meta("font_role", "caption")
	name_label.set_meta("ui_color_role", "ink")
	parent.add_child(name_label)
	var slider := HSlider.new()
	slider.name = caption.replace("/", "_")
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.custom_minimum_size.y = 30
	slider.scrollable = false
	slider.max_value = maximum
	slider.step = step_size
	slider.value = initial
	parent.add_child(slider)
	var value_label := Label.new()
	value_label.custom_minimum_size.x = 112
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.set_meta("font_role", "caption")
	value_label.set_meta("ui_color_role", "accent")
	parent.add_child(value_label)
	_readouts.append({"slider": slider, "name": name_label, "caption": caption, "unit": unit, "value": value_label})
	return slider


func _rebalance(value: float, index: int) -> void:
	var remaining := 100 - roundi(value)
	var old_total := 0
	for other in _grades.size():
		if other != index: old_total += roundi(_grades[other].value)
	if old_total == 0:
		_grades[3 if index == 1 else 1].set_value_no_signal(remaining)
	else:
		var old_cumulative := 0
		var new_cumulative := 0
		for other in _grades.size():
			if other == index: continue
			old_cumulative += roundi(_grades[other].value)
			var next := roundi(float(remaining * old_cumulative) / old_total)
			_grades[other].set_value_no_signal(next - new_cumulative)
			new_cumulative = next
	_refresh_preview()


func _refresh_language() -> void:
	for index in MODES.size(): %Scenario.set_item_text(index, tr(MODES[index]))
	%JudgmentTotal.text = tr("四种判定合计 100%。调整一项时，其余判定自动补足。")
	%Example.text = tr("模拟一局 · %d 个单音 · %d 处技巧机会") % [NOTE_COUNT, TECHNIQUE_COUNT]
	for row in _readouts:
		row.name.text = tr(row.caption)
		row.slider.tooltip_text = row.name.text
	_wrong.tooltip_text = tr("错音会打断连击。等待模式下，错音也会降低流畅度。")
	%Multipliers.text = Locale.message("起音倍率：Perfect ×%.1f · Good ×%.1f · Early / Late ×%.1f · Miss / Wrong ×%.0f", [
		Score.grade_multiplier("PERFECT"), Score.grade_multiplier("GOOD"), Score.grade_multiplier("EARLY"), Score.grade_multiplier("MISS")])
	%SustainRate.text = tr("正确延音每秒 %d 分，按谱面时值封顶。漏掉起音后，正确保持的部分仍可得分。") % roundi(Score.SUSTAIN_PER_SECOND)
	%TechniqueAmount.text = tr("完成谱面标记的技巧时，每种奖励 %d 分。") % roundi(Score.TECHNIQUE_POINTS)
	_refresh_preview()


func _refresh_preview() -> void:
	var waiting: bool = %Scenario.selected == 1
	%NormalInputs.visible = not waiting
	%WaitInputs.visible = waiting
	%JudgmentTotal.visible = not waiting
	var hits := NOTE_COUNT - roundi(_skipped.value if waiting else _grades[3].value)
	_techniques.set_value_no_signal(minf(_techniques.value, hits))
	for row in _readouts:
		row.value.text = Locale.message(row.unit, [row.slider.value, TECHNIQUE_COUNT] if row.slider == _techniques else row.slider.value)
	var weight := Score.speed_weight(NOTE_INTERVAL)
	var attack := Score.onset_points("PERFECT", weight) * hits if waiting else 0.0
	if not waiting:
		for index in GRADES.size():
			attack += Score.onset_points(GRADES[index], weight) * _grades[index].value
	var held := NOTE_DURATION * hits
	var sustain := Score.sustain_points(held)
	var bonus := _techniques.value * Score.TECHNIQUE_POINTS
	var total := attack + sustain + bonus
	var wrong := roundi(_wrong.value)
	var rows: Array[Dictionary]
	var axis_max := 100.0
	if waiting:
		var fluency := Score.fluency(_wait_time.value, NORMAL_SECONDS, wrong, NOTE_COUNT, held, NOTE_DURATION * NOTE_COUNT)
		var accuracy := Score.completion_percent(hits, NOTE_COUNT + wrong)
		%Result.text = Locale.message("流畅度 %.1f%% · %d 分", [fluency.fluency_percent, roundi(total)])
		rows = [_percent_row("流畅度", fluency.fluency_percent, true),
			_percent_row("等待时间", fluency.time_percent), _percent_row("错音影响", fluency.error_percent),
			_percent_row("延音", fluency.hold_percent)]
		%RunStats.text = Locale.message("正确率 %.1f%% · 错音 %d 次", [accuracy, wrong])
	else:
		var cap := TECHNIQUE_COUNT * Score.TECHNIQUE_POINTS
		var good := Score.good_reference_points(NOTE_DURATION, weight) * NOTE_COUNT + cap
		axis_max = Score.note_max_points(NOTE_DURATION, weight) * NOTE_COUNT + cap
		%Result.text = Locale.message("%.1f%% · %d 分", [Score.performance_percent(total, good), roundi(total)])
		rows = [_points_row("当前得分", total, true), _points_row("全 Good 基准", good),
			_points_row("理论最高分", axis_max)]
		%RunStats.text = Locale.message("命中率 %.1f%% · 错音 %d 次", [Score.completion_percent(hits, NOTE_COUNT), wrong])
	%Graph.set_rows(rows, axis_max)
	%Breakdown.text = tr("起音 %d 分 · 延音 %d 分 · 技巧奖励 %d 分") % [roundi(attack), roundi(sustain), roundi(bonus)]


func _points_row(label: String, value: float, emphasis := false) -> Dictionary:
	return {"label": tr(label), "text": tr("%d 分") % roundi(value), "value": value, "emphasis": emphasis}


func _percent_row(label: String, value: float, emphasis := false) -> Dictionary:
	return {"label": tr(label), "text": Locale.percent(value, 1), "value": value, "emphasis": emphasis}
