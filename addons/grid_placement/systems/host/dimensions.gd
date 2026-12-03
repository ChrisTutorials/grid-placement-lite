## Grid dimension mode: 2D vs 3D.
##
## This is the canonical type-safe representation for the host's `dimensions`
## configuration. Existing call sites can continue to use the enum members, and
## compatible aliases below preserve older `Dimensions.DIMENSIONS_*` calls.
class_name Dimensions
extends RefCounted

enum Mode {
	DIMENSIONS_2D,
	DIMENSIONS_3D,
}

## Compatibility alias: preserves old `Dimensions.DIMENSIONS_2D` usage.
const DIMENSIONS_2D = Mode.DIMENSIONS_2D

## Compatibility alias: preserves old `Dimensions.DIMENSIONS_3D` usage.
const DIMENSIONS_3D = Mode.DIMENSIONS_3D
