## Host scene-consumer binding: binds authored consumers (UI, previews,
## targeting helpers) under a scene root through their typed contract hooks,
## and watches for late-arriving consumers (placed objects, runtime-built UI,
## loaded levels) so they receive their dependencies too.
##
## Extracted from GridPlacementHost to keep the host under its architecture
## ceiling. Owns the bind-once and subtree-watch bookkeeping; the host keeps
## only its public bind/watch entry points (same seam as
## HostManipulationDispatch).
extends RefCounted

var _host: GridPlacementHost

## Watched roots for late-arriving consumers: root instance id -> { callable,
## session_id }. Watches are session-scoped and released with the session.
var _watched_roots: Dictionary = {}
## Bound consumer ids per session: session instance id -> { node instance id: true }.
## A watch + explicit bind never runs a consumer twice, and a node bound to one
## session is never silently treated as bound for another.
var _bound_consumers: Dictionary = {}
## Owning session per bound node: node instance id -> session instance id.
## A consumer belongs to one session. Without this, a second player's scene
## watch claims the first player's indicator node the moment it enters the
## shared scope, and the last bind wins.
var _claimed_consumers: Dictionary = {}


func _init(p_host: GridPlacementHost) -> void:
	_host = p_host


## Binds every consumer under [param p_root] through its typed contract hooks.
func bind_consumers(p_root: Node, p_session: PlacementSession) -> void:
	_bind_recursive(p_root, p_session)


## Reserves [param p_node] for [param p_session] before it enters the tree, so
## another session's scene watch cannot bind it first. The caller resolves it.
func claim_consumer(p_node: Node, p_session: PlacementSession) -> void:
	if p_node == null or p_session == null:
		return
	_claimed_consumers[p_node.get_instance_id()] = p_session.get_instance_id()


## Keeps binding consumers that enter [param p_root] later.
func watch_consumers(p_root: Node, p_session: PlacementSession) -> void:
	_watch_subtree(p_root, p_session)


## Releases the consumer bindings and scene watches owned by [param p_session]
## so nothing it bound keeps resolving dependencies after it unregisters, and a
## later session never inherits the bind-once bookkeeping.
func release_session(p_session: PlacementSession) -> void:
	if p_session == null:
		return
	var session_key := p_session.get_instance_id()
	_bound_consumers.erase(session_key)
	for node_id: int in _claimed_consumers.keys():
		if int(_claimed_consumers[node_id]) == session_key:
			_claimed_consumers.erase(node_id)
	for key: int in _watched_roots.keys():
		var entry: Dictionary = _watched_roots[key]
		if int(entry.get("session_id", 0)) != session_key:
			continue
		var watched := instance_from_id(key)
		var callable: Callable = entry.get("callable")
		if watched != null and callable.is_valid() and watched.child_entered_tree.is_connected(callable):
			watched.child_entered_tree.disconnect(callable)
		_watched_roots.erase(key)


## Disconnects every subtree watch and clears all bind-once bookkeeping.
## Called from host disposal before the node is freed.
func dispose() -> void:
	for key: int in _watched_roots:
		var watched := instance_from_id(key)
		var entry: Dictionary = _watched_roots[key]
		var callable: Callable = entry.get("callable")
		if watched != null and callable.is_valid() and watched.child_entered_tree.is_connected(callable):
			watched.child_entered_tree.disconnect(callable)
	_watched_roots.clear()
	_bound_consumers.clear()
	_claimed_consumers.clear()


## Watches every node in the subtree so any depth of late-arriving consumer
## (placed objects under World/PlacedObjects, runtime UI, loaded levels) binds.
func _watch_subtree(p_node: Node, p_session: PlacementSession) -> void:
	var key := p_node.get_instance_id()
	if _watched_roots.has(key):
		return
	var callable := _on_subtree_entered.bind(p_session)
	_watched_roots[key] = {
		"callable": callable,
		"session_id": p_session.get_instance_id(),
	}
	p_node.child_entered_tree.connect(callable)
	for child in p_node.get_children():
		_watch_subtree(child, p_session)


func _on_subtree_entered(p_node: Node, p_session: PlacementSession) -> void:
	if p_node == _host or p_node is GridPositioner2D or p_node is GridPositioner3D:
		return
	_bind_recursive(p_node, p_session)
	_watch_subtree(p_node, p_session)


func _bind_recursive(p_node: Node, p_session: PlacementSession) -> void:
	if p_node != _host and not (p_node is GridPositioner2D or p_node is GridPositioner3D):
		var session_key := p_session.get_instance_id()
		var node_key := p_node.get_instance_id()
		# Claimed by another session: this player's watch must not take it.
		if _claimed_consumers.has(node_key) and int(_claimed_consumers[node_key]) != session_key:
			return
		var bound: Dictionary = _bound_consumers.get(session_key, {})
		if not bound.has(node_key):
			bound[node_key] = true
			_bound_consumers[session_key] = bound
			_claimed_consumers[node_key] = session_key
			_bind_typed_consumer(p_node, p_session)
	for child in p_node.get_children():
		_bind_recursive(child, p_session)


## Dispatches one scene node through its typed contract family. Every family
## declares the same resolve_placement_dependencies / resolve_placement_runtime
## pair, so a hook rename is a parse error rather than a silently skipped bind.
## New consumer families extend this match, never the host.
func _bind_typed_consumer(p_node: Node, p_session: PlacementSession) -> void:
	if p_node is PlacementControl:
		p_node.resolve_placement_dependencies(p_session)
		p_node.resolve_placement_runtime(_host, p_session)
	elif p_node is PlacementButton:
		p_node.resolve_placement_dependencies(p_session)
		p_node.resolve_placement_runtime(_host, p_session)
	elif p_node is PlacementNode2D:
		p_node.resolve_placement_dependencies(p_session)
		p_node.resolve_placement_runtime(_host, p_session)
	elif p_node is PlacementNode3D:
		p_node.resolve_placement_dependencies(p_session)
		p_node.resolve_placement_runtime(_host, p_session)
	elif p_node is PlacementSystemsComponent:
		p_node.resolve_placement_dependencies(p_session)
		p_node.resolve_placement_runtime(_host, p_session)
	elif p_node is PlacementCachedShapeCast2D:
		p_node.resolve_placement_dependencies(p_session)
		p_node.resolve_placement_runtime(_host, p_session)
