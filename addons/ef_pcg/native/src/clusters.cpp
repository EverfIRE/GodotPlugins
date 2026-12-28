#include "clusters.hpp"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/plane.hpp>
#include <array>
#include <cmath>
#include <limits>

using namespace godot;

void EFPCGClusters::_bind_methods() {
    ClassDB::bind_method(D_METHOD("prepare", "boxes", "ends"), &EFPCGClusters::prepare);
    ClassDB::bind_method(D_METHOD("query", "planes", "padding", "anchor", "range_squared"),
                         &EFPCGClusters::query);
}

bool EFPCGClusters::prepare(const PackedVector3Array &boxes, const PackedInt32Array &ends) {
    const int64_t length = ends.size();
    if (length > std::numeric_limits<int32_t>::max() - 3 || boxes.size() != length * 2) {
        return false;
    }
    const int32_t n = static_cast<int32_t>(length);
    const Vector3 *bounds = boxes.ptr();
    const int32_t *stops = ends.ptr();
    std::vector<Cell> next;
    next.reserve(n);
    std::array<int32_t, 3> parents{};
    int32_t depth = 0;
    int32_t leaves = 0;
    // Validate the 96 m / 32 m / 10.67 m hierarchy and derive contiguous
    // leaf ranges once. A malformed replacement leaves the last tree intact.
    for (int32_t i = 0; i <= n; ++i) {
        while (depth && next[parents[depth - 1]].end == i) {
            Cell &parent = next[parents[--depth]];
            parent.count = leaves - parent.first;
        }
        if (i == n) {
            break;
        }
        const int32_t end = stops[i];
        const int32_t boundary = depth ? next[parents[depth - 1]].end : n;
        const bool leaf = depth == 3;
        if (end <= i || end > boundary || leaf != (end == i + 1)) {
            return false;
        }
        const Vector3 &pos = bounds[2LL * i];
        const Vector3 &size = bounds[2LL * i + 1];
        const Vector3 half = size * 0.5f;
        next.push_back({pos, pos + size, pos + half, half, end, leaves, 1, depth});
        if (leaf) {
            ++leaves;
        } else {
            parents[depth++] = i;
        }
    }
    cells.swap(next);
    leaf_count = leaves;
    return true;
}

PackedInt32Array EFPCGClusters::query(const Array &planes, double padding,
                                      Vector3 anchor, double range_squared) const {
    std::array<Plane, 6> frustum;
    std::array<Vector3, 6> abs_normals;
    if (planes.size() > static_cast<int64_t>(frustum.size())) {
        return {};
    }
    const int count = static_cast<int>(planes.size());
    for (int i = 0; i < count; ++i) {
        if (planes[i].get_type() != Variant::PLANE) {
            return {};
        }
        frustum[i] = planes[i];
        abs_normals[i] = frustum[i].normal.abs();
    }

    // This stack holds one remaining-plane mask per depth. Children inherit
    // only intersecting planes. Subtree ends skip whole rejected branches.
    std::array<uint32_t, 4> masks{(1u << count) - 1u};
    const bool limited = std::isfinite(range_squared);
    int32_t tests = 0, rejected = 0, pruned = 0;
    PackedInt32Array result;
    result.resize(leaf_count + 3);
    int32_t *out = result.ptrw();
    int32_t written = 3;
    const int32_t n = static_cast<int32_t>(cells.size());
    for (int32_t i = 0; i < n;) {
        const Cell &cell = cells[i];
        uint32_t mask = masks[cell.depth];
        bool outside = false;
        if (mask || limited) {
            ++tests;
        }
        if (limited) {
            // Keep the reference's vector precision and double scalar math.
            const Vector3 delta = anchor - anchor.clamp(cell.low, cell.high);
            const double x = delta.x, z = delta.z;
            outside = x * x + z * z > range_squared;
        }
        for (int p = 0; mask && !outside && p < count; ++p) {
            const uint32_t bit = 1u << p;
            if (!(mask & bit)) {
                continue;
            }
            const double distance = frustum[p].distance_to(cell.center) + padding;
            const double extent = abs_normals[p].dot(cell.half);
            outside = distance < -extent;
            if (distance >= extent) {
                mask &= ~bit;
            }
        }
        if (outside) {
            rejected += cell.count;
            pruned += cell.depth < 3;
            i = cell.end;
        } else if (cell.depth == 3 || (!mask && !limited)) {
            // Interior branches need no child tests. Preserve preorder even
            // when the identity keys are scene objects or non-integer IDs.
            for (int32_t j = 0; j < cell.count; ++j) {
                out[written++] = cell.first + j;
            }
            i = cell.end;
        } else {
            masks[cell.depth + 1] = mask;
            ++i;
        }
    }
    out[0] = tests;
    out[1] = rejected;
    out[2] = pruned;
    result.resize(written);
    return result;
}
