#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/vector3.hpp>

// Stateless CPU operations. No scene nodes, edited resources or rendering
// objects are retained, and every packed output owns its modified storage.
class EFPCGRaster : public godot::RefCounted {
    GDCLASS(EFPCGRaster, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    godot::PackedByteArray fill_polygons(godot::PackedByteArray data, godot::Vector2i size,
                                        const godot::Array &polygons, godot::Vector2i origin,
                                        double step, int64_t margin) const;

    godot::Dictionary resolve_grading(godot::PackedFloat32Array original,
                                      godot::PackedFloat32Array edits, godot::Rect2i patch, int64_t radius,
                                      const godot::Dictionary &fields, const godot::Dictionary &shoreline) const;
    godot::Dictionary paint_region(const godot::PackedFloat32Array &raw,
                                   const godot::PackedFloat32Array &correction,
                                   godot::PackedFloat32Array weights, godot::Rect2i tile, godot::Rect2i area,
                                   godot::Vector3 a, godot::Vector3 b, godot::Vector3 half, double step,
                                   const godot::Dictionary &brush) const;
};
