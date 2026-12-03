## Owns the placement sub-mode of one session: IDLE, ROUTER, OBJECT, TERRAIN.
##
## [b]One owner per fact.[/b] [ModeState.current] is the only truth for "is
## placement active"; this machine is the only truth for which placement tool
## is armed. [member current_state] is derived from both, so a mode write (mode
## bar, host toggle, cancel, keyboard) answers every predicate immediately and
## no second copy of the mode can drift out of sync.
##
## State-changing rules, all in this file:
##   * entering a tool writes the placement mode ([method _write_mode]);
##   * leaving placement retires the armed tool ([method _on_mode_changed]).
## Nothing else writes the tool, and [ModeState] never writes it back.
##
## [b]States:[/b]
##   IDLE    — not placing anything, or the mode is non-placement
##   ROUTER  — placement active, no tool armed yet (catalog/route is open)
##   OBJECT  — an object entry is armed
##   TERRAIN — a terrain is armed for painting
##
## Scene-free (extends RefCounted). Directly unit-testable.
class_name PlaceModeMachine
extends RefCounted

## Placement mode states.
enum State { IDLE, ROUTER, OBJECT, TERRAIN }

## Emitted once per effective state change, whoever caused it.
signal state_changed(new_state: State, old_state: State)

## The global mode this machine reports into and retires on.
var _mode_state: ModeState

## Armed tool. Never IDLE while a tool is armed; the effective state adds the
## non-placement retirement and the ROUTER default on top of it.
var _armed: State = State.IDLE

## Last emitted state, so a derived change still emits exactly one signal.
var _reported: State = State.IDLE


func _init(p_mode_state: ModeState = null) -> void:
	if p_mode_state != null:
		set_mode_state(p_mode_state)

## The state every caller reads: [ModeState] decides whether placement is open,
## the armed tool decides which one. Detached (no [ModeState]) the machine is
## its own truth, which is how the unit tests drive it.
var current_state: State:
	get:
		if _mode_state == null:
			return _armed
		if not PlacementEnums.is_placement_mode(_mode_state.current):
			return State.IDLE
		return State.ROUTER if _armed == State.IDLE else _armed

## Injects the [ModeState] this machine reports into and retires on. A mode
## already at PLACE reads as ROUTER without an explicit [method enter_router]:
## the router state is derived, not seeded.
func set_mode_state(p_mode_state: ModeState) -> void:
	if _mode_state == p_mode_state:
		return
	if _mode_state != null and _mode_state.mode_changed.is_connected(_on_mode_changed):
		_mode_state.mode_changed.disconnect(_on_mode_changed)
	_mode_state = p_mode_state
	if _mode_state != null:
		_mode_state.mode_changed.connect(_on_mode_changed)
		_on_mode_changed(_mode_state.current)
	else:
		_publish()

## -- Public transition methods -----------------------------------

func enter_idle() -> void:
	_armed = State.IDLE
	# Only a placement mode is ours to end; MOVE/DEMOLISH/INFO belong to their
	# own handlers and must survive an idle press.
	if _mode_state != null and PlacementEnums.is_placement_mode(_mode_state.current):
		_write_mode(PlacementEnums.Mode.OFF)
	_publish()

func enter_router() -> void:
	_armed = State.ROUTER
	_write_mode(PlacementEnums.Mode.PLACE)
	_publish()

func enter_object() -> void:
	_armed = State.OBJECT
	_write_mode(PlacementEnums.Mode.PLACE)
	_publish()

func enter_terrain() -> void:
	_armed = State.TERRAIN
	_write_mode(PlacementEnums.Mode.PLACE)
	_publish()

## -- Predicates --------------------------------------------------

func is_active() -> bool:
	return current_state != State.IDLE

func is_router() -> bool:
	return current_state == State.ROUTER

func is_placing_object() -> bool:
	return current_state == State.OBJECT

func is_painting_terrain() -> bool:
	return current_state == State.TERRAIN

## -- Internal ----------------------------------------------------

## The machine's only write to the global mode. Reentrant by design: the
## resulting [signal ModeState.mode_changed] reaches [method _on_mode_changed],
## which retires or re-derives and publishes — it never writes the mode again.
func _write_mode(p_mode: PlacementEnums.Mode) -> void:
	if _mode_state == null or _mode_state.current == p_mode:
		return
	_mode_state.current = p_mode

## Leaving placement retires the armed tool: an OBJECT armed before a trip
## through MOVE/DEMOLISH/INFO does not come back on the way to PLACE.
func _on_mode_changed(p_mode: PlacementEnums.Mode) -> void:
	if not PlacementEnums.is_placement_mode(p_mode):
		_armed = State.IDLE
	_publish()

func _publish() -> void:
	var now: State = current_state
	if now == _reported:
		return
	var previous := _reported
	_reported = now
	state_changed.emit(now, previous)
