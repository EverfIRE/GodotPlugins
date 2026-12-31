#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <algorithm>
#include <cstdint>
#include <unordered_map>
#include <vector>

namespace {
using namespace godot;

// Input is compiled by loot_roller.gd after catalog validation. A request owns
// its random stream and all tally state. No object references or inventory writes.
class EFLootRuntime : public RefCounted {
    GDCLASS(EFLootRuntime, RefCounted)

    // SFC32, using explicit unsigned arithmetic so the stream is identical on
    // mobile and desktop. Consume one stream for the entire batch of trials.
    struct Stream {
        uint32_t a, b, c = 0x9e3779b9U, counter = 1;
        explicit Stream(int64_t seed) : a(uint32_t(seed)), b(uint32_t(uint64_t(seed) >> 32)) {
            for (int i = 0; i < 16; ++i) next();
        }
        uint32_t next() {
            const uint32_t value = a + b + counter++;
            a = b ^ (b >> 9);
            b = c + (c << 3);
            c = ((c << 21) | (c >> 11)) + value;
            return value;
        }
        uint32_t below(uint32_t bound) {
            // Reject the incomplete interval instead of biasing small residues.
            const uint32_t threshold = (0U - bound) % bound;
            uint32_t v;
            do { v = next(); } while (v < threshold);
            return v % bound;
        }
        bool passes(uint32_t chance) {
            return chance == 1000000U || (chance != 0 && below(1000000U) < chance);
        }
    };

    struct Entry {
        uint32_t chance, minimum, span;
        size_t slot;
    };

    static bool valid_int(const Dictionary &src, const char *key, int64_t low, int64_t high) {
        const Variant n = src.get(key, Variant());
        return n.get_type() == Variant::INT && int64_t(n) >= low && int64_t(n) <= high;
    }

    template <typename T> struct Branch {
        String id;
        uint32_t chance;
        int rolls;
        std::vector<T> children;
        std::vector<uint32_t> limits; // Empty for independent draws.

        bool read(const Dictionary &src) {
            if (!valid_int(src, "chance", 0, 1000000) || !valid_int(src, "rolls", 1, 100) ||
                    src.get("id", Variant()).get_type() != Variant::STRING ||
                    src.get("nodes", Variant()).get_type() != Variant::ARRAY ||
                    src.get("limits", Variant()).get_type() != Variant::PACKED_INT64_ARRAY) return false;
            id = src["id"];
            chance = src["chance"];
            rolls = src["rolls"];
            const Array nodes = src["nodes"];
            const PackedInt64Array ends = src["limits"];
            if (ends.size() && ends.size() != nodes.size()) return false;
            for (int i = 0; i < ends.size(); ++i) {
                if (ends[i] <= 0 || ends[i] > UINT32_MAX || (i && ends[i] <= ends[i-1])) return false;
                limits.push_back(uint32_t(ends[i]));
            }
            children.resize(nodes.size());
            return true;
        }

        template <typename F> void visit(Stream &rng, F &&emit) const {
            if (children.empty()) return;
            for (int pass = 0; pass < rolls; ++pass) {
                if (limits.empty()) {
                    for (const T &child : children)
                        if (rng.passes(child.chance)) emit(child);
                } else {
                    const uint32_t ticket = rng.below(limits.back());
                    const auto it = std::upper_bound(limits.begin(), limits.end(), ticket);
                    const T &child = children[size_t(it - limits.begin())];
                    if (rng.passes(child.chance)) emit(child);
                }
            }
        }
    };
    using Group = Branch<Entry>;

    struct Pool : Branch<Group> {
        std::vector<String> ids;
        int64_t cost = 0;

        bool compile(const Dictionary &src) {
            if (!read(src) || src.get("ids", Variant()).get_type() != Variant::ARRAY) return false;
            const Array items = src["ids"];
            for (int i = 0; i < items.size(); ++i) ids.emplace_back(items[i]);
            const Array groups = src["nodes"];
            for (int i = 0; i < groups.size(); ++i) {
                const Dictionary group = groups[i];
                Group &g = children[i];
                if (!g.read(group)) return false;
                const int64_t candidates = g.limits.empty() ? std::max<int64_t>(1, g.children.size()) : 1;
                const int64_t visits = candidates * g.rolls;
                cost = limits.empty() ? cost + visits : std::max(cost, visits);
                if (cost * rolls > 10000) return false;
                const Array entries = group["nodes"];
                for (int j = 0; j < entries.size(); ++j) {
                    const Dictionary row = entries[j];
                    if (!valid_int(row, "slot", 0, int64_t(ids.size()) - 1) ||
                            !valid_int(row, "chance", 0, 1000000) ||
                            !valid_int(row, "min", 1, 1000000000) ||
                            !valid_int(row, "span", 1, 1000000000)) return false;
                    Entry &entry = g.children[j];
                    entry.slot = size_t(int64_t(row["slot"]));
                    entry.chance = row["chance"];
                    entry.minimum = row["min"];
                    entry.span = row["span"];
                    if (entry.minimum + entry.span - 1U > 1000000000U) return false;
                }
            }
            cost = std::max<int64_t>(1, cost) * rolls;
            return true;
        }

        template <typename F> bool roll(Stream &rng, F &&emit) const {
            if (!rng.passes(chance)) return false;
            visit(rng, [&](const Group &g) {
                g.visit(rng, [&](const Entry &e) {
                    const uint32_t n = e.minimum + (e.span == 1 ? 0U : rng.below(e.span));
                    emit(g.id, e.slot, n);
                });
            });
            return true;
        }
    };

    struct StringHash {
        size_t operator()(const String &s) const { return s.hash(); }
    };
    std::unordered_map<String, Pool, StringHash> pools;

    static Dictionary failure(const String &message) {
        Dictionary out;
        out["ok"] = false;
        out["error"] = message;
        out["drops"] = Array();
        return out;
    }

    static Dictionary drop(const String &id, int64_t count) {
        Dictionary d;
        d["item_id"] = id;
        d["count"] = count;
        return d;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("prepare", "pools"), &EFLootRuntime::prepare);
        ClassDB::bind_method(D_METHOD("plan", "pool_id", "seed_value"), &EFLootRuntime::plan);
        ClassDB::bind_method(D_METHOD("simulate", "pool_id", "seed_value", "trials"), &EFLootRuntime::simulate);
    }

public:
    bool prepare(const Array &compiled) {
        decltype(pools) next;
        for (int i = 0; i < compiled.size(); ++i) {
            const Dictionary node = compiled[i];
            if (!node.has("id") || next.count(node["id"]) || !next[node["id"]].compile(node)) return false;
        }
        pools.swap(next);
        return true;
    }

    Dictionary plan(const String &id, int64_t seed) const {
        const auto found = pools.find(id);
        if (found == pools.end()) return failure(String::utf8("掉落池不存在 · ") + id);
        const Pool &pool = found->second;
        Stream rng(seed);
        Array events, drops;
        std::vector<int64_t> totals(pool.ids.size());
        std::vector<size_t> ordered;
        const bool triggered = pool.roll(rng, [&](const String &group, size_t slot, uint32_t count) {
            if (!totals[slot]) ordered.push_back(slot);
            totals[slot] += count;
            Dictionary event = drop(pool.ids[slot], count);
            event["group_id"] = group;
            events.append(event);
        });
        for (size_t slot : ordered) drops.append(drop(pool.ids[slot], totals[slot]));
        Dictionary out;
        out["ok"] = true;
        out["drops"] = drops;
        out["events"] = events;
        out["triggered"] = triggered;
        return out;
    }

    Dictionary simulate(const String &id, int64_t seed, int64_t trials) const {
        const auto found = pools.find(id);
        if (found == pools.end()) return failure(String::utf8("掉落池不存在 · ") + id);
        const Pool &pool = found->second;
        if (trials < 1 || trials > 100000 || trials * pool.cost > 10000000)
            return failure(String::utf8("试抽次数超出限制"));
        Stream rng(seed);
        struct Tally {
            int64_t total = 0;
            int hits = 0, last = -1;
        };
        std::vector<Tally> stats(pool.ids.size());
        int empty = 0;
        for (int t = 0; t < trials; ++t) {
            bool received = false;
            pool.roll(rng, [&](const String &, size_t slot, uint32_t count) {
                received = true;
                auto &item = stats[slot];
                item.total += count;
                if (item.last != t) {
                    item.last = t;
                    ++item.hits;
                }
            });
            if (!received) ++empty;
        }
        Dictionary out, items;
        for (size_t i = 0; i < stats.size(); ++i) {
            Dictionary row;
            row["hits"] = stats[i].hits;
            row["total"] = stats[i].total;
            items[pool.ids[i]] = row;
        }
        out["ok"] = true;
        out["trials"] = trials;
        out["empty"] = empty;
        out["items"] = items;
        return out;
    }
};
} // namespace
