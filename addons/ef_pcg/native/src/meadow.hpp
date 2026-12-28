#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

// Compacts a page of MultiMesh transforms and preserves original source ranks.
class EFPCGMeadow : public godot::RefCounted {
    GDCLASS(EFPCGMeadow, godot::RefCounted)

protected:
    static void _bind_methods();

public:
    // Empty dictionary requests the reference implementation (unsupported input).
    godot::Dictionary compact(const godot::PackedFloat32Array &pattern, int32_t limit,
                             godot::Vector2 offset, const godot::Dictionary &omit,
                             const godot::Dictionary &layers) const;
};
