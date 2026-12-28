#include "runtime.hpp"
#include <godot_cpp/variant/packed_string_array.hpp>
#include <cmath>
#include <utility>

namespace gas {
namespace {
std::string bytes(const String &name) {
    auto data = name.utf8();
    return {data.get_data(), static_cast<size_t>(data.length())};
}
Scope scope_of(const String &text) {
    if (text == "source" || text.begins_with("source_"))
        return Source;
    if (text == "target" || text.begins_with("target_"))
        return Target;
    return Owner;
}
bool numeric(const Variant &v) {
    return (v.get_type() == Variant::INT || v.get_type() == Variant::FLOAT) &&
           std::isfinite(static_cast<double>(v));
}
Array rows(const Dictionary &d, const char *key) {
    Variant value = d.get(key, Variant());
    return value.get_type() == Variant::ARRAY ? static_cast<Array>(value) : Array();
}
void index_id(Table<Array> &index, const String &path, const String &id) {
    auto &bucket = index[path];
    if (bucket.is_empty() || String(bucket.back()) != id)
        bucket.push_back(id);
}
bool expression(Ability &a, const String &source, Program *result = nullptr) {
    if (source.strip_edges().is_empty())
        return result == nullptr;
    auto [it, added] = a.expressions.try_emplace(source);
    if (added && !it->second.compile(bytes(source), a.slots))
        return false;
    if (result)
        result->code = &it->second;
    return true;
}
bool predicate(Ability &a, Predicate &out, int index, const Dictionary &row, bool optional = false) {
    out.index = index;
    const String condition = row.get("condition", "");
    if (!condition.strip_edges().is_empty() && !expression(a, condition, &out.condition))
        return false;
    const String formula = row.get("formula", "");
    if (optional && formula.strip_edges().is_empty())
        return true;
    return expression(a, formula, &out.amount);
}
bool compile_tags(Catalog &catalog, Ability &a, const Dictionary &d) {
    const auto tags = rows(d, "tags");
    for (int i = 0; i < tags.size(); ++i) {
        const Dictionary row = tags[i];
        const String key = row.get("key", ""), mode = row.get("mode", "");
        RuleType type;
        if (mode == "owned")
            type = RuleType::Owned;
        else if (mode == "grant")
            type = RuleType::Grant;
        else if (mode == "cancel")
            type = RuleType::Cancel;
        else if (mode == "block_ability")
            type = RuleType::BlockAbility;
        else if (mode == "require" || mode == "target_require" || mode == "source_require")
            type = RuleType::Require;
        else if (mode == "block" || mode == "target_block" || mode == "source_block")
            type = RuleType::Block;
        else
            return false;
        a.rules.push_back({type, scope_of(mode), key});
        index_id(catalog.by_tag, mode + String(":") + key, a.id);
        String branch = key;
        while (!branch.is_empty()) {
            index_id(catalog.by_tag, mode + String(":*") + branch, a.id);
            auto at = branch.rfind(".");
            if (at < 0)
                break;
            branch = branch.left(at);
        }
    }
    const auto queries = rows(d, "queries");
    for (int i = 0; i < queries.size(); ++i) {
        const Dictionary row = queries[i];
        const String scope = row.get("scope", ""), op = row.get("op", ""), match = row.get("match", "");
        if ((scope != "owner" && scope != "source" && scope != "target") ||
            (op != "all" && op != "any" && op != "none") || (match != "tree" && match != "exact"))
            return false;
        Query q;
        q.scope = scope_of(scope);
        q.type = op == "all" ? QueryType::All : op == "any" ? QueryType::Any : QueryType::None;
        q.exact = match == "exact";
        const auto keys = rows(row, "keys");
        godot::PackedStringArray names;
        for (int j = 0; j < keys.size(); ++j) {
            q.keys.emplace_back(String(keys[j]));
            names.push_back(keys[j]);
        }
        q.failure = String::utf8(q.scope == Source   ? "来源需"
                                 : q.scope == Target ? "目标需"
                                                     : "持有者需") +
                    String::utf8(op == "all"   ? "全部满足 · "
                                 : op == "any" ? "任一满足 · "
                                               : "全部排除 · ") +
                    String(", ").join(names);
        a.queries.push_back(std::move(q));
    }
    return true;
}
bool compile_cues(Ability &a, const Dictionary &d) {
    const auto cues = rows(d, "cues");
    for (int i = 0; i < cues.size(); ++i) {
        const Dictionary row = cues[i];
        const String trigger = row.get("trigger", ""), ref = row.get("ref", "");
        Cue cue;
        if (!predicate(a, cue, i, row))
            return false;
        const Variant duration = row.get("duration", 0), delay = row.get("delay", 0);
        if (!numeric(duration) || !numeric(delay))
            return false;
        Dictionary base;
        base["ability"] = a.id;
        base["index"] = i;
        for (auto field : {"key", "channel", "binding", "target", "socket", "trigger", "ref", "duration"})
            base[field] = row.get(field, "");
        auto packet = [&](const char *event, double offset) {
            auto prototype = base.duplicate();
            prototype["event"] = event;
            prototype["offset"] = offset;
            cue.packets.push_back({offset, std::move(prototype)});
        };
        const double start = delay, span = duration;
        if (span == 0)
            packet("Executed", start);
        else {
            packet("OnActive", start);
            packet("WhileActive", start);
            packet("Removed", start + span);
        }
        a.cues[trigger][ref].push_back(std::move(cue));
    }
    return true;
}
bool compile_costs(Ability &a, const Dictionary &d) {
    a.costs.try_emplace(String());
    const auto phases = rows(d, "phases");
    for (int i = 0; i < phases.size(); ++i) {
        const Dictionary row = phases[i];
        a.costs.try_emplace(String(row.get("id", "")));
        if (!expression(a, row.get("condition", "")))
            return false;
    }
    const auto costs = rows(d, "costs");
    for (int i = 0; i < costs.size(); ++i) {
        const Dictionary row = costs[i];
        const String kind = row.get("kind", ""), phase = row.get("phase", "");
        Cost c;
        c.key = String(row.get("key", ""));
        if (kind == "attribute") {
            auto slot = a.slots.find(bytes(c.key));
            if (slot == a.slots.end())
                return false;
            c.slot = static_cast<int>(slot->second);
        } else if (kind == "stack")
            c.pool = Stack;
        else if (kind == "cooldown")
            c.pool = Cooldown;
        else
            return false;
        if (!predicate(a, c, i, row) || a.costs.count(phase) == 0)
            return false;
        c.prototype["index"] = i;
        c.prototype["kind"] = kind;
        c.prototype["key"] = c.key;
        a.costs.at(phase).push_back(std::move(c));
    }
    return true;
}
} // namespace

bool Catalog::compile(const Array &entries) {
    definitions.reserve(entries.size());
    for (int i = 0; i < entries.size(); ++i) {
        if (entries[i].get_type() != Variant::DICTIONARY)
            return false;
        const Dictionary d = entries[i];
        const String id = d.get("id", "");
        if (id.is_empty() || definitions.count(id))
            return false;
        Ability &a = definitions[id];
        a.id = id;
        const Array attrs = rows(d, "attributes");
        for (int j = 0; j < attrs.size(); ++j) {
            const Dictionary row = attrs[j];
            const String name = row.get("key", "");
            const Variant v = row.get("value", Variant());
            if (!numeric(v) || !a.slots.emplace(bytes(name), a.attributes.size()).second)
                return false;
            a.attributes.push_back({name, v});
        }
        if (!compile_tags(*this, a, d) || !compile_costs(a, d) || !compile_cues(a, d))
            return false;
        const auto effects = rows(d, "effects");
        for (int j = 0; j < effects.size(); ++j) {
            const Dictionary row = effects[j];
            Effect effect;
            if (!predicate(a, effect, j, row, true))
                return false;
            effect.spec = row.duplicate(true);
            a.effects.push_back(std::move(effect));
        }
        const auto events = rows(d, "events");
        for (int j = 0; j < events.size(); ++j) {
            const Dictionary row = events[j];
            if (!expression(a, row.get("condition", "")))
                return false;
            if (String(row.get("mode", "")) == "listen")
                index_id(listeners, row.get("key", ""), id);
        }
        const auto chains = rows(d, "chains");
        for (int j = 0; j < chains.size(); ++j) {
            const Dictionary row = chains[j];
            if (!expression(a, row.get("condition", "")))
                return false;
            a.chains[String(row.get("event", ""))].push_back(row.duplicate(true));
        }
    }
    return true;
}

bool EFAbilityRuntime::prepare(const Array &entries) {
    auto next = std::make_unique<Catalog>();
    if (!next->compile(entries))
        return false;
    catalog = std::move(next);
    return true;
}

const Ability *EFAbilityRuntime::lookup(const String &id) const {
    if (!catalog)
        return nullptr;
    auto it = catalog->definitions.find(id);
    return it == catalog->definitions.end() ? nullptr : &it->second;
}
static Array read_index(const Table<Array> &index, const String &key, bool deep = false) {
    const auto it = index.find(key);
    return it == index.end() ? Array() : it->second.duplicate(deep);
}
Array EFAbilityRuntime::ids_with_tag(const String &path, const String &mode, bool children) const {
    return catalog ? read_index(catalog->by_tag, mode + String(children ? ":*" : ":") + path) : Array();
}
Array EFAbilityRuntime::listeners_for(const String &event) const {
    return catalog ? read_index(catalog->listeners, event) : Array();
}
Array EFAbilityRuntime::chains_for(const String &id, const String &event) const {
    auto a = lookup(id);
    return a ? read_index(a->chains, event, true) : Array();
}
} // namespace gas
