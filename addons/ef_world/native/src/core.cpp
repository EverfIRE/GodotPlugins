#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <algorithm>
#include <cmath>
#include <unordered_map>
#include <unordered_set>
#include <vector>

using namespace godot;
namespace {
struct Hash {
    size_t operator()(const String &s) const { return s.hash(); }
};
template <class T> using Table = std::unordered_map<String, T, Hash>;
using Set = std::unordered_set<String, Hash>;

// A stable request survives save/load. A delivery lease only lives for one
// handler invocation, so an old callback cannot complete a replacement.
class EFWorldReceipt : public RefCounted {
    GDCLASS(EFWorldReceipt, RefCounted)

    int64_t sequence = 0;
    int64_t active = 0;
    bool consumed = false;
    const Variant paused = String::utf8("游戏暂停"), debug = String::utf8("调试暂停");
    const Variant unfocused = String::utf8("游戏失去焦点"), loading = String::utf8("场景加载");

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("identity", "run", "task", "node", "request"), &EFWorldReceipt::identity);
        ClassDB::bind_method(D_METHOD("claim"), &EFWorldReceipt::claim);
        ClassDB::bind_method(D_METHOD("withdraw"), &EFWorldReceipt::withdraw);
        ClassDB::bind_method(D_METHOD("take", "lease", "result"), &EFWorldReceipt::take);
        ClassDB::bind_method(D_METHOD("advance", "remaining", "delta", "contexts"), &EFWorldReceipt::advance);
    }

public:
    String identity(int64_t run, const String &task, const String &node, int64_t request) const {
        return String::num_int64(run) + "/" + String::num_int64(request) + "/" +
                String::num_int64(task.length()) + ":" + task + node;
    }

    int64_t claim() {
        if (consumed || active != 0) return 0;
        active = ++sequence;
        return active;
    }

    void withdraw() { active = 0; }

    // Lease zero is reserved for the owner's explicit cancel/timeout action.
    int take(int64_t lease, const String &result) {
        if (consumed || (lease == 0 ? result != "cancelled" && result != "timeout" : lease != active))
            return 0;
        if (result != "success" && result != "failed" && result != "cancelled" &&
                !(lease == 0 && result == "timeout")) return 0;
        consumed = true;
        active = 0;
        return result == "success" ? 1 : -1;
    }

    // Timeout uses online frame time. Dialogue and cinematic contexts pause
    // gameplay clocks, but must not stop their own receipt deadlines.
    double advance(double remaining, double delta, const Dictionary &contexts) const {
        if (remaining <= 0.0 || !std::isfinite(delta) || delta <= 0.0 ||
                contexts.has(paused) || contexts.has(debug) || contexts.has(unfocused) || contexts.has(loading))
            return remaining;
        return delta + 1e-9 >= remaining ? 0.0 : remaining - delta;
    }
};

class EFWorldGraph : public RefCounted {
    GDCLASS(EFWorldGraph, RefCounted)

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("prepare", "objects", "links"), &EFWorldGraph::prepare);
        ClassDB::bind_method(D_METHOD("edge", "id", "port"), &EFWorldGraph::edge);
        ClassDB::bind_method(D_METHOD("edges", "id"), &EFWorldGraph::edges);
        ClassDB::bind_method(D_METHOD("matching", "event", "payload", "context"), &EFWorldGraph::matching);
        ClassDB::bind_method(D_METHOD("resolve_all", "raw"), &EFWorldGraph::resolve_all);
    }

    struct Filter {
        Variant key;
        Variant value;
        PackedStringArray path;
    };
    struct Listener {
        String id;
        std::vector<Filter> filters;
    };
    Table<std::vector<Listener>> listeners;
    Table<Table<Dictionary>> ports;
    Table<Array> outgoing;

    static bool number(const Variant &v) {
        return v.get_type() == Variant::INT || v.get_type() == Variant::FLOAT;
    }

    static bool matches(const Listener &entry, const Dictionary &payload, const Dictionary &context) {
        for (const Filter &filter : entry.filters) {
            Variant expected = filter.value;
            if (!filter.path.is_empty()) {
                expected = context;
                for (int i = 0; i < filter.path.size(); ++i) {
                    if (expected.get_type() != Variant::DICTIONARY) return false;
                    expected = Dictionary(expected).get(filter.path[i], Variant());
                }
            }
            const Variant actual = payload.get(filter.key, Variant());
            if (expected.get_type() == Variant::NIL) return false;
            // Godot Variant::operator== is type-strict. JSON numbers are floats,
            // while game code often sends the same count as an integer.
            if (expected.get_type() != actual.get_type()) {
                if (!number(expected) || !number(actual) || double(expected) != double(actual))
                    return false;
            } else if (!(actual == expected)) return false;
        }
        return true;
    }

public:
    // Keep the first edge for each port. Choice lists retain authoring order.
    void prepare(const Array &objects, const Array &links) {
        ports.clear();
        outgoing.clear();
        listeners.clear();
        for (int i = 0; i < links.size(); ++i) {
            if (links[i].get_type() != Variant::DICTIONARY) continue;
            Dictionary edge = links[i];
            if (!edge.has("from")) continue;
            String id = edge["from"];
            outgoing[id].append(edge);
            ports[id].emplace(edge.get("port", "next"), edge);
        }
        for (int i = 0; i < objects.size(); ++i) {
            if (objects[i].get_type() != Variant::DICTIONARY) continue;
            Dictionary node = objects[i];
            if (String(node.get("kind", "")) != String::utf8("事件")) continue;
            Listener entry{node.get("id", ""), {}};
            const Dictionary filter = node.get("filter", Dictionary());
            const Array keys = filter.keys();
            for (int k = 0; k < keys.size(); ++k) {
                Variant value = filter[keys[k]];
                Filter f{keys[k], value, {}};
                if (value.get_type() == Variant::STRING && String(value).begins_with("$"))
                    f.path = String(value).substr(1).split(".");
                entry.filters.push_back(std::move(f));
            }
            listeners[node.get("event", "story.signal")].push_back(std::move(entry));
        }
    }

    Dictionary edge(const String &id, const String &port) const {
        auto node = ports.find(id);
        if (node == ports.end()) return {};
        auto found = node->second.find(port);
        return found == node->second.end() ? Dictionary() : found->second;
    }

    Array edges(const String &id) const {
        auto node = outgoing.find(id);
        return node == outgoing.end() ? Array() : node->second;
    }

    Array matching(const String &event, const Dictionary &payload, const Dictionary &context) const {
        Array ids;
        auto it = listeners.find(event);
        if (it != listeners.end())
            for (const auto &entry : it->second)
                if (matches(entry, payload, context)) ids.append(entry.id);
        return ids;
    }

    // Iterative memoization avoids walking the same template chain for every instance.
    // Missing parents and cycles are omitted so the editor can still repair those rows.
    Dictionary resolve_all(const Dictionary &raw) const {
        Dictionary result;
        Set failed;
        const Array ids = raw.keys();
        for (int i = 0; i < ids.size(); ++i) {
            String id = ids[i];
            if (result.has(id) || failed.count(id)) continue;
            std::vector<String> chain;
            Set seen;
            while (!id.is_empty() && !result.has(id)) {
                if (failed.count(id) || !raw.has(id) || !seen.insert(id).second) {
                    failed.insert(chain.begin(), chain.end());
                    chain.clear();
                    break;
                }
                chain.push_back(id);
                const Dictionary row = raw[id];
                id = row.get("template", "");
            }
            Dictionary merged = result.get(id, Dictionary());
            for (auto it = chain.rbegin(); it != chain.rend(); ++it) {
                merged = merged.duplicate();
                merged.merge(raw[*it], true);
                result[*it] = merged;
            }
        }
        return result;
    }
};

void initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(EFWorldGraph);
        GDREGISTER_CLASS(EFWorldReceipt);
    }
}
void terminate(ModuleInitializationLevel) {}
} // namespace

extern "C" GDExtensionBool GDE_EXPORT ef_world_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(proc, lib, init);
    binding.register_initializer(initialize);
    binding.register_terminator(terminate);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
