## The single-click placement for a 3D object entry, chosen by its snap mode: a
## TOP, CORNER, or FACE mount commits through its own mount call, and every
## other entry places its cell. The hover preview is re-posed on the same
## mount, so a committed piece reads as occupied at once. The host owns the
## cursor pick that names the mount, the feedback, and any paint stroke.
class_name ObjectPlacementPress3D
extends RefCounted


## Places the active entry at [param p_cell] on [param p_mount] and returns the
## report. The mount is the edge for TOP, the corner for CORNER, and the face
## normal for FACE; cell entries ignore it.
static func press(p_service: ObjectPlacementService3D, p_cell: Vector3i, p_mount: Vector3i) -> PlacementReport:
	var entry := p_service.get_active_entry()
	var report: PlacementReport = null
	if entry != null and entry.snap_profile_3d != null:
		match entry.snap_profile_3d.snap_mode:
			PlacementSnapProfile3D.SnapMode.TOP:
				report = p_service.try_place_report_top(p_cell, p_mount)
			PlacementSnapProfile3D.SnapMode.CORNER:
				report = p_service.try_place_report_corner(p_cell, p_mount)
			PlacementSnapProfile3D.SnapMode.FACE:
				report = p_service.try_place_report_face(p_cell, p_mount)
	if report == null:
		report = p_service.try_place_report(p_cell)
	preview_snap_mount(p_service, p_cell, p_mount)
	return report


## Previews the active entry at [param p_cell] on [param p_mount]: an edge
## vector for EDGE, a face normal for FACE, a corner for CORNER, an edge for
## TOP. CELL entries (and a missing snap profile) preview the cell and ignore
## the mount. Returns the service's validity for the preview. The caller decides
## which mount the cursor means; this call owns the rest, so hovers and paint
## strokes branch on snap mode in one place.
static func preview_snap_mount(p_service: ObjectPlacementService3D, p_cell: Vector3i, p_mount: Vector3i) -> bool:
	var entry := p_service.get_active_entry()
	if entry == null or entry.snap_profile_3d == null:
		return p_service.update_preview_cell(p_cell)
	match entry.snap_profile_3d.snap_mode:
		PlacementSnapProfile3D.SnapMode.EDGE:
			return p_service.update_preview_edge(p_cell, p_mount)
		PlacementSnapProfile3D.SnapMode.FACE:
			return p_service.update_preview_face(p_cell, p_mount)
		PlacementSnapProfile3D.SnapMode.CORNER:
			return p_service.update_preview_corner(p_cell, p_mount)
		PlacementSnapProfile3D.SnapMode.TOP:
			return p_service.update_preview_top(p_cell, p_mount)
	return p_service.update_preview_cell(p_cell)
