## All of Grid Placement's configuration in one resource: settings, scene
## templates, input actions, and a default terrain palette.
##
## Assign it to [member GridPlacementHost.grid_placement_bundle] and
## [member PlacementSession.grid_placement_bundle].
class_name GridPlacementBundle
extends PlacementResource

## Settings for placement, moving, targeting, visuals, and rules.
@export var settings:	GridPlacementSettings

## Scenes the plugin creates at runtime, such as the tile indicator.
@export var templates: PlacementTemplates

## Names of the input actions the plugin listens to.
@export var actions: PlacementActions

## Optional default terrain palette, used by any [TerrainPaletteUI] that has
## no palette of its own.
@export var terrain_palette: TerrainPalette

func _init() -> void:
	_lazy_init_subresources()

## Lazy inits sub resources that have not been defined in the Godot inspector.
func _lazy_init_subresources() -> void:
	if settings == null:
		settings = GridPlacementSettings.new()
	if templates == null:
		templates = PlacementTemplates.new()
	if actions == null:
		actions = PlacementActions.new()

func get_editor_issues() -> Array[String]:
	var issues: Array[String] = []
	if settings == null:
		issues.append("GridPlacementBundle.settings is null")
	else:
		issues.append_array(settings.get_editor_issues())
	if templates == null:
		issues.append("GridPlacementBundle.templates is null")
	else:
		issues.append_array(templates.get_editor_issues())
	if actions == null:
		issues.append("GridPlacementBundle.actions is null")
	else:
		issues.append_array(actions.get_editor_issues())
	if terrain_palette == null:
		# Only warn at editor time; runtime tolerates a null default palette
		# because a UI scene may override it.
		issues.append("GridPlacementBundle.terrain_palette is not set (UI will fall back to per-instance @export overrides)")

	return issues


