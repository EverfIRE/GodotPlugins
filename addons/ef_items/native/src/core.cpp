#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/callable.hpp>
#include <algorithm>
#include <unordered_map>
#include <unordered_set>
#include <vector>
#include "loot.hpp"

using namespace godot;
namespace {
struct Hash {
    size_t operator()(const String &s) const { return s.hash(); }
};
template <class T> using Table = std::unordered_map<String, T, Hash>;
using Set = std::unordered_set<String, Hash>;

class EFItemRuntime : public RefCounted {
    GDCLASS(EFItemRuntime, RefCounted)

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("prepare", "definitions", "triggers"), &EFItemRuntime::prepare);
        ClassDB::bind_method(D_METHOD("get_item", "id"), &EFItemRuntime::get_item);
        ClassDB::bind_method(D_METHOD("plan_trigger", "id", "trigger", "context", "source_tags", "sources", "resolve"), &EFItemRuntime::plan_trigger);
        ClassDB::bind_method(D_METHOD("update_row", "index", "item", "abilities"), &EFItemRuntime::update_row);
        ClassDB::bind_method(D_METHOD("index_rows", "items", "abilities"), &EFItemRuntime::index_rows);
        ClassDB::bind_method(D_METHOD("search", "query", "kind", "favorites", "only_favorites"), &EFItemRuntime::search);
    }

    struct Row {
        String id, kind, text;
    };
    struct Item {
        Dictionary definition;
        Table<std::vector<Dictionary>> triggers;
    };
    std::vector<Row> rows;
    Table<Item> catalog;

    static Dictionary failure(const String &message) {
        Dictionary result;
        result["ok"] = false;
        result["error"] = message;
        result["plans"] = Array();
        return result;
    }

public:
    void prepare(const Array &definitions, const Dictionary &triggers) {
        catalog.clear();
        catalog.reserve(definitions.size());
        for (int i = 0; i < definitions.size(); ++i) {
            const Dictionary entry = definitions[i];
            Item &item = catalog[entry["id"]];
            item.definition = entry.duplicate(true);
            const Dictionary supported = triggers.get(entry["kind"], Dictionary());
            const Array keys = supported.keys();
            for (int k = 0; k < keys.size(); ++k) item.triggers[keys[k]];
            const Array bindings = item.definition["bindings"];
            for (int j = 0; j < bindings.size(); ++j) {
                const Dictionary b = bindings[j];
                if (bool(b["enabled"])) item.triggers[b["trigger"]].push_back(b);
            }
        }
    }

    Dictionary get_item(const String &id) const {
        auto found = catalog.find(id);
        return found == catalog.end() ? Dictionary() : found->second.definition.duplicate(true);
    }

    // Resolve only enabled bindings for this trigger. A failed plan discards all
    // provisional changes. Reference validity is rechecked by the current ability API.
    Dictionary plan_trigger(const String &id, const String &trigger, const Dictionary &context,
                            const Variant &source_tags, const Dictionary &sources, const Callable &resolve) const {
        const auto item = catalog.find(id);
        if (item == catalog.end()) return failure(String::utf8("物品不存在 · ") + id);
        const auto route = item->second.triggers.find(trigger);
        if (route == item->second.triggers.end()) return failure(String::utf8("未知触发时机"));
        if (source_tags.get_type() != Variant::DICTIONARY) return failure(String::utf8("无效的来源标签"));
        const Dictionary &definition = item->second.definition;
        Dictionary inputs = context.duplicate(true);
        Dictionary tags = Dictionary(source_tags).duplicate();
        const Array item_tags = definition["tags"];
        for (int k = 0; k < item_tags.size(); ++k) tags[item_tags[k]] = true;
        inputs["source_tags"] = tags;
        Array plans;
        // Keep references valid even if a host callback reconfigures the catalog.
        const auto bindings = route->second;
        const Variant source = sources.get(definition["kind"], "");
        for (const auto &b : bindings) {
            Dictionary ref;
            ref["ability_id"] = b["ability_id"];
            ref["source_id"] = id;
            ref["source_type"] = source;
            ref["overrides"] = Dictionary(b["overrides"]).duplicate();
            const Dictionary plan = resolve.call(ref, inputs);
            if (!bool(plan.get("ok", false))) {
                Dictionary error = failure(plan.get("error", String::utf8("能力引用失效")));
                error["ability_id"] = b["ability_id"];
                return error;
            }
            plans.append(plan);
            for (const char *pool : {"attributes", "stacks", "cooldowns"})
                if (!inputs.has(pool)) inputs[pool] = Dictionary();
            const Array changes = plan.get("changes", Array());
            for (int k = 0; k < changes.size(); ++k) {
                const Dictionary change = changes[k];
                const String kind = change["kind"];
                const char *pool = kind == "attribute" ? "attributes" : kind == "stack" ? "stacks" : "cooldowns";
                Dictionary values = inputs[pool];
                values[change["key"]] = change["after"];
            }
        }
        Dictionary state, result;
        for (const char *pool : {"attributes", "stacks", "cooldowns"})
            state[pool] = inputs.get(pool, Dictionary());
        result["ok"] = true;
        result["error"] = "";
        result["plans"] = plans;
        result["state"] = state;
        return result;
    }

    void update_row(int index, const Dictionary &item, const Dictionary &abilities) {
        if (index < 0 || size_t(index) >= rows.size()) return;
        auto &row = rows[index];
        row.id = item["id"];
        row.kind = item["kind"];
        String text = String(item["name"]) + " " + row.id;
        const Array tags = item["tags"], bindings = item["bindings"];
        for (int k = 0; k < tags.size(); ++k) text += String(" ") + String(tags[k]);
        for (int k = 0; k < bindings.size(); ++k) {
            const Dictionary b = bindings[k];
            const String id = b["ability_id"];
            const Dictionary a = abilities.get(id, Dictionary());
            text += String(" ") + id + String(" ") + String(a.get("name", ""));
        }
        row.text = text.to_lower();
    }

    void index_rows(const Array &items, const Dictionary &abilities) {
        rows.resize(items.size());
        for (int i = 0; i < items.size(); ++i) update_row(i, items[i], abilities);
    }

    Array search(const String &query, const String &kind, const Array &favorites, bool only_favorites) const {
        Set ids;
        if (only_favorites)
            for (int i = 0; i < favorites.size(); ++i) ids.insert(favorites[i]);
        const String needle = query.strip_edges().to_lower();
        Array result;
        for (size_t i = 0; i < rows.size(); ++i) {
            const auto &row = rows[i];
            if (!kind.is_empty() && row.kind != kind) continue;
            if (only_favorites && !ids.count(row.id)) continue;
            if (needle.is_empty() || row.text.contains(needle)) result.append(int(i));
        }
        return result;
    }
};

void initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(EFItemRuntime);
        GDREGISTER_CLASS(EFLootRuntime);
    }
}
void terminate(ModuleInitializationLevel) {}
} // namespace

extern "C" GDExtensionBool GDE_EXPORT ef_items_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(proc, lib, init);
    binding.register_initializer(initialize);
    binding.register_terminator(terminate);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
