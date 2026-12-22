extends Node3D
const DIR = "/sdcard/Download/"
const FPS = 30.0
const ROLES = ["Head", "Left hand", "Right hand"]
var origin := XROrigin3D.new()
var cam := XRCamera3D.new()
var left := XRController3D.new()
var right := XRController3D.new()
var info := Label3D.new()
var world := Node3D.new()
var data := {}
var file := ""
var index := -1
var role := 0
var parts := [-1, -1, -1]
var frames := [[], [], []]
var start := []
var base := {}
var mode := "idle"
var clock := 0.0
var message := ""

func _ready():
	OS.request_permissions()
	var xr = XRServer.find_interface("OpenXR")
	if xr and xr.is_initialized():
		get_viewport().use_xr = true
	left.tracker = &"left_hand"
	right.tracker = &"right_hand"
	add_child(origin)
	for n in [cam, left, right]:
		origin.add_child(n)
	for c in [left, right]:
		var m = MeshInstance3D.new()
		m.mesh = BoxMesh.new()
		m.mesh.size = Vector3(0.06, 0.06, 0.12)
		c.add_child(m)
	var ray = MeshInstance3D.new()
	ray.mesh = BoxMesh.new()
	ray.mesh.size = Vector3(0.004, 0.004, 3)
	ray.position.z = -1.5
	right.add_child(ray)
	info.position = Vector3(0, -0.25, -1)
	info.pixel_size = 0.001
	info.no_depth_test = true
	cam.add_child(info)
	var env = WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.35, 0.55, 0.8)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.5, 0.5, 0.5)
	add_child(env)
	var sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	add_child(sun)
	add_child(world)
	left.button_pressed.connect(_left)
	right.button_pressed.connect(_right)

func vec(d, fallback := 0.0) -> Vector3:
	return Vector3(d.get("x", fallback), d.get("y", fallback), d.get("z", fallback))

func quat(d) -> Quaternion:
	if d.is_empty():
		return Quaternion.IDENTITY
	return Quaternion(d.get("x", 0.0), d.get("y", 0.0), d.get("z", 0.0), d.get("w", 0.0)).normalized()

func build(entry: Dictionary, parent: Node3D) -> Node3D:
	var holder = Node3D.new()
	parent.add_child(holder)
	for key in entry:
		if not key.begins_with("levelNode"):
			continue
		var d = entry[key]
		holder.position = vec(d.get("position", {}))
		holder.quaternion = quat(d.get("rotation", {}))
		if key == "levelNodeGroup":
			holder.scale = vec(d.get("scale", {}), 1.0)
			for child in d.get("childNodes", []):
				build(child, holder)
		elif key == "levelNodeStatic":
			var m = MeshInstance3D.new()
			var shape = int(d.get("shape", 1000))
			if shape == 1001:
				m.mesh = SphereMesh.new()
				m.mesh.radius = 0.5
				m.mesh.height = 1.0
			elif shape == 1002 or shape == 1005:
				m.mesh = CylinderMesh.new()
				m.mesh.top_radius = 0.0 if shape == 1005 else 0.5
				m.mesh.bottom_radius = 0.5
				m.mesh.height = 1.0
			else:
				m.mesh = BoxMesh.new()
			m.scale = vec(d.get("scale", {}), 1.0)
			var mat = StandardMaterial3D.new()
			var c = d.get("color1", {"r": 0.6, "g": 0.6, "b": 0.6})
			mat.albedo_color = Color(c.get("r", 0.0), c.get("g", 0.0), c.get("b", 0.0))
			m.material_override = mat
			holder.add_child(m)
	return holder

func load_next():
	var list = Array(DirAccess.get_files_at(DIR)).filter(func(f): return f.ends_with(".json") and not f.begins_with("motion_"))
	if list.is_empty():
		message = "No .json in Download (check file permission)"
		return
	index = (index + 1) % list.size()
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(DIR + list[index]))
	if not (parsed is Dictionary and parsed.has("levelNodes")):
		message = list[index] + " is not a level"
		return
	data = parsed
	file = list[index]
	for child in world.get_children():
		world.remove_child(child)
		child.free()
	for entry in data.levelNodes:
		build(entry, world)
	parts = [-1, -1, -1]
	frames = [[], [], []]
	message = "Loaded"

func pick():
	var from = right.global_position
	var dir = -right.global_basis.z
	var best = INF
	for i in world.get_child_count():
		for m in world.get_child(i).find_children("*", "MeshInstance3D", true, false):
			var inv = m.global_transform.affine_inverse()
			var hit = m.mesh.get_aabb().intersects_ray(inv * from, inv.basis * dir)
			if hit != null:
				var dist = from.distance_to(m.global_transform * hit)
				if dist < best:
					best = dist
					parts[role] = i
	message = "Nothing there" if best == INF else ROLES[role] + " set"

func reset_parts():
	for i in base:
		world.get_child(i).transform = base[i]

func _left(button):
	if button != "ax_button" and button != "by_button" and button != "grip_click":
		return
	if mode != "idle":
		return
	if button == "ax_button":
		base = {}
		load_next()
	elif button == "by_button":
		role = (role + 1) % 3
	else:
		export_level()

func _right(button):
	if button == "trigger_click" and mode == "idle":
		pick()
	elif button == "ax_button" and mode == "idle":
		if parts == [-1, -1, -1]:
			message = "Assign a part first"
			return
		base = {}
		for i in parts:
			if i >= 0:
				base[i] = world.get_child(i).transform
		start = [cam.transform, left.transform, right.transform]
		frames = [[], [], []]
		clock = 0.0
		mode = "recording"
	elif button == "by_button" and mode == "recording":
		mode = "idle"
		reset_parts()
		message = "Stopped"
	elif button == "grip_click" and mode != "recording" and not frames[0].is_empty():
		mode = "idle" if mode == "preview" else "preview"
		clock = 0.0
		reset_parts()

func move_part(r: int, f: int):
	var i = parts[r]
	if i < 0:
		return
	var t: Transform3D = base[i]
	var n = world.get_child(i)
	n.position = t.origin + frames[r][f][0]
	n.basis = Basis(frames[r][f][1]) * t.basis

func _process(delta):
	var turn = right.get_vector2("primary")
	var walk = left.get_vector2("primary")
	var forward = -cam.global_basis.z
	forward.y = 0
	forward = forward.normalized()
	origin.position += (forward * walk.y + forward.cross(Vector3.UP) * walk.x) * delta * 3.0
	origin.position.y += turn.y * delta * 2.0 if abs(turn.y) > 0.5 else 0.0
	if abs(turn.x) > 0.5 and mode != "recording":
		var before = cam.global_position
		origin.rotate_y(-turn.x * delta * 2.0)
		origin.position += before - cam.global_position
	if mode == "recording":
		clock += delta
		var now = [cam.transform, left.transform, right.transform]
		while frames[0].size() <= int(clock * FPS):
			for r in 3:
				var moved = origin.basis * (now[r].origin - start[r].origin)
				var turned = origin.basis * now[r].basis * start[r].basis.inverse() * origin.basis.inverse()
				frames[r].append([moved, turned.get_rotation_quaternion()])
	elif mode == "preview":
		clock += delta
		for r in 3:
			move_part(r, int(clock * FPS) % frames[r].size())
	info.text = "%s  %s\nAssigning: %s   frames: %d\nX load  Y role  Trigger assign\nA record  B stop  R-grip preview  L-grip save\n%s" % [file, mode, ROLES[role], frames[0].size(), message]

func export_level():
	if frames[0].is_empty():
		message = "Record something first"
		return
	var out = data.duplicate(true)
	for r in 3:
		var i = parts[r]
		if i < 0:
			continue
		var q: Quaternion = base[i].basis.get_rotation_quaternion()
		var list = []
		for f in frames[r].size():
			var p: Vector3 = frames[r][f][0]
			var rot: Quaternion = q.inverse() * frames[r][f][1] * q
			list.append({"time": f / FPS, "position": {"x": p.x, "y": p.y, "z": p.z}, "rotation": {"x": rot.x, "y": rot.y, "z": rot.z, "w": rot.w}})
		out.levelNodes[i]["animations"] = [{"name": "idle", "speed": 1, "frames": list}]
		out.levelNodes[i]["activeAnimation"] = 0
	var path = DIR + "motion_" + file
	var f = FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		message = "Could not save"
		return
	f.store_string(JSON.stringify(out))
	message = "Saved motion_" + file
