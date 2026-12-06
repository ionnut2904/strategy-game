extends SceneTree
## Quick capability probe: does PackedVector3Array.append_array() exist in this Godot build?
## Determines the chunk-concatenation strategy for the globe geometry cache.
## A missing method shows up as a runtime error in the log; success prints the sizes.

func _init() -> void:
	var a := PackedVector3Array()
	a.append(Vector3(1, 2, 3))
	var b := PackedVector3Array()
	b.append(Vector3(4, 5, 6))
	a.append_array(b)
	print("PACKED_APPEND_ARRAY_OK size=", a.size(), " last=", a[a.size() - 1])
	var ci := PackedInt32Array()
	ci.append(1)
	ci.append_array(PackedInt32Array([2, 3]))
	print("PACKED_INT_OK size=", ci.size())
	var cc := PackedColorArray()
	cc.append(Color.RED)
	cc.append_array(PackedColorArray([Color.GREEN]))
	print("PACKED_COLOR_OK size=", cc.size())
	var cv := PackedVector2Array()
	cv.append(Vector2(1, 1))
	cv.append_array(PackedVector2Array([Vector2(2, 2)]))
	print("PACKED_VECTOR2_OK size=", cv.size())
	quit()