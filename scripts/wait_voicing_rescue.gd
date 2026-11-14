extends RefCounted
## A second expert for an already waiting group. The note needs a measured new
## attack and independent pitch support. Only the witnessed tone earns credit.

static func observed(pitch: Dictionary, wanted: Array[int], edges: Array[Dictionary]) -> Array[int]:
	var onset := int(pitch.get("onset_id", 0))
	var origin := float(pitch.get("onset_host_seconds", 0))
	var sample := float(pitch.get("sample_host_seconds", 0))
	if onset <= 0 or sample < origin or sample - origin > 0.125: return []
	var stable := {}
	for voice: Dictionary in pitch.get("notes", []):
		if voice.get("stable", false) and absf(float(voice.get("cents", 100))) <= 45:
			stable[int(voice.midi)] = true
	var rising := {}
	var strongest := -INF
	for row: Dictionary in pitch.get("onset_candidates", []):
		if int(row.get("onset_id", 0)) != onset or not row.get("fundamental_growth", false): continue
		if int(row.get("growth_hops", 0)) < 2 or int(row.get("harmonic_support", 0)) < 2: continue
		var db := float(row.get("peak_level_db", -INF))
		if not is_finite(db): continue
		var midi := int(row.midi)
		rising[midi] = db
		strongest = maxf(strongest, db)
	var picked := {}
	for e in edges: picked[int(e.midi)] = true
	var out: Array[int] = []
	for midi: int in wanted:
		if not rising.has(midi) or float(rising[midi]) < strongest - 9.0: continue
		if not picked.has(midi) and not (pitch.get("recognition_measured", false) and pitch.get("onset_notes", []).has(midi) and stable.has(midi)): continue
		# A fresh adjacent-fret competitor can distinguish a changed third
		# even when louder unchanged voices agree with the score.
		var rival := false
		for other: int in rising:
			if wanted.has(other) or float(rising[other]) < float(rising[midi]) - 4.0: continue
			if absi(other-midi) <= 1 or (other < wanted.min() - 2 and stable.has(other)): rival = true
		if not rival: out.append(midi)
	if wanted.size() >= 3:
		if out.size() < 2: return []
		var has_lower := out.has(wanted.min())
		var independent := 0
		for midi: int in out:
			if picked.has(midi): independent += 1
		if independent < 2 and not (has_lower and independent == 1): return []
		for partner: int in wanted:
			if out.has(partner): continue
			for other: int in rising:
				if not wanted.has(other) and absi(other - partner) == 1 and float(rising[other]) >= strongest - 12.0: return []
	if out.size() == 1:
		var main := out[0]
		var companion := false
		for partner: int in wanted:
			if partner == main: continue
			for other: int in rising:
				if not wanted.has(other) and absi(other - partner) == 1 and float(rising[other]) > float(rising[main]) - 12.0: return []
			if stable.has(partner) or float(rising.get(partner, -INF)) >= float(rising[main]) - 16.0:
				companion = true
		if not companion: return []
	return out
