## Converts automatically generated node names into shorter display labels,
## using the project's configured node-name separator.
class_name PlacementString

## Enum for separator types used in string utilities
enum SeparatorType {
	NONE = 0,
	SPACE = 1,
	UNDERSCORE = 2,
	DASH = 3
}

## Converts a Node.name to a human readable display_name string.
## Stops processing when it encounters the project's naming separator.[br][br]
## [code]p_node_name[/code]: [i]String[/i] - The node name to convert to readable format
static func convert_name_to_readable(p_node_name: String) -> String:
	var num_seperator := ProjectSettings.get_setting("editor/naming/node_name_num_separator")
	var separator_string := PlacementString._get_separator_string(num_seperator)
	var display_name: String = ""

	for char in p_node_name:
		if char == separator_string:
			break # End because it hit the separator

		if char >= "A" && char <= "Z" && not display_name.is_empty():
			display_name += " "

		display_name += char

	return display_name


## Gets the separator string for the given enum value.[br][br]
## [code]p_seperator_enum[/code]: [i]int[/i] - The separator enum value from project settings
static func _get_separator_string(p_seperator_enum: int) -> String:
	match p_seperator_enum:
		0: # None
			return ""
		1: # Space
			return " "
		2: # Underscore
			return "_"
		3: # Dash
			return "-"
		_:
			PlacementLogger.error("Nonexistent enum Node Number Separator %d" % p_seperator_enum)
			return ""
