## Pure logic class for node search operations.
## Contains no state and can be easily tested in isolation.
class_name NodeSearchLogic
extends RefCounted

## Pure function for searching by name
## Expects a typed Array[Node] to ensure callers provide node collections explicitly.
## Returns array of nodes that match the given name
static func find_nodes_by_name(nodes: Array[Node], name: String) -> Array[Node]:
	var results: Array[Node] = []

	for node in nodes:
		if node and node.name == name:
			results.append(node)

	return results

## Pure function for searching by script
## Returns array of nodes that have the given script
static func find_nodes_by_script(nodes: Array, script_name: String) -> Array[Node]:
	if script_name.is_empty():
		return []
	var results: Array[Node] = []

	for node in nodes:
		if not node:
			continue

		var candidate_name := get_script_name(node)
		if candidate_name == script_name:
			results.append(node)

	return results

## Pure function for searching by group membership
## Returns array of nodes that are in the given group
static func find_nodes_by_group(nodes: Array, group_name: String) -> Array[Node]:
	var results: Array[Node] = []

	for node in nodes:
		if node and node.is_in_group(group_name):
			results.append(node)

	return results


## Pure function for getting script name from node
## Returns script filename or empty string if no script
static func get_script_name(node: Node) -> String:
	if not node:
		return ""
	var script := node.get_script()
	if not script:
		return ""
	var script_path: String = script.resource_path
	if script_path and not script_path.is_empty():
		return script_path.get_file()
	# Fallback: derive synthetic name from node when script is an in-memory (unsaved) script
	if node.name and not String(node.name).is_empty():
		return "%s.gd" % node.name
	return ""
