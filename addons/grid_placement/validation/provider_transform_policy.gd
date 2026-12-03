## Internal product contract for map-provider transforms.
##
## 6.0 guarantees arbitrary translation for TileMapLayer/GridMap providers.
## Provider rotation or scale is deliberately rejected until every collision,
## indicator, EDGE/FACE, manipulation, and restore projection is proven against
## the same transformed basis. This is safer than silently accepting transforms
## that only some subsystems currently handle correctly.
extends RefCounted

const ISSUE_2D := "Unsupported TileMapLayer transform: Grid Placement 6.0 supports provider translation, but provider rotation/scale is not yet certified. Reset the TileMapLayer (and transformed ancestors) to identity rotation/scale."
const ISSUE_3D := "Unsupported GridMap transform: Grid Placement 6.0 supports provider translation, but provider rotation/scale is not yet certified. Reset the GridMap (and transformed ancestors) to identity rotation/scale."


static func issue_for_2d(p_map: TileMapLayer) -> String:
	if p_map == null:
		return ""
	return "" if _basis_2d_is_identity(p_map.global_transform) else ISSUE_2D


static func issue_for_3d(p_map: GridMap) -> String:
	if p_map == null:
		return ""
	return "" if p_map.global_transform.basis.is_equal_approx(Basis.IDENTITY) else ISSUE_3D


static func is_supported_2d(p_map: TileMapLayer) -> bool:
	return issue_for_2d(p_map).is_empty()


static func is_supported_3d(p_map: GridMap) -> bool:
	return issue_for_3d(p_map).is_empty()


static func _basis_2d_is_identity(p_transform: Transform2D) -> bool:
	return p_transform.x.is_equal_approx(Vector2.RIGHT) \
		and p_transform.y.is_equal_approx(Vector2.DOWN)
