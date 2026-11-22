extends RefCounted
## Fill the existing pause/result card from one immutable performance snapshot.


static func present(overlay: Control, result: Dictionary, set_text: Callable, paused := false, restart_needed := false) -> void:
	var waiting := bool(result.get("wait_mode", false))
	var looping := bool(result.get("loop_enabled", false))
	var caption: Label = overlay.get_node("%RatingCaption")
	var percent: Label = overlay.get_node("%Percentage")
	var round_number := int(result.get("loop_round", 1))
	if not waiting:
		if looping:
			set_text.call(caption, "第 %d 轮 · 演奏评分", round_number)
		else:
			set_text.call(caption, "当前演奏评分" if paused else "演奏评分")
		var explanation := "截至暂停位置，按已到达的音符和延音计算。" if paused and not looping \
			else "全 Good、延音完整且技巧全部完成 = 100%；Perfect 可超过 100%。"
		set_text.call(percent, explanation, null, "tooltip_text")
	else:
		if looping:
			set_text.call(caption, "第 %d 轮 · 流畅度", round_number)
		else:
			set_text.call(caption, "流畅度")
		set_text.call(percent, "根据额外等待、错音与延音计算。", null, "tooltip_text")
	if not waiting:
		var reached := not paused or looping or float(result.get("score_good_reference", 0.0)) > 0.0
		if reached: set_text.call(percent, "%.1f%%", float(result.get("performance_percent", 0.0)))
		else: set_text.call(percent, "—")
		var points := int(result.get("score", 0))
		var best := int(result.get("best_combo", 0))
		if looping:
			set_text.call(overlay.get_node("%Result"), "得分 %d · 最高连击 %d", [points, best])
		else:
			var score_caption := "得分 %d / %d · 最高连击 %d"
			if paused and restart_needed: score_caption = "得分 %d / %d · 最高连击 %d\n输入设置已更改，本轮将重新开始。"
			set_text.call(overlay.get_node("%Result"), score_caption, [points, int(result.get("score_max", 0)), best])
		var sustain_unmeasured := paused and not looping and float(result.get("required_seconds", 0.0)) <= 0.0
		if not reached:
			set_text.call(overlay.get_node("%Breakdown"), "命中率 — · 延音完成率 —")
		elif sustain_unmeasured:
			set_text.call(overlay.get_node("%Breakdown"), "命中率 %.1f%% · 延音完成率 —", float(result.get("hit_percent", 0.0)))
		else:
			set_text.call(overlay.get_node("%Breakdown"), "命中率 %.1f%% · 延音完成率 %.1f%%", [float(result.get("hit_percent", 0.0)), float(result.get("sustain_percent", 0.0))])
		present_techniques(overlay, result, set_text, sustain_unmeasured)
		return
	set_text.call(percent, "%.1f%%", float(result.get("fluency_percent", 0.0)))
	set_text.call(overlay.get_node("%Result"), "得分 %d · 最高连击 %d\n额外等待 %.1f 秒 · 错音 %d · 跳过 %d", [int(result.get("score", 0)), int(result.get("best_combo", 0)), float(result.get("wait_seconds", 0.0)), int(result.get("wrong", 0)), int(result.get("skipped", 0))])
	var accuracy := float(result.get("accuracy_percent", 0.0))
	var sustain := float(result.get("sustain_percent", -1.0))
	if sustain < 0.0:
		set_text.call(overlay.get_node("%Breakdown"), "正确率 %.1f%% · 延音不适用", accuracy)
	else:
		set_text.call(overlay.get_node("%Breakdown"), "正确率 %.1f%% · 延音正确率 %.1f%%", [accuracy, sustain])
	present_techniques(overlay, result, set_text)


static func present_techniques(overlay: Control, result: Dictionary, set_text: Callable, sustain_unmeasured := false) -> void:
	var opportunities := int(result.get("technique_opportunities", 0))
	if opportunities <= 0: return
	var completed := int(result.get("technique_completed", 0))
	var points := int(result.get("technique_points", 0))
	var source := "命中率 %.1f%% · 延音完成率 %.1f%%\n技巧 %d / %d · 奖励 %d 分"
	var values: Array = [float(result.get("hit_percent", 0.0)), float(result.get("sustain_percent", 0.0)), completed, opportunities, points]
	if bool(result.get("wait_mode", false)):
		var sustain := float(result.get("sustain_percent", -1.0))
		if sustain < 0.0:
			source = "正确率 %.1f%% · 延音不适用\n技巧 %d / %d · 奖励 %d 分"
			values = [float(result.get("accuracy_percent", 0.0)), completed, opportunities, points]
		else:
			source = "正确率 %.1f%% · 延音正确率 %.1f%%\n技巧 %d / %d · 奖励 %d 分"
			values = [float(result.get("accuracy_percent", 0.0)), sustain, completed, opportunities, points]
	elif sustain_unmeasured:
		source = "命中率 %.1f%% · 延音完成率 —\n技巧 %d / %d · 奖励 %d 分"
		values = [float(result.get("hit_percent", 0.0)), completed, opportunities, points]
	set_text.call(overlay.get_node("%Breakdown"), source, values)
