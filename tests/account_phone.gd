extends SceneTree
## One "phone" for tools/backend_test.py, which gives each its own user:// folder.
##   -s res://tests/account_phone.gd -- --account=URL --accountkey=KEY do=STEP[:arg] ...
## Steps run in order; each prints "PHONE step=... ". Codes and IDs here belong to a throwaway test server.

func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var c := AccountClient.config()
	var a := AccountClient.new()
	a.server_key = c["key"]
	a.set_process(false)  # the steps below decide when to talk to the server
	root.add_child(a)
	a.set_process(false)
	a.url = c["url"]
	for arg in OS.get_cmdline_user_args():
		if not arg.begins_with("do="):
			continue
		var step := arg.substr(3).get_slice(":", 0)
		var v := arg.substr(3 + step.length() + 1)
		var out := ""
		match step:
			"look":  # mount id, weapon, ability
				Cosmetics.ensure_loaded()
				Cosmetics.select(0, "mount", v.get_slice(",", 0))
				Kit.save(int(v.get_slice(",", 1)), int(v.get_slice(",", 2)))
			"sync": out = str(await a.sync())
			"busy": a.can_apply = func() -> bool: return v != "1"
			"code": out = await a.create_recovery_code()
			"recover": out = await a.recover(v)
		print("PHONE ", JSON.stringify({"step": step, "out": out, "user": a.user_id, "state": a.state,
			"setup": AccountClient.local_setup(), "id": a._device_id}))
	quit()
