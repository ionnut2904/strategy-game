extends SceneTree
func _init() -> void:
	var f2 := FileAccess.open("res://assets/world_regions_subnational.json", FileAccess.READ)
	var subs: Dictionary = JSON.parse_string(f2.get_as_text())
	var by_p := {}
	for k in subs.keys():
		var p: String = subs[k]["parent_country"]
		if not by_p.has(p): by_p[p] = []
		var polys: Array = []
		for arr in subs[k]["polygons"]:
			var pv := PackedVector2Array()
			for pt in arr: pv.append(Vector2(pt[0], pt[1]) * 1000.0)
			polys.append(pv)
		by_p[p].append({"id": k, "polys": polys})
	var overlaps := 0
	for p in by_p.keys():
		var list: Array = by_p[p]
		for i in range(list.size()):
			for j in range(i + 1, list.size()):
				for pa: PackedVector2Array in list[i]["polys"]:
					for pb: PackedVector2Array in list[j]["polys"]:
						for ix: PackedVector2Array in Geometry2D.intersect_polygons(pa, pb):
							var s := 0.0
							for t in range(ix.size()):
								var p1 := ix[t]; var p2 := ix[(t+1)%ix.size()]
								s += p1.x*p2.y - p2.x*p1.y
							if absf(s)*0.5 > 50000.0:
								overlaps += 1
								print("RAW OVERLAP ", p, ": ", list[i]["id"], " vs ", list[j]["id"], " area=", absf(s)*0.5/1e6)
	print("Raw SVG Overlaps (>0.05 deg2): ", overlaps)
	quit(0)
