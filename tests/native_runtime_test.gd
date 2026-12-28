extends SceneTree
const Suite=preload("native_suite.gd")
func _initialize():
	var suite:=Suite.new()
	suite.run()
	print("Native parity: %d checks, %d failures, finished=%s"%[suite.checks,suite.failures,suite.finished])
	quit(int(not suite.finished or suite.failures>0))
