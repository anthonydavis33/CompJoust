extends SceneTree
## One "phone" for tools/backend_test.py, which gives each its own user:// folder.
##   -s res://tests/account_phone.gd -- --account=URL --accountkey=KEY do=STEP[:arg] ...
## Steps run in order; each prints "PHONE step=... ". Codes and IDs here belong to a throwaway test server.

func _initialize() -> void:
	_run.call_deferred()


func _hello(ticket: String) -> Dictionary:
	var h := {"protocol": NetProtocol.PROTOCOL, "sim_version": SimConst.SIM_VERSION}
	if ticket == "":
		h["name"] = "Bob"
	else:
		h["ticket"] = ticket
	return h


## Try to join; "waiting" (let in), or the reason we weren't.
func _join(v: String) -> String:
	var n := NetClient.new()
	root.add_child(n)
	var res := [""]
	n.waiting.connect(func() -> void: res[0] = "waiting")
	n.connection_lost.connect(func(why: String) -> void: res[0] = why)
	n.join("127.0.0.1", int(v.get_slice(",", 0)), _hello(v.get_slice(",", 1)))
	for i in 80:
		await create_timer(0.05).timeout
		if res[0] != "":
			break
	n.leave()
	n.queue_free()
	return res[0]


## Play a recording the account server kept (a JSON file): "result tick hash".
func _replay(path: String) -> String:
	var d: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
	var t := SimTunables.new()
	var td := {}
	for k in d["tunables"]:
		td[k] = int(d["tunables"][k])
	t.apply_dict(td)
	var logs: Array = d["inputs"].map(func(s: String) -> PackedByteArray:
		return Marshalls.base64_to_raw(s).decompress_dynamic(-1, FileAccess.COMPRESSION_DEFLATE))
	var st := SimStep.new_match(t, int(d["seed"]))
	for i in logs[0].size():
		SimStep.step(st, t, logs[0][i], logs[1][i])
	return "%d %d %d" % [st.result, st.tick, st.checksum()]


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
			"name": out = await a.choose_name(v)
			"codestate": out = "%s|%s" % [await a.code_state(), a.saved_code()]
			"remind": out = str(a.should_remind())
			"delete": out = str(await a.delete_account())
			"code": out = await a.create_recovery_code()
			"recover": out = await a.recover(v)
			"ticket": out = await a.match_ticket()
			"stats": out = JSON.stringify(await a.stats())
			"mail":
				await a.refresh_mail()
				out = JSON.stringify(a.mail)
			"erase": out = str(await a.delete_mail(a.mail[int(v)]))
			"read": await a.read_mail(a.mail[int(v)])
			"join": out = await _join(v)  # PORT,TICKET ("" = the old way, a typed name)
			"twice":  # PORT: the same account from two connections
				var n1 := NetClient.new()
				root.add_child(n1)
				var first := [""]
				n1.connection_lost.connect(func(why: String) -> void: first[0] = why)
				n1.join("127.0.0.1", int(v), _hello(await a.match_ticket()))
				await create_timer(1.0).timeout
				out = "%s|" % await _join("%s,%s" % [v, await a.match_ticket()])
				await create_timer(0.3).timeout
				out += first[0]
				n1.leave()
			"replay": out = _replay(v)
		print("PHONE ", JSON.stringify({"step": step, "out": out, "user": a.user_id, "state": a.state, "name": Profile.player_name, "ask_name": a.needs_name(),
			"setup": AccountClient.local_setup(), "id": a._device_id}))
	quit()
