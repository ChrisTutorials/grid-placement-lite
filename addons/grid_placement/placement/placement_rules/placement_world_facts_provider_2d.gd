## Dimension-specific provider boundary for placement-relevant 2D world facts.
##
## Grid Placement owns placement flow, previews, validation composition, and
## reports. Games own physics/simulation/world truth. This small RefCounted
## contract lets a game supply facts from Godot Physics, Avian 2D, a custom
## simulation, or a test stub without making the plugin depend on that backend.
class_name PlacementWorldFactsProvider2D
extends RefCounted

const KEY_BLOCKED := &"blocked"
const KEY_REASON := &"reason"
const KEY_SOURCE := &"source"
const KEY_CELL := &"cell"
const KEY_SURFACE := &"surface"
const KEY_METADATA := &"metadata"
const SOURCE_DEFAULT := &"placement_world_facts_provider_2d"


## True when the provider has authoritative knowledge for this cell.
## Base provider is a permissive null object so existing projects keep their
## current behavior until they inject a game-owned provider.
func has_fact_for_cell(_cell: Vector2i) -> bool:
	return false


## True when placement should be blocked at [param cell].
func is_cell_blocked(_cell: Vector2i) -> bool:
	return false


## Short diagnostic string for preview/reporting. Empty means no provider issue.
func get_block_reason(_cell: Vector2i) -> String:
	return ""


## Optional snapping/surface data for future 2D/3D contract-family alignment.
func get_surface_data(_cell: Vector2i) -> Dictionary:
	return {}


## Optional backend metadata (layer/tag/body id/etc.) for diagnostics.
func get_cell_metadata(_cell: Vector2i) -> Dictionary:
	return {}


## Unified report shape used by validation rules and game adapters.
func get_cell_report(cell: Vector2i) -> Dictionary:
	return {
		KEY_CELL: cell,
		KEY_BLOCKED: is_cell_blocked(cell),
		KEY_REASON: get_block_reason(cell),
		KEY_SOURCE: SOURCE_DEFAULT,
		KEY_SURFACE: get_surface_data(cell),
		KEY_METADATA: get_cell_metadata(cell),
	}
