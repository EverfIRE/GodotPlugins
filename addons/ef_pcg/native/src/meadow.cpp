#include "meadow.hpp"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/transform3d.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

using namespace godot;

namespace {
constexpr int stride = 16; // Transform3D plus four instance-custom channels.

struct Tile {
    Vector2i origin;
    PackedByteArray coverage;
    PackedByteArray control;
};

// Image.get_pixel returns float channels. GDScript lerpf then uses doubles.
double sample(const uint8_t *pixels, int width, int height, Vector2 p, Vector2i origin = {}) {
    p -= Vector2(0.5f, 0.5f);
    // Compute the fractional part in global texel space. Subtracting the
    // tile origin first loses precision near a negative tile's upper edge.
    const Vector2 grid = p.floor();
    const double local_x = double(grid.x) - origin.x, local_y = double(grid.y) - origin.y;
    if (!(local_x >= 0 && local_y >= 0 && local_x < width - 1 && local_y < height - 1)) {
        return 0; // Defer ambiguous tile seams to the shader.
    }
    const int x = int(local_x), y = int(local_y);
    const double u = p.x - grid.x, v = p.y - grid.y;
    const uint8_t *row = pixels + int64_t(y) * width + x;
    auto tap = [u](const uint8_t *pair) {
        const double a = pair[0] / 255.0f, b = pair[1] / 255.0f;
        return a + (b - a) * u;
    };
    const double a = tap(row), b = tap(row + width);
    return a + (b - a) * v;
}

bool blocked(const std::vector<Tile> &tiles, int side, Vector2 world) {
    // Coverage and control can land on different tiles. Coverage does not
    // interpolate across a seam, while control rounds to the nearest texel.
    const Vector2 nearest = world.round();
    const bool certain = std::max(std::abs(world.x - double(nearest.x)),
                                  std::abs(world.y - double(nearest.y))) <= 0.486;
    for (const Tile &tile : tiles) {
        const Vector2 origin(tile.origin);
        if (!tile.coverage.is_empty() &&
            sample(tile.coverage.ptr(), side, side, world, tile.origin) > 0.44) {
            return true;
        }
        if (certain && !tile.control.is_empty()) {
            const Vector2 local = nearest - origin;
            if (!(local.x >= 0 && local.y >= 0 && local.x < side && local.y < side)) continue;
            const int64_t at = int64_t(local.y) * side + int64_t(local.x);
            uint32_t bits;
            std::memcpy(&bits, tile.control.ptr() + 4 * at, sizeof(bits));
            const unsigned weight = (bits >> 14) & 255, base = (bits >> 27) & 31, top = (bits >> 22) & 31;
            if ((bits & 4) || ((base >= 2 || weight == 255) && (top >= 2 || weight == 0))) return true;
        }
    }
    return false;
}
} // namespace

void EFPCGMeadow::_bind_methods() {
    ClassDB::bind_method(D_METHOD("compact", "pattern", "limit", "offset", "omit", "layers"),
                         &EFPCGMeadow::compact);
}

Dictionary EFPCGMeadow::compact(const PackedFloat32Array &pattern, int32_t limit, Vector2 offset,
                                const Dictionary &omit, const Dictionary &layers) const {
    if (limit < 0 || int64_t(limit) * stride > pattern.size()) return {};
    const PackedByteArray cover = layers.get("cover", PackedByteArray());
    const Vector2i size = layers.get("cover_size", Vector2i());
    const Vector2 corner = layers.get("cover_origin", Vector2());
    const real_t step = layers.get("cover_step", 0.0);
    if (!cover.is_empty() && (size.x < 1 || size.y < 1 || !(step > 0) ||
        int64_t(size.x) * size.y > cover.size())) return {};

    const Array pages = layers.get("tiles", Array());
    const Transform3D frame = layers.get("frame", Transform3D());
    const real_t spacing = layers.get("step", 0.0);
    const int side = layers.get("side", 0);
    if (!pages.is_empty() && (side <= 0 || side > 32768 || !(spacing > 0))) return {};
    std::vector<Tile> tiles;
    tiles.reserve(pages.size());
    for (int64_t i = 0; i < pages.size(); ++i) {
        if (pages[i].get_type() != Variant::ARRAY) return {};
        const Array page = pages[i];
        if (page.size() != 3 || page[0].get_type() != Variant::VECTOR2I ||
            page[1].get_type() != Variant::PACKED_BYTE_ARRAY ||
            page[2].get_type() != Variant::PACKED_BYTE_ARRAY) return {};
        const Tile tile{page[0], page[1], page[2]};
        const int64_t pixels = int64_t(side) * side;
        if ((!tile.coverage.is_empty() && tile.coverage.size() < pixels) ||
            (!tile.control.is_empty() && tile.control.size() < 4 * pixels)) return {};
        tiles.push_back(tile);
    }

    PackedInt32Array slots;
    PackedFloat32Array values;
    if (slots.resize(limit) != 0 || values.resize(int64_t(limit) * stride) != 0) return {};
    int32_t *indices = slots.ptrw();
    float *buffer = values.ptrw();
    const float *source = pattern.ptr();
    const bool has_omit = !omit.is_empty();
    const uint8_t *obstacles = cover.is_empty() ? nullptr : cover.ptr();
    int accepted = 0;
    for (int i = 0; i < limit; ++i) {
        if (has_omit && omit.has(i)) continue;
        const float *slot = source + int64_t(i) * stride;
        const Vector2 p = offset + Vector2(slot[3], slot[11]);
        if (obstacles && 0.78 * (1.0 - sample(obstacles, size.x, size.y, (p - corner) / step)) < 0.18) continue;
        if (!tiles.empty()) {
            const Vector3 world = frame.xform(Vector3(p.x, 0, p.y));
            if (blocked(tiles, side, Vector2(world.x, world.z) / spacing)) continue;
        }
        indices[accepted] = i;
        std::memcpy(buffer + int64_t(accepted) * stride, slot, stride * sizeof(float));
        ++accepted;
    }
    slots.resize(accepted);
    values.resize(int64_t(accepted) * stride);
    Dictionary result;
    result["slots"] = slots;
    result["values"] = values;
    return result;
}
