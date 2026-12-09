extends SceneTree
## Headless determinism harness.
##   godot --headless --path . -s res://tests/run_determinism.gd            verify
##   godot --headless --path . -s res://tests/run_determinism.gd -- --record   re-record goldens, then verify
##   ... -- --replay path/to/file.cjr                                        verify one replay
## Exit code 0 = pass, 1 = fail. See tools/run_tests.ps1 / run_tests.sh.


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var idx := args.find("--replay")
	if idx >= 0 and idx + 1 < args.size():
		var r := Replay.load_file(args[idx + 1])
		if r == null:
			print("cannot read replay ", args[idx + 1])
			quit(1)
			return
		var res := ReplayRunner.verify(r)
		print(res.message)
		quit(0 if res.ok else 1)
		return
	var suite := DeterminismSuite.new()
	var ok := suite.run_all(args.has("--record"))
	for line in suite.report:
		print(line)
	quit(0 if ok else 1)
