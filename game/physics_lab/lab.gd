extends Node3D
## Physics Laboratory OpenCue (Phase 1).
##
## Scene laboratorium untuk mengamati simulasi billiard kustom secara
## visual: meja dan bola dibangun dari primitif, posisi bola diambil
## langsung dari BilliardsSimulation (modul fisika yang sama dengan
## pengujian regresi di tests/physics/). Demo berjalan otomatis:
## satu break shot diulang setiap semua bola berhenti.
##
## Konvensi pemetaan koordinat simulasi (x timur, y utara) ke dunia
## Godot: X = x - W/2, Z = -(y - H/2), Y = R (pusat bola).

var _config: PhysicsConfig
var _sim: BilliardsSimulation
var _ball_nodes: Array[MeshInstance3D] = []
var _ball_ids: Array[int] = []
var _rest_time: float = 0.0

const BALL_COLORS: Array[Color] = [
	Color(0.95, 0.95, 0.92), # bola putih (cue)
	Color(0.85, 0.15, 0.15), # merah
	Color(0.15, 0.30, 0.85), # biru
	Color(0.95, 0.80, 0.15), # kuning
	Color(0.12, 0.60, 0.25), # hijau
	Color(0.55, 0.20, 0.70), # ungu
	Color(0.90, 0.45, 0.10), # oranye
]


func _ready() -> void:
	_config = PhysicsConfig.new()
	_build_environment()
	_build_balls()
	_setup_scenario()


func _physics_process(delta: float) -> void:
	if _sim == null:
		return
	_sim.advance(minf(delta, 0.05))
	for i in _ball_nodes.size():
		var ball := _sim.get_ball(_ball_ids[i])
		if ball == null:
			continue
		_ball_nodes[i].visible = ball.active
		_ball_nodes[i].position = _to_world(ball.position)
	if _sim.all_settled():
		_rest_time += delta
		if _rest_time > 1.5:
			_rest_time = 0.0
			_setup_scenario()
	else:
		_rest_time = 0.0


func _setup_scenario() -> void:
	_sim = BilliardsSimulation.new(_config)
	var cy := _config.table_height * 0.5
	var r := _config.ball_radius
	_sim.add_ball(1, Vector2(0.50, cy))
	var next_id := 2
	var d := 2.0 * r + 0.0015
	for row in 3:
		for k in row + 1:
			var px := 1.90 + float(row) * d * 0.8660254
			var py := cy + (float(k) - float(row) * 0.5) * d
			_sim.add_ball(next_id, Vector2(px, py))
			next_id += 1
	_sim.cue_strike(1, Vector2.RIGHT, 3.2, Vector2(0.15, 0.25))


func _to_world(p: Vector2) -> Vector3:
	return Vector3(
		p.x - _config.table_width * 0.5,
		_config.ball_radius,
		-(p.y - _config.table_height * 0.5)
	)


func _build_environment() -> void:
	var w := _config.table_width
	var h := _config.table_height

	# Permukaan kain.
	var cloth_mat := _material(Color(0.05, 0.38, 0.22), 0.95)
	var surface := MeshInstance3D.new()
	var surface_mesh := BoxMesh.new()
	surface_mesh.size = Vector3(w + 0.30, 0.04, h + 0.30)
	surface.mesh = surface_mesh
	surface.position = Vector3(0.0, -0.0205, 0.0)
	surface.material_override = cloth_mat
	add_child(surface)

	# Cushion: 4 sisi dengan celah di pocket (sudut & tengah).
	var cushion_mat := _material(Color(0.04, 0.26, 0.15), 0.9)
	var gap := 0.09
	var depth := 0.055
	var height := 0.045
	var ysouth := h * 0.5 + depth * 0.5
	var ynorth := -h * 0.5 - depth * 0.5
	_add_box(Vector3(-w * 0.25 - gap * 0.5, height * 0.5, ysouth),
		Vector3(w * 0.5 - gap, height, depth), cushion_mat)
	_add_box(Vector3(w * 0.25 + gap * 0.5, height * 0.5, ysouth),
		Vector3(w * 0.5 - gap, height, depth), cushion_mat)
	_add_box(Vector3(-w * 0.25 - gap * 0.5, height * 0.5, ynorth),
		Vector3(w * 0.5 - gap, height, depth), cushion_mat)
	_add_box(Vector3(w * 0.25 + gap * 0.5, height * 0.5, ynorth),
		Vector3(w * 0.5 - gap, height, depth), cushion_mat)
	var xwest := -w * 0.5 - depth * 0.5
	var xeast := w * 0.5 + depth * 0.5
	_add_box(Vector3(xwest, height * 0.5, 0.0), Vector3(depth, height, h - 2.0 * gap), cushion_mat)
	_add_box(Vector3(xeast, height * 0.5, 0.0), Vector3(depth, height, h - 2.0 * gap), cushion_mat)

	# Pocket: silinder hitam di enam lubang (visual saja).
	var pocket_mat := _material(Color(0.02, 0.02, 0.02), 1.0)
	for p in _config.pocket_positions():
		var pocket := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = _config.pocket_capture_radius * 0.85
		cyl.bottom_radius = cyl.top_radius
		cyl.height = 0.02
		pocket.mesh = cyl
		var wp := _to_world(p)
		pocket.position = Vector3(wp.x, 0.001, wp.z)
		pocket.material_override = pocket_mat
		add_child(pocket)

	# Kamera dan cahaya.
	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 2.1, 2.3)
	add_child(cam)
	cam.look_at(Vector3.ZERO, Vector3.UP)
	cam.fov = 50.0

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-55.0, -30.0, 0.0)
	light.light_energy = 1.2
	add_child(light)

	var label := Label3D.new()
	label.text = "OpenCue - Physics Laboratory (Phase 1)"
	label.font_size = 128
	label.pixel_size = 0.004
	label.position = Vector3(0.0, 0.05, -h * 0.5 - 0.45)
	label.rotation_degrees = Vector3(-70.0, 0.0, 0.0)
	label.modulate = Color(0.9, 0.95, 0.9)
	add_child(label)


func _build_balls() -> void:
	var r := _config.ball_radius
	for i in BALL_COLORS.size():
		var node := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = r
		sphere.height = r * 2.0
		sphere.radial_segments = 32
		sphere.rings = 16
		node.mesh = sphere
		node.material_override = _material(BALL_COLORS[i], 0.35)
		add_child(node)
		_ball_nodes.append(node)
		_ball_ids.append(i + 1)


func _add_box(pos: Vector3, size: Vector3, mat: Material) -> void:
	var node := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.position = pos
	node.material_override = mat
	add_child(node)


func _material(color: Color, roughness: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	return m
