extends SceneTree
## Renders P1's default rider (the in-game RiderView, 1 art px = 1 px) on a transparent
## background, one PNG per pose, for the app icon and splash (tools/art/make_icon.py).
##
##   godot --path . --script res://tools/art/render_rider.gd -- <out_dir>
## (not --headless: it needs the renderer)

const POSES := {"up": 0, "mid": 2, "down": 3}  ## ticks after a flap (RiderView.FLAP_POSES)


func _initialize() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "build/icon"
	DirAccess.make_dir_recursive_absolute(out)
	var t := SimTunables.new()
	for pose in POSES:
		var vp := SubViewport.new()
		vp.size = Vector2i(160, 120)
		vp.transparent_bg = true
		vp.render_target_update_mode = SubViewport.UPDATE_ONCE
		root.add_child(vp)
		var view := RiderView.new()
		view.position = Vector2(80, 70)
		vp.add_child(view)
		var r := RiderState.new()
		r.facing = 1
		r.lives = 3
		r.grounded = 0
		r.vx = 256
		r.vy = -200
		var tick := 100
		r.ev_flap = tick - int(POSES[pose])
		await process_frame
		view.show_frame(r, tick, t)
		await process_frame
		await RenderingServer.frame_post_draw
		vp.get_texture().get_image().save_png("%s/rider_%s.png" % [out, pose])
		print("saved ", pose)
	quit()
