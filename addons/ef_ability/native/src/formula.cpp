#include "formula.hpp"
#include <godot_cpp/variant/string.hpp>
#include <algorithm>
#include <array>
#include <cmath>
#include <utility>

namespace gas {
// Same grammar as formula.gd. The editor owns syntax diagnostics. Unrecognised syntax is
// explicitly declined so a newer catalog can still use the reference interpreter.
struct Formula::Compiler {
    Formula &out;
    const std::string &text;
    const Slots &slots;
    size_t cursor = 0, pos = 0, height = 0;
    std::string token;
    double numeric = 0;
    bool good = true;

    static bool digit(char c) { return c >= '0' && c <= '9'; }
    static bool letter(char c) { return c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
    char peek() const { return cursor < text.size() ? text[cursor] : '\0'; }
    void next() {
        while (peek() == ' ' || peek() == '\t' || peek() == '\r' || peek() == '\n')
            ++cursor;
        pos = cursor;
        token.clear();
        if (cursor == text.size())
            return;
        const char first = peek();
        if (digit(first) || first == '.') {
            while (digit(peek()))
                ++cursor;
            if (peek() == '.') {
                ++cursor;
                if (first == '.' && !digit(peek())) {
                    good = false;
                    return;
                }
                while (digit(peek()))
                    ++cursor;
            }
            if (cursor - pos > 128) {
                good = false;
                return;
            }
            if (peek() == 'e' || peek() == 'E') {
                ++cursor;
                if (peek() == '+' || peek() == '-')
                    ++cursor;
                if (!digit(peek())) {
                    good = false;
                    return;
                }
                int exponent = 0;
                while (digit(peek())) {
                    exponent = 10 * exponent + peek() - '0';
                    if (exponent > 324) {
                        good = false;
                        return;
                    }
                    ++cursor;
                }
            }
            numeric = godot::String(text.substr(pos, cursor - pos).c_str()).to_float();
            if (!std::isfinite(numeric))
                good = false;
            token = "#";
            return;
        }
        ++cursor;
        if (letter(first)) {
            while (letter(peek()) || digit(peek()))
                ++cursor;
        } else if (((first == '!' || first == '=' || first == '<' || first == '>') && peek() == '=') ||
                   ((first == '&' || first == '|') && peek() == first)) {
            ++cursor;
        } else if (std::string("+-*/%^(),!<>").find(first) == std::string::npos) {
            good = false;
        }
        token = text.substr(pos, cursor - pos);
    }
    size_t emit(Op op, size_t at, size_t arg = 0, double number = 0) {
        out.code.push_back({op, at, arg, number});
        return out.code.size() - 1;
    }
    void push() { out.peak = std::max(out.peak, ++height); }
    bool function(const std::string &name, size_t at, int depth) {
        next(); // '('
        if (name == "if") {
            if (!expr(1, depth + 1) || token != ",")
                return false;
            const size_t skip = emit(Op::IfFalse, at);
            --height;
            next();
            if (!expr(1, depth + 1) || token != ",")
                return false;
            const size_t end = emit(Op::Jump, at);
            --height;
            out.code[skip].arg = out.code.size();
            next();
            if (!expr(1, depth + 1) || token != ")")
                return false;
            out.code[end].arg = out.code.size();
            next();
            return true;
        }
        static const std::unordered_map<std::string, std::pair<Op, size_t>> functions = {
            {"min", {Op::Min, 0}},     {"max", {Op::Max, 0}},     {"clamp", {Op::Clamp, 3}},
            {"abs", {Op::Abs, 1}},     {"floor", {Op::Floor, 1}}, {"ceil", {Op::Ceil, 1}},
            {"round", {Op::Round, 1}}, {"sign", {Op::Sign, 1}},   {"sqrt", {Op::Sqrt, 1}},
            {"pow", {Op::Pow, 2}},     {"lerp", {Op::Lerp, 3}}};
        const auto f = functions.find(name);
        if (f == functions.end())
            return false;
        size_t count = 0;
        for (;;) {
            if (!expr(1, depth + 1))
                return false;
            ++count;
            if (token != ",")
                break;
            next();
        }
        if (token != ")" || (f->second.second ? count != f->second.second : count < 2))
            return false;
        next();
        height -= count - 1;
        emit(f->second.first, at, count);
        return true;
    }
    bool prefix(int depth) {
        if (token.empty() || !good)
            return false;
        const size_t at = pos;
        const auto symbol = token;
        if (symbol == "#") {
            emit(Op::Literal, at, 0, numeric);
            push();
            next();
            return true;
        }
        next();
        if (symbol == "(") {
            if (!expr(1, depth + 1) || token != ")")
                return false;
            next();
            return true;
        }
        if (symbol == "-" || symbol == "+" || symbol == "!" || symbol == "not") {
            if (!expr(symbol == "not" ? 3 : 6, depth + 1))
                return false;
            if (symbol != "+")
                emit(symbol == "-" ? Op::Neg : Op::Not, at);
            return true;
        }
        if (!letter(symbol.front()) || symbol == "and" || symbol == "or")
            return false;
        if (token == "(")
            return function(symbol, at, depth);
        if (symbol == "true" || symbol == "false") {
            emit(Op::Literal, at, 0, symbol == "true" ? 1.0 : 0.0);
        } else {
            const auto i = slots.find(symbol);
            if (i == slots.end())
                return false;
            emit(Op::Slot, at, i->second);
        }
        push();
        return true;
    }
    bool expr(int priority, int depth) {
        if (depth > 48 || !prefix(depth))
            return false;
        static const std::unordered_map<std::string, std::pair<int, Op>> ops = {
            {"||", {1, Op::Or}}, {"or", {1, Op::Or}}, {"&&", {2, Op::And}}, {"and", {2, Op::And}},
            {"==", {3, Op::Eq}}, {"!=", {3, Op::Ne}}, {"<", {3, Op::Lt}},   {"<=", {3, Op::Le}},
            {">", {3, Op::Gt}},  {">=", {3, Op::Ge}}, {"+", {4, Op::Add}},  {"-", {4, Op::Sub}},
            {"*", {5, Op::Mul}}, {"/", {5, Op::Div}}, {"%", {5, Op::Rem}},  {"^", {7, Op::Pow}}};
        while (good) {
            auto found = ops.find(token);
            if (found == ops.end() || found->second.first < priority)
                break;
            const int rank = found->second.first;
            const Op op = found->second.second;
            const size_t at = pos;
            next();
            if (op == Op::And || op == Op::Or) {
                auto jump = emit(op, at);
                --height;
                if (!expr(rank + 1, depth + 1))
                    return false;
                emit(Op::Truth, at);
                out.code[jump].arg = out.code.size();
            } else {
                if (!expr(op == Op::Pow ? rank : rank + 1, depth + 1))
                    return false;
                --height;
                emit(op, at);
            }
        }
        return good;
    }
};

bool Formula::compile(const std::string &source, const Slots &slots) {
    code.clear();
    peak = 0;
    if (source.size() > 4096)
        return false;
    Compiler c{*this, source, slots};
    c.next();
    if (c.expr(1, 0) && c.good && c.token.empty() && c.height == 1)
        return true;
    code.clear();
    return false;
}

Value Formula::run(const double *vars) const {
    if (empty())
        return {1, {}}; // optional condition
    std::array<double, 32> local;
    std::vector<double> spill;
    double *stack = local.data();
    if (peak > local.size()) {
        spill.resize(peak);
        stack = spill.data();
    }
    size_t top = 0;
    for (size_t pc = 0; pc < code.size();) {
        const auto &inst = code[pc++];
        auto error = [&](const std::string &what) -> Value {
            return {0, "第 " + std::to_string(inst.pos + 1) + " 个字符：" + what};
        };
        switch (inst.op) {
        case Op::Literal:
            stack[top++] = inst.number;
            continue;
        case Op::Slot:
            stack[top++] = vars[inst.arg];
            continue;
        case Op::IfFalse:
            if (stack[--top] == 0)
                pc = inst.arg;
            continue;
        case Op::Jump:
            pc = inst.arg;
            continue;
        case Op::And:
        case Op::Or:
            if ((stack[top - 1] != 0) == (inst.op == Op::Or)) {
                stack[top - 1] = inst.op == Op::Or ? 1 : 0;
                pc = inst.arg;
            } else
                --top;
            continue;
        case Op::Neg:
            stack[top - 1] = -stack[top - 1];
            continue;
        case Op::Not:
            stack[top - 1] = stack[top - 1] == 0;
            continue;
        case Op::Truth:
            stack[top - 1] = stack[top - 1] != 0;
            continue;
        default:
            break;
        }
        top -= inst.arg ? inst.arg : 2;
        double *a = stack + top;
        double v = a[0];
        switch (inst.op) {
        case Op::Add:
            v += a[1];
            break;
        case Op::Sub:
            v -= a[1];
            break;
        case Op::Mul:
            v *= a[1];
            break;
        case Op::Div:
            if (a[1] == 0)
                return error("除数不能为零");
            v /= a[1];
            break;
        case Op::Rem:
            if (a[1] == 0)
                return error("取余的除数不能为零");
            v = std::fmod(v, a[1]);
            break;
        case Op::Pow:
            v = std::pow(v, a[1]);
            break;
        case Op::Eq:
            v = v == a[1];
            break;
        case Op::Ne:
            v = v != a[1];
            break;
        case Op::Lt:
            v = v < a[1];
            break;
        case Op::Le:
            v = v <= a[1];
            break;
        case Op::Gt:
            v = v > a[1];
            break;
        case Op::Ge:
            v = v >= a[1];
            break;
        case Op::Min:
            v = *std::min_element(a, a + inst.arg);
            break;
        case Op::Max:
            v = *std::max_element(a, a + inst.arg);
            break;
        case Op::Clamp:
            if (a[1] > a[2])
                return error("clamp 下限不能大于上限");
            v = std::clamp(v, a[1], a[2]);
            break;
        case Op::Lerp:
            v += (a[1] - v) * a[2];
            break;
        case Op::Floor:
            v = std::floor(v);
            break;
        case Op::Ceil:
            v = std::ceil(v);
            break;
        case Op::Abs:
            v = std::abs(v);
            break;
        case Op::Round:
            v = std::round(v);
            break;
        case Op::Sign:
            v = (v > 0) - (v < 0);
            break;
        case Op::Sqrt:
            if (v < 0)
                return error("平方根的参数不能为负数");
            v = std::sqrt(v);
            break;
        default:
            return error("不支持的运算符");
        }
        if (!std::isfinite(v)) {
            if (inst.arg)
                return error(inst.op == Op::Pow ? "函数「pow」结果超出范围或无实数解"
                                                : "函数「lerp」结果超出范围或无实数解");
            return error("运算结果超出范围或无实数解");
        }
        stack[top++] = v;
    }
    return {stack[0], {}};
}
} // namespace gas
