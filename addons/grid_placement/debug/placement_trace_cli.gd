#!/usr/bin/env -S godot --headless --script
extends SceneTree

## Headless placement trace. Answers "why was my placement rejected?" for any
## scene in one command, with structured JSON instead of a console log to read.
##
## Usage (from the repo root):
## [codeblock]
## godot --headless --path godot \
##   --script res://addons/grid_placement/debug/placement_trace_cli.gd -- \
##   --scene res://demos/3d/freelook/demo_3d.tscn \
##   --entry res://demos/3d/freelook/placement/scene_entries/entry_orange_box.tres \
##   --cell 0,0,-3
## [/codeblock]
##
## Options:
## [code]--scene[/code]   the scene to boot (required)
## [code]--entry[/code]   the scene_entry resource to place; defaults to the
##                        session's selected entry, then to the first catalog entry
## [code]--cell[/code]    the target cell: "x,y" for 2D GRID, "x,y,z" for 3D GRID
## [code]--position[/code] the target world position for a SMOOTH session: "x,y" or "x,y,z"
## [code]--out[/code]     the report file; defaults to res://reports/placement_trace.json
##
## The command boots the scene, raises the telemetry detail to TRACE, commits
## one placement through the public [PlacementRuntime] entry point, and writes
## the lifecycle result, the explanation and the diagnostic history as JSON.
## It exits 0 when the placement committed and 1 when it was refused, so a
## script can use the exit status as the verdict.

## The folder every analyzer report is written to (gitignored).
const REPORT_DIR := "res://reports"
const DEFAULT_REPORT := "res://reports/placement_trace.json"

## Frames to wait for the scene to boot before the placement is attempted.
const WARMUP_FRAMES := 8

var _frames := 0
var _scene: Node = null
var _options: Dictionary = {}
## True once a failure was reported, so the caller does not report a second,
## wrong reason on top of the first.
var _failed := false


func _initialize() -> void:
	_options = _parse_args(OS.get_cmdline_user_args())
	var scene_path := str(_options.get("scene", ""))
	if scene_path.is_empty():
		print("Usage: godot --headless --path godot --script res://addons/grid_placement/debug/placement_trace_cli.gd -- --scene <res://scene.tscn> [--entry <res://entry.tres>] [--cell x,y,z]")
		quit(2)
		return
	var packed := load(scene_path) as PackedScene
	if packed == null:
		print("ERROR: could not load " + scene_path)
		quit(2)
		return
	_scene = packed.instantiate()
	root.add_child(_scene)
	current_scene = _scene


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames < WARMUP_FRAMES:
		return false
	_run()
	return true


## Performs the traced placement and writes the report.
func _run() -> void:
	var host := _find_host(_scene)
	if host == null:
		_fail("no GridPlacementHost in " + str(_options.get("scene", "")))
		return
	var session: PlacementSession = host.get_session()
	if session == null:
		_fail("the host has no PlacementSession assigned")
		return

	# The structured history only records what the detail policy allows, so
	# raise it before the attempt.
	var debug_settings := session.get_debug_settings()
	if debug_settings != null:
		debug_settings.telemetry_detail = PlacementTelemetry.Detail.TRACE
		debug_settings.level = PlacementDebugSettings.LogLevel.TRACE
	host.refresh_diagnostic_detail()

	var entry := _resolve_entry(session)
	if entry == null:
		if _failed:
			return
		_fail("no scene_entry to place (pass --entry, or use a scene with a selected entry)")
		return

	var target := _resolve_target(session)
	if target == null:
		_fail("no target resolved (pass --cell for a GRID session, --position for a SMOOTH session)")
		return

	var command := PlacementCommand.commit(entry, target, {"source": "placement_trace_cli"}, session)
	var result: HostDispatchResult = PlacementRuntime.new(host).execute(command)
	# Publish the headless result through the host so the bus, the telemetry
	# history and the structured event line see the same attempt.
	host.record_external_dispatch_result(result)

	var report := {
		"scene": str(_options.get("scene", "")),
		"entry": entry.resource_path,
		"target": str(target),
		"explain": PlacementExplain.explain(result),
		"lifecycle": _lifecycle_dict(result),
		"startup_diagnostics": host.collect_startup_diagnostics(session),
		"diagnostic_records": host.get_diagnostic_records(),
	}
	var text := JSON.stringify(report, "  ")
	print(text)
	_write_report(text)

	var succeeded := bool(report["explain"].get("succeeded", false))
	quit(0 if succeeded else 1)


## The canonical lifecycle result as a plain dictionary.
func _lifecycle_dict(p_result: HostDispatchResult) -> Dictionary:
	if p_result == null:
		return {}
	var lifecycle := p_result.get_lifecycle_result()
	return lifecycle.to_dict() if lifecycle != null else {}


## Finds the first GridPlacementHost in the tree.
func _find_host(p_node: Node) -> GridPlacementHost:
	if p_node == null:
		return null
	if p_node is GridPlacementHost:
		return p_node as GridPlacementHost
	for child: Node in p_node.get_children():
		var found := _find_host(child)
		if found != null:
			return found
	return null


## The entry to place: the explicit --entry, else the session's selection, else
## the first catalog entry.
func _resolve_entry(p_session: PlacementSession) -> ScenePlacementEntry:
	var entry_path := str(_options.get("entry", ""))
	if not entry_path.is_empty():
		var loaded := load(entry_path) as ScenePlacementEntry
		if loaded == null:
			_fail("--entry is not a ScenePlacementEntry: " + entry_path)
		return loaded
	if p_session.selected_entry != null:
		return p_session.selected_entry
	if p_session.catalog != null:
		for candidate: ScenePlacementEntry in p_session.catalog.scene_entries:
			return candidate
	return null

## The target to place at, from --cell or --position, typed for the session's
## dimension and coordinate mode.
func _resolve_target(p_session: PlacementSession) -> Variant:
	var settings := p_session.get_settings()
	var is_3d := settings != null and settings.dimensions == Dimensions.DIMENSIONS_3D
	var smooth := p_session.placement_coordinate_mode == PlacementEnums.PlacementCoordinateMode.SMOOTH
	var cell := str(_options.get("cell", ""))
	var position := str(_options.get("position", ""))
	if smooth:
		if position.is_empty():
			return null
		var parts := _numbers(position)
		if is_3d and parts.size() >= 3:
			return Vector3(parts[0], parts[1], parts[2])
		if parts.size() >= 2:
			return Vector2(parts[0], parts[1])
		return null
	if cell.is_empty():
		return null
	var coords := _numbers(cell)
	if is_3d and coords.size() >= 3:
		return Vector3i(int(coords[0]), int(coords[1]), int(coords[2]))
	if coords.size() >= 2:
		return Vector2i(int(coords[0]), int(coords[1]))
	return null


## Parses a comma-separated number list.
func _numbers(p_text: String) -> Array[float]:
	var values: Array[float] = []
	for part: String in p_text.split(",", false):
		var value := part.strip_edges().to_float()
		values.append(value)
	return values


## Parses the `--key value` arguments.
func _parse_args(p_args: PackedStringArray) -> Dictionary:
	var options: Dictionary = {}
	var index := 0
	while index < p_args.size():
		var key := p_args[index]
		if not key.begins_with("--"):
			index += 1
			continue
		var name := key.substr(2)
		var value := ""
		if index + 1 < p_args.size() and not p_args[index + 1].begins_with("--"):
			value = p_args[index + 1]
			index += 1
		options[name] = value
		index += 1
	return options


## Writes the report file, creating the report folder when needed.
func _write_report(p_text: String) -> void:
	var path := str(_options.get("out", DEFAULT_REPORT))
	if DirAccess.open(REPORT_DIR) == null:
		DirAccess.make_dir_recursive_absolute(REPORT_DIR)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		print("ERROR: cannot write " + path)
		return
	file.store_string(p_text)
	file.close()
	print("Wrote " + path)


## Prints the reason and exits with the failure code.
func _fail(p_message: String) -> void:
	if _failed:
		return
	_failed = true
	print("ERROR: " + p_message)
	quit(2)
