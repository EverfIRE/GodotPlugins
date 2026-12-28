#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector3_array.hpp>
#include <godot_cpp/variant/vector3.hpp>
#include <vector>

// Immutable spatial snapshot. Leaf keys, weak references and node lifetimes
// belong to the GDScript tree. Only geometry and preorder offsets live here.
class EFPCGClusters : public godot::RefCounted {
    GDCLASS(EFPCGClusters, godot::RefCounted)

    struct Cell {
        godot::Vector3 low, high, center, half;
        int32_t end, first, count, depth;
    };
    std::vector<Cell> cells;
    int32_t leaf_count = 0;

protected:
    static void _bind_methods();

public:
    // Position/size pairs and exclusive subtree ends, excluding the root.
    bool prepare(const godot::PackedVector3Array &boxes, const godot::PackedInt32Array &ends);
    // [tests, rejected, pruned, ...visible leaf indices in preorder].
    godot::PackedInt32Array query(const godot::Array &planes, double padding,
                                  godot::Vector3 anchor, double range_squared) const;
};
