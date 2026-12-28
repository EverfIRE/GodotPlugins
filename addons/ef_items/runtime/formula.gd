@tool
extends RefCounted
## 仅支持数值、属性和下列内置函数。所有解析状态归单次调用所有。

const FUNCTIONS: Dictionary = {
	"if": "if(条件, 成立值, 否则值)  只计算选中的分支",
	"min": "min(a, b, …)  取最小值",
	"max": "max(a, b, …)  取最大值",
	"clamp": "clamp(x, 下限, 上限)  限制范围",
	"abs": "abs(x)  绝对值",
	"floor": "floor(x)  向下取整",
	"ceil": "ceil(x)  向上取整",
	"round": "round(x)  四舍五入，半数远离零",
	"sign": "sign(x)  取符号，返回 -1、0 或 1",
	"sqrt": "sqrt(x)  平方根",
	"pow": "pow(x, y)  x 的 y 次方",
	"lerp": "lerp(a, b, t)  线性插值，t 为 0 到 1 时从 a 到 b",
}
const OPERATORS := "+  -  *  /  %  ^  ( )    ==  !=  <  <=  >  >=    &&  ||  !  或 and  or  not    true / false 对应 1 / 0，非零为真"
const MAX_LENGTH := 4096
const MAX_DEPTH := 48


static func evaluate(expression: String, variables: Dictionary) -> Dictionary:
	var parser := _Parser.new()
	var result := parser.run(expression, variables, true)
	return {"ok": parser.error.is_empty(), "value": result, "error": parser.error}


static func check(expression: String, keys: Array) -> Dictionary:
	var allowed := {}
	for key in keys:
		if key is String or key is StringName:
			allowed[key] = true
	var parser := _Parser.new()
	parser.run(expression, allowed, false)
	return {"ok": parser.error.is_empty(), "error": parser.error}


class _Parser:
	const PRECEDENCE := {
		"||": 1, "or": 1, "&&": 2, "and": 2,
		"==": 3, "!=": 3, "<": 3, "<=": 3, ">": 3, ">=": 3,
		"+": 4, "-": 4, "*": 5, "/": 5, "%": 5, "^": 7,
	}
	var error := ""
	var _source: String
	var _vars: Dictionary
	var _cursor := 0
	var _pos := 0
	var _token := ""
	var _number := 0.0

	func run(source: String, variables: Dictionary, execute: bool) -> float:
		if source.length() > MAX_LENGTH:
			return _fail(MAX_LENGTH, "公式超出 %d 个字符的上限" % MAX_LENGTH)
		_source = source
		_vars = variables
		_next()
		if _token.is_empty():
			return _fail(_pos, "公式不能为空")
		var result := _expr(1, 0, execute)
		if _token != "":
			_fail(_pos, "多余的右括号" if _token == ")" else "缺少运算符")
		return result if error.is_empty() else 0.0

	func _fail(index: int, message: String) -> float:
		if error.is_empty():
			error = "第 %d 个字符：%s" % [index + 1, message]
		return 0.0

	func _peek() -> String:
		return _source[_cursor] if _cursor < _source.length() else ""

	func _digit() -> bool:
		var c := _peek()
		return c >= "0" and c <= "9"

	func _letter(c: String) -> bool:
		return c == "_" or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z")

	func _next() -> void:
		while _peek() in [" ", "\t", "\r", "\n"]:
			_cursor += 1
		_pos = _cursor
		_token = _peek()
		if _token.is_empty():
			return
		if _digit() or _token == ".":
			_read_number()
			return
		_cursor += 1
		if _letter(_token):
			while _letter(_peek()) or _digit():
				_cursor += 1
			_token = _source.substr(_pos, _cursor - _pos)
			return
		var pair := _token + _peek()
		if pair in ["==", "!=", "<=", ">=", "&&", "||"]:
			_token = pair
			_cursor += 1
		elif _token == "=":
			_fail(_pos, "相等判断请使用 ==")
		elif _token not in "+-*/%^(),!<>":
			_fail(_pos, "不支持的字符「%s」" % _token)

	func _read_number() -> void:
		while _digit():
			_cursor += 1
		if _peek() == ".":
			_cursor += 1
			if _cursor == _pos + 1 and not _digit():
				_fail(_pos, "小数点缺少数字，不能访问对象成员")
				return
			while _digit():
				_cursor += 1
		# 限制字面量大小，避免将任意长度的指数传给引擎的浮点转换器。
		if _cursor - _pos > 128:
			_fail(_pos, "数字超出范围，尾数最多 128 个字符")
			return
		if _peek() in ["e", "E"]:
			_cursor += 1
			if _peek() in ["+", "-"]:
				_cursor += 1
			if not _digit():
				_fail(_cursor, "科学计数法缺少指数")
				return
			var exponent := 0
			while _digit():
				exponent = exponent * 10 + _source.unicode_at(_cursor) - 48
				if exponent > 324:
					_fail(_pos, "指数超出范围")
					return
				_cursor += 1
		if _peek() == ".":
			_fail(_cursor, "数字中多余的小数点")
		_token = "#"
		_number = _source.substr(_pos, _cursor - _pos).to_float()
		if not is_finite(_number):
			_fail(_pos, "数字超出范围")

	# 短路时仍解析未执行的分支，确保未知属性、参数错误不会被隐藏。
	func _expr(priority: int, depth: int, execute: bool) -> float:
		if depth > MAX_DEPTH:
			return _fail(_pos, "公式嵌套过深，最多 %d 层" % MAX_DEPTH)
		if not error.is_empty():
			return 0.0
		var left := _prefix(depth, execute)
		while error.is_empty():
			var rank: int = PRECEDENCE.get(_token, 0)
			if rank < priority:
				break
			var op := _token
			var index := _pos
			_next()
			var skip := (op in ["&&", "and"] and left == 0.0) or (op in ["||", "or"] and left != 0.0)
			var right := _expr(rank if op == "^" else rank + 1, depth + 1, execute and not skip)
			if execute and error.is_empty():
				left = _apply(op, left, right, index)
				if not is_finite(left):
					return _fail(index, "运算结果超出范围或无实数解")
		return left

	func _prefix(depth: int, execute: bool) -> float:
		var index := _pos
		var symbol := _token
		if symbol == "":
			return _fail(index, "缺少数值、属性或表达式")
		if symbol == "#":
			var value := _number
			_next()
			return value
		if symbol in ["+", "-", "!", "not"]:
			_next()
			var operand := _expr(3 if symbol == "not" else 6, depth + 1, execute)
			if symbol == "-":
				return -operand
			if symbol == "+":
				return operand
			return float(operand == 0.0)
		if symbol == "(":
			_next()
			var inner := _expr(1, depth + 1, execute)
			if _token != ")":
				return _fail(_pos, "缺少右括号")
			_next()
			return inner
		if not _letter(symbol[0]) or symbol in ["and", "or"]:
			return _fail(index, "「%s」前缺少数值、属性或表达式" % symbol)
		_next()
		if _token == "(":
			return _function(symbol, index, depth, execute)
		if symbol in ["true", "false"]:
			return float(symbol == "true")
		if not _vars.has(symbol):
			return _fail(index, "未知属性「%s」" % symbol)
		if not execute:
			return 0.0
		var raw: Variant = _vars[symbol]
		if typeof(raw) not in [TYPE_INT, TYPE_FLOAT, TYPE_BOOL]:
			return _fail(index, "属性「%s」必须为数值或布尔值" % symbol)
		if not is_finite(float(raw)):
			return _fail(index, "属性「%s」超出数值范围" % symbol)
		return float(raw)

	func _apply(op: String, a: float, b: float, index: int) -> float:
		match op:
			"+": return a + b
			"-": return a - b
			"*": return a * b
			"/": return a / b if b != 0.0 else _fail(index, "除数不能为零")
			"%": return fmod(a, b) if b != 0.0 else _fail(index, "取余的除数不能为零")
			"^": return pow(a, b)
			"==": return float(a == b)
			"!=": return float(a != b)
			"<": return float(a < b)
			"<=": return float(a <= b)
			">": return float(a > b)
			">=": return float(a >= b)
			"&&", "and": return float(a != 0.0 and b != 0.0)
			"||", "or": return float(a != 0.0 or b != 0.0)
		return _fail(index, "不支持的运算符")

	func _function(fn: String, index: int, depth: int, execute: bool) -> float:
		if not FUNCTIONS.has(fn):
			return _fail(index, "未知函数「%s」" % fn)
		_next()
		var args: Array[float] = []
		if _token != ")":
			while error.is_empty():
				var enabled := execute
				if fn == "if" and not args.is_empty():
					enabled = execute and ((args[0] != 0.0) == (args.size() == 1))
				args.append(_expr(1, depth + 1, enabled))
				if _token != ",":
					break
				_next()
		if _token != ")":
			return _fail(_pos, "函数「%s」缺少逗号或右括号" % fn)
		_next()
		if fn in ["min", "max"]:
			if args.size() < 2:
				return _fail(index, "函数「%s」至少需要 2 个参数" % fn)
		else:
			var count := 3 if fn in ["clamp", "lerp", "if"] else (2 if fn == "pow" else 1)
			if args.size() != count:
				return _fail(index, "函数「%s」需要 %d 个参数" % [fn, count])
		if not execute or not error.is_empty():
			return 0.0
		var output := _builtin(fn, args, index)
		return output if is_finite(output) else _fail(index, "函数「%s」结果超出范围或无实数解" % fn)

	func _builtin(fn: String, args: Array[float], index: int) -> float:
		var a := args[0]
		match fn:
			"if": return args[1] if a != 0.0 else args[2]
			"min": return args.min()
			"max": return args.max()
			"clamp":
				if args[1] > args[2]:
					return _fail(index, "clamp 下限不能大于上限")
				return clampf(a, args[1], args[2])
			"abs": return absf(a)
			"floor": return floorf(a)
			"ceil": return ceilf(a)
			"round": return roundf(a)
			"sign": return signf(a)
			"sqrt": return sqrt(a) if a >= 0.0 else _fail(index, "平方根的参数不能为负数")
			"pow": return pow(a, args[1])
			"lerp": return lerpf(a, args[1], args[2])
		return _fail(index, "未知函数")
