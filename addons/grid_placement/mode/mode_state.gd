## Holds the current placement mode (off, info, build, move, demolish) and
## reports when it changes.
class_name ModeState
extends PlacementResource

## Emitted when [member current] changes.
signal mode_changed(building_current: PlacementEnums.Mode)

## The active mode.
@export var current = PlacementEnums.Mode.OFF:
	set(value):
		if not value is int or not PlacementEnums.Mode.values().has(value):
			PlacementLogger.error("ModeState: invalid mode %s; keeping %s." % [str(value), str(current)])
			return
		if current == value:
			return

		current = value
		mode_changed.emit(current)
