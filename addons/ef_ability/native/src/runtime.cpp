#include "runtime.hpp"
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>
#include <algorithm>
#include <cmath>

namespace gas {
namespace {
using godot::UtilityFunctions;
String u(const char *s) {
    return String::utf8(s);
}
String text(const std::string &s) {
    return String::utf8(s.c_str(), s.size());
}
Dictionary failure(const String &reason, const char *section = "base", int index = -1) {
    Dictionary out;
    out["ok"] = false;
    out["error"] = reason;
    out["section"] = section;
    out["index"] = index;
    out["changes"] = Array();
    out["packets"] = Array();
    return out;
}
Dictionary success() {
    Dictionary out;
    out["ok"] = true;
    out["error"] = "";
    return out;
}
bool number(const Variant &v) {
    return (v.get_type() == Variant::INT || v.get_type() == Variant::FLOAT) && std::isfinite(double(v));
}
bool valid(const String &s) {
    const int64_t len = s.length();
    if (!len || len > 256)
        return false;
    const auto *p = s.ptr();
    bool start = true;
    for (int64_t i = 0; i < len; ++i) {
        const char32_t c = p[i];
        if (c == '.') {
            if (start)
                return false;
            start = true;
        } else {
            if (!(c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                  (!start && c >= '0' && c <= '9')))
                return false;
            start = false;
        }
    }
    return !start;
}
bool matches(const String &actual, const String &request, bool exact = false) {
    if (actual == request)
        return true;
    if (exact)
        return false;
    const auto len = request.length();
    return actual.length() > len && actual[len] == '.' && actual.begins_with(request);
}
bool has(const Tags &set, const String &request, bool exact = false) {
    return std::any_of(set.begin(), set.end(), [&](const String &tag) { return matches(tag, request, exact); });
}
bool tags_from(const Variant &v, Tags &tags) {
    if (v.get_type() == Variant::PACKED_STRING_ARRAY) {
        const godot::PackedStringArray list = v;
        for (int i = 0; i < list.size(); ++i) {
            if (!valid(list[i]))
                return false;
            tags.push_back(list[i]);
        }
        return true;
    }
    if (v.get_type() != Variant::ARRAY && v.get_type() != Variant::DICTIONARY)
        return false;
    const Array list = v.get_type() == Variant::ARRAY ? Array(v) : Dictionary(v).keys();
    tags.reserve(list.size());
    for (int i = 0; i < list.size(); ++i) {
        if (list[i].get_type() != Variant::STRING || !valid(list[i]))
            return false;
        tags.emplace_back(String(list[i]));
    }
    return true;
}
bool read_dictionary(const Dictionary &ctx, const Variant &key, Dictionary &out, bool isolate = false) {
    const Variant v = ctx.get(key, Variant());
    if (v.get_type() == Variant::NIL)
        return !ctx.has(key);
    if (v.get_type() != Variant::DICTIONARY)
        return false;
    out = isolate ? Dictionary(v).duplicate() : Dictionary(v);
    return true;
}
String resolve(const Ability &a, const Dictionary &attrs, Values &vars, const Dictionary *defaults = nullptr) {
    vars.resize(a.attributes.size());
    size_t i = 0;
    if (!defaults && attrs.is_empty()) {
        // prepare() already validated these numeric slots.
        for (const auto &attr : a.attributes)
            vars.data[i++] = double(attr.initial);
        return {};
    }
    for (const auto &attr : a.attributes) {
        auto v = defaults ? attrs.get(attr.name, defaults->get(attr.name, attr.initial))
                          : attrs.get(attr.name, attr.initial);
        if (!number(v))
            return u("属性无效 · ") + String(attr.name);
        vars.data[i++] = double(v);
    }
    return {};
}
Dictionary evaluated(const Value &v) {
    auto result = success();
    result["ok"] = v.ok();
    result["value"] = v.number;
    result["error"] = text(v.error);
    return result;
}
} // namespace

Dictionary EFAbilityRuntime::requirements(const Ability &a, const Dictionary &ctx, const Dictionary &stacks,
                                               Array &grant, Array &cancel, Array &block) const {
    std::array<Tags, 5> scopes;
    for (size_t i = 0; i < tag_fields.size(); ++i) {
        if (ctx.has(tag_fields[i]) && !tags_from(ctx[tag_fields[i]], scopes[i]))
            return failure(u("无效的标签集合 · ") + String(tag_fields[i]));
    }
    if (!stacks.is_empty()) {
        const Array keys = stacks.keys();
        for (int i = 0; i < keys.size(); ++i) {
            const Variant &key = keys[i], &value = stacks[key];
            if (key.get_type() != Variant::STRING || !valid(key) || !number(value) || double(value) < 0 ||
                std::floor(double(value)) != double(value))
                return failure(u("状态层数无效 · ") + UtilityFunctions::str(key));
            if (double(value) > 0)
                scopes[Owner].push_back(key);
        }
    }
    for (size_t i = 0; i < a.rules.size(); ++i) {
        const auto &r = a.rules[i];
        switch (r.type) {
        case RuleType::Owned:
            for (const auto &t : scopes[Blocked])
                if (matches(r.key, t))
                    return failure(u("被其他能力阻止 · ") + t, "tags", i);
            break;
        case RuleType::Grant:
            grant.push_back(r.key);
            break;
        case RuleType::BlockAbility:
            block.push_back(r.key);
            break;
        case RuleType::Cancel:
            for (const auto &t : scopes[Active])
                if (matches(t, r.key) && !cancel.has(t))
                    cancel.push_back(t);
            break;
        case RuleType::Require:
        case RuleType::Block:
            if (has(scopes[r.scope], r.key) != (r.type == RuleType::Require)) {
                const auto subject = u(r.scope == Source ? "来源" : r.scope == Target ? "目标" : "持有者");
                return failure(subject + u(r.type == RuleType::Require ? "缺少必要标签 · " : "命中阻止标签 · ") +
                                   r.key,
                               "tags", i);
            }
            break;
        }
    }
    for (size_t i = 0; i < a.queries.size(); ++i) {
        const auto &q = a.queries[i];
        auto contains = [&](const String &t) { return has(scopes[q.scope], t, q.exact); };
        const bool ok = q.type == QueryType::All   ? std::all_of(q.keys.begin(), q.keys.end(), contains)
                        : q.type == QueryType::Any ? std::any_of(q.keys.begin(), q.keys.end(), contains)
                                                   : std::none_of(q.keys.begin(), q.keys.end(), contains);
        if (!ok)
            return failure(q.failure, "queries", i);
    }
    return {};
}

Dictionary EFAbilityRuntime::plan_activation(const String &id, const Dictionary &ctx,
                                                  const String &phase) const {
    return plan_tuned(id, ctx, phase, empty_dictionary, empty_dictionary);
}

Dictionary EFAbilityRuntime::plan_tuned(const String &id, const Dictionary &ctx, const String &phase,
                                        const Dictionary &values, const Dictionary &amounts) const {
    const Ability *a = lookup(id);
    if (!a)
        return failure(u("找不到能力 · ") + id);
    auto batch = a->costs.find(phase);
    if (batch == a->costs.end())
        return failure(u("未知阶段 · ") + phase);
    std::array<Dictionary, 3> state;
    for (size_t i = 0; i < pools.size(); ++i)
        if (!read_dictionary(ctx, pools[i], state[i], true))
            return failure(u("无效的资源集合 · ") + String(pools[i]));
    if (!state[Cooldown].is_empty()) {
        const auto keys = state[Cooldown].keys();
        for (int i = 0; i < keys.size(); ++i) {
            const Variant &key = keys[i];
            const auto &v = state[Cooldown][key];
            if (key.get_type() != Variant::STRING || !valid(key) || !number(v) || double(v) < 0)
                return failure(u("剩余冷却无效 · ") + UtilityFunctions::str(key));
        }
    }
    Array grant, cancel, block, changes;
    if (phase.is_empty()) {
        auto error = requirements(*a, ctx, state[Stack], grant, cancel, block);
        if (!error.is_empty())
            return error;
    }
    Values vars;
    const auto *defaults = values.is_empty() ? nullptr : &values;
    const auto problem = resolve(*a, state[Attribute], vars, defaults);
    if (!problem.is_empty())
        return failure(problem);
    // Read all expressions against the pre-commit snapshot. Debit only private ledgers.
    for (const auto &cost : batch->second) {
        const Value gate = cost.condition.run(vars);
        if (!gate.ok())
            return failure(text(gate.error), "costs", cost.index);
        if (gate.number == 0)
            continue;
        const auto override_amount = amounts.is_empty() ? Variant() : amounts.get(cost.index, Variant());
        if (override_amount.get_type() != Variant::NIL && !number(override_amount))
            return failure(u("无效消耗量"), "costs", cost.index);
        const Value result = override_amount.get_type() == Variant::NIL
                                 ? cost.amount.run(vars) : Value{double(override_amount), {}};
        if (!result.ok())
            return failure(text(result.error), "costs", cost.index);
        const double amount = result.number;
        if (amount < 0 || (cost.pool == Stack && std::floor(amount) != amount))
            return failure(u("消耗量须非负，层数须为整数"), "costs", cost.index);
        auto &pool = state[cost.pool];
        auto before = pool.get(cost.key, cost.slot < 0 ? Variant(0.0) :
                (defaults ? Variant(vars.data[cost.slot]) : a->attributes[cost.slot].initial));
        if (!number(before) || double(before) < 0 ||
            (cost.pool == Stack && std::floor(double(before)) != double(before)))
            return failure(u("资源值无效 · ") + cost.key, "costs", cost.index);
        double after = double(before) - amount;
        if (cost.pool == Cooldown) {
            if (double(before) > 0)
                return failure(cost.key + u(" 冷却中 · 剩余 ") + UtilityFunctions::str(before) + u(" 秒"),
                               "costs", cost.index);
            after = amount;
        } else if (after < 0) {
            return failure(cost.key + u(" 不足 · 需要 ") + UtilityFunctions::str(amount) + u("，当前 ") +
                               UtilityFunctions::str(before),
                           "costs", cost.index);
        }
        pool[cost.key] = after;
        Dictionary change = cost.prototype.duplicate();
        change[key_amount] = amount;
        change[key_before] = before;
        change[key_after] = after;
        changes.push_back(change);
    }
    Dictionary balances;
    for (size_t i = 0; i < pools.size(); ++i)
        balances[pools[i]] = state[i];
    Dictionary out;
    out[key_ok] = true;
    out[key_error] = blank;
    out[key_grant] = grant;
    out[key_cancel] = cancel;
    out[key_block] = block;
    out[key_changes] = changes;
    out[key_state] = balances;
    return out;
}

Dictionary EFAbilityRuntime::cue_packets(const String &id, const String &trigger, const String &ref,
                                              const Dictionary &ctx) const {
    return cues_tuned(id, trigger, ref, ctx, empty_dictionary, empty_dictionary);
}

Dictionary EFAbilityRuntime::cues_tuned(const String &id, const String &trigger, const String &ref,
                                        const Dictionary &ctx, const Dictionary &values,
                                        const Dictionary &cues) const {
    const auto *a = lookup(id);
    if (!a)
        return failure(u("找不到能力 · ") + id);
    if (std::find(triggers.begin(), triggers.end(), trigger) == triggers.end())
        return failure(u("未知表现时机 · ") + trigger);
    Dictionary attrs = empty_dictionary, payload = empty_dictionary;
    if (!read_dictionary(ctx, pools[Attribute], attrs) || !read_dictionary(ctx, key_payload, payload))
        return failure(u("属性和表现参数须为字典"));
    Dictionary out;
    out[key_ok] = true;
    out[key_error] = blank;
    Array packets;
    out[key_packets] = packets;
    const auto group = a->cues.find(trigger);
    if (group == a->cues.end())
        return out;
    const auto match = group->second.find(ref);
    if (match == group->second.end())
        return out;
    Values vars;
    const auto problem = resolve(*a, attrs, vars, values.is_empty() ? nullptr : &values);
    if (!problem.is_empty())
        return failure(problem);
    std::array<Variant, 4> ids;
    for (size_t k = 0; k < identifiers.size(); ++k)
        ids[k] = ctx.get(identifiers[k], blank);
    std::vector<std::pair<double, Dictionary>> ordered;
    const bool single = match->second.size() == 1;
    for (const auto &cue : match->second) {
        const auto gate = cue.condition.run(vars);
        if (!gate.ok())
            return failure(text(gate.error), "cues", cue.index);
        if (gate.number == 0)
            continue;
        auto emit_packet = [&](Dictionary packet, double offset, double magnitude) {
            for (size_t k = 0; k < identifiers.size(); ++k)
                packet[identifiers[k]] = ids[k];
            packet[key_payload] = payload.duplicate(true);
            packet[key_magnitude] = magnitude;
            if (single)
                packets.push_back(packet);
            else
                ordered.emplace_back(offset, std::move(packet));
        };
        if (cues.is_empty() || !cues.has(cue.index)) {
            const auto amount = cue.amount.run(vars);
            if (!amount.ok())
                return failure(text(amount.error), "cues", cue.index);
            for (const auto &event : cue.packets)
                emit_packet(event.prototype.duplicate(), event.offset, amount.number);
        } else {
            const auto &entry = cues[cue.index];
            if (entry.get_type() != Variant::DICTIONARY)
                return failure(u("无效表现参数"), "cues", cue.index);
            const Dictionary fields = entry;
            const auto override_amount = fields.get(key_magnitude, Variant());
            if (override_amount.get_type() != Variant::NIL && !number(override_amount))
                return failure(u("无效表现强度"), "cues", cue.index);
            const auto amount = override_amount.get_type() == Variant::NIL
                                    ? cue.amount.run(vars) : Value{double(override_amount), {}};
            if (!amount.ok())
                return failure(text(amount.error), "cues", cue.index);
            const auto &first = cue.packets.front();
            const auto delay = fields.get("delay", first.offset);
            const auto duration = fields.get("duration", first.prototype.get("duration", 0.0));
            if (!number(delay) || !number(duration) || double(delay) < 0 || double(duration) < 0)
                return failure(u("无效表现时间"), "cues", cue.index);
            auto schedule = [&](const char *event, double at) {
                auto packet = first.prototype.duplicate();
                packet["duration"] = duration;
                packet["offset"] = at;
                packet["event"] = event;
                emit_packet(std::move(packet), at, amount.number);
            };
            if (double(duration) == 0) {
                schedule("Executed", double(delay));
            } else {
                schedule("OnActive", double(delay));
                schedule("WhileActive", double(delay));
                schedule("Removed", double(delay) + double(duration));
            }
        }
    }
    // Input order already encodes the tie break (row index, then lifecycle).
    if (!single) {
        std::stable_sort(ordered.begin(), ordered.end(),
                         [](const auto &l, const auto &r) { return l.first < r.first; });
        for (const auto &item : ordered)
            packets.push_back(item.second);
    }
    return out;
}

Dictionary EFAbilityRuntime::effect_spec(const String &id, int index, const Dictionary &ctx) const {
    return effect_tuned(id, index, ctx, empty_dictionary, empty_dictionary);
}

Dictionary EFAbilityRuntime::effect_tuned(const String &id, int index, const Dictionary &ctx,
                                          const Dictionary &values, const Dictionary &fields) const {
    const auto *a = lookup(id);
    if (!a)
        return failure(u("找不到能力 · ") + id);
    if (index < 0 || static_cast<size_t>(index) >= a->effects.size())
        return failure(u("未知效果"), "effects", index);
    Dictionary attrs = empty_dictionary;
    if (!read_dictionary(ctx, pools[Attribute], attrs))
        return failure(u("无效的资源集合 · attributes"));
    Values vars;
    auto problem = resolve(*a, attrs, vars, values.is_empty() ? nullptr : &values);
    if (!problem.is_empty())
        return failure(problem);
    const auto &fx = a->effects[index];
    auto gate = fx.condition.run(vars);
    if (!gate.ok())
        return failure(text(gate.error), "effects", index);
    const bool enabled = gate.number != 0;
    const auto override_amount = fields.is_empty() ? Variant() : fields.get(key_magnitude, Variant());
    if (override_amount.get_type() != Variant::NIL && !number(override_amount))
        return failure(u("无效效果强度"), "effects", index);
    const auto value = !enabled ? Value{} : override_amount.get_type() == Variant::NIL
                                                ? fx.amount.run(vars) : Value{double(override_amount), {}};
    if (!value.ok())
        return failure(text(value.error), "effects", index);
    Dictionary out;
    out[key_ok] = true;
    out[key_error] = blank;
    out[key_enabled] = enabled;
    out[key_magnitude] = value.number;
    auto spec = fx.spec.duplicate(true);
    if (!fields.is_empty()) {
        for (const auto &field : effect_fields) {
            if (fields.has(field))
                spec[field] = fields[field];
        }
    }
    out[key_effect] = spec;
    return out;
}

Dictionary EFAbilityRuntime::evaluate(const String &id, const String &expr,
                                           const Dictionary &overrides) const {
    const auto *a = lookup(id);
    if (!a)
        return {};
    Values vars;
    const auto names = overrides.keys();
    for (int i = 0; i < names.size(); ++i) {
        const Variant &key = names[i];
        if (key.get_type() != Variant::STRING || !a->slots.count(String(key).utf8().get_data()) ||
            !number(overrides[key]))
            return {};
    }
    if (!resolve(*a, overrides, vars).is_empty())
        return {};
    auto item = a->expressions.find(expr);
    if (item != a->expressions.end())
        return evaluated(item->second.run(vars.data));
    // Dynamic ad-hoc expressions are never inserted into an unbounded cache.
    if (expr.length() > 4096)
        return {};
    Formula dynamic;
    const auto bytes = expr.utf8();
    if (!dynamic.compile(std::string(bytes.get_data(), bytes.length()), a->slots))
        return {};
    return evaluated(dynamic.run(vars.data));
}
} // namespace gas
