## Game-wide Grid Placement settings, grouped by area.
class_name GridPlacementSettings
extends PlacementResource

@export_group("Core")
## 2D (default) targets a [TileMapLayer]. 3D targets a [GridMap].
@export var dimensions: Dimensions.Mode = Dimensions.DIMENSIONS_2D

@export_group("Subsystems")
## Settings for placing objects and painting terrain.
@export var building : PlacementSettings

## Settings for moving, rotating, flipping, and demolishing placed objects.
@export var manipulation : ManipulationSettings

## Settings for the cursor and how it targets tiles.
@export var targeting : GridTargetingSettings

## Highlight colors and target info display.
@export var visual : PlacementVisualSettings

## 3D object placement settings (preview colors, ground/support checks,
## indicators). Used when dimensions is 3D. Null falls back to defaults.
@export var object_placement_3d : ObjectPlacementSettings3D

## What the action log shows and how.
@export var action_log : ActionLogSettings

@export_group("Rules & Diagnostics")
## Base rules checked for every object, when building and when moving.
@export var placement_rules : Array[PlacementRule]

## Extra setup checks that report problems while the game runs.
@export var runtime_checks : PlacementRuntimeChecks

## Logging and debug drawing.
@export var debug : PlacementDebugSettings

func _init() -> void:
	building = building if building != null else PlacementSettings.new()
	manipulation = manipulation if manipulation != null else ManipulationSettings.new()
	targeting = targeting if targeting != null else GridTargetingSettings.new()
	visual = visual if visual != null else PlacementVisualSettings.new()
	object_placement_3d = object_placement_3d if object_placement_3d != null else null
	debug = debug if debug != null else PlacementDebugSettings.new()
	action_log = action_log if action_log != null else ActionLogSettings.new()
	runtime_checks = runtime_checks if runtime_checks != null else PlacementRuntimeChecks.new()

func get_editor_issues() -> Array[String]:
	var issues : Array[String] = []

	if building == null:
		issues.append("GridPlacementSettings.building is null")
	else:
		issues.append_array(building.get_editor_issues())
	if manipulation == null:
		issues.append("GridPlacementSettings.manipulation is null")
	else:
		issues.append_array(manipulation.get_editor_issues())
	if targeting == null:
		issues.append("GridPlacementSettings.targeting is null")
	else:
		issues.append_array(targeting.get_editor_issues())

	if visual == null:
		issues.append("GridPlacementSettings.visual is null")
	else:
		issues.append_array(visual.get_editor_issues())

	if debug == null:
		issues.append("GridPlacementSettings.debug is null")
	else:
		issues.append_array(debug.get_editor_issues())

	if action_log == null:
		issues.append("GridPlacementSettings.action_log is null")

	return issues

func get_runtime_issues() -> Array[String]:
	var issues : Array[String] = []

	if building == null:
		issues.append("GridPlacementSettings.building is null")
	else:
		issues.append_array(building.get_runtime_issues())
	if manipulation == null:
		issues.append("GridPlacementSettings.manipulation is null")
	else:
		issues.append_array(manipulation.get_runtime_issues())
	if targeting == null:
		issues.append("GridPlacementSettings.targeting is null")
	else:
		issues.append_array(targeting.get_runtime_issues())

	if visual == null:
		issues.append("GridPlacementSettings.visual is null")
	else:
		issues.append_array(visual.get_runtime_issues())

	if debug == null:
		issues.append("GridPlacementSettings.debug is null")
	else:
		issues.append_array(debug.get_runtime_issues())

	return issues
