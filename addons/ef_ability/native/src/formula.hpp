#pragma once
#include <cstddef>
#include <string>
#include <unordered_map>
#include <vector>

namespace gas {
using Slots = std::unordered_map<std::string, size_t>;
struct Value {
    double number = 0;
    std::string error;
    bool ok() const { return error.empty(); }
};

// Immutable after configuration. No evaluator state or dictionary lookups in the instruction loop.
class Formula {
    enum class Op {
        Literal,
        Slot,
        Neg,
        Not,
        Truth,
        Add,
        Sub,
        Mul,
        Div,
        Rem,
        Pow,
        Eq,
        Ne,
        Lt,
        Le,
        Gt,
        Ge,
        Min,
        Max,
        Clamp,
        Lerp,
        Abs,
        Floor,
        Ceil,
        Round,
        Sign,
        Sqrt,
        Jump,
        IfFalse,
        And,
        Or
    };
    struct Instruction {
        Op op;
        size_t pos, arg;
        double number;
    };
    struct Compiler;
    std::vector<Instruction> code;
    size_t peak = 0;

  public:
    bool compile(const std::string &source, const Slots &slots);
    Value run(const double *variables) const;
    bool empty() const { return code.empty(); }
};
} // namespace gas
