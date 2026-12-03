## Finds a node, such as the player's inventory, under a given root node.
class_name NodeLocator
extends Resource

## How to find the node: by node name, by script file name (for example
## [code]inventory.gd[/code]), or by group.
enum SEARCH_METHOD { NODE_NAME, SCRIPT_NAME_WITH_EXTENSION, IS_IN_GROUP }

## How to find the node.
@export var method: SEARCH_METHOD = SEARCH_METHOD.NODE_NAME

## The node name, script file name, or group to look for.
@export var search_string: String = "<Set me>"

func _init(
	p_search_method: SEARCH_METHOD = SEARCH_METHOD.NODE_NAME,
	p_search_string: String = search_string
):
	method = p_search_method
	search_string = p_search_string


## Locates a container node based on the configured search method.
## Searches the node tree using the specified method and search string.
## Uses pure logic class for composition over inheritance.
## [code]search_root[/code]: [i]Node[/i] - Root node to start the search from[br]
func locate_container(search_root: Node) -> Node:
	if search_root == null:
		return null

	var inventory_container: Node
	var all_nodes : Array[Node] = [search_root]

	# Collect all child nodes for search
	for child in search_root.find_children("", "Node", true, false):
		all_nodes.append(child)

	match method:
		SEARCH_METHOD.NODE_NAME:
			# Use pure logic class for node search
			var found_nodes := NodeSearchLogic.find_nodes_by_name(all_nodes, search_string)
			if not found_nodes.is_empty():
				inventory_container = found_nodes[0]
		SEARCH_METHOD.SCRIPT_NAME_WITH_EXTENSION:
			# Use pure logic class for script search
			var found_nodes := NodeSearchLogic.find_nodes_by_script(all_nodes, search_string)
			if not found_nodes.is_empty():
				inventory_container = found_nodes[0]
		SEARCH_METHOD.IS_IN_GROUP:
			# Use pure logic class for group search
			var found_nodes := NodeSearchLogic.find_nodes_by_group(all_nodes, search_string)
			if not found_nodes.is_empty():
				inventory_container = found_nodes[0]

	return inventory_container
