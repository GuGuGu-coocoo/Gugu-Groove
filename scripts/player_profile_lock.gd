extends RefCounted
## Coordinates short writes to a single local player file across game instances.

const WRITE_ERROR := "无法写入存档，请检查目标位置是否可写。"
const BUSY := "另一游戏正在保存该玩家，请稍后重试。"

var _crypto := Crypto.new()


## An empty string means the caller owns the lock until release().
func acquire(profile_path: String) -> String:
	var lock_path := profile_path + ".lock"
	# Write the PID before publishing the directory. An interrupted writer
	# cannot leave an empty lock that blocks the next game launch.
	var claim := lock_path + "-" + _crypto.generate_random_bytes(8).hex_encode()
	if DirAccess.make_dir_absolute(claim) != OK:
		return WRITE_ERROR
	if not _write_owner(claim):
		_remove(claim)
		return WRITE_ERROR
	if DirAccess.rename_absolute(claim, lock_path) == OK:
		return ""

	var owner := FileAccess.get_file_as_string(lock_path.path_join("owner")).to_int()
	if owner > 0 and not _owner_running(owner):
		_remove(lock_path)
		if DirAccess.rename_absolute(claim, lock_path) == OK:
			return ""
	_remove(claim)
	return BUSY


func release(profile_path: String) -> void:
	_remove(profile_path + ".lock")


func _write_owner(directory: String) -> bool:
	var file := FileAccess.open(directory.path_join("owner"), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(str(OS.get_process_id()))
	file.flush()
	var status := file.get_error()
	file.close()
	return status == OK


func _remove(directory: String) -> void:
	DirAccess.remove_absolute(directory.path_join("owner"))
	DirAccess.remove_absolute(directory)


func _owner_running(pid: int) -> bool:
	if pid == OS.get_process_id():
		return true
	# Godot's Unix process query only knows children of this game instance.
	# Keep the lock whenever the platform cannot establish that the owner exited.
	var output: Array = []
	if OS.has_feature("windows"):
		var tasklist_status := OS.execute("tasklist", ["/FI", "PID eq %d" % pid, "/FO", "CSV", "/NH"], output, true)
		if tasklist_status != 0:
			return true
		return ",\"%d\"," % pid in "".join(output)
	var status := OS.execute("/bin/ps", ["-p", str(pid), "-o", "pid="], output, true)
	if status == 0:
		return true
	return status != 1 or not "".join(output).strip_edges().is_empty()
