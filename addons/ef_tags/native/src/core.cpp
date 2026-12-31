#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <algorithm>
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

class EFTagIndex : public RefCounted {
    GDCLASS(EFTagIndex, RefCounted)

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("valid", "path"), &EFTagIndex::valid);
        ClassDB::bind_method(D_METHOD("prepare", "paths"), &EFTagIndex::prepare);
        ClassDB::bind_method(D_METHOD("has", "key", "exact_only"), &EFTagIndex::has);
        ClassDB::bind_method(D_METHOD("query", "group"), &EFTagIndex::query);
        ClassDB::bind_method(D_METHOD("references", "ability"), &EFTagIndex::references);
        ClassDB::bind_method(D_METHOD("registry", "catalog"), &EFTagIndex::registry);
        ClassDB::bind_method(D_METHOD("index_catalog", "catalog", "standard"), &EFTagIndex::index_catalog);
        ClassDB::bind_method(D_METHOD("search", "query"), &EFTagIndex::search);
    }

    Set exact, tree;
    struct Label { String path, text; };
    std::vector<Label> labels;

    // A malformed child invalidates its whole expression, including "none".
    int test(const Dictionary &group, int depth) const {
        if (depth > 32) return -1;
        const Variant op = group.get("op", Variant()), mode = group.get("match", "tree");
        if (op.get_type() != Variant::STRING || mode.get_type() != Variant::STRING) return -1;
        const String name = op, match = mode;
        if (match != "tree" && match != "exact") return -1;
        const Variant keys = group.get("keys", Array()), children = group.get("groups", Array());
        if (keys.get_type() != Variant::ARRAY || children.get_type() != Variant::ARRAY) return -1;
        const Array paths = keys, groups = children;
        int hits = 0;
        for (int i = 0; i < paths.size(); ++i) {
            if (paths[i].get_type() != Variant::STRING || !valid(paths[i])) return -1;
            hits += has(paths[i], match == "exact");
        }
        for (int i = 0; i < groups.size(); ++i) {
            if (groups[i].get_type() != Variant::DICTIONARY) return -1;
            const int hit = test(groups[i], depth + 1);
            if (hit < 0) return -1;
            hits += hit;
        }
        if (name == "any") return hits > 0;
        if (name == "all") return hits == paths.size() + groups.size();
        if (name == "none") return hits == 0;
        return -1;
    }

public:
    bool valid(const String &path) const {
        if (path.is_empty() || path.length() > 256) return false;
        bool start = true;
        for (int i = 0; i < path.length(); ++i) {
            const char32_t c = path[i];
            if (c == '.' && !start) { start = true; continue; }
            if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' ||
                    (!start && c >= '0' && c <= '9')) { start = false; continue; }
            return false;
        }
        return !start;
    }

    void prepare(const Array &paths) {
        exact.clear();
        tree.clear();
        for (int i = 0; i < paths.size(); ++i) {
            if (paths[i].get_type() != Variant::STRING || !valid(paths[i])) continue;
            String key = paths[i];
            exact.insert(key);
            while (tree.insert(key).second) {
                int dot = key.rfind(".");
                if (dot < 0) break;
                key = key.left(dot);
            }
        }
    }

    bool has(const String &key, bool exact_only) const {
        return (exact_only ? exact : tree).count(key) != 0;
    }

    bool query(const Dictionary &group) const { return test(group, 0) == 1; }

private:
    // Keep Godot values on the index instance, not in process-wide statics.
    // Registration only needs counts. Allocate locations for callers that
    // actually use them and keep the section order identical for all three.
    enum Section { TAGS, EVENTS, EFFECTS, CHAINS, QUERIES, COSTS, CUES, SECTION_COUNT };
    const Variant sections[SECTION_COUNT] = {"tags", "events", "effects", "chains", "queries", "costs", "cues"};
    const Variant key_field = "key", keys_field = "keys", event_field = "event", ref_field = "ref";
    const Variant type_field = "type", kind_field = "kind", trigger_field = "trigger";
    const Variant empty_rows = Array(), empty_key = "";
    const String tag_type = "tag", event_type = "event", attribute_kind = "attribute";

    template <typename Visit>
    void visit_references(const Dictionary &ability, Visit visit) const {
        for (int s = 0; s < SECTION_COUNT; ++s) {
            const Array rows = ability.get(sections[s], empty_rows);
            for (int i = 0, n = rows.size(); i < n; ++i) {
                const Dictionary row = rows[i];
                bool event = s == EVENTS || s == CHAINS;
                if (s == EFFECTS) {
                    const String type = row.get(type_field, empty_key);
                    event = type == event_type;
                    if (!event && type != tag_type) continue;
                }
                if (s == COSTS && String(row.get(kind_field, empty_key)) == attribute_kind) continue;
                if (s == QUERIES) {
                    const Array keys = row.get(keys_field, empty_rows);
                    for (int j = 0, count = keys.size(); j < count; ++j)
                        visit(keys[j], sections[s], i, keys_field, j, false);
                    continue;
                }
                const Variant &field = s == CHAINS ? event_field : key_field;
                visit(row.get(field, empty_key), sections[s], i, field, -1, event);
                if (s == CUES && String(row.get(trigger_field, empty_key)) == event_type)
                    visit(row.get(ref_field, empty_key), sections[s], i, ref_field, -1, true);
            }
        }
    }

public:
    Array references(const Dictionary &ability) const {
        Array refs;
        visit_references(ability, [&](const Variant &path, const Variant &section, int i, const Variant &field, int j, bool) {
            refs.append(Array::make(path, section, i, field, j));
        });
        return refs;
    }

    Dictionary registry(const Dictionary &catalog) const {
        Dictionary used, events;
        const Array abilities = catalog.get("abilities", empty_rows);
        for (int i = 0, n = abilities.size(); i < n; ++i) {
            visit_references(abilities[i], [&](const Variant &path, const Variant &, int, const Variant &, int, bool event) {
                used[path] = int64_t(used.get(path, 0)) + 1;
                if (event) events[path] = true;
            });
        }
        Dictionary result;
        result["used"] = used;
        result["events"] = events;
        return result;
    }

    Dictionary index_catalog(const Dictionary &catalog, const Dictionary &standard) {
        Dictionary names = standard.duplicate(), refs;
        names.merge(catalog.get("tag_dictionary", Dictionary()), true);
        const Array abilities = catalog.get("abilities", Array());
        for (int i = 0; i < abilities.size(); ++i) {
            const Dictionary a = abilities[i];
            visit_references(a, [&](const Variant &path, const Variant &section, int row, const Variant &, int, bool) {
                if (!names.has(path)) names[path] = "";
                if (!refs.has(path)) refs[path] = Array();
                Array list = refs[path];
                list.append(Array::make(a, section, row));
            });
        }
        const Array paths = names.keys();
        for (int i = 0; i < paths.size(); ++i) {
            String path = paths[i];
            for (int pos = path.rfind("."); pos > 0; pos = path.rfind(".")) {
                path = path.left(pos);
                if (names.has(path)) break;
                names[path] = "";
            }
        }
        labels.clear();
        const Array keys = names.keys();
        labels.reserve(keys.size());
        for (int i = 0; i < keys.size(); ++i) {
            const String key = keys[i];
            labels.push_back({key, (key + String(" ") + String(names[key])).to_lower()});
        }
        std::sort(labels.begin(), labels.end(), [](const Label &a, const Label &b) { return a.path < b.path; });
        Dictionary result;
        result["names"] = names;
        result["refs"] = refs;
        return result;
    }

    Array search(const String &query) const {
        const String needle = query.strip_edges().to_lower();
        Array result;
        for (const auto &label : labels)
            if (needle.is_empty() || label.text.contains(needle)) result.append(label.path);
        return result;
    }
};

void initialize(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE)
        GDREGISTER_CLASS(EFTagIndex);
}
void terminate(ModuleInitializationLevel) {}
} // namespace

extern "C" GDExtensionBool GDE_EXPORT ef_tags_init(GDExtensionInterfaceGetProcAddress proc,
        GDExtensionClassLibraryPtr lib, GDExtensionInitialization *init) {
    GDExtensionBinding::InitObject binding(proc, lib, init);
    binding.register_initializer(initialize);
    binding.register_terminator(terminate);
    binding.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return binding.init();
}
