## A placement issue pairing an internal service tag with a player-facing message.
##
## Upstream callers set [member service] to the component that emitted the issue
## (e.g. [code]&"SmoothPlacementService"[/code]) and [member message] to the
## player-facing text (e.g. [code]"That spot is already taken."[/code]). The
## presentation layer shows only [member message]; [member service] is for logs
## and telemetry. Keeping them apart means players never see internal names.
class_name PlacementIssue
extends RefCounted

## Internal service that emitted the issue (e.g. [code]&"SmoothPlacementService"[/code]).
var service: StringName = &""

## The plugin attempt id of the operation that produced this issue. Stamped
## when the report is published, so a free-text issue can be joined to the
## typed [PlacementLifecycleResult] that carries the same id.
var attempt_id: StringName = &""

## Player-facing message. This is what the UI shows.
var message: String = ""

func _init(p_message: String = &"", p_service: StringName = &"") -> void:
	message = p_message
	service = p_service
