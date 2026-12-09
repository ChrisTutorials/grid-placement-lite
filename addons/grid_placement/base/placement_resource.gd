## Resource classes built for the grid_building plugin.
##
## Abstract base — never instantiated directly. Subclass this to build
## placement data resources (`PlacementSettings`, `PlacementEntry`, ...).
@abstract
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name PlacementResource
extends Resource


## Returns edit-time configuration issues for this resource.
## Default: no issues. Subclasses override with type-specific checks.
func get_editor_issues() -> Array[String]:
	return []

## Returns all runtime issues including edit-time issues as a baseline.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	issues.append_array(get_editor_issues())
	return issues

## Get a string identifying name for the resource for debugging purposes
func get_debug_identifier() -> StringName:
	# Prefer a saved path, then metadata or common name properties, then a fallback.
	if resource_path != "":
		return StringName(resource_path)

	if resource_name != "":
		return StringName(resource_name)

	# Last resort: class + instance id to give something unique and non-empty
	return StringName("%s[%d]" % [get_class(), get_instance_id()])
