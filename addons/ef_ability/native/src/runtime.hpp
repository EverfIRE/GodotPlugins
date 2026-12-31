#pragma once
#include "formula.hpp"
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <array>
#include <memory>
#include <unordered_map>
#include <vector>

namespace gas {
using godot::Array;
using godot::Dictionary;
using godot::String;
using godot::Variant;
struct Hash {
    size_t operator()(const String &s) const { return static_cast<size_t>(s.hash()); }
};
template <class T> using Table = std::unordered_map<String, T, Hash>;
using Tags = std::vector<String>;
// Most definitions fit on the stack. Larger projects use the same code with a spill buffer.
struct Values {
    std::array<double, 16> local;
    std::vector<double> spill;
    double *data = local.data();
    void resize(size_t n) {
        if (n > local.size()) {
            spill.resize(n);
            data = spill.data();
        }
    }
};

enum class RuleType { Owned, Grant, Cancel, BlockAbility, Require, Block };
enum class QueryType { All, Any, None };
enum Pool { Attribute, Stack, Cooldown };
enum Scope { Owner, Source, Target, Active, Blocked };
struct TagRule {
    RuleType type;
    Scope scope;
    String key;
};
struct Query {
    Scope scope;
    QueryType type;
    bool exact;
    Tags keys;
    String failure;
};
// The node-based expressions table owns bytecode for the life of its ability.
// Rehash does not invalidate pointers to elements. Never copy an Ability.
struct Program {
    const Formula *code = nullptr;
    Value run(const Values &values) const {
        return code ? code->run(values.data) : Value{1, {}};
    }
};
struct Predicate {
    Program condition, amount;
    int index = 0;
};
struct Cost : Predicate {
    Pool pool = Attribute;
    int slot = -1;
    String key;
    Dictionary prototype;
};
struct Cue : Predicate {
    struct Packet {
        double offset;
        Dictionary prototype;
    };
    std::vector<Packet> packets;
};
struct Effect : Predicate {
    Dictionary spec;
};
struct AttributeSlot {
    Variant name;
    Variant initial;
};
struct Ability {
    Ability() = default;
    Ability(const Ability &) = delete;
    Ability &operator=(const Ability &) = delete;
    String id;
    Slots slots;
    std::vector<AttributeSlot> attributes;
    std::vector<TagRule> rules;
    std::vector<Query> queries;
    Table<std::vector<Cost>> costs;
    Table<Table<std::vector<Cue>>> cues;
    Table<Array> chains;
    std::vector<Effect> effects;
    Table<Formula> expressions;
};
struct Catalog {
    Table<Ability> definitions;
    Table<Array> listeners, by_tag;
    bool compile(const Array &definitions);
};

// All host-specific state is passed in for each request. A compiled catalog has no actor
// pointers, clocks or caches of previous results, and may be shared between callers.
class EFAbilityRuntime : public godot::RefCounted {
    GDCLASS(EFAbilityRuntime, godot::RefCounted)
    std::unique_ptr<Catalog> catalog;
    const Ability *lookup(const String &id) const;
    const std::array<Variant, 3> pools = {"attributes", "stacks", "cooldowns"};
    const std::array<Variant, 5> tag_fields = {"tags", "source_tags", "target_tags", "active_tags",
                                              "blocked_tags"};
    // Hold the keys as Variants. Literal-to-Variant conversions allocate a new Godot
    // string on every dictionary access, even when the key is already present.
    const std::array<Variant, 4> identifiers = {"instance", "source_id", "source_type", "target_id"};
    const std::array<Variant, 4> effect_fields = {"delay", "duration", "interval", "stacks"};
    const Variant key_enabled = "enabled", key_effect = "effect";
    const std::array<String, 7> triggers = {"activate", "phase_start", "phase_end", "effect",
                                            "event",    "finish",      "cancel"};
    const Variant blank = "", key_payload = "payload", key_magnitude = "magnitude", key_packets = "packets";
    const Dictionary empty_dictionary;
    const Variant key_ok = "ok", key_error = "error", key_grant = "grant", key_cancel = "cancel",
                  key_block = "block";
    const Variant key_changes = "changes", key_state = "state", key_amount = "amount", key_before = "before",
                  key_after = "after";
    Dictionary requirements(const Ability &a, const Dictionary &ctx, const Dictionary &stacks, Array &grant,
                            Array &cancel, Array &block) const;

  protected:
    static void _bind_methods();

  public:
    bool prepare(const Array &definitions);
    Dictionary plan_activation(const String &id, const Dictionary &context, const String &phase) const;
    Dictionary cue_packets(const String &id, const String &trigger, const String &ref,
                           const Dictionary &context) const;
    Dictionary effect_spec(const String &id, int index, const Dictionary &context) const;
    // Validated sparse inputs use the existing compiled programs. Never rebuild
    // the catalog or install per-cast values in the shared definition.
    Dictionary plan_tuned(const String &id, const Dictionary &context, const String &phase,
                          const Dictionary &values, const Dictionary &amounts) const;
    Dictionary effect_tuned(const String &id, int index, const Dictionary &context,
                            const Dictionary &values, const Dictionary &fields) const;
    Dictionary cues_tuned(const String &id, const String &trigger, const String &ref, const Dictionary &context,
                          const Dictionary &values, const Dictionary &cues) const;
    Dictionary evaluate(const String &id, const String &expr, const Dictionary &overrides) const;
    Array ids_with_tag(const String &path, const String &mode, bool include_children) const;
    Array listeners_for(const String &event) const;
    Array chains_for(const String &id, const String &event) const;
};
} // namespace gas
