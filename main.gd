extends Node3D
# Monkey Playground VR - a tiny physics sandbox.
# Grip = grab / throw, left stick = walk, right stick = turn, A = spawn banana.

const ROOM := 12.0
const WALL_H := 4.0
const MOVE_SPEED := 2.5
const SNAP_DEGREES := 30.0
const GRAB_RADIUS := 0.18
const MAX_PROPS := 40

var origin: XROrigin3D
var cam: XRCamera3D
var hands := {}
var snap_ready := true
var props: Array = []


func _ready() -> void:
	_build_world()
	_build_player()
	_setup_xr()
	_spawn_start_props()


# ---------- XR ----------

func _setup_xr() -> void:
	var xr := XRServer.find_interface("OpenXR")
	if xr == null:
		push_warning("OpenXR not found - running without VR.")
		return
	if not xr.is_initialized():
		xr.initialize()
	if xr.is_initialized():
		get_viewport().use_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	else:
		push_warning("OpenXR failed to start.")


# ---------- World ----------

func _mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	return m


func _add_box(pos: Vector3, size: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	bm.material = _mat(color)
	mesh.mesh = bm
	body.add_child(mesh)
	add_child(body)


func _build_world() -> void:
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.75, 0.55)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.85, 0.95, 0.85)
	env.ambient_light_energy = 0.9
	env_node.environment = env
	add_child(env_node)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 30, 0)
	add_child(sun)

	var half := ROOM / 2.0
	_add_box(Vector3(0, -0.25, 0), Vector3(ROOM, 0.5, ROOM), Color(0.30, 0.50, 0.25))
	_add_box(Vector3(0, WALL_H + 0.25, 0), Vector3(ROOM, 0.5, ROOM), Color(0.2, 0.4, 0.2))
	_add_box(Vector3(0, WALL_H / 2, -half - 0.25), Vector3(ROOM, WALL_H, 0.5), Color(0.25, 0.45, 0.20))
	_add_box(Vector3(0, WALL_H / 2, half + 0.25), Vector3(ROOM, WALL_H, 0.5), Color(0.25, 0.45, 0.20))
	_add_box(Vector3(-half - 0.25, WALL_H / 2, 0), Vector3(0.5, WALL_H, ROOM), Color(0.28, 0.48, 0.22))
	_add_box(Vector3(half + 0.25, WALL_H / 2, 0), Vector3(0.5, WALL_H, ROOM), Color(0.28, 0.48, 0.22))

	# A few static platforms to throw things onto.
	_add_box(Vector3(-3, 0.4, -3), Vector3(2, 0.8, 2), Color(0.45, 0.3, 0.15))
	_add_box(Vector3(3, 0.7, -2), Vector3(2, 1.4, 2), Color(0.5, 0.33, 0.17))

	var label := Label3D.new()
	label.text = "MONKEY PLAYGROUND\nGrip: grab / throw\nLeft stick: walk   Right stick: turn\nA button: spawn banana"
	label.font_size = 48
	label.pixel_size = 0.004
	label.position = Vector3(0, 2.0, -half + 0.1)
	add_child(label)


# ---------- Player ----------

func _build_player() -> void:
	origin = XROrigin3D.new()
	add_child(origin)
	cam = XRCamera3D.new()
	origin.add_child(cam)
	hands["left_hand"] = _make_hand("left_hand")
	hands["right_hand"] = _make_hand("right_hand")
	origin.position = Vector3(0, 0, 2)


func _make_hand(tracker: String) -> Dictionary:
	var ctrl := XRController3D.new()
	ctrl.tracker = tracker
	origin.add_child(ctrl)

	var mesh := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.06
	sm.height = 0.12
	sm.material = _mat(Color(0.35, 0.2, 0.1))
	mesh.mesh = sm
	ctrl.add_child(mesh)

	var area := Area3D.new()
	var shape := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = GRAB_RADIUS
	shape.shape = sph
	area.add_child(shape)
	ctrl.add_child(area)

	var hand := {
		"ctrl": ctrl,
		"area": area,
		"held": null,
		"offset": Transform3D.IDENTITY,
		"last": Vector3.ZERO,
		"vel": Vector3.ZERO,
	}
	ctrl.button_pressed.connect(_on_button_pressed.bind(hand))
	ctrl.button_released.connect(_on_button_released.bind(hand))
	return hand


func _on_button_pressed(action: String, hand: Dictionary) -> void:
	if action == "grip_click":
		_grab(hand)
	elif action == "ax_button" and hand["ctrl"].tracker == "right_hand":
		var c: XRController3D = hand["ctrl"]
		_spawn_banana(c.global_position - c.global_transform.basis.z * 0.25)


func _on_button_released(action: String, hand: Dictionary) -> void:
	if action == "grip_click":
		_release(hand)


func _grab(hand: Dictionary) -> void:
	if hand["held"] != null:
		return
	var ctrl: XRController3D = hand["ctrl"]
	var area: Area3D = hand["area"]
	var best: RigidBody3D = null
	var best_d := 999.0
	for b in area.get_overlapping_bodies():
		if b is RigidBody3D:
			var d: float = b.global_position.distance_to(ctrl.global_position)
			if d < best_d:
				best = b
				best_d = d
	if best == null:
		return
	# If the other hand holds it, take it over.
	for other in hands.values():
		if other["held"] == best:
			other["held"] = null
	best.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	best.freeze = true
	hand["held"] = best
	hand["offset"] = ctrl.global_transform.affine_inverse() * best.global_transform


func _release(hand: Dictionary) -> void:
	var b: RigidBody3D = hand["held"]
	if b == null:
		return
	b.freeze = false
	b.linear_velocity = hand["vel"]
	hand["held"] = null


func _process(delta: float) -> void:
	var left: XRController3D = hands["left_hand"]["ctrl"]
	var right: XRController3D = hands["right_hand"]["ctrl"]

	var stick: Vector2 = left.get_vector2("primary")
	if stick.length() > 0.15:
		var fwd := -cam.global_transform.basis.z
		fwd.y = 0
		fwd = fwd.normalized()
		var side := cam.global_transform.basis.x
		side.y = 0
		side = side.normalized()
		origin.global_position += (fwd * stick.y + side * stick.x) * MOVE_SPEED * delta
		var lim := ROOM / 2.0 - 0.4
		origin.global_position.x = clampf(origin.global_position.x, -lim, lim)
		origin.global_position.z = clampf(origin.global_position.z, -lim, lim)

	var turn: Vector2 = right.get_vector2("primary")
	if absf(turn.x) > 0.7 and snap_ready:
		origin.rotate_y(deg_to_rad(-SNAP_DEGREES * signf(turn.x)))
		snap_ready = false
	elif absf(turn.x) < 0.3:
		snap_ready = true


func _physics_process(delta: float) -> void:
	for hand in hands.values():
		var ctrl: XRController3D = hand["ctrl"]
		var pos := ctrl.global_position
		var v: Vector3 = (pos - hand["last"]) / maxf(delta, 0.0001)
		hand["vel"] = (hand["vel"] as Vector3).lerp(v, 0.5)
		hand["last"] = pos
		var held: RigidBody3D = hand["held"]
		if held != null:
			held.global_transform = ctrl.global_transform * (hand["offset"] as Transform3D)


# ---------- Props ----------

func _make_prop(shape: Shape3D, mesh: Mesh, color: Color, pos: Vector3) -> RigidBody3D:
	var rb := RigidBody3D.new()
	rb.position = pos
	var cs := CollisionShape3D.new()
	cs.shape = shape
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _mat(color)
	rb.add_child(mi)
	add_child(rb)
	props.append(rb)
	if props.size() > MAX_PROPS:
		var old = props.pop_front()
		if is_instance_valid(old):
			var still_held := false
			for h in hands.values():
				if h["held"] == old:
					still_held = true
			if not still_held:
				old.queue_free()
	return rb


func _spawn_crate(pos: Vector3) -> void:
	var s := BoxShape3D.new()
	s.size = Vector3(0.3, 0.3, 0.3)
	var m := BoxMesh.new()
	m.size = Vector3(0.3, 0.3, 0.3)
	_make_prop(s, m, Color(0.7, 0.5, 0.25), pos)


func _spawn_ball(pos: Vector3) -> void:
	var s := SphereShape3D.new()
	s.radius = 0.12
	var m := SphereMesh.new()
	m.radius = 0.12
	m.height = 0.24
	_make_prop(s, m, Color(0.85, 0.25, 0.25), pos)


func _spawn_banana(pos: Vector3) -> void:
	var s := CapsuleShape3D.new()
	s.radius = 0.03
	s.height = 0.2
	var m := CapsuleMesh.new()
	m.radius = 0.03
	m.height = 0.2
	var rb := _make_prop(s, m, Color(0.98, 0.85, 0.15), pos)
	rb.rotation_degrees = Vector3(0, 0, 70)


func _spawn_start_props() -> void:
	for i in 6:
		_spawn_crate(Vector3(randf_range(-2.5, 2.5), 0.5 + i * 0.35, randf_range(-1.0, 1.0)))
	for i in 4:
		_spawn_ball(Vector3(randf_range(-2.0, 2.0), 1.0 + i * 0.3, randf_range(0.0, 1.0)))
	for i in 5:
		_spawn_banana(Vector3(randf_range(-2.0, 2.0), 1.0 + i * 0.2, randf_range(-1.0, 1.0)))
