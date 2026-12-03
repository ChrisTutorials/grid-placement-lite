## One player's placement setup: configuration, catalog, and current state.
##
## Create one per player and register it with the [GridPlacementHost]. For
## split-screen, give each player their own session on the same host.
## [codeblock]
## var session := PlacementSession.new()
## session.grid_placement_bundle = preload("res://bundle.tres")
## var host := GridPlacementHost.new()
## host.configure(session)
## host.bind_scene_consumers(scene_root, session)
## # Additional players join the same host through register_session.
## [/codeblock]
class_name PlacementSession
extends Resource

## The Grid Placement configuration this session uses.
@export var grid_placement_bundle: GridPlacementBundle

## The objects and terrains this player can place. Session-owned: the bundle
## carries no catalog, so an unset catalog means this session can place nothing.
@export var catalog: PlacementCatalog

@export_group("Overrides")
## Override only. Game-wide config belongs in the bundle; use these only for
## per-player tweaks (e.g. split-screen input). Leave null to inherit from
## [member grid_placement_bundle].settings.
@export var settings: GridPlacementSettings

## Override only. Input actions for this session only, such as a second
## player's controls. Leave null to inherit from
## [member grid_placement_bundle].actions.
@export var actions: PlacementActions

## Shared states for plugin systems.
var states: PlacementStates

## Context for resolving references to current objects.
var contexts: PlacementContexts

## Emitted when [member selected_terrain_name] changes. The host uses it to
## switch to terrain painting when a terrain is picked.
signal terrain_selected(terrain_name: StringName)

## Emitted when [member selected_entry] changes.
signal entry_selected(scene_entry: ScenePlacementEntry)

## Emitted when [member placement_coordinate_mode] changes.
signal coordinate_mode_changed(mode: int)

## Coordinate mode for placement targeting. GRID (default) snaps to cell
## centers; SMOOTH uses exact world positions. Session-scoped, explicit —
## no heuristic auto-detection. Changing this clears any active preview
## and resets targeting state so grid and smooth state never bleed.
var placement_coordinate_mode: int = PlacementEnums.PlacementCoordinateMode.GRID: set = _set_placement_coordinate_mode

## Runtime terrain selection for this session (NOT serialized — transient
## per-player state). The terrain palette UI writes the user's pick here;
## [GridPlacementHost] reads it from the device-resolved active session when
## dispatching PLACE_SINGLE_TERRAIN / terrain-brush paint. Empty means no
## terrain is selected and terrain dispatch is a no-op. Keeping it on the
## session (the one object both the UI and the host already hold) is what
## lets split-screen sessions each carry their own selection.
var selected_terrain_name: StringName: set = _set_selected_terrain_name

## Optional catalog metadata for the selected terrain. These transient fields
## keep terrain rule/cost validation session-owned without requiring the
## compatibility building system to mirror UI state.
var selected_terrain_entry: TilePlacementEntry
var selected_terrain_palette: TerrainPalette

## Runtime scene_entry selection for this session (NOT serialized — transient
## per-player state). The scene_entry UI writes the user's pick here;
## [GridPlacementHost] reads it from the device-resolved active session when
## dispatching PLACE_SINGLE_OBJECT / object-drag intents. Null means no
## scene_entry is selected and object dispatch is a no-op. Symmetric to
## [member selected_terrain_name] — this is the object-mode counterpart that
## fixes the terrain/object cross-leak where a smithy pick drove fence placement.
var selected_entry: ScenePlacementEntry: set = _set_selected_entry

## Returns this session's logger. Lazily initializes the shared production
## logger from this session's debug settings when no logger was injected.
var logger: PlacementLogger

## Optional owner provider — set via [param p_owner] in [method _init] for
## code-constructed sessions. .tres-loaded sessions create a default.
var _owner: PlacementOwnerProvider

func _init(p_owner: PlacementOwnerProvider = null, p_logger: PlacementLogger = null) -> void:
	_owner = p_owner if p_owner else PlacementOwnerProvider.new()
	logger = p_logger  # null for .tres-loaded sessions — get_logger() builds it lazily
	# actions stays null here on purpose: a default built in _init would count as
	# an override and shadow the bundle's vocabulary. get_actions() builds it
	# only when nothing else supplies one.
	# states and contexts are lazy — get_states() and get_contexts() build them
	# on first access so .tres-loaded sessions use the deserialized config.

#region Core state accessors

## Returns the contexts container. Lazily initialized on first access so
## .tres-loaded sessions use the deserialized [member grid_placement_bundle].
func get_contexts() -> PlacementContexts:
	if contexts == null:
		contexts = PlacementContexts.new()
		# Code-built sessions may supply an explicit owner provider in _init.
		if _owner != null:
			contexts.owner = _owner
	return contexts

## Returns the states container. Lazily initialized on first access so
## .tres-loaded sessions use the deserialized [member grid_placement_bundle].
func get_states() -> PlacementStates:
	if states == null:
		# Share contexts.owner so PlacementOwner injection reaches building/targeting states.
		states = PlacementStates.new(get_contexts().owner)
	return states

## Returns the shared logger, initializing it from this session's debug
## settings if no production logger exists yet.
func get_logger() -> PlacementLogger:
	if logger == null:
		var ds := get_debug_settings()
		logger = PlacementLogger.initialize(ds)
	return logger

## Convenience: returns the mode state.
func get_mode_state() -> ModeState:
	return states.mode if states else null

## Convenience: returns the targeting state.
func get_targeting_state() -> GridTargetingState:
	return states.targeting if states else null

## Convenience: returns the building state.
func get_building_state() -> PlacementState:
	return states.building if states else null

## Convenience: returns the manipulation state.
func get_manipulation_state() -> ManipulationState:
	return states.manipulation if states else null

## Convenience: returns the base placement rules from settings.
func get_placement_rules() -> Array[PlacementRule]:
	var s := get_settings()
	if s == null:
		return [] as Array[PlacementRule]
	var rules: Array[PlacementRule] = s.placement_rules if s.placement_rules else ([] as Array[PlacementRule])
	return rules


#region Placer binding

## Binds the actor/controller placing for this session. This is the single
## authoritative placer: targeting, costs, refunds and diagnostics all read it
## through the session contexts. Null clears it (actor-free placement).
## [codeblock]
## session.set_placer_root(player)
## [/codeblock]
func set_placer_root(p_placer_root: Node) -> void:
	get_contexts().owner.set_owner_root(p_placer_root)

## Returns the effective placer root, or null when placement is actor-free.
func get_placer_root() -> Node:
	return get_contexts().owner.get_owner_root()

## Rule id of the first enabled rule that cannot run without a placer, or
## &"" when this session's placement works without an actor. Resolved through
## the same tiers the validator runs, so an ignored rule never demands a placer.
func placer_requirement() -> StringName:
	var rule := get_placer_requiring_rule()
	if rule == null:
		return &""
	var rule_id := rule.get_rule_id()
	# An unnamed code-built rule still blocks: never read "no id" as "no need".
	return rule_id if rule_id != &"" else &"unnamed_rule"

## The first enabled rule that cannot run without a placer, or null.
func get_placer_requiring_rule() -> PlacementRule:
	for rule: PlacementRule in get_active_placer_rules():
		if rule != null and rule.requires_placer():
			return rule
	return null

## The rule set the next action will actually run: terrain tiers when a terrain
## is selected, object tiers otherwise.
func get_active_placer_rules() -> Array[PlacementRule]:
	var active_settings := get_settings()
	if active_settings == null:
		return [] as Array[PlacementRule]
	if not selected_terrain_name.is_empty():
		var terrain_entry := selected_terrain_entry
		var palette := selected_terrain_palette
		return PlacementRuleResolver.resolve_terrain(
			terrain_entry.placement_rules if terrain_entry else [],
			terrain_entry.ignore_base_rules if terrain_entry else false,
			palette.placement_rules if palette else [],
			palette.ignore_base_rules if palette else false,
			active_settings.building,
		)
	var entry := selected_entry
	var profiles: Array[PlacementProfile] = []
	if entry != null:
		profiles = entry.profiles
	return PlacementRuleResolver.resolve_object(
		active_settings.placement_rules if active_settings.placement_rules else [],
		PlacementProfile.resolve_category_rules(profiles),
		entry.placement_rules if entry else [],
		entry.ignore_base_rules if entry else false,
		PlacementRuleResolver.any_profile_ignores_base(profiles),
	)

## A copy of this session for one more player: same bundle, catalog and
## settings, optionally different [param p_actions], and no runtime state.
##
## [method Resource.duplicate] copies Resources but shares RefCounted objects,
## so a plain duplicate still points at this session's live [member states] and
## [member contexts]: one player's preview, placer or indicator binding would
## overwrite the other's. Register the result on the same host and it receives
## the level and its own indicator manager.
## [codeblock]
## var p2 := session.fork_for_player(p2_actions)
## host.register_session(controller, p2, device)
## [/codeblock]
func fork_for_player(p_actions: PlacementActions = null) -> PlacementSession:
	var forked := duplicate(true) as PlacementSession
	if forked == null:
		return null
	forked.contexts = null
	forked.states = null
	if p_actions != null:
		forked.actions = p_actions
		# duplicate(true) shares the external bundle; without its own copy the
		# override would rebind the source session's action names as well.
		if forked.grid_placement_bundle != null:
			var bundle := forked.grid_placement_bundle.duplicate(true) as GridPlacementBundle
			if bundle != null:
				bundle.actions = p_actions
				forked.grid_placement_bundle = bundle
	return forked


## Applies a positioner's scene-authored [member placer_root] without
## clobbering another player's binding. [param p_previous] is the value the
## positioner held before this call. An explicit binding the positioner did not
## write wins; a clear only removes a root this positioner itself wrote.
## Returns true when the session's placer root changed.
func bind_positioner_placer_root(p_placer_root: Node, p_previous: Node) -> bool:
	var current := get_placer_root()
	if p_placer_root == null:
		if current != null and current == p_previous:
			set_placer_root(null)
			return true
		return false
	if current == p_placer_root:
		return false
	if current == null or current == p_previous:
		set_placer_root(p_placer_root)
		return true
	return false

#endregion


## Returns all runtime issues aggregated from states, contexts, and settings.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	var active_states := get_states()
	if active_states:
		issues.append_array(active_states.get_runtime_issues())
	var active_contexts := get_contexts()
	if active_contexts:
		issues.append_array(active_contexts.get_runtime_issues())
	# 6.3: a missing placer is only a defect when an enabled rule needs one.
	var requirement := placer_requirement()
	if requirement != &"" and get_placer_root() == null:
		issues.append("No placer assigned but rule '%s' requires one. Assign GridPositioner2D/3D.placer_root or call PlacementSession.set_placer_root()." % requirement)
	if settings:
		issues.append_array(settings.get_runtime_issues())
	elif grid_placement_bundle and grid_placement_bundle.settings:
		issues.append_array(grid_placement_bundle.settings.get_runtime_issues())
	var effective_actions := get_actions()
	if effective_actions:
		issues.append_array(effective_actions.get_runtime_issues())
	else:
		issues.append("PlacementActions is null")
	return issues

#endregion

#region Config-layer convenience accessors

## Returns the main settings configuration resource. Session-level
## [member settings] (Overrides) win when set; otherwise falls back to
## [member grid_placement_bundle].settings.
func get_settings() -> GridPlacementSettings:
	if settings:
		return settings
	if grid_placement_bundle and grid_placement_bundle.settings:
		return grid_placement_bundle.settings
	PlacementLogger.error("PlacementSession: settings is null and grid_placement_bundle.settings is null.")
	return null

## Returns the input actions configuration resource. Session-level
## [member actions] (Overrides) win when set; otherwise falls back to
## [member grid_placement_bundle].actions, and only when neither exists is the
## default vocabulary built into [member actions]. Cached, so every caller
## reads the same resource.
func get_actions() -> PlacementActions:
	if actions:
		return actions
	if grid_placement_bundle and grid_placement_bundle.actions:
		return grid_placement_bundle.actions
	actions = PlacementActions.new()
	return actions

## Returns the templates resource from configuration.
func get_templates() -> PlacementTemplates:
	if grid_placement_bundle and grid_placement_bundle.templates:
		return grid_placement_bundle.templates
	PlacementLogger.error("PlacementSession: grid_placement_bundle is null or grid_placement_bundle.templates is null.")
	return null

## Returns the visual settings from the main settings.
func get_visual_settings() -> PlacementVisualSettings:
	var s := get_settings()
	if s:
		return s.visual
	return null

## Returns the manipulation settings from the main settings.
func get_manipulation_settings() -> ManipulationSettings:
	var s := get_settings()
	if s:
		return s.manipulation
	return null

## Returns the debug settings from the main settings configuration.
func get_debug_settings() -> PlacementDebugSettings:
	var s := get_settings()
	if s and s.debug:
		return s.debug
	PlacementLogger.error("PlacementSession: settings or settings.debug is null.")
	return null

## Returns the runtime checks configuration resource.
func get_runtime_checks() -> PlacementRuntimeChecks:
	if grid_placement_bundle and grid_placement_bundle.settings and grid_placement_bundle.settings.runtime_checks:
		return grid_placement_bundle.settings.runtime_checks
	return null

## Returns the indicator context from the contexts container.
func get_indicator_context() -> IndicatorContext:
	return get_contexts().indicator

#endregion

#region Test seams

## Test seam: set the states directly (bypasses container DI for test isolation).
func set_states(p_states: PlacementStates) -> void:
	states = p_states

#endregion

#region Internal

func _set_selected_terrain_name(p_name: StringName) -> void:
	if selected_terrain_name == p_name:
		return
	selected_terrain_name = p_name
	terrain_selected.emit(p_name)

func _set_selected_entry(p_entry: ScenePlacementEntry) -> void:
	if selected_entry == p_entry:
		return
	selected_entry = p_entry
	entry_selected.emit(p_entry)

func _set_placement_coordinate_mode(p_mode: int) -> void:
	if p_mode != PlacementEnums.PlacementCoordinateMode.GRID and p_mode != PlacementEnums.PlacementCoordinateMode.SMOOTH:
		PlacementLogger.error("PlacementSession: invalid placement_coordinate_mode %d; keeping %d." % [p_mode, placement_coordinate_mode])
		return
	if placement_coordinate_mode == p_mode:
		return
	placement_coordinate_mode = p_mode
	coordinate_mode_changed.emit(p_mode)
	# Clear active preview, targeting state, and live position flag on mode switch.
	if states:
		states.targeting.smooth_world_position = Vector2.ZERO
		states.targeting.has_live_smooth_position = false
		states.targeting.smooth_world_position_3d = Vector3.ZERO
		states.targeting.has_live_smooth_position_3d = false
		states.targeting.target = null

#endregion
