## What the [PlacementActionLog] shows and how its messages read.
class_name ActionLogSettings
extends PlacementResource

@export_group("Message Log Settings")
## Master show/hide for the action log. On by default (always on).
@export var show_action_log: bool = true
## Optional message shown when the log starts.
@export_multiline var on_ready_message: String = ""

## Bullet shown before each listed reason.
@export var bullet_style: String = "•"

## Color of failure messages.
@export var failed_color: Color = Color(1, 0.478, 0.42)
## Color of success messages.
@export var success_color: Color = Color(0.373, 0.831, 0.541)

@export_group("Validation Results")
## Shows the overall result message for each check.
@export var show_validation_message: bool = false

## Lists the reasons a build failed.
@export var print_failed_reasons: bool = true

## Most reasons listed for one action. Past this, the log adds
## [member more_reasons_message]. 0 lists them all.
@export var max_failure_reasons: int = 5

## Line shown when reasons are cut off by [member max_failure_reasons].
## [code]%d[/code] is replaced with the number not shown.
@export var more_reasons_message: String = "... and %d more"

## Logs each placement during a drag build. Can produce a lot of messages.
@export var print_on_drag_build: bool = false

## Lists each rule's success message when a build succeeds, such as
## "Clear to build".
@export var print_success_reasons: bool = false

@export_group("Action Messages")
## Logs a message when an object is demolished.
@export var show_demolish: bool = true

## Logs a message when a move starts.
@export var show_move_started: bool = false

## Logs a message when a move is placed or canceled.
@export var show_move_finished: bool = true

## Logs a message when a rotate or flip finishes, is canceled, or fails.
## Moves and demolishes use [member show_move_finished] and
## [member show_demolish].
@export var show_manipulation_finished: bool = true

## Logs a message when a build or terrain paint succeeds.
@export var show_build_finished: bool = true

## Logs a message when a build or terrain paint fails. Turning this off also
## hides the failure reasons.
@export var show_build_failed: bool = true

## Logs a message when the mode changes.
@export var show_mode_changes: bool = false

## Mode change message. [code]%s[/code] is replaced with the mode name.
@export var mode_change_message: String = "Mode changed to: %s"

## Build message. [code]%s[/code] is replaced with the object name.
@export var built_message: String = "Built %s."

## Failed build message. [code]%s[/code] is replaced with the object name.
@export var fail_build_message: String = "Unable to build a %s."

