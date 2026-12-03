## Debug readout of the current grid target, shown in a [RichTextLabel].
class_name GridTargetingDebugText
extends PlacementControl

## The label the debug text is written to.
@export var debug_output : RichTextLabel
## VERTICAL puts each label and value on its own line. HORIZONTAL puts each
## category on a single line.
@export_enum("VERTICAL", "HORIZONTAL") var display_mode := "VERTICAL"

# Aggregated debug value state (labels applied during rendering)
var _lines := {
	"mouse": "",           # e.g. M 10.0,20.0
	"map": "",             # map name
	"indicator": "",       # indicator coordinates
	"collision_count": "", # numeric collision count
	"blocking": "",        # blocking summary
	"status": "uninitialized" # status text w/out label
}

const MAX_BLOCKING_NAMES := 4
const PLACEHOLDER_VALUE := "-"
const LABEL_STATUS := "Dependencies:"
const LABEL_MOUSE := "Mouse:"
const LABEL_MAP := "Target Map:"
const LABEL_INDICATOR := "Indicator:"
const LABEL_COLLISIONS := "Collisions:"
const LABEL_BLOCKING := "Blocking:"

var _last_rendered: String = ""
var _indicator_context: IndicatorContext
var _targeting_state: GridTargetingState
var _debug_settings: PlacementDebugSettings

func _ready() -> void:
	assert(debug_output != null, "Must set a RichTextLabel as debug_output to render output text")

	# Ensure BBCode parsing is enabled so header styling renders (Godot 4 uses bbcode_enabled property).
	if debug_output:
		debug_output.bbcode_enabled = true

func _notification(p_what: int) -> void:
	# The TileInfo tab is usually hidden behind other tabs: refresh once when
	# shown so the readout is current, and do zero work while hidden.
	if p_what == NOTIFICATION_VISIBILITY_CHANGED and is_visible_in_tree():
		_refresh_mouse_line()
		_refresh_manager_lines()
		_render_debug()

func _input(p_event: InputEvent) -> void:
	# Mouse motion is the only per-frame trigger this readout needs: overlaps
	# (and therefore the collision/indicator lines) can only change when the
	# pointer moves, the indicator set changes (signal below), or the tab is
	# shown (notification above). No _process polling.
	if p_event is InputEventMouseMotion and is_visible_in_tree():
		_refresh_mouse_line()
		_refresh_manager_lines()
		_render_debug()

func _refresh_mouse_line() -> void:
	var viewport := get_viewport()
	if viewport:
		var mp := viewport.get_mouse_position()
		_lines.mouse = "(%.1f,%.1f)" % [mp.x, mp.y]
	else:
		_lines.mouse = "(N/A,N/A)"

func _refresh_manager_lines() -> void:
	if _indicator_context and _indicator_context.has_manager():
		var mgr: IndicatorManager = _indicator_context.get_manager()
		update_collision_labels(mgr)
		_update_indicator_line(mgr)

func resolve_placement_dependencies(p_container: PlacementSession) -> void:
	assert(p_container, "Must pass a Grid Building composition root into resolve dependencies to source any needed dependencies.")
	_indicator_context = p_container.get_contexts().indicator
	_targeting_state = p_container.get_states().targeting
	_debug_settings = p_container.get_debug_settings()
	_lines.status = ("OK" if _indicator_context.has_manager() else "Missing Manager")
	# Listen for manager assignment changes so UI can reflect availability.
	if _indicator_context and not _indicator_context.manager_changed.is_connected(_on_manager_changed):
		_indicator_context.manager_changed.connect(_on_manager_changed)
	_connect_manager_signals()
	# Listen for map change to update map name line.
	if _targeting_state and not _targeting_state.target_map_changed.is_connected(_on_target_map_changed):
		_targeting_state.target_map_changed.connect(_on_target_map_changed)
	_update_map_line()
	_render_debug()
	# Force an immediate collision update if manager already exists.
	if _indicator_context.has_manager():
		update_collision_labels(_indicator_context.get_manager())
		_update_indicator_line(_indicator_context.get_manager())
		_render_debug()
	else:
		_lines.collision_count = "(no manager yet)"
		_lines.blocking = ""
		_render_debug()

func _on_manager_changed(new_manager: IndicatorManager) -> void:
	_lines.status = "OK" if new_manager != null else "Missing Manager"
	_connect_manager_signals()
	update_collision_labels(new_manager)
	_update_indicator_line(new_manager)
	_render_debug()

## Subscribes to the current manager's indicator-set signal so collision and
## indicator lines refresh on change events instead of per-frame polling.
func _connect_manager_signals() -> void:
	if _indicator_context == null or not _indicator_context.has_manager():
		return
	var mgr: IndicatorManager = _indicator_context.get_manager()
	if mgr != null and not mgr.indicators_changed.is_connected(_on_indicators_changed):
		mgr.indicators_changed.connect(_on_indicators_changed)

func _on_indicators_changed(_indicators: Array[RuleCheckIndicator2D]) -> void:
	if not is_visible_in_tree():
		return
	_refresh_manager_lines()
	_render_debug()

func update_collision_labels(p_indicator_manager: IndicatorManager) -> void:
	if not is_instance_valid(p_indicator_manager):
		_lines.collision_count = "(no manager)"
		_lines.blocking = "(no manager)"
		return

	var collision_count: int = p_indicator_manager.get_colliding_indicators().size()
	_lines.collision_count = "%d" % collision_count

	var bodies: Array[Node2D] = p_indicator_manager.get_colliding_nodes()
	if bodies.is_empty():
		_lines.blocking = "0"
	else:
		var names: PackedStringArray = []
		for body in bodies:
			if body != null:
				var n := str(body.name)
				if n.is_empty():
					n = body.get_class()
				names.append(n)
				if names.size() == MAX_BLOCKING_NAMES:
					break
		var total := bodies.size()
		var omitted := total - names.size()
		var parts: Array[String] = []
		# First line: total count
		parts.append(str(total))
		# Each blocking name on its own line for readability
		for n in names:
			parts.append(n)
		if omitted > 0:
			parts.append("+%d more" % omitted)
		_lines.blocking = "\n".join(parts)

func _render_debug() -> void:
	if debug_output == null:
		return
	var composed := ""
	var b := func(label: String) -> String: return "[b]%s[/b]" % label
	if display_mode == "VERTICAL":
		var ordered: Array[String] = []
		if _should_show_dependencies():
			ordered.append_array([
				b.call(LABEL_STATUS),
				_lines.status if _lines.status != "" else PLACEHOLDER_VALUE,
			])
		ordered.append_array([
			b.call(LABEL_MOUSE),
			_lines.mouse if _lines.mouse != "" else PLACEHOLDER_VALUE,
			b.call(LABEL_MAP),
			_lines.map if _lines.map != "" else PLACEHOLDER_VALUE,
			b.call(LABEL_INDICATOR),
			_lines.indicator if _lines.indicator != "" else PLACEHOLDER_VALUE,
			b.call(LABEL_COLLISIONS),
			_lines.collision_count if _lines.collision_count != "" else PLACEHOLDER_VALUE,
			b.call(LABEL_BLOCKING),
			_lines.blocking if _lines.blocking != "" else PLACEHOLDER_VALUE
		])
		composed = "\n".join(ordered)
	else: # HORIZONTAL
		var blocking_single_line: String = _lines.blocking.replace("\n", ", ") if _lines.blocking != "" else PLACEHOLDER_VALUE
		var ordered_h: Array[String] = []
		if _should_show_dependencies():
			ordered_h.append("%s %s" % [b.call(LABEL_STATUS), _lines.status if _lines.status != "" else PLACEHOLDER_VALUE])
		ordered_h.append_array([
			"%s %s" % [b.call(LABEL_MOUSE), _lines.mouse if _lines.mouse != "" else PLACEHOLDER_VALUE],
			"%s %s" % [b.call(LABEL_MAP), _lines.map if _lines.map != "" else PLACEHOLDER_VALUE],
			"%s %s" % [b.call(LABEL_INDICATOR), _lines.indicator if _lines.indicator != "" else PLACEHOLDER_VALUE],
			"%s %s" % [b.call(LABEL_COLLISIONS), _lines.collision_count if _lines.collision_count != "" else PLACEHOLDER_VALUE],
			"%s %s" % [b.call(LABEL_BLOCKING), blocking_single_line]
		])
		composed = "\n".join(ordered_h)
	if composed == _last_rendered:
		return
	_last_rendered = composed
	debug_output.text = composed

# -- Internal helpers -------------------------------------------------------

func _should_show_dependencies() -> bool:
	if _debug_settings == null:
		return false
	return _debug_settings.level >= PlacementDebugSettings.LogLevel.VERBOSE

func _update_map_line() -> void:
	if _targeting_state and _targeting_state.target_map:
		_lines.map = _targeting_state.target_map.name
	else:
		_lines.map = ""

func _on_target_map_changed(new_map: TileMapLayer) -> void:
	_lines.map = (new_map.name if new_map else "")
	_render_debug()

## Displays the total indicator count, independently of collision state.
func _update_indicator_line(p_manager: IndicatorManager) -> void:
	_lines.indicator = str(p_manager.get_indicators().size()) if p_manager != null else ""
