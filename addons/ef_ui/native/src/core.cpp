#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/rect2.hpp>
#include <godot_cpp/variant/vector4.hpp>
#include <algorithm>
#include <cmath>
#include <limits>
#include <vector>

using namespace godot;
namespace {
class EFUILayout : public RefCounted {
    GDCLASS(EFUILayout, RefCounted)

    struct Layer {
        String id;
        Rect2 box;
        bool locked;
        int order;
    };
    std::vector<Layer> layers;
    std::vector<real_t> guides[2];

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("solve", "base", "content", "extent", "offset", "stretch", "scale", "anchor", "pixel_snap"), &EFUILayout::solve);
        ClassDB::bind_method(D_METHOD("prepare", "regions", "locked", "orders"), &EFUILayout::prepare);
        ClassDB::bind_method(D_METHOD("pick", "point"), &EFUILayout::pick);
        ClassDB::bind_method(D_METHOD("begin_drag", "exclude", "safe"), &EFUILayout::begin_drag);
        ClassDB::bind_method(D_METHOD("snap", "box", "delta", "tolerance"), &EFUILayout::snap);
        ClassDB::bind_method(D_METHOD("priorities", "page"), &EFUILayout::priorities);
        ClassDB::bind_method(D_METHOD("enclosed", "box"), &EFUILayout::enclosed);
        ClassDB::bind_method(D_METHOD("flow", "sizes", "extent", "mode", "gap", "padding", "columns", "align"), &EFUILayout::flow);
        ClassDB::bind_method(D_METHOD("arrange", "ids", "axis", "mode"), &EFUILayout::arrange);
    }

public:
    Rect2 solve(Rect2 base, Vector2 content, Vector2 extent, Vector2 offset, Vector2 stretch,
                real_t scale, int anchor, bool pixel_snap) const {
        const Vector2 raw = content.max(Vector2(0.001, 0.001)) * stretch.max(Vector2(0.001, 0.001));
        const Vector2 dim = raw * std::min({scale, extent.x / raw.x, extent.y / raw.y});
        const Vector2 center = anchor < 0 ? base.get_center() : extent * Vector2(anchor % 3, anchor / 3) * 0.5f;
        Vector2 top = center + offset - dim * 0.5f;
        if (pixel_snap) top = top.round();
        return Rect2(top.clamp(Vector2(), (extent - dim).max(Vector2())), dim);
    }

    // A local order never lifts a child above a sibling of its parent.
    // No recursion: imported documents may have arbitrary layer order.
    Dictionary priorities(const Dictionary &page) const {
        const Array keys = page.keys();
        const int count = keys.size();
        Dictionary index, result;
        for (int i = 0; i < count; ++i) index[keys[i]] = i;
        std::vector<std::vector<int>> children(count + 1);
        std::vector<int> order(count);
        for (int i = 0; i < count; ++i) {
            const String id = keys[i];
            const Dictionary row = page[id];
            String parent = row.get("frame", "");
            const int dot = id.find(".");
            if (!row.has("frame") && dot >= 0) parent = id.substr(0, dot);
            order[i] = int(row.get("order", 0));
            const int owner = index.get(parent, count);
            children[owner].push_back(i);
        }
        for (auto &siblings : children) {
            if (siblings.size() > 1)
                std::stable_sort(siblings.begin(), siblings.end(),
                    [&](int a, int b) { return order[a] < order[b]; });
        }
        std::vector<int> stack(children[count].rbegin(), children[count].rend());
        stack.reserve(count);
        int rank = 0;
        while (!stack.empty()) {
            const int node = stack.back();
            stack.pop_back();
            result[keys[node]] = ++rank;
            const auto &nested = children[node];
            stack.insert(stack.end(), nested.rbegin(), nested.rend());
        }
        return result;
    }

    void prepare(const Dictionary &regions, const Dictionary &locked, const Dictionary &orders) {
        layers.clear();
        layers.reserve(regions.size());
        const Array ids = regions.keys();
        for (int i = 0; i < ids.size(); ++i) {
            const String key = ids[i];
            const Rect2 rect = regions[key];
            if (rect.has_area()) layers.push_back({key, rect, locked.has(key), int(orders.get(key, 0))});
        }
    }

    String pick(Vector2 point) const {
        const Layer *best = nullptr;
        for (const auto &layer : layers) {
            if (layer.locked || !layer.box.has_point(point)) continue;
            if (!best || layer.order > best->order ||
                (layer.order == best->order && layer.box.get_area() <= best->box.get_area())) best = &layer;
        }
        return best ? best->id : String();
    }

    // Build the sorted guide index once at pointer-down. The moving layers
    // need not invalidate this snapshot during a drag.
    void begin_drag(const Dictionary &exclude, Rect2 safe) {
        for (int axis = 0; axis < 2; ++axis) {
            auto &lines = guides[axis];
            lines.clear();
            auto append = [&](const Rect2 &r) {
                lines.push_back(r.position[axis]);
                lines.push_back(r.get_center()[axis]);
                lines.push_back(r.get_end()[axis]);
            };
            append(safe);
            for (const auto &layer : layers) if (!exclude.has(layer.id)) append(layer.box);
            std::sort(lines.begin(), lines.end());
            lines.erase(std::unique(lines.begin(), lines.end()), lines.end());
        }
    }

    Vector4 snap(Rect2 box, Vector2 delta, real_t tolerance) const {
        const auto inf = std::numeric_limits<real_t>::infinity();
        Vector4 out(delta.x, delta.y, inf, inf);
        for (int axis = 0; axis < 2; ++axis) {
            if (std::abs(delta[axis]) < tolerance / 5) { out[axis] = 0; continue; }
            const auto &lines = guides[axis];
            real_t best = tolerance;
            for (real_t at : {box.position[axis], box.get_center()[axis], box.get_end()[axis]}) {
                const real_t cursor = at + delta[axis];
                const auto it = std::lower_bound(lines.begin(), lines.end(), cursor);
                auto test = [&](real_t line) {
                    const real_t distance = std::abs(line - cursor);
                    if (distance < best) {
                        best = distance;
                        out[axis] = line - at;
                        out[axis + 2] = line;
                    }
                };
                if (it != lines.begin()) test(*std::prev(it));
                if (it != lines.end()) test(*it);
            }
        }
        return out;
    }

    PackedStringArray enclosed(Rect2 box) const {
        PackedStringArray result;
        for (const auto &layer : layers)
            if (!layer.locked && box.encloses(layer.box)) result.push_back(layer.id);
        return result;
    }

    // Return item centers in unscaled container space. Tracks use the maximum
    // intrinsic size per column/row, so different widgets never overlap.
    PackedVector2Array flow(const PackedVector2Array &sizes, Vector2 extent, int mode,
                            real_t gap, real_t padding, int columns, int align) const {
        PackedVector2Array out;
        const int count = sizes.size();
        if (!count) return out;
        const int cols = mode == 1 ? count : (mode == 2 ? 1 : std::clamp(columns, 1, count));
        const int rows = 1 + (count - 1) / cols;
        std::vector<real_t> tracks[2] = {std::vector<real_t>(cols), std::vector<real_t>(rows)};
        for (int i = 0; i < count; ++i) {
            tracks[0][i % cols] = std::max(tracks[0][i % cols], sizes[i].x);
            tracks[1][i / cols] = std::max(tracks[1][i / cols], sizes[i].y);
        }
        for (int axis = 0; axis < 2; ++axis) {
            auto &widths = tracks[axis];
            real_t length = gap * (widths.size() - 1);
            for (auto width : widths) length += width;
            real_t cursor = padding + std::max(real_t(0), extent[axis] - 2 * padding - length) * (align * 0.5f);
            for (auto &width : widths) {
                const real_t span = width;
                width = cursor + span * 0.5f;
                cursor += span + gap;
            }
        }
        out.resize(count);
        for (int i = 0; i < count; ++i) out.set(i, Vector2(tracks[0][i % cols], tracks[1][i / cols]));
        return out;
    }

    Dictionary arrange(const Dictionary &ids, int axis, int mode) const {
        Dictionary result;
        if (axis < 0 || axis > 1 || mode < 0 || mode > 3) return result;
        std::vector<const Layer *> sorted;
        Rect2 bounds;
        real_t length = 0;
        for (const auto &row : layers) {
            if (row.locked || !ids.has(row.id)) continue;
            bounds = sorted.empty() ? row.box : bounds.merge(row.box);
            length += row.box.size[axis];
            sorted.push_back(&row);
        }
        if (sorted.size() < 2) return result;
        std::stable_sort(sorted.begin(), sorted.end(), [axis](auto a, auto b) {
            return a->box.position[axis] < b->box.position[axis];
        });
        real_t cursor = bounds.position[axis];
        const real_t gap = (bounds.size[axis] - length) / (sorted.size() - 1);
        for (auto layer : sorted) {
            const Rect2 &r = layer->box;
            const real_t target = mode == 3 ? cursor :
                bounds.position[axis] + (bounds.size[axis] - r.size[axis]) * (mode * 0.5f);
            result[layer->id] = target - r.position[axis];
            cursor += r.size[axis] + gap;
        }
        return result;
    }
};

void initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) GDREGISTER_CLASS(EFUILayout);
}
void terminate(ModuleInitializationLevel) {}
} // namespace

extern "C" GDExtensionBool GDE_EXPORT ef_ui_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(proc, lib, init);
    binding.register_initializer(initialize);
    binding.register_terminator(terminate);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
