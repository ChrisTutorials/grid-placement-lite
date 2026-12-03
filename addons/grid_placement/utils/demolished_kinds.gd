class_name DemolishedKinds
extends RefCounted
## Formats the kinds demolished by one gesture as a summary fragment
## ("2 x Small Crate, 1 x Wall").
##
## Counts group by exact kind, first-seen order keeps the gesture's story, and
## every group carries its count so a box over one victim still reads as a
## summary. Returns an empty string when nothing was demolished.
##
## Lives outside the UI so the manipulation dispatch can describe a demolition
## without depending on [PlacementActionLog].


static func combine(p_kinds: Array[String]) -> String:
	if p_kinds.is_empty():
		return ""
	var counts := {}
	var order: Array[String] = []
	for kind: String in p_kinds:
		if not counts.has(kind):
			counts[kind] = 0
			order.append(kind)
		counts[kind] = int(counts[kind]) + 1
	var parts: Array[String] = []
	for kind: String in order:
		parts.append("%d x %s" % [int(counts[kind]), kind])
	return ", ".join(parts)
