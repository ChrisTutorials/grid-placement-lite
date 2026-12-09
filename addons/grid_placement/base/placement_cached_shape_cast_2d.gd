## Base ShapeCast2D providing thread-safe, immediate collision caching.
##
## Under threaded physics (physics/2d/run_on_separate_thread=true), calling Godot's built-in
## collision methods outside _physics_process can cause thread safety issues or return stale data.
## This base class manages a thread-safe cache populated safely during the physics process frame.
@icon("res://addons/grid_placement/systems/grid_targeting/grid_targeter/grid_targeter_1.png")
class_name PlacementCachedShapeCast2D
extends ShapeCast2D

## Override to receive injected dependencies from the session.
func resolve_placement_dependencies(p_container : PlacementSession) -> void:
	PlacementLogger.warn("Abstract function. Implement in inheriting script.")

## Binds this shape cast to one explicit host/session pair. No-op by default.
func resolve_placement_runtime(p_host: GridPlacementHost, p_session: PlacementSession) -> void:
	pass

## Caching for threaded physics support
var _cached_is_colliding: bool = false
var _cached_colliders: Array[Node] = []

var cached_is_colliding: bool:
	get:
		_check_and_refresh_cache_if_stale()
		return _cached_is_colliding
	set(value):
		_cached_is_colliding = value

var cached_colliders: Array[Node]:
	get:
		_check_and_refresh_cache_if_stale()
		return _cached_colliders
	set(value):
		_cached_colliders = value

## Read-only view of the last cached colliders. Unlike [member cached_colliders]
## this never refreshes the cache, so a reader that reports the cache cannot
## change it: telemetry and failure evidence describe the hover the player saw,
## not the one a fresh cast would find now.
var cached_colliders_snapshot: Array[Node]:
	get:
		return _cached_colliders

var _in_physics_process: bool = false
## Physics frame at which the collision cache was last updated.
## Used to detect stale cache reads when threaded physics is enabled without a
## render-thread callback that only increments an age counter.
var _last_cache_physics_frame: int = -1
## Whether the collision cache has been populated at least once by _physics_process.
## Fresh indicators have cold cache and should not trust cached_is_colliding=false.
var _cache_populated: bool = false
## Tracks the global transform at which the collision cache was last updated.
var cached_global_transform: Transform2D = Transform2D()


## Typed accessor for services/rules that need threaded-physics cache decisions.
func is_in_physics_process() -> bool:
	return _in_physics_process

## Override force_shapecast_update to capture cached collision values in safe environments.
## With physics/2d/run_on_separate_thread=true, we restrict updates to _physics_process
## or general physics frame execution to avoid thread-safety violations.
## Outside those, we fall back to the last cached state.
##
## A statically typed call to this name binds the engine's method and never
## reaches this script (#1858) -- that is why every caller inside the plugin
## goes through [method call], the only dispatch that lands here.
func force_shapecast_update() -> void:
	if ProjectSettings.get_setting("physics/2d/run_on_separate_thread", false):
		if not _in_physics_process and not Engine.is_in_physics_frame():
			return
	super.force_shapecast_update()
	_update_collision_cache()

## Safely updates the cached collision state from the current ShapeCast2D state.
func _update_collision_cache() -> void:
	var count := get_collision_count()
	_cached_is_colliding = count > 0
	_cached_colliders.clear()
	for idx in range(count):
		var col := get_collider(idx)
		if col:
			_cached_colliders.append(col)
	_cache_populated = true
	cached_global_transform = global_transform
	_last_cache_physics_frame = Engine.get_physics_frames()


## Returns the number of physics frames since the collision cache was updated.
func get_cache_age_frames() -> int:
	if not _cache_populated or _last_cache_physics_frame < 0:
		return 0
	return maxi(0, Engine.get_physics_frames() - _last_cache_physics_frame)

## Checks if the current cache is stale based on position/rotation changes since last update.
func is_cache_stale() -> bool:
	if not _cache_populated:
		return true
	return global_transform != cached_global_transform

## Whether the cache holds a collision read at all. A cast that has never run
## its own physics update reports stale and empty; callers that would otherwise
## read that as "sees nothing" can fall back to the live cast instead.
func is_cache_populated() -> bool:
	return _cache_populated


## Transparently checks if the cache is stale and triggers an update if in a safe physics tick context.
func _check_and_refresh_cache_if_stale() -> void:
	if is_cache_stale():
		if Engine.is_in_physics_frame():
			call(&"force_shapecast_update")

func _physics_process(_delta: float) -> void:
	_in_physics_process = true
	call(&"force_shapecast_update")
	_physics_process_update()
	_in_physics_process = false

## Abstract method to be overridden by child classes for their frame update logic.
func _physics_process_update() -> void:
	pass
