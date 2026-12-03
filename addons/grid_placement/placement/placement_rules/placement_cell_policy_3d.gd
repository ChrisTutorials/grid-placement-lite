## Optional per-entry rule for 3D CELL placement.
##
## The plugin owns occupancy, grounding, and attachment. A game sometimes has one
## more rule only it can answer — "one room per storey", "no towers in the market
## district", "a claim covers at most these tiles" — and this is the seam for it.
## An entry carries a policy, validation asks it once per attempt, and a non-empty
## answer refuses the placement everywhere the plugin reports a refusal: preview,
## commit, and the counterfactual a move asks.
##
## Policies read the attempt through [param p_context] (the committed mounts,
## the excluded node of a move, the footprint cells) and must not mutate the
## registry or the scene: the service stays the single writer.
class_name PlacementCellPolicy3D
extends Resource


## Non-empty text refuses the placement, and is what the player reads. Return an
## empty string to let the plugin's own rules decide.
##
## [param p_cell] is the mount cell the attempt asked for, so its `y` is the
## storey; [param p_cells] are that footprint's columns, flattened to `y = 0` the
## way the mount registry keys them.
func issue_for_cells(
		_p_cell: Vector3i,
		_p_cells: Array[Vector3i],
		_p_entry: ScenePlacementEntry,
		_p_context: PlacementValidation3D.PlacementValidationContext3D) -> String:
	return ""
