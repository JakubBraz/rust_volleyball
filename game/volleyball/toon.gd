extends RefCounted
## Swaps the imported (StandardMaterial3D) materials of a mesh for the cartoon shader in
## toon.gdshader, and back. Use it as: const Toon = preload("res://toon.gd")
##
## The .glb / .blend files stay untouched: each surface gets a material override built from its
## original material (colour, texture, UV scale/offset, vertex colours). Materials that the
## shader can't reproduce (transparent or unshaded ones) are left as they are.

const SHADER := preload("res://toon.gdshader")
## Meta key holding a mesh's own surface overrides from before apply(), for remove().
const META_ORIGINAL := &"toon_original_overrides"

## Original material -> its toon copy, so meshes sharing a material also share the copy.
static var _cache := {}


## Puts the toon shader on every surface of `mesh_instance`. Does nothing if already applied.
static func apply(mesh_instance: MeshInstance3D) -> void:
	if mesh_instance.mesh == null or mesh_instance.has_meta(META_ORIGINAL):
		return
	var originals: Array[Material] = []
	for surface in mesh_instance.mesh.get_surface_count():
		originals.append(mesh_instance.get_surface_override_material(surface))
		var toon := _toon_material(mesh_instance.get_active_material(surface))
		if toon:
			mesh_instance.set_surface_override_material(surface, toon)
	mesh_instance.set_meta(META_ORIGINAL, originals)


## Undoes apply(): restores the surface overrides the mesh had before.
static func remove(mesh_instance: MeshInstance3D) -> void:
	if not mesh_instance.has_meta(META_ORIGINAL):
		return
	var originals: Array = mesh_instance.get_meta(META_ORIGINAL)
	for surface in mini(originals.size(), mesh_instance.get_surface_override_material_count()):
		mesh_instance.set_surface_override_material(surface, originals[surface])
	mesh_instance.remove_meta(META_ORIGINAL)


static func _toon_material(original: Material) -> ShaderMaterial:
	var source := original as BaseMaterial3D
	if source == null:
		return null
	if source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
			or source.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
		return null
	if _cache.has(source):
		return _cache[source]

	var material := ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("albedo", source.albedo_color)
	if source.albedo_texture:
		material.set_shader_parameter("albedo_texture", source.albedo_texture)
	material.set_shader_parameter("uv_scale", source.uv1_scale)
	material.set_shader_parameter("uv_offset", source.uv1_offset)
	material.set_shader_parameter("use_vertex_color", source.vertex_color_use_as_albedo)
	_cache[source] = material
	return material
