extends Node3D
## Runtime behaviour for the authored demo scene.
##
## main.tscn contains everything the demo *is*: the checkered GridMap arena,
## camera, lights, palette buttons, labels, and the Lite rig. This script only
## reacts to the pointer and the palette, then calls the Lite placement API.

const GROUND_TOP := 0.1
const MISS := GridCellRaycaster3D.MISS
const FULL_VERSION_URL := "https://christutorials.com/plugins/grid-placement/"

@onready var host: GridPlacementHost = $GridPlacementHost
@onready var positioner: GridPositioner3D = $GridPositioner3D
@onready var palette: HBoxContainer = $UI/Root/Panel/Column/Palette
@onready var status_label: Label = $UI/Root/Panel/Column/Status
@onready var help_panel: PanelContainer = $UI/Root/HelpPanel

var _entries: Array[ScenePlacementEntry] = []
var _placed: Dictionary = {}        # cell -> placed Node3D
var _ids: Dictionary = {}           # cell -> lifecycle instance id
var _hover_cell: Vector3i = MISS
var _preview_valid := false
var _active_index := -1


func _ready() -> void:
	_entries = _catalog_entries()
	# The demo reads the mouse itself, so the plugin's input pass stays off.
	positioner.set_input_processing_enabled(false)
	# Ask the Lite positioner for its raycaster once, then aim at the pad top.
	positioner.ray_from_screen_to_cell(get_viewport().get_visible_rect().get_center())
	var raycaster := positioner.get_raycaster()
	if raycaster != null:
		raycaster.ground_plane_y = GROUND_TOP
	select_block(0)


# --- Pointer input -----------------------------------------------------------

func _unhandled_input(event: InputEvent) -> void:
	if help_panel.visible:
		return
	if event is InputEventMouseMotion:
		_update_hover(event.position)
	elif event is InputEventMouseButton and event.pressed:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT and button.button_index != MOUSE_BUTTON_RIGHT:
			return
		var cell := positioner.ray_from_screen_to_cell(button.position)
		if cell == MISS:
			return
		if button.button_index == MOUSE_BUTTON_LEFT:
			place_at(cell)
		else:
			remove_at(cell)


# --- Palette -----------------------------------------------------------------

# Wired to the buttons by signal connections in main.tscn.
func _on_block_0_pressed() -> void: select_block(0)
func _on_block_1_pressed() -> void: select_block(1)
func _on_block_2_pressed() -> void: select_block(2)
func _on_help_pressed() -> void: open_help()
func _on_help_close_pressed() -> void: close_help()
func _on_get_full_pressed() -> void: OS.shell_open(FULL_VERSION_URL)


## Shows the compact controls popup (closed by default).
func open_help() -> void:
	help_panel.visible = true


func close_help() -> void:
	help_panel.visible = false


## Makes catalog entry [param index] the active Lite placement selection.
func select_block(index: int) -> bool:
	if index < 0 or index >= _entries.size():
		return false
	var service := _service()
	if service == null:
		return false
	service.set_active_entry(_entries[index])
	_active_index = index
	for i in palette.get_child_count():
		var button := palette.get_child(i) as Button
		if button != null:
			button.button_pressed = i == index
	_preview_valid = service.update_preview_cell(_hover_cell) if _hover_cell != MISS else false
	_update_status()
	return true


# --- Preview, place, remove --------------------------------------------------

## Moves the Lite ghost to [param cell]; true when a commit there would succeed.
func preview_at(cell: Vector3i) -> bool:
	var service := _service()
	if service == null or cell == MISS:
		return false
	_hover_cell = cell
	_preview_valid = service.update_preview_cell(cell)
	_update_status()
	return _preview_valid


## Commits the selected entry at [param cell] through the Lite placement service.
func place_at(cell: Vector3i) -> bool:
	var service := _service()
	if service == null:
		return false
	var report := service.try_place_report(cell)
	if report == null or not report.is_successful():
		status_label.text = "Blocked"
		return false
	var node := report.placed as Node3D
	if node == null:
		status_label.text = "Placement reported success but produced no node"
		return false
	_placed[cell] = node
	_ids[cell] = report.lifecycle_result.placed_instance_id if report.lifecycle_result != null else &""
	_preview_valid = service.update_preview_cell(cell)
	_update_status()
	return true


## Removes the block committed at [param cell] through the Lite remove command.
func remove_at(cell: Vector3i) -> bool:
	if not _placed.has(cell):
		status_label.text = "Nothing here"
		return false
	var node: Node3D = _placed[cell]
	var dispatch := PlacementRuntime.new(host).execute(
		PlacementCommand.remove(_ids.get(cell, &""), {}, host.session))
	if dispatch == null or not dispatch.is_successful:
		status_label.text = "Remove failed"
		return false
	_placed.erase(cell)
	_ids.erase(cell)
	if is_instance_valid(node):
		node.queue_free()
	var service := _service()
	if service != null:
		_preview_valid = service.update_preview_cell(cell)
	_update_status()
	return true


func placement_count() -> int:
	return _placed.size()


func is_preview_valid() -> bool:
	return _preview_valid


# --- Helpers -----------------------------------------------------------------

## The host owns the 3D service; this also binds this session's preview slot.
func _service() -> ObjectPlacementService3D:
	return host.get_object_placement_service_3d_for_session(host.session)


func _catalog_entries() -> Array[ScenePlacementEntry]:
	var entries: Array[ScenePlacementEntry] = []
	if host.session != null and host.session.catalog != null:
		for entry in host.session.catalog.scene_entries:
			if entry != null:
				entries.append(entry)
	if entries.is_empty():
		status_label.text = "Catalog missing"
	return entries


func _update_hover(screen_position: Vector2) -> void:
	var cell := positioner.ray_from_screen_to_cell(screen_position)
	if cell == MISS:
		_hover_cell = MISS
		_preview_valid = false
		var service := _service()
		if service != null:
			service.clear_preview()
		_update_status()
	else:
		preview_at(cell)


func _update_status() -> void:
	var preview := "Hover"
	if _hover_cell != MISS:
		preview = "Valid" if _preview_valid else "Blocked"
	var active := "-"
	if _active_index >= 0 and _active_index < _entries.size():
		active = String(_entries[_active_index].display_name)
	status_label.text = "%s | %s | %d placed" % [preview, active, _placed.size()]