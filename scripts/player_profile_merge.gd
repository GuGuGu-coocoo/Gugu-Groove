class_name PlayerProfileMerge
extends RefCounted
## Reconciles a loaded profile, its local edit and the current disk profile.
## Record identities are immutable; differing versions require a player choice.


static func reconcile(base: Dictionary, local: Dictionary, disk: Dictionary) -> Dictionary:
	var merged := local.duplicate(true)
	var conflicts: PackedStringArray = []
	var keys := base.keys()
	for key: String in local:
		if key not in keys:
			keys.append(key)
	for key: String in disk:
		if key not in keys:
			keys.append(key)
	for key: String in keys:
		if key in ["records", "updated_at"] or _same_field(local, disk, key):
			continue
		if key in ["id", "schema_version", "created_at"]:
			conflicts.append("metadata:" + key)
		elif _same_field(local, base, key):
			if disk.has(key):
				var value: Variant = disk[key]
				merged[key] = value.duplicate(true) if value is Dictionary or value is Array else value
			else:
				merged.erase(key)
		elif not _same_field(disk, base, key):
			conflicts.append("metadata:" + key)

	var local_records := _records_by_id(local)
	var disk_records := _records_by_id(disk)
	for id: String in _records_by_id(base):
		if not local_records.has(id) or not disk_records.has(id):
			conflicts.append("removed_record:" + id)
	var records: Array = []
	for record: Dictionary in disk.get("records", []):
		var id: String = record["id"]
		if local_records.has(id):
			if not same(local_records[id], record):
				conflicts.append("record:" + id)
			records.append(local_records[id].duplicate(true))
		else:
			records.append(record.duplicate(true))
	for record: Dictionary in local.get("records", []):
		if not disk_records.has(record["id"]):
			records.append(record.duplicate(true))
	merged["records"] = records
	if str(disk.get("updated_at", "")) > str(local.get("updated_at", "")):
		merged["updated_at"] = disk["updated_at"]
	return {"ok": conflicts.is_empty(), "profile": merged, "conflicts": conflicts}


static func _same_field(a: Dictionary, b: Dictionary, key: String) -> bool:
	return a.has(key) == b.has(key) and (not a.has(key) or same(a[key], b[key]))


static func same(a: Variant, b: Variant) -> bool:
	# JSON decoding represents numbers as floats; that must not turn a reload
	# of an integer score into a conflicting revision of the same performance.
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b) or JSON.stringify(a) == JSON.stringify(b)
	if typeof(a) != typeof(b):
		return false
	if a is Dictionary:
		if a.size() != b.size():
			return false
		for key: String in a:
			if not b.has(key) or not same(a[key], b[key]):
				return false
		return true
	if a is Array:
		if a.size() != b.size():
			return false
		for index in range(a.size()):
			if not same(a[index], b[index]):
				return false
		return true
	return a == b


static func _records_by_id(profile: Dictionary) -> Dictionary:
	var records := {}
	for record: Dictionary in profile.get("records", []):
		records[str(record["id"])] = record
	return records
