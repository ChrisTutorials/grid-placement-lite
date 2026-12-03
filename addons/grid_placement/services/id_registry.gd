## Central, type-safe registry of declared ids (6.0.0).

## Replaces per-service allowlists ("lean whitelists") with a single static
## service that catches "wodo"-vs-"wood" typos at LOAD time rather than at
## the silent-miss point of use. Loaders (placement_catalog, terrain_palette,
## settings) call [method register] during their `_init` / load path; spend
## rules call [method assert_known] / [method is_known] before removing ids
## from a provider.

## Domain-namespace surface: every id is registered against a domain constant
## ([constant DOMAIN_RESOURCES], [constant DOMAIN_TERRAIN]). This lets
## `wodo` collide against `wood` inside the same resources table while
## keeping spend ids clearly distinct from terrain names.

## Scene-free. RefCounted-extension is only nominal (GDScript requires it for
## [code]class_name[/code]) — usage is fully static. No teardown wiring
## needed; [method clear_all] is available for test cleanup.

class_name IdRegistry
extends RefCounted

# -- Domain constants (namespaces inside the registry) ------------------

## Object/scene/spend-rule id domain.
const DOMAIN_RESOURCES: StringName = &"resources"

## Terrain name domain (from TileSet / [TerrainPalette]).
const DOMAIN_TERRAIN: StringName = &"terrain"

# -- Internal table -----------------------------------------------------

## Outer key is the domain. Inner value is [code]Dictionary[StringName, Variant][/code]
## storing the registered id and any data the caller chose to attach.
static var _table: Dictionary = {}

# -- Public API ---------------------------------------------------------

## Register [param p_id] under [param p_domain]. When [param p_data] is null a
## bare id-only registration is recorded; callers can later fetch the data via
## [method get_data]. Returns true when newly registered; false when an id
## was already present (re-registration is allowed and overwrites the data).
static func register(p_domain: StringName, p_id: StringName, p_data: Variant = null) -> bool:
	if p_domain.is_empty():
		PlacementLogger.error("IdRegistry.register: empty domain rejected.")
		return false
	if p_id.is_empty():
		PlacementLogger.error("IdRegistry.register: empty id rejected under domain '%s'." % [p_domain])
		return false
	if not _table.has(p_domain):
		_table[p_domain] = {}
	var domain_dict: Dictionary = _table[p_domain]
	var was_new: bool = not domain_dict.has(p_id)
	domain_dict[p_id] = p_data
	return was_new

## Returns true when [param p_id] is registered under [param p_domain].
static func is_known(p_domain: StringName, p_id: StringName) -> bool:
	if not _table.has(p_domain):
		return false
	return (_table[p_domain] as Dictionary).has(p_id)

## Emits a [code]push_error[/code] naming the offending id and domain when
## [param p_id] is unknown. Returns true when the id is known so callers can
## use [code]if not IdRegistry.assert_known(...): return[/code] patterns.
static func assert_known(p_domain: StringName, p_id: StringName) -> bool:
	if is_known(p_domain, p_id):
		return true
	PlacementLogger.error("IdRegistry guard: unknown id '%s' in domain '%s'. Load-time registration is required; check placement_catalog, terrain_palette, or settings." % [p_id, p_domain])
	return false

## Returns whatever data the caller attached via [method register], or null
## when the id is unknown.
static func get_data(p_domain: StringName, p_id: StringName) -> Variant:
	if not is_known(p_domain, p_id):
		return null
	return (_table[p_domain] as Dictionary)[p_id]

## Removes every registered id. Test-only convenience.
static func clear_all() -> void:
	_table.clear()
