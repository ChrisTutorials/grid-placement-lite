## Centralized logging for the Grid Placement plugin.
##
## Prefer the static singleton API; it needs no null checks:
## [codeblock]
## PlacementLogger.initialize(debug_settings)   # once at plugin init
## PlacementLogger.push_scope(custom_logger)    # optional scoped override
## PlacementLogger.pop_scope()
##
## PlacementLogger.debug("msg")
## PlacementLogger.warn("msg")
## PlacementLogger.event(PlacementLogger.LogLevel.ERROR, "placement_rejected", {"reason": "..."})
## [/codeblock]
##
## The first [method initialize] call creates the production root; later calls
## reuse it while it is alive. Use [method set_instance] to replace that root.
## For bounded overrides (one test, one sub-region), use [method push_scope] /
## [method pop_scope]. Tests push a muted or spy logger in before_test and pop
## it in after_test. The instance API ([code]logger.log_debug("msg")[/code])
## remains for compatibility.
##
## [method event] emits one machine-readable line per operation:
## [code]GP|<LEVEL>|<kind>|attempt_id=...|reason=...[/code]. Every key/value
## pair is separated by a pipe, so a console log can be grepped or parsed
## without a custom reader. [method push_context] / [method pop_context] add
## the correlation fields (attempt id, world id, session id) to every line
## emitted inside the scope.
class_name PlacementLogger
extends RefCounted

## The prefix that marks a structured event line.
const EVENT_PREFIX: String = "GP"

## Level names used in the structured event line.
const LEVEL_NAMES: Array[String] = ["NONE", "ERROR", "WARNING", "INFO", "DEBUG", "VERBOSE", "TRACE"]

#region Static Composition Root

## Production logger set by [method initialize]. Scoped test overrides pushed
## via [method push_scope] keep precedence even if [method initialize] runs again.
static var _production_root_ref: WeakRef = null

## Strong references that keep WeakRef-based loggers alive when callers
## discard [method initialize]'s return value. Cleared by [method clear_instance].
static var _held_loggers: Array[PlacementLogger] = []

## Scoped overrides; these win over the production root. Only [method push_scope]
## and [method pop_scope] touch this stack.
static var _scope_stack: Array[WeakRef] = []

## Correlation fields for the lines emitted inside the scope. Only
## [method push_context] and [method pop_context] touch this stack.
static var _context_stack: Array[Dictionary] = []

## Pushes [param p_fields] as the correlation scope. Every line emitted while
## the scope is open carries these fields, so the log lines of one operation
## can be joined to the operation's attempt id.
##
## Nested scopes merge: the innermost value of a key wins.
static func push_context(p_fields: Dictionary) -> void:
	_context_stack.append(p_fields.duplicate(true))

## Pops the most recent correlation scope. No-op when the stack is empty.
static func pop_context() -> void:
	if not _context_stack.is_empty():
		_context_stack.pop_back()

## The merged correlation fields of the active scopes. Empty when no scope is
## open.
static func correlation() -> Dictionary:
	var merged: Dictionary = {}
	for scope: Dictionary in _context_stack:
		for key: Variant in scope.keys():
			merged[str(key)] = scope[key]
	return merged

## Clears every correlation scope. Used by tests that need a clean slate.
static func clear_context() -> void:
	_context_stack.clear()

## The correlation fields rendered for a log line's context, or an empty
## string when no scope is open.
static func correlation_suffix() -> String:
	var fields := correlation()
	if fields.is_empty():
		return ""
	var parts: PackedStringArray = PackedStringArray()
	for key: String in fields.keys():
		parts.append("%s=%s" % [key, str(fields[key])])
	return " [%s]" % "|".join(parts)

## Pushes [param p_logger] as a scoped override. Wrap work with [method push_scope]
## and [method pop_scope] to substitute a muted or spy logger.
##
## Does not touch the production root.
static func push_scope(p_logger: PlacementLogger) -> void:
	if p_logger == null:
		return
	_scope_stack.append(weakref(p_logger))

## Pops the most recent scope; no-op when empty. Does not affect the production root.
static func pop_scope() -> void:
	if _scope_stack.is_empty():
		return
	_scope_stack.pop_back()

## Registers a plugin-wide logger (backward-compat seam). Replaces the
## production root but leaves the scope stack alone, so test scopes stay
## authoritative.
##
## [codeblock]
## PlacementLogger.set_instance(logger)  # in resolve_placement_dependencies
## [/codeblock]
##
## Tests should use [code]push_scope(spy)[/code] + [code]pop_scope()[/code] for
## symmetric cleanup.
static func set_instance(p_logger: PlacementLogger) -> void:

	# Drop the prior root's strong ref so `_held_loggers` tracks `_production_root_ref`.

	if _production_root_ref != null and _production_root_ref.get_ref() != null:
		_held_loggers.erase(_production_root_ref.get_ref())
	if p_logger:
		_held_loggers.append(p_logger)
		_production_root_ref = weakref(p_logger)
	else:
		_production_root_ref = null

## Clears the production root and scope stack. Normal shutdown does not need
## this; weak references are collected automatically.
static func clear_instance() -> void:
	_production_root_ref = null
	_scope_stack.clear()
	_held_loggers.clear()

## Effective logger: first live scoped override (test scopes win), else the
## production root, else null. Pops stale weakrefs while walking the stack.
static func _resolve_instance() -> PlacementLogger:
	while not _scope_stack.is_empty():
		var ref: WeakRef = _scope_stack.back()
		var obj := ref.get_ref() if ref else null
		if obj != null:
			return obj
		_scope_stack.pop_back()
	if _production_root_ref != null:
		return _production_root_ref.get_ref()
	return null

#endregion

## Production bootstrap: builds a logger with [param p_debug_settings], sets it
## as the production root, and returns it. A scoped test override still wins
## precedence. Null settings fall back to ERROR level. This is the only
## construction path in production code.
static func initialize(p_debug_settings: PlacementDebugSettings) -> PlacementLogger:
	# First session wins: a later session must not silently replace the
	# shared production sink/policy (see issue #1718). Reuse the existing
	# root when one is alive.
	if _production_root_ref != null and _production_root_ref.get_ref() != null:
		return _production_root_ref.get_ref() as PlacementLogger
	var settings := p_debug_settings if p_debug_settings else _create_fallback_debug_settings()
	var logger := PlacementLogger.new(settings)

	_held_loggers.append(logger)
	_production_root_ref = weakref(logger)
	return logger

## Fallback settings at ERROR level.
static func _create_fallback_debug_settings() -> PlacementDebugSettings:
	var ds := PlacementDebugSettings.new()
	ds.level = PlacementDebugSettings.LogLevel.ERROR
	return ds

# Default throttle interval for verbose logs (ms).

## Shorthand level alias for callsites.
const LogLevel = PlacementDebugSettings.LogLevel

#region Static Emit API

## Emits at DEBUG when a configured logger enables that level.
static func debug(p_message: String) -> void:
	var logger := _resolve_instance()
	if logger and logger.is_debug_enabled():
		logger.log_debug(p_message)

## Emits at TRACE when a configured logger enables that level.
static func trace(p_message: String) -> void:
	var logger := _resolve_instance()
	if logger and logger.is_trace_enabled():
		logger.log_trace(p_message)

## Hot-path level query: callers can skip building strings that trace would
## discard. Named distinctly from the instance-level [code]is_trace_enabled[/code]
## (GDScript forbids a static sharing an instance method's name).
static func trace_output_enabled() -> bool:
	var logger := _resolve_instance()
	return logger != null and logger.is_trace_enabled()

## Emits at INFO when a configured logger enables that level.
static func info(p_message: String) -> void:
	var logger := _resolve_instance()
	if logger and logger.is_level_enabled(LogLevel.INFO):
		logger.log_info(p_message)

## Emits at WARNING, or uses Godot's warning output when no logger is configured.
static func warn(p_message: String) -> void:
	var logger := _resolve_instance()
	if logger:
		logger.log_warning(p_message)
	else:
		push_warning(p_message)

## Emits at ERROR, or uses Godot's error output when no logger is configured.
static func error(p_message: String) -> void:
	var logger := _resolve_instance()
	if logger:
		logger.log_error(p_message)
	else:
		push_error(p_message)

## Emits at VERBOSE when a configured logger enables that level.
static func verbose(p_message: String) -> void:
	var logger := _resolve_instance()
	if logger and logger.is_verbose_enabled():
		logger.log_verbose(p_message)

## Emits one structured event line.
##
## The line reads
## [code]GP|<LEVEL>|<kind>|attempt_id=...|reason=...[/code]: one pipe-separated
## field per value, so a console log can be grepped or parsed without a custom
## reader. The correlation fields of the active [method push_context] scope are
## merged in, and the explicit [param p_fields] win over them.
static func event(p_level: LogLevel, p_kind: StringName, p_fields: Dictionary = {}) -> void:
	var logger := _resolve_instance()
	if logger == null or not logger.is_level_enabled(p_level):
		return
	logger.log_event(p_level, p_kind, p_fields)

#endregion

# Active debug settings.
var _debug := PlacementDebugSettings.new()
var _log_sink: Callable

## Sends enabled messages to [param p_sink] instead of the Godot console.
## The callable receives [code](level, context, message)[/code].
func set_log_sink(p_sink: Callable) -> void:
	_log_sink = p_sink

## Context string derived from the call stack.
func _get_context_from_stack() -> String:
	var stack := get_stack()

	# Empty stacks are common in tests.
	if stack.size() == 0:

		if _is_likely_test_environment():
			return "test_environment"
		return "empty_stack"

	if stack.size() < 2:
		return "insufficient_stack"

	# First caller outside this logger; index 1 skips this function.
	for i in range(1, stack.size()):
		var caller: Dictionary = stack[i]
		var source: String = caller.get("source", "")
		if source.is_empty():
			continue

		if source.ends_with("/placement_logger.gd") or source.ends_with("\\placement_logger.gd") or source.ends_with("/gb_logger.gd") or source.ends_with("\\gb_logger.gd"):
			continue

		var function: String = caller.get("function", "")
		var line: int = caller.get("line", 0)
		var file_name: String = source.get_file()
		if file_name.ends_with(".gd"):
			file_name = file_name.replace(".gd", "")
		return "%s:%s:%d" % [file_name, function, line]

	# Fall back to the last frame.
	if stack.size() > 0:
		var caller: Dictionary = stack[stack.size() - 1]
		var source: String = caller.get("source", "")
		var function: String = caller.get("function", "")
		var line: int = caller.get("line", 0)
		if not source.is_empty():
			var file_name: String = source.get_file()
			if file_name.ends_with(".gd"):
				file_name = file_name.replace(".gd", "")
			return "%s:%s:%d" % [file_name, function, line]

	# Fallback: stack size.
	return "unknown_stack_%d" % stack.size()

## True when a custom log sink is installed. Only that signal is reliable:
## GdUnit's suite is a GDScript class_name, invisible to ClassDB.class_exists().
func _is_likely_test_environment() -> bool:
	return _log_sink.is_valid()

## Dispatches a log for `level`; `p_message` may be a String or Callable provider.
func log_at(level: LogLevel, p_message: Variant) -> void:
	if not is_level_enabled(level):
		return
	var context: String = _get_context_from_stack() + PlacementLogger.correlation_suffix()
	var msg: String = _materialize_message(p_message)
	_emit_log(level, context, msg)

## Emits one structured event line. See [method PlacementLogger.event].
func log_event(p_level: LogLevel, p_kind: StringName, p_fields: Dictionary = {}) -> void:
	if not is_level_enabled(p_level):
		return
	var merged: Dictionary = PlacementLogger.correlation()
	for key: Variant in p_fields.keys():
		merged[str(key)] = p_fields[key]
	var context: String = _get_context_from_stack()
	var parts: PackedStringArray = PackedStringArray()
	for key: String in merged.keys():
		parts.append("%s=%s" % [key, str(merged[key])])
	var level_name: String = LEVEL_NAMES[p_level] if p_level >= 0 and p_level < LEVEL_NAMES.size() else str(p_level)
	var msg := "%s|%s|%s|%s" % [EVENT_PREFIX, level_name, String(p_kind), "|".join(parts)]
	_emit_log(p_level, context, msg)

## Validation issues; empty when debug settings are injected.
func get_runtime_issues() -> Array[String]:
	var issues: Array[String] = []
	if _debug == null:
		issues.append("PlacementLogger is missing debug settings (PlacementDebugSettings not injected)")
	return issues

## Assigns debug settings from the composition container.
func resolve_placement_dependencies(p_config: PlacementSession) -> bool:
	if p_config:
		_debug = p_config.get_debug_settings()
		return true
	return false

func _init(p_debug_settings : PlacementDebugSettings) -> void:
	if p_debug_settings:
		_debug = p_debug_settings

## True when `level` is enabled.
func is_level_enabled(level: LogLevel) -> bool:
	return _debug != null and _debug.level >= level

## True when debug logging is enabled.
func is_debug_enabled() -> bool:
	return is_level_enabled(LogLevel.DEBUG)

## True when verbose logging is enabled.
func is_verbose_enabled() -> bool:
	return is_level_enabled(LogLevel.VERBOSE)

## True when trace logging is enabled.
func is_trace_enabled() -> bool:
	return is_level_enabled(LogLevel.TRACE)

## Materializes a String or lazily-invoked Callable message.
func _materialize_message(p_provider: Variant) -> String:

	# Invoke Callables lazily; convert other values to String.
	if p_provider == null:
		return ""
	if typeof(p_provider) == TYPE_CALLABLE:
		var c: Callable = p_provider
		if not c.is_valid():
			return ""
		var result := c.call()
		return str(result)
	return str(p_provider)

## Emits to the custom sink when installed, else the console.
func _emit_log(level: int, context: String, message: String) -> void:
	if _log_sink.is_valid():
		_log_sink.call(level, context, message)
		return

	var msg_formatted: String = "[%s] %s" % [context, message]
	match level:
		LogLevel.ERROR:
			push_error(msg_formatted)
		LogLevel.WARNING:
			push_warning(msg_formatted)
		LogLevel.INFO:
			print(msg_formatted)
		LogLevel.DEBUG:
			print(msg_formatted)
		LogLevel.VERBOSE:
			print(msg_formatted)
		LogLevel.TRACE:
			print(msg_formatted)

## Logs an issue at WARNING level.
func log_warning(p_issue: String) -> void:
	log_at(LogLevel.WARNING, p_issue)

## Logs at INFO level.
func log_info(p_message: String) -> void:
	log_at(LogLevel.INFO, p_message)

## Logs an error message.
func log_error(p_issue: String) -> void:
	log_at(LogLevel.ERROR, p_issue)

## Logs a verbose message.
func log_verbose(p_message: String) -> void:
	log_at(LogLevel.VERBOSE, p_message)

## Logs a trace-level message.
func log_trace(p_message: String) -> void:
	log_at(LogLevel.TRACE, p_message)

## Logs a message at DEBUG level.
func log_debug(p_message: String) -> void:
	log_at(LogLevel.DEBUG, p_message)

## Returns the active [PlacementDebugSettings].
func get_debug_settings() -> PlacementDebugSettings:
	return _debug if _debug else null

