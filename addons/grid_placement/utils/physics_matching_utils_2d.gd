## Utilities for Getting Collision Shapes, Objects, and Polygons for Collision Tasks
class_name PhysicsMatchingUtils2D




# Get the names of each physics layer in the given layers array
static func get_physics_layer_names(p_layers : Array[int]) -> Array[String]:
	var layer_names : Array[String] = []

	for layer in p_layers:
		var layer_key := "layer_names/2d_physics/layer_" + str(layer)
		var layer_name: String = ProjectSettings.get_setting(layer_key, "")

		# Use layer number as fallback if no name is set
		if layer_name.is_empty():
			layer_name = "Layer " + str(layer)

		layer_names.append(layer_name)

	return layer_names

## Gets the layer numbers that are active in a given mask value.[br][br]
## [code]p_bitmask[/code]: [i]int[/i] - Physics layer bitmask to extract layer numbers from
static func get_layers_from_bitmask(p_bitmask : int) -> Array[int]:
	var mask_layers : Array[int] = []

	for power in range(32):
		var mask_value := 1 << power
		if (p_bitmask & mask_value) != 0:
			mask_layers.append(power)

	return mask_layers

## Gets the active layer names from a given physics mask int.[br][br]
## [code]p_bitmask[/code]: [i]int[/i] - Physics layer bitmask to get layer names for
static func get_physics_layer_names_from_mask(p_bitmask : int) -> Array[String]:
	var mask_layers := get_layers_from_bitmask(p_bitmask)
	var layer_names := get_physics_layer_names(mask_layers)
	return layer_names

## Checks if a collision object has any active physics layers that match a given bitmask.[br][br]
## [code]col_obj[/code]: [i]CollisionObject2D[/i] - Collision object to check layers for[br]
## [code]p_check_mask[/code]: [i]int[/i] - Physics layer bitmask to match against
static func object_has_matching_layer(col_obj : CollisionObject2D, p_check_mask : int) -> bool:
	return (col_obj.collision_layer & p_check_mask) != 0
