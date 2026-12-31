extends RefCounted
## Offline stem preparation. Playback and page transitions belong to the caller.

signal finished(key: String, manifest: Dictionary)
signal launch_failed(key: String)

const AppIdentity = preload("res://scripts/app_identity.gd")
const DEPENDENCIES := "res://tools/backing_dependencies.json"
# Cold preparation revisions verified to produce the same v5 audio and
# alignment results. Unlisted source hashes still invalidate ready manifests.
const EQUIVALENT_OUTPUT_HASHES := {
	"tools/prepare_backing.py": {
		"a739f481196bad50309575ff5b46678c3d242f9bbd4cb6bef67b968239b99ec2":
			"df7b1b435bf1cbb7f397ab279d3bdada464c24451fbdf0fcb99058cf98f22cf9",
		"8bd7c4fef960afe81120c82000ba8c8b8e73276017c7e24842d0844f8cea3471":
			"df7b1b435bf1cbb7f397ab279d3bdada464c24451fbdf0fcb99058cf98f22cf9",
		"7557f4d66f199dcdc500e07d273630fa82b07069a5f7ac056ef471f395019caf":
			"1f47b1cf0f36839126aad7b7a1ccf479061b3e7a9906a0fe0116788d3001c97d",
		"a78d7277aafb11dc0d8278f4d9b67dad2a7633e03c12ddf4a869a3ed1e869877":
			"1f47b1cf0f36839126aad7b7a1ccf479061b3e7a9906a0fe0116788d3001c97d",
		"128c7a2495e41527f437a410b61362d7bdc9df89a20a78d878d5a951834933e9":
			"1f47b1cf0f36839126aad7b7a1ccf479061b3e7a9906a0fe0116788d3001c97d",
	},
	"tools/backing_dependencies.py": {
		"f72476100e11af3279768307ec4268877cf7387790115823af53b1c1264aac94":
			"99fc123b9f3c09d02ae9e2d0ddf02afbaf7cabfd71096c5063d0854e3b0ea68c",
		"03500fa327377d5135889cf06949cb776889c17c2d08501c7c99c5a03c3430bf":
			"99fc123b9f3c09d02ae9e2d0ddf02afbaf7cabfd71096c5063d0854e3b0ea68c",
		"e38fc2a4a0b8dc70c35313bf27f5f5b4131a7451b19ef7e455e7396088a2295d":
			"99fc123b9f3c09d02ae9e2d0ddf02afbaf7cabfd71096c5063d0854e3b0ea68c",
	},
	"tools/auto_backing_alignment.py": {
		"ba9fecdc101d317946c564756b341a720916129eff71eb43a264705b9b754914":
			"e6d55bea96f2e4bcb54e460890d0c6949615bbef7fcfb750b9ab87e880c3dfa0",
		"ec33d907780fc5dcd52835c880906fb31c1edd7b14ee9062e67d0f7c1b36a0ba":
			"e6d55bea96f2e4bcb54e460890d0c6949615bbef7fcfb750b9ab87e880c3dfa0",
		"d1a88028eaf619fe8a02d8200b31315f2c998b3509fdad22299502d1f214b4be":
			"e6d55bea96f2e4bcb54e460890d0c6949615bbef7fcfb750b9ab87e880c3dfa0",
	},
	"tools/alignment_features.c": {
		"73a4b73fdc924383460a1e359e935d647403411702033b02709d59c3209519ed":
			"85fcdcf098f6134511923bc75075b6e6f5c752cfe07aa3f795271d94522b0517",
	},
	"tools/backing_render.c": {
		"93e6553380d9fa15f548e863188fd0e388c324fa7a496b99539ecfaec839c1a6":
			"7fae5ea82841dc11a1443a2db19a1ccb6e4fed6216ae57f8cbdff4d192002faf",
		"fb38573ef910d6fbc1b74f2aa467ec865f39c55dd389116028be128f40eaec30":
			"7fae5ea82841dc11a1443a2db19a1ccb6e4fed6216ae57f8cbdff4d192002faf",
	},
}

var cache_root := "user://backing_audio"
var _generation := ""
var _cache_version := 0
var _source_revisions := {}
var _queue: Array[Dictionary] = []
var _failed: Dictionary = {}
var _pid := -1
var _prewarm_pid := -1
var _running_key := ""
var _running_job := {}
var _verification: Thread


func refresh_render_dependencies() -> void:
	var definition := AppIdentity.file_path(DEPENDENCIES)
	var inputs: Variant = JSON.parse_string(FileAccess.get_file_as_string(definition))
	_cache_version = 0
	_generation = ""
	_source_revisions.clear()
	if not inputs is Dictionary: return
	_cache_version = int(inputs.get("cache_version", 0))
	var files: Array = inputs["workflow"].duplicate()
	for group: String in ["renderer", "alignment"]:
		files.append(inputs[group]["source"])
		files.append_array(inputs[group]["dependencies"])
	files.append(inputs["soundfont"])
	_generation = FileAccess.get_sha256(definition)
	for relative: String in files:
		var path := AppIdentity.file_path("res://" + relative)
		var revision := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else "-"
		var equivalents: Dictionary = EQUIVALENT_OUTPUT_HASHES.get(relative, {})
		_generation += str(equivalents.get(revision, revision))


## Call after accepting a new import or an explicit song confirmation.
## The hot readiness and transport paths only reuse the resulting digest.
func refresh_render_sources(song: Dictionary) -> void:
	var backing: Dictionary = song.get("backing", {})
	var manifest := str(backing.get("import_manifest", ""))
	if manifest.is_empty(): return
	if _generation.is_empty(): refresh_render_dependencies()
	var captured: Dictionary = song.get("_backing_source_revision", _source_revisions.get(manifest, {}))
	_source_revisions[manifest] = _verified_revision(manifest, captured)


## Called by the import worker before applying translated stem names.
static func capture_source_revision(song: Dictionary) -> void:
	var manifest := str(song.get("backing", {}).get("import_manifest", ""))
	if manifest.is_empty(): return
	var digest := str(song.get("_backing_manifest_sha256", ""))
	song.erase("_backing_manifest_sha256")
	song["_backing_source_revision"] = (
		_source_revision(manifest, song, digest) if not digest.is_empty()
		else _read_source_revision(manifest))


static func _verified_revision(manifest: String, captured: Dictionary) -> Dictionary:
	if captured.get("manifest", "") == manifest and _source_revision_is_current(captured):
		return captured
	return _read_source_revision(manifest)


static func _read_source_revision(manifest: String) -> Dictionary:
	var path := ProjectSettings.globalize_path(manifest)
	var source := FileAccess.get_file_as_string(path)
	var json := JSON.new()
	var imported: Variant = json.data if json.parse(source) == OK else null
	return _source_revision(manifest, imported, source.sha256_text())


static func _source_revision(manifest: String, imported: Variant, digest: String) -> Dictionary:
	var path := ProjectSettings.globalize_path(manifest)
	var hashes := {path: digest if FileAccess.file_exists(path) else "-"}
	var audio_stamps := {}
	if not imported is Dictionary or not imported.get("backing") is Dictionary:
		return {"manifest": manifest, "digest": digest, "hashes": hashes, "audio_stamps": audio_stamps}
	var render: Dictionary = imported["backing"].duplicate()
	render.erase("import_manifest")
	var audio: Dictionary = render.get("external_audio", {})
	var referenced_files := PackedStringArray()
	for track: Dictionary in render.get("tracks", []):
		var is_audio: bool = track.get("kind", "") == "audio_file"
		var filename := str(track.get("audio_path" if is_audio else "midi_path", ""))
		if is_audio and not filename.is_absolute_path():
			filename = path.get_base_dir().path_join(filename)
		var asset := ProjectSettings.globalize_path(filename)
		if not FileAccess.file_exists(asset):
			hashes[asset] = "-"
			referenced_files.append("-")
			continue
		# Formats attach the digest of a complete recording during import, on
		# the library worker. Don't hash the same large recording on the menu.
		var known_hash := str(track.get("source_sha256", "")) if is_audio else ""
		if is_audio and asset == str(audio.get("path", "")): known_hash = str(audio.get("sha256", ""))
		if known_hash.is_empty():
			known_hash = FileAccess.get_sha256(asset)
			hashes[asset] = known_hash
		referenced_files.append(known_hash)
		if is_audio:
			audio_stamps[asset] = FileAccess.get_modified_time(asset)
			referenced_files.append(str(audio_stamps[asset]))
	digest = JSON.stringify([imported.get("ok", false), render, referenced_files]).sha256_text()
	return {"manifest": manifest, "digest": digest, "hashes": hashes, "audio_stamps": audio_stamps}


static func _source_revision_is_current(captured: Dictionary) -> bool:
	for asset: String in captured.hashes:
		var current := FileAccess.get_sha256(asset) if FileAccess.file_exists(asset) else "-"
		if current != captured.hashes[asset]: return false
	for asset: String in captured.audio_stamps:
		if not FileAccess.file_exists(asset) or FileAccess.get_modified_time(asset) != captured.audio_stamps[asset]: return false
	return true


func key_for(song: Dictionary, bpm: float) -> String:
	var manifest := str(song.get("backing", {}).get("import_manifest", ""))
	if manifest.is_empty(): return ""
	if _generation.is_empty(): refresh_render_dependencies()
	if not _source_revisions.has(manifest): refresh_render_sources(song)
	return (manifest + "|" + str(_source_revisions[manifest].digest) + "|" + str(bpm) + "|" + _generation).sha256_text()


func _manifest_path(key: String) -> String:
	return ProjectSettings.globalize_path(cache_root.path_join(key).path_join("backing.json"))


func prepared_manifest(key: String) -> Dictionary:
	# The subprocess publishes before we have verified its input snapshot.
	if key == _running_key: return {}
	var path := _manifest_path(key)
	if not FileAccess.file_exists(path): return {}
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not manifest is Dictionary or not bool(manifest.get("ok", false)) or int(manifest.get("version", 0)) != _cache_version:
		return {}
	for track: Dictionary in manifest.get("tracks", []):
		if not FileAccess.file_exists(str(track.get("audio_path", ""))): return {}
	return manifest


func has_failed(key: String) -> bool:
	return _failed.has(key)


func allow_retry(key: String) -> void:
	_failed.erase(key)


func clear_queue() -> void:
	_queue.clear()


func prewarm_tools() -> void:
	if _prewarm_pid > 0 or _pid > 0: return
	var python := AppIdentity.python_executable()
	var script := AppIdentity.file_path("res://tools/prepare_backing.py")
	if not FileAccess.file_exists(script): return
	if OS.get_name() == "Windows" and not python.is_absolute_path():
		var filename := python + ".exe" if python.get_extension().is_empty() else python
		python = ""
		for directory: String in OS.get_environment("PATH").split(";", false):
			var candidate := directory.strip_edges().trim_prefix("\"").trim_suffix("\"").path_join(filename)
			if not FileAccess.file_exists(candidate): continue
			python = candidate
			break
	if python.is_empty() or (python.is_absolute_path() and not FileAccess.file_exists(python)): return
	_prewarm_pid = OS.create_process(python, PackedStringArray(["-B", script, "--warm-tools"]))
	if OS.has_feature("editor") and OS.get_name() == "macOS":
		_warm_pcm_extension(python)


static func _warm_pcm_extension(python: String) -> void:
	if FileAccess.file_exists("res://runtime/pcm.gdextension"): return
	var builder := "res://tools/build_pcm_stream.py"
	if not FileAccess.file_exists(builder): return
	var descriptor := "res://build/pcm_stream/pcm.gdextension"
	var built := 0
	var config := ConfigFile.new()
	if FileAccess.file_exists(descriptor) and config.load(descriptor) == OK:
		var library := str(config.get_value("libraries", "macos", ""))
		if not library.is_empty() and FileAccess.file_exists(descriptor.get_base_dir().path_join(library)):
			built = FileAccess.get_modified_time(descriptor)
	for path: String in [builder, "res://native/pcm_stream/mapped_stem.hpp", "res://native/pcm_stream/pcm_stream.cpp"]:
		if FileAccess.get_modified_time(path) <= built: continue
		OS.create_process(python, PackedStringArray(["-B", ProjectSettings.globalize_path(builder),
			"--godot", OS.get_executable_path()]))
		return


func enqueue(song: Dictionary, priority := false, bpm := 0.0) -> void:
	var backing: Dictionary = song.get("backing", {})
	if bpm <= 0: bpm = float(backing.get("bpm", 60))
	var key := key_for(song, bpm)
	if key.is_empty() or (_pid > 0 and key == _running_key): return
	if has_failed(key) or not prepared_manifest(key).is_empty(): return
	for index in range(_queue.size()):
		if _queue[index].key == key:
			if not priority: return
			_queue.remove_at(index)
			break
	var job := {"key": key, "manifest": str(backing["import_manifest"]), "bpm": bpm}
	if priority: _queue.push_front(job)
	else: _queue.append(job)


func start_next() -> void:
	if _pid > 0 or _queue.is_empty(): return
	if _prewarm_pid > 0:
		if OS.is_process_running(_prewarm_pid): return
		# Only actual render errors are recorded. A failed optional build is
		# retried by the requested job with its normal diagnostics.
		_prewarm_pid = -1
	var job: Dictionary = _queue.pop_front()
	if job.key != _job_key(job): return
	_running_key = job.key
	var output := ProjectSettings.globalize_path(cache_root.path_join(_running_key))
	_pid = OS.create_process(AppIdentity.python_executable(), PackedStringArray([
		AppIdentity.file_path("res://tools/prepare_backing.py"),
		"--song-import", str(job.manifest), "--bpm", str(job.bpm), "--output", output]))
	if _pid < 0:
		_failed[_running_key] = true
		launch_failed.emit(_running_key)
	else:
		_running_job = job


func _job_key(job: Dictionary) -> String:
	return key_for({"backing": {"import_manifest": job.manifest}}, job.bpm)


func poll() -> void:
	if _pid <= 0: return
	var job := _running_job
	var revision: Dictionary
	if _verification != null:
		if _verification.is_alive(): return
		revision = _verification.wait_to_finish()
		_verification = null
	else:
		if OS.is_process_running(_pid): return
		# Keep the render slot occupied until the hashes have been checked.
		# Only changed inputs require decoding the manifest again.
		job.verifying = _source_revisions.get(job.manifest, {})
		var verify := _verified_revision.bind(job.manifest, job.verifying)
		_verification = Thread.new()
		if _verification.start(verify) == OK: return
		_verification = null
		revision = verify.call()
	var key := _running_key
	_pid = -1
	_running_key = ""
	_running_job = {}
	# Don't replace a newer selection accepted while the worker was running.
	if is_same(_source_revisions.get(job.manifest), job.verifying):
		_source_revisions[job.manifest] = revision
	if key != _job_key(job):
		# The worker read a source that changed after it was queued. A stale
		# ready marker must not be reused if the previous revision returns.
		var stale := _manifest_path(key)
		if FileAccess.file_exists(stale): DirAccess.remove_absolute(stale)
		finished.emit(key, {})
		return
	var result := prepared_manifest(key)
	if result.is_empty():
		_failed[key] = true
		var path := _manifest_path(key)
		var failure: Variant = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else {}
		var detail := str(failure.get("error", "")) if failure is Dictionary else ""
		push_warning("Backing preparation failed (%s): %s" % [key, detail if not detail.is_empty() else "No valid prepared backing manifest."])
	finished.emit(key, result)


func shutdown() -> void:
	if _verification != null:
		_verification.wait_to_finish()
		_verification = null
