#include "raster.hpp"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/vector3.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

using namespace godot;

void EFPCGRaster::_bind_methods() {
    ClassDB::bind_method(D_METHOD("fill_polygons", "data", "size", "polygons", "origin", "step", "margin"),
                         &EFPCGRaster::fill_polygons, DEFVAL(0));
    ClassDB::bind_method(D_METHOD("resolve_grading", "original", "edits", "patch", "radius", "fields", "shoreline"),
                         &EFPCGRaster::resolve_grading);
    ClassDB::bind_method(D_METHOD("paint_region", "raw", "correction", "weights", "tile", "area", "a", "b",
                                  "half", "step", "brush"), &EFPCGRaster::paint_region);
}

PackedByteArray EFPCGRaster::fill_polygons(PackedByteArray data, Vector2i size, const Array &polygons,
                                          Vector2i origin, double step, int64_t margin) const {
    const real_t spacing = static_cast<real_t>(step);
    if (size.x <= 0 || size.y <= 0 || size.x > 32768 || size.y > 32768 ||
        !(spacing > 0) || !std::isfinite(spacing) || margin < 0) {
        return {};
    }
    const int64_t samples = int64_t(size.x) * size.y;
    if (data.is_empty()) {
        if (data.resize(samples) != 0) return {};
        data.fill(0);
    }
    if (data.size() != samples) return {};
    if (polygons.is_empty()) return data;

    // Reuse the same span buffers for all footprints (slabs often contain
    // thousands of small triangles). Only visit rows touched by each polygon.
    std::vector<std::vector<double>> rows(size.y);
    std::vector<int> touched;
    touched.reserve(size.y);
    uint8_t *pixels = data.ptrw();
    const int pad = static_cast<int>(std::min<int64_t>(margin, size.y));
    const auto local_row = [&](double y) {
        return int(std::clamp(std::ceil(y - 0.5) - origin.y, 0.0, double(size.y)));
    };
    const auto local_col = [&](double x) {
        return int(std::clamp(x - origin.x, 0.0, double(size.x)));
    };
    for (int64_t p = 0; p < polygons.size(); ++p) {
        if (polygons[p].get_type() != Variant::PACKED_VECTOR2_ARRAY) return {};
        const PackedVector2Array polygon = polygons[p];
        const int64_t n = polygon.size();
        if (n < 3) continue;
        const Vector2 *points = polygon.ptr();
        Vector2 a = points[n - 1] / spacing;
        if (!a.is_finite()) return {};
        for (int64_t i = 0; i < n; ++i) {
            const Vector2 b = points[i] / spacing;
            if (!b.is_finite()) return {};
            const int first = local_row(std::min(a.y, b.y));
            const int end = local_row(std::max(a.y, b.y));
            // Match GDScript's real_t vector math followed by double scalar
            // math. Subpixel edges can otherwise move by one cell at a seam.
            const double dx = double(b.x) - a.x, dy = double(b.y) - a.y;
            for (int row = first; row < end; ++row) {
                auto &spans = rows[row];
                if (spans.empty()) touched.push_back(row);
                const double y = double(origin.y) + row + 0.5;
                spans.push_back(a.x + (y - a.y) * dx / dy);
            }
            a = b;
        }
        for (const int row : touched) {
            auto &spans = rows[row];
            std::sort(spans.begin(), spans.end());
            const int top = std::max(0, row - pad);
            const int bottom = std::min(size.y, row + 1 + pad);
            for (size_t i = 1; i < spans.size(); i += 2) {
                const int left = local_col(std::floor(spans[i - 1]) - margin);
                const int right = local_col(std::ceil(spans[i]) + margin);
                if (left >= right) continue;
                for (int z = top; z < bottom; ++z) {
                    std::memset(pixels + int64_t(z) * size.x + left, 0xff, size_t(right - left));
                }
            }
            spans.clear();
        }
        touched.clear();
    }
    return data;
}

namespace {
struct Shoreline {
    PackedVector2Array rows;
    Vector3 position;
    double step = 1.0, row_start = 0.0, spacing = 1.0;
    int64_t reach = 0;
    static constexpr double width = 1.95;

    bool read(const Dictionary &config) {
        const Variant bounds = config.get("banks", PackedVector2Array());
        if (bounds.get_type() != Variant::PACKED_VECTOR2_ARRAY) return false;
        rows = bounds;
        if (rows.is_empty()) return true;
        position = config.get("position", Vector3());
        row_start = config.get("row_start", 0.0);
        step = config.get("step", 1.0);
        spacing = config.get("bank_step", 1.0);
        if (!position.is_finite() || !std::isfinite(step) || !std::isfinite(spacing) ||
            !std::isfinite(row_start) || !(spacing > 0.0) || !(step > 0.0)) return false;
        reach = int64_t(std::min(double(rows.size()), std::ceil(width / spacing)));
        return true;
    }

    int64_t find_row(int64_t sample_z) const {
        if (rows.is_empty()) return -1;
        const double row = std::round((sample_z * step - position.z - row_start) / spacing);
        return row >= 0 && row < rows.size() ? int64_t(row) : -1;
    }

    double mix(int64_t sample_x, int64_t row, int32_t priority) const {
        if (priority >= 6 || row < 0) return 1.0;
        const double x = sample_x * step - position.x;
        const Vector2 *banks = rows.ptr();
        if (x >= banks[row].x && x <= banks[row].y) return 0.0;
        if (priority || x < banks[row].x - 8.0 || x > banks[row].y + 8.0) return 1.0;
        double nearest = width * width;
        const int64_t end = std::min<int64_t>(rows.size(), row + reach + 1);
        for (int64_t r = std::max<int64_t>(0, row - reach); r < end; ++r) {
            const double gap = std::max(0.0, std::max(banks[r].x - x, x - banks[r].y));
            const double dz = (r - row) * spacing;
            nearest = std::min(nearest, gap * gap + dz * dz);
        }
        const double t = std::sqrt(nearest) / width;
        return t * t * (3.0 - 2.0 * t);
    }
};
} // namespace

Dictionary EFPCGRaster::resolve_grading(PackedFloat32Array original, PackedFloat32Array edits,
                                         Rect2i patch, int64_t radius, const Dictionary &fields,
                                         const Dictionary &shoreline) const {
    const Vector2i size = patch.size;
    const int64_t n = int64_t(size.x) * size.y;
    if (size.x <= 0 || size.y <= 0 || original.size() != n || edits.size() != n ||
        radius < 0 || radius > std::min(size.x, size.y) / 2) return {};
    Shoreline bank;
    if (!bank.read(shoreline)) return {};

    // Keep the arrays alive through the full loop, including when the caller
    // aliases an input with original/edits. ptrw then detaches the outputs.
    enum Field { SRC, INFLUENCE, APRON, PROTECT, TIE_IN, TIE_WEIGHT, CEILING, SUMS, TOTAL, BANK_SUPPORT, FIELD_COUNT };
    constexpr const char *names[FIELD_COUNT] = {"src", "influence", "apron", "protect", "tie_in", "tie_weight",
                                                "ceiling", "sums", "total", "bank_support"};
    PackedFloat32Array arrays[FIELD_COUNT];
    const float *field[FIELD_COUNT];
    for (int i = 0; i < FIELD_COUNT; ++i) {
        const Variant values = fields.get(names[i], Variant());
        if (values.get_type() != Variant::PACKED_FLOAT32_ARRAY) return {};
        arrays[i] = values;
        if (arrays[i].size() != n) return {};
        field[i] = arrays[i].ptr();
    }
    const Variant priorities = fields.get("priority", Variant());
    if (priorities.get_type() != Variant::PACKED_INT32_ARRAY) return {};
    const PackedInt32Array ranks = priorities;
    if (ranks.size() != n) return {};
    const int32_t *rank = ranks.ptr();
    float *height = original.ptrw(), *delta = edits.ptrw();

    int64_t count = 0;
    int left = size.x, top = size.y, right = 0, bottom = 0;
    const int inset = int(radius);
    for (int z = inset; z < size.y - inset; ++z) {
        const int64_t row = bank.find_row(int64_t(patch.position.y) + z);
        for (int x = inset; x < size.x - inset; ++x) {
            const int64_t i = int64_t(z) * size.x + x;
            const double influence = field[INFLUENCE][i];
            if (influence == 0.0 && delta[i] == 0.0) continue;
            const double source = field[SRC][i];
            const double ceiling = field[CEILING][i];
            const double apron = field[APRON][i];
            const double protect = field[PROTECT][i];
            const double change = field[SUMS][i] / std::max(1e-7, double(field[TOTAL][i])) * influence;
            double next = std::isfinite(ceiling) ? ceiling : source + change;
            if (apron > 0.0 && std::isfinite(protect) && !std::isfinite(ceiling)) {
                const double tie = field[TIE_IN][i] / std::max(1e-6, double(field[TIE_WEIGHT][i]));
                next = protect + (tie - protect) * apron;
            }
            // Retraction on a protected bank must remove the old road delta.
            const double mix = std::max(bank.mix(int64_t(patch.position.x) + x, row, rank[i]),
                                        double(field[BANK_SUPPORT][i]));
            const bool restore = influence == 0.0 || mix == 0.0;
            next = restore ? source : source + (next - source) * mix;
            if (!std::isfinite(next) ||
                (std::abs(next - height[i]) < 1e-5 && !(restore && delta[i] != 0.0))) continue;
            height[i] = static_cast<float>(next);
            delta[i] = static_cast<float>(double(height[i]) - source);
            left = std::min(left, x);
            top = std::min(top, z);
            right = std::max(right, x + 1);
            bottom = std::max(bottom, z + 1);
            ++count;
        }
    }
    Dictionary result;
    result["changed"] = count ? Rect2i(left, top, right - left, bottom - top) : Rect2i();
    result["count"] = count;
    result["original"] = original;
    result["edits"] = edits;
    return result;
}

namespace {
double brush_weight(double distance, double softness, int64_t curve) {
    if (distance > 1.0) return 0.0;
    if (softness <= 0.0 || distance <= 1.0 - softness) return 1.0;
    const double t = std::clamp((1.0 - distance) / softness, 0.0, 1.0);
    switch (curve) {
        case 1: return t;
        case 2: return std::sqrt(t * (2.0 - t));
        case 3: return t * t;
        default: return t * t * (3.0 - 2.0 * t);
    }
}
} // namespace

Dictionary EFPCGRaster::paint_region(const PackedFloat32Array &raw, const PackedFloat32Array &correction,
                                      PackedFloat32Array weights, Rect2i tile, Rect2i area,
                                      Vector3 a, Vector3 b, Vector3 half, double step,
                                      const Dictionary &brush) const {
    const int64_t n = int64_t(tile.size.x) * tile.size.y;
    const int64_t mode = brush.get("mode", -1);
    const int64_t curve = brush.get("profile", 0);
    const bool sphere = brush.get("sphere", true);
    const double power = brush.get("power", 1.0), softness = brush.get("feather", 0.0), target = brush.get("target", 0.0);
    if (mode < 0 || mode > 3 || !a.is_finite() || !b.is_finite() || !half.is_finite() ||
        half.x <= 0 || half.y <= 0 || half.z <= 0 || !std::isfinite(power) || !std::isfinite(softness) ||
        !std::isfinite(target) || !std::isfinite(step) || step <= 0 ||
        tile.size.x <= 0 || tile.size.y <= 0 || n > INT32_MAX ||
        raw.size() != n || correction.size() != n || weights.size() != n) return {};
    const int64_t x0 = int64_t(area.position.x) - tile.position.x;
    const int64_t z0 = int64_t(area.position.y) - tile.position.y;
    const int64_t x1 = x0 + area.size.x, z1 = z0 + area.size.y;
    if (area.size.x <= 0 || area.size.y <= 0 || x0 < 0 || z0 < 0 ||
        x1 > tile.size.x || z1 > tile.size.y) return {};

    // Sparse strokes return only modified samples. A dense brush supplies
    // the current RF pixels so one set_data() replaces per-pixel API traffic.
    const Variant buffer = brush.get("pixels", PackedByteArray());
    if (buffer.get_type() != Variant::PACKED_BYTE_ARRAY) return {};
    PackedByteArray pixels = buffer;
    const bool dense = !pixels.is_empty();
    if (dense && pixels.size() != n * 4) return {};

    const float *source = raw.ptr(), *offset = correction.ptr();
    float *out_weights = nullptr;
    uint8_t *destination = nullptr;
    const float *prior = weights.ptr();
    const Vector3 along = b - a;
    const double length2 = along.length_squared();
    const Vector3 inv = Vector3(1, 1, 1) / half;
    if (!std::isfinite(length2) || !inv.is_finite()) return {};
    std::vector<int32_t> added, indices;
    std::vector<float> levels, strengths;
    const size_t capacity = size_t(area.size.x) * area.size.y;
    added.reserve(capacity);
    if (!dense) {
        indices.reserve(capacity);
        levels.reserve(capacity);
        strengths.reserve(capacity);
    }
    int64_t changed = 0;
    for (int64_t z = z0; z < z1; ++z) {
        const double wz = (int64_t(tile.position.y) + z) * step;
        for (int64_t x = x0; x < x1; ++x) {
            const int32_t i = int32_t(z * tile.size.x + x);
            if (prior[i] >= 1.0f || !std::isfinite(source[i])) continue;
            const Vector3 point(real_t((int64_t(tile.position.x) + x) * step), source[i], real_t(wz));
            Vector3 at = a;
            if (length2 > 1e-7) at += along * real_t(std::clamp((point - a).dot(along) / length2, 0.0, 1.0));
            const Vector3 gap = ((point - at) * inv).abs();
            const double distance = sphere ? gap.length() : std::max(gap.x, std::max(gap.y, gap.z));
            const double strength = brush_weight(distance, softness, curve);
            if (strength <= prior[i]) continue;
            const double base = double(source[i]) - offset[i];
            const double factor = strength * power;
            const double final = mode == 0 ? base + factor : mode == 1 ? base - factor :
                                 base + (target - base) * std::min(1.0, factor);
            if (std::abs(final - base) < 1e-6) continue;
            if (prior[i] <= 0.0f) added.push_back(i);
            const float value = static_cast<float>(final + offset[i]);
            if (dense) {
                if (destination == nullptr) {
                    destination = pixels.ptrw();
                    out_weights = weights.ptrw();
                    prior = out_weights;
                }
                out_weights[i] = static_cast<float>(strength);
                std::memcpy(destination + int64_t(i) * 4, &value, sizeof(value));
            } else {
                indices.push_back(i);
                levels.push_back(value);
                strengths.push_back(static_cast<float>(strength));
            }
            ++changed;
        }
    }
    Dictionary result;
    result["count"] = changed;
    if (!changed) return result;
    PackedInt32Array fresh;
    if (!added.empty()) {
        fresh.resize(int64_t(added.size()));
        std::memcpy(fresh.ptrw(), added.data(), added.size() * sizeof(int32_t));
    }
    result["added"] = fresh;
    if (dense) {
        result["pixels"] = pixels;
        result["weights"] = weights;
    } else {
        PackedInt32Array ids;
        PackedFloat32Array heights, amounts;
        ids.resize(changed);
        heights.resize(changed);
        amounts.resize(changed);
        std::memcpy(ids.ptrw(), indices.data(), indices.size() * sizeof(int32_t));
        std::memcpy(heights.ptrw(), levels.data(), levels.size() * sizeof(float));
        std::memcpy(amounts.ptrw(), strengths.data(), strengths.size() * sizeof(float));
        result["indices"] = ids;
        result["levels"] = heights;
        result["strengths"] = amounts;
    }
    return result;
}
