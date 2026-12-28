extends SceneTree

const Formula := preload("res://addons/ef_ability/runtime/formula.gd")
const STATS := {"attack": 100, &"HP_2": 80.5, "crit": true, "_bonus": 7}

var _runs := 0
var _failed := 0


func _initialize() -> void:
	_value("attack * 1.2 + 35", 155)
	_value(" ( HP_2 - 0.5 )\t/ 8\n+ _bonus", 17)
	_value("3 + -2 ^ 2 + 2 ^ 3 ^ 2", 511)
	_value("2^(-2) + 2^-2", 0.5)
	_value("-2 * -3 + 10 % 3.5", 9)
	_value("10 - 4 - 3", 3)
	_value("4 / 2 / 2", 1)
	_value("1.e2 - .5 + 2.5E-1", 99.75)
	_value("crit && (attack > 99) && HP_2 <= 81", 1)
	_value("true and not attack == 100 or 0", 0)
	_value("!false || 1/0", 1)
	_value("!1 && sqrt(-1)", 0)
	_value("false and 10 % 0", 0)
	_value("false or 2 and -3", 1)
	_value("0 || 0 || -42", 1)
	_value("2 != 1 && 4 >= 4 && 3 < 7", 1)
	_value("if(crit, attack + 10, 1 / 0)", 110)
	_value("if(0, sqrt(-1), if(false, 10^1000, 42))", 42)
	_value("if(0 || 0, 20, 5) + if(true, 2, 1)", 7)
	_value("min(4, 3, 2, 1) + max(1, 2, 3)", 4)
	_value("clamp(attack, 1, 20) + clamp(-3, 1, 2)", 21)
	_value("abs(-3) + floor(-1.2) + ceil(1.2) + round(-1.5)", 1)
	_value("sign(-0.5) * sqrt(81) + pow(3, 2) + lerp(0, 100, .9)", 90)
	_value("min + max(3, 4)", 5, {"min": 1})

	for source in ["1/0", "attack / (attack - attack)", "sqrt(-1)", "10^1000", "clamp(1,3,1)"]:
		var result := Formula.check(source, STATS.keys())
		_expect(result.ok and result.error.is_empty(), "语法检查不应进行求值 " + source)

	_invalid("", "不能为空", 1)
	_invalid("1 + ", "缺少", 5)
	_invalid("1.2.3", "小数点", 4)
	_invalid("1e-", "指数", 4)
	_invalid("2(3)", "缺少运算符", 2)
	_invalid("1 2", "缺少运算符", 3)
	_invalid("(1 + 2", "缺少右括号", 7)
	_invalid("1)", "多余", 2)
	_invalid("1 + foo", "未知属性", 5)
	_invalid("if(true, 1, unknown)", "未知属性", 13)
	_invalid("false && missing", "未知属性", 10)
	_invalid("true || min(1)", "至少需要", 9)
	_invalid("if(1,2)", "需要 3 个参数", 1)
	_invalid("abs(1, 2)", "需要 1 个参数", 1)
	_invalid("pow(2,)", "缺少", 7)
	_invalid("3 = 3", "请使用 ==", 3)
	_invalid("OS.execute(1)", "不能访问对象成员", 3)
	_invalid("load(1)", "未知函数", 1)
	_invalid("attack[0]", "不支持", 7)
	_invalid("1;quit()", "不支持", 2)
	_invalid("1e999", "超出范围", 1)
	_invalid("1e-" + "9".repeat(2048), "超出范围", 1)
	_invalid("1".repeat(2048), "超出范围", 1)
	_invalid("(".repeat(100) + "1" + ")".repeat(100), "过深", 50)
	_invalid("-".repeat(100) + "1", "过深", 50)
	_invalid("2^".repeat(100) + "1", "过深", 99)
	_invalid("sqrt(".repeat(100) + "0" + ")".repeat(100), "过深", 246)
	_invalid(" ".repeat(Formula.MAX_LENGTH + 1), "上限", Formula.MAX_LENGTH + 1)
	_value("1+".repeat(1500) + "1", 1501)

	_runtime_failure("1 / 0", "除数", 3)
	_runtime_failure("2 % 0", "取余", 3)
	_runtime_failure("sqrt(-4)", "负数", 1)
	_runtime_failure("clamp(0,3,1)", "下限", 1)
	_runtime_failure("pow(-2,.5)", "实数解", 1)
	_runtime_failure("1e300*1e300", "超出范围", 6)
	_runtime_failure("attack", "必须为数值", 1, {"attack": self})
	_runtime_failure("attack", "必须为数值", 1, {"attack": "NaN"})
	_runtime_failure("attack", "超出数值范围", 1, {"attack": NAN})
	_runtime_failure("attack", "超出数值范围", 1, {"attack": INF})
	print("formula_test: %d checks, %d failures" % [_runs, _failed])
	quit(1 if _failed else 0)


func _expect(ok: bool, message: String) -> void:
	_runs += 1
	if not ok:
		_failed += 1
		push_error(message)


func _value(source: String, expected: float, stats: Dictionary = STATS) -> void:
	var result := Formula.evaluate(source, stats)
	_expect(result.ok and result.error.is_empty() and result.value is float
		and is_equal_approx(result.value, expected), "%s 应得到 %f，实际 %s" % [source, expected, result])
	var check := Formula.check(source, stats.keys())
	_expect(check.ok and check.error.is_empty(), "语法检查未通过 %s，%s" % [source, check])


func _invalid(source: String, hint: String, location: int) -> void:
	_runtime_failure(source, hint, location)
	var result := Formula.check(source, STATS.keys())
	_expect(not result.ok and hint in result.error and result.error.begins_with("第 %d 个字符" % location),
		"未正确定位语法错误 %s，%s" % [source.left(64), result])


func _runtime_failure(source: String, hint: String, location: int, stats: Dictionary = STATS) -> void:
	var result := Formula.evaluate(source, stats)
	_expect(not result.ok and result.value == 0.0 and hint in result.error
		and result.error.begins_with("第 %d 个字符" % location), "未正确定位求值错误 %s，%s" % [source.left(64), result])
