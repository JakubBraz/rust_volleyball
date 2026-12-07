# volleyball_client.gd
extends Node

# Server configuration
#const TCP_HOST := "127.0.0.1"
const TCP_HOST := "20.157.206.105"
const TCP_PORT := 12541
#const UDP_HOST := "127.0.0.1"
const UDP_HOST := "20.157.206.105"
const UDP_PORT := 12542
# WebSocket transport, used instead of TCP+UDP in the Web export (browsers have no raw sockets).
# A page served over HTTPS (GitHub Pages) may only connect to wss:// (TLS). On the Azure VM,
# Caddy terminates TLS on port 443 (Let's Encrypt cert, auto-renewed) and forwards to ws://127.0.0.1:12543.
#const WS_URL := "ws://127.0.0.1:12543"
#const WS_URL := "ws://20.157.206.105:12543"
const WS_URL := "wss://rustvolleyball.polandcentral.cloudapp.azure.com"

# Protocol magic bytes
var MAGIC_HEADER := PackedByteArray([58, 41, 58, 80, 58, 68])  # ":):P:D"

# TCP opcodes
var OPCODE_PLAYER_ID_REQUEST := PackedByteArray([13, 22])
var OPCODE_PING := PackedByteArray([96, 22])

# UDP opcodes
var OPCODE_GAME_REQUEST := PackedByteArray([11, 13])
var OPCODE_JUMP := PackedByteArray([97, 33])
var OPCODE_LEFT_PRESSED := PackedByteArray([17, 23])
var OPCODE_LEFT_RELEASED := PackedByteArray([25, 99])
var OPCODE_RIGHT_PRESSED := PackedByteArray([37, 31])
var OPCODE_RIGHT_RELEASED := PackedByteArray([67, 58])

# Node references - assign these in the editor or via code
# Player nodes, created in _ready by player_spawner.gd (random characters), moved from the server state.
var parent_character_1: Node3D
var parent_character_2: Node3D
@export var ball: Node3D

# Lighting overrides for the Compatibility renderer (Web export, or desktop run with
# --rendering-method gl_compatibility). It renders the same scene brighter/washed out
# than the Mobile renderer, so tone things down. Tune these in the Inspector.
@export_group("Compatibility lighting")
@export var compat_sun_energy := 0.075
@export var compat_ambient_energy := 0.6
@export var compat_tonemap_mode := Environment.TONE_MAPPER_FILMIC
@export var compat_exposure := 1.0

# The player who scores a point spins around (client-side animation only).
@export_group("Point celebration")
@export var spin_turns := 3
@export var spin_duration := 1.5  ## seconds

# Connection state
var tcp_stream := StreamPeerTCP.new()
var udp_peer := PacketPeerUDP.new()
var ws_peer := WebSocketPeer.new()
# True in the Web export. On desktop, force it with: godot --path . -- --websocket
var use_websocket := false

var player_id: int = 0
var board_id: int = 0
var opponent_id: int = 0
var is_server_connected := false
var game_started := false

# Ping timer (server timeout is 30 sec, so ping every 20 sec)
var ping_timer := 0.0
const PING_INTERVAL := 20.0

# Game state received from server
var ball_pos := Vector2.ZERO
var player1_pos := Vector2.ZERO
var player2_pos := Vector2.ZERO
var score1 := 0
var score2 := 0
var game_over := false
# Seconds until the match starts (bytes 41..45 of the state packet). The server sends
# PRE_GAME_MAGIC_NUMBER while waiting for an opponent, then counts down (e.g. 5, 4, 3, 2, 1),
# then 0 during play. Must match PRE_GAME_MAGIC_NUMBER in lib.rs.
const PRE_GAME_MAGIC_NUMBER := 1013
var time_to_start := 0
# "GO!" stays on the board this long after the countdown ends, then the score comes back.
const GO_DURATION := 1.0
var _showing_go := false
# Restart transition: during the last countdown second an iris (black circle) closes on the
# local player's character, so the snap of the ball and players back to their start
# positions happens in the dark, then it opens again on the character when the game starts.
@export_group("Restart transition")
@export var restart_iris_close := 0.9  ## seconds, should stay under 1 s (the last countdown second)
@export var restart_iris_open := 0.6  ## seconds
var screen_transition: Node
# Which character this client controls. The server makes the player who waited in the lobby
# player 1, and only that player ever receives PRE_GAME_MAGIC_NUMBER, so seeing it means "I'm
# player 1". (The protocol has no explicit side field.)
var _is_player1 := false

# Score text shown on the "board" mesh (from volleyball_scene.blend)
var score_label: Label3D
# Spectators on the stands (fan_spawner.gd); told about scored points for the Mexican wave.
var fan_spawner: Node
# Celebration spin: running tween and starting yaw per character node.
var _spin_tweens := {}
var _rest_yaw := {}


func _ready() -> void:
	_apply_compatibility_lighting()
	# Visual styles, cycled with P. Added first, so it also styles everything spawned below.
	add_child(preload("res://style_switcher.gd").new())
	_create_score_label()
	_add_ball_marker()
	# On-screen buttons for phones/tablets; they hide themselves without a touchscreen.
	add_child(preload("res://touch_controls.gd").new())
	screen_transition = preload("res://screen_transition.gd").new()
	add_child(screen_transition)
	fan_spawner = preload("res://fan_spawner.gd").new()
	add_child(fan_spawner)
	# The two players, each a random character (spawn positions are in player_spawner.gd).
	var player_spawner: Node = preload("res://player_spawner.gd").new()
	add_child(player_spawner)
	var players: Array[Node3D] = player_spawner.create_players(self, get_node_or_null("Camera"))
	parent_character_1 = players[0]
	parent_character_2 = players[1]
	add_child(preload("res://wind.gd").new())
	use_websocket = OS.has_feature("web") or "--websocket" in OS.get_cmdline_user_args()
	_connect_to_server()


## Landing marker on the ground under the ball. It replaces the ball's own shadow: the sun
## shadow falls at an angle, and two shadows at once look wrong.
func _add_ball_marker() -> void:
	if ball == null:
		return
	if ball is GeometryInstance3D:
		ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var marker := preload("res://ball_marker.gd").new()
	marker.name = "ball_marker"
	marker.target = ball
	add_child(marker)


func _apply_compatibility_lighting() -> void:
	# Check the renderer rather than OS.has_feature("web"): Web always uses gl_compatibility,
	# and this way a local desktop run with --rendering-method gl_compatibility looks the same.
	if RenderingServer.get_current_rendering_method() != "gl_compatibility":
		return
	print("Compatibility renderer detected, applying lighting overrides")

	var sun := get_node_or_null("Sun") as Light3D
	if sun:
		sun.light_energy = compat_sun_energy
	else:
		push_warning("Sun light not found, skipping sun override")

	var world_env := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env and world_env.environment:
		# Duplicate so the shared Environment resource isn't modified.
		var env := world_env.environment.duplicate() as Environment
		env.ambient_light_energy = compat_ambient_energy
		env.tonemap_mode = compat_tonemap_mode
		env.tonemap_exposure = compat_exposure
		world_env.environment = env
	else:
		push_warning("WorldEnvironment not found, skipping environment override")


func _create_score_label() -> void:
	var board := get_node_or_null("board") as Node3D
	if not board:
		push_warning("board node not found, score will not be shown")
		return

	# The board is a thin box whose front face points at +x, toward the camera. The label is
	# added as a sibling, not a child, so the board's non-uniform scale doesn't stretch the text.
	var half_depth := 0.0625
	var mesh := board as MeshInstance3D
	if mesh:
		half_depth = mesh.get_aabb().end.x * board.scale.x

	score_label = Label3D.new()
	score_label.name = "score_label"
	score_label.font_size = 96
	score_label.outline_size = 12
	score_label.modulate = Color.WHITE
	score_label.outline_modulate = Color.BLACK
	add_child(score_label)
	# Label3D text faces +z; rotating 90° around y makes it face +x. Seen from the camera,
	# player 1 (higher z) is on the left, so "score1 : score2" reads in court order.
	score_label.global_position = board.global_position + Vector3(half_depth + 0.01, 0, 0)
	score_label.global_rotation = Vector3(0, PI / 2, 0)
	_update_score_label()


## Shows, in order of priority: connecting / waiting for an opponent / countdown / "GO!" / score.
func _update_score_label() -> void:
	if not score_label:
		return
	var message := ""
	if not game_started:
		message = "Connecting..."
	elif time_to_start == PRE_GAME_MAGIC_NUMBER:
		message = "Waiting for\nopponent..."
	elif time_to_start > 0:
		message = "Game starts in\n%d %s" % [time_to_start, "second" if time_to_start == 1 else "seconds"]
	elif _showing_go:
		message = "GO!"
	if message.is_empty():
		score_label.font_size = 96
		score_label.text = "%d : %d" % [score1, score2]
	else:
		# Smaller font so the longer messages fit on the board.
		score_label.font_size = 48
		score_label.text = message


func _set_time_to_start(value: int) -> void:
	if value == time_to_start:
		return
	var countdown_finished := time_to_start > 0 and time_to_start != PRE_GAME_MAGIC_NUMBER and value == 0
	time_to_start = value
	if value == PRE_GAME_MAGIC_NUMBER:
		_is_player1 = true
	var my_character := parent_character_1 if _is_player1 else parent_character_2
	# The server counts in whole seconds (rounded up), so 1 arrives with ~1 s left.
	if value == 1:
		screen_transition.iris_close(my_character, restart_iris_close)
	if countdown_finished:
		screen_transition.iris_open(my_character, restart_iris_open)
		_showing_go = true
		get_tree().create_timer(GO_DURATION).timeout.connect(func():
			_showing_go = false
			_update_score_label())
	_update_score_label()


func _connect_to_server() -> void:
	if use_websocket:
		# One WebSocket replaces both the TCP connection and the UDP socket.
		# The browser keeps receiving packets while the game loop is paused (background tab,
		# loading hiccup), and the default 64 KB inbound buffer only holds ~1000 state packets
		# (~17 s), then floods the console with "Buffer payload full!". 1 MB holds ~4.5 min.
		# Dropped old state packets would be harmless, the newest one wins anyway.
		ws_peer.inbound_buffer_size = 1 << 20
		ws_peer.max_queued_packets = 16384
		var ws_error := ws_peer.connect_to_url(WS_URL)
		if ws_error != OK:
			push_error("Failed to initiate WebSocket connection: %s" % error_string(ws_error))
		else:
			print("Connecting via WebSocket to ", WS_URL)
		return

	# Connect TCP first to get player ID
	var tcp_error := tcp_stream.connect_to_host(TCP_HOST, TCP_PORT)
	if tcp_error != OK:
		push_error("Failed to initiate TCP connection: %s" % error_string(tcp_error))
		return
	
	# Set up UDP socket (bind to any available port)
	var udp_error := udp_peer.bind(0)
	if udp_error != OK:
		push_error("Failed to bind UDP socket: %s" % error_string(udp_error))
		return
	
	udp_peer.set_dest_address(UDP_HOST, UDP_PORT)
	print("UDP socket bound to port: ", udp_peer.get_local_port())


func _process(delta: float) -> void:
	if use_websocket:
		_poll_ws()
	else:
		_poll_tcp()
		_poll_udp()
	
	if is_server_connected:
		_handle_ping(delta)
	
	if game_started:
		_handle_input()


func _poll_tcp() -> void:
	tcp_stream.poll()
	var status := tcp_stream.get_status()
	
	match status:
		StreamPeerTCP.STATUS_CONNECTED:
			if not is_server_connected:
				is_server_connected = true
				print("TCP connected, requesting player ID...")
				_send_player_id_request()
			
			# Read available TCP data
			var available := tcp_stream.get_available_bytes()
			if available > 0:
				var data := tcp_stream.get_data(available)
				if data[0] == OK:
					_handle_tcp_data(data[1])
		
		StreamPeerTCP.STATUS_CONNECTING:
			pass  # Still connecting
		
		StreamPeerTCP.STATUS_NONE, StreamPeerTCP.STATUS_ERROR:
			if is_server_connected:
				is_server_connected = false
				game_started = false
				push_error("TCP connection lost")


func _poll_udp() -> void:
	while udp_peer.get_available_packet_count() > 0:
		var packet := udp_peer.get_packet()
		_handle_udp_data(packet)


func _poll_ws() -> void:
	ws_peer.poll()
	match ws_peer.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not is_server_connected:
				is_server_connected = true
				print("WebSocket connected, requesting player ID...")
				_send_player_id_request()

			# Each WebSocket message is exactly one protocol packet. The 8-byte one is the
			# TCP-style player ID response, everything else is what UDP would carry.
			while ws_peer.get_available_packet_count() > 0:
				var packet := ws_peer.get_packet()
				if packet.size() == 8:
					_handle_tcp_data(packet)
				else:
					_handle_udp_data(packet)

		WebSocketPeer.STATE_CLOSED:
			if is_server_connected:
				is_server_connected = false
				game_started = false
				push_error("WebSocket connection lost, code %d, reason: %s"
					% [ws_peer.get_close_code(), ws_peer.get_close_reason()])


# Sends over the connection-oriented channel (TCP, or the WebSocket).
func _send_reliable(packet: PackedByteArray) -> Error:
	if use_websocket:
		return ws_peer.send(packet, WebSocketPeer.WRITE_MODE_BINARY)
	return tcp_stream.put_data(packet)


# Sends over the fast channel (UDP, or the WebSocket).
func _send_fast(packet: PackedByteArray) -> Error:
	if use_websocket:
		return ws_peer.send(packet, WebSocketPeer.WRITE_MODE_BINARY)
	return udp_peer.put_packet(packet)


func _send_player_id_request() -> void:
	# Build 32-byte packet: magic (6) + opcode (2) + padding (16) + OS code (1) + padding (7)
	var packet := PackedByteArray()
	packet.append_array(MAGIC_HEADER)
	packet.append_array(OPCODE_PLAYER_ID_REQUEST)
	packet.resize(32)  # Pad to 32 bytes
	packet[24] = _client_os_code()

	var error := _send_reliable(packet)
	if error != OK:
		push_error("Failed to send player ID request: %s" % error_string(error))


# OS code sent in byte 24 of the player ID request, used only for the server's per-OS
# connection metric. Must match ClientOs in udp_server.rs:
# 0 = not reported, 1 = Windows, 2 = macOS, 3 = Linux/BSD, 4 = Android, 5 = iOS, 6 = other,
# 7 = web. A web build always reports 7, not the OS its browser runs on.
func _client_os_code() -> int:
	if OS.has_feature("web"):
		return 7
	match OS.get_name():
		"Windows":
			return 1
		"macOS":
			return 2
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			return 3
		"Android":
			return 4
		"iOS":
			return 5
	return 6


func _handle_tcp_data(data: PackedByteArray) -> void:
	print("TCP received %d bytes: %s" % [data.size(), data])

	# First TCP response should be player ID (8 bytes)
	if player_id == 0 and data.size() >= 8:
		player_id = _bytes_to_int64(data.slice(0, 8))
		print("Received player ID: %d" % player_id)

		# Now send game request via UDP
		_send_game_request()
	# Opponent ID message (8 bytes) - sent when game starts
	elif opponent_id == 0 and data.size() >= 8:
		opponent_id = _bytes_to_int64(data.slice(0, 8))


func _handle_udp_data(data: PackedByteArray) -> void:
	if data.size() < 4:
		return
	
	# Check if this is a "set address" response (board assignment)
	# Format: [12, 64, 13, 56] + player_id (8) + board_id (8)
	if data.size() >= 20 and data[0] == 12 and data[1] == 64 and data[2] == 13 and data[3] == 56:
		player_id = _bytes_to_int64(data.slice(4, 12))
		board_id = _bytes_to_int64(data.slice(12, 20))
		game_started = true
		_update_score_label()
		print("Game assigned - Player ID: %d, Board ID: %d" % [player_id, board_id])
		return
	
	# Game state update (64 bytes)
	# Format: ball_radius(4) + ball_x(4) + ball_y(4) + player_radius(4) + 
	#         p1_x(4) + p1_y(4) + p2_x(4) + p2_y(4) + score1(4) + score2(4) + game_over(1) +
	#         time_to_start u32 (4, bytes 41..45)
	if data.size() >= 45:
		ball_pos.x = _bytes_to_float(data.slice(4, 8))
		ball_pos.y = _bytes_to_float(data.slice(8, 12))
		player1_pos.x = _bytes_to_float(data.slice(16, 20))
		player1_pos.y = _bytes_to_float(data.slice(20, 24))
		player2_pos.x = _bytes_to_float(data.slice(24, 28))
		player2_pos.y = _bytes_to_float(data.slice(28, 32))
		var new_score1 := data.decode_u32(32)
		var new_score2 := data.decode_u32(36)
		game_over = data[40] == 1
		if new_score1 != score1 or new_score2 != score2:
			# Only a real point, not the reset to 0 : 0 when a new game starts.
			if new_score1 + new_score2 > score1 + score2:
				fan_spawner.on_point_scored()
			if new_score1 > score1:
				_celebrate_point(parent_character_1)
			if new_score2 > score2:
				_celebrate_point(parent_character_2)
			score1 = new_score1
			score2 = new_score2
			_update_score_label()
		_set_time_to_start(data.decode_u32(41))

		_update_node_positions()


func _update_node_positions() -> void:
	# Server sends (x, y) in 2D space
	# Map to Godot 3D: server_x -> z, server_y -> y (same as main_scene.gd line 82-84)
	# Server layout: player1 at x=6.0, player2 at x=2.0, net at x=4.0

	if parent_character_1:
		parent_character_1.position.z = player1_pos.x
		parent_character_1.position.y = player1_pos.y

	if parent_character_2:
		parent_character_2.position.z = player2_pos.x
		parent_character_2.position.y = player2_pos.y

	if ball:
		ball.position.z = ball_pos.x
		ball.position.y = ball_pos.y


## Spins the scoring player's character around its vertical axis. Only rotation.y is
## animated; position keeps coming from the server in _update_node_positions.
func _celebrate_point(character: Node3D) -> void:
	if character == null:
		return
	if not _rest_yaw.has(character):
		_rest_yaw[character] = character.rotation.y
	var rest_yaw: float = _rest_yaw[character]
	# A new point during a spin restarts it from the resting angle.
	var running: Tween = _spin_tweens.get(character)
	if running:
		running.kill()
	character.rotation.y = rest_yaw

	var tween := create_tween()
	tween.tween_property(character, "rotation:y", rest_yaw + TAU * spin_turns, spin_duration) 		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	# Full turns end where they started; snap back to the exact angle.
	tween.tween_callback(func(): character.rotation.y = rest_yaw)
	_spin_tweens[character] = tween


func _send_game_request() -> void:
	var packet := _build_udp_packet(OPCODE_GAME_REQUEST)
	_send_fast(packet)
	print("Game request sent")


func _handle_ping(delta: float) -> void:
	ping_timer += delta
	if ping_timer >= PING_INTERVAL:
		ping_timer = 0.0
		_send_ping()


func _send_ping() -> void:
	# Ping is sent via TCP (server tracks last_ping per TCP connection)
	var packet := PackedByteArray()
	packet.append_array(MAGIC_HEADER)
	packet.append_array(OPCODE_PING)
	packet.resize(32)  # Pad to 32 bytes
	
	var error := _send_reliable(packet)
	if error != OK:
		push_error("Failed to send ping: %s" % error_string(error))
	else:
		print("Ping sent")


func _handle_input() -> void:
	# Jump
	if Input.is_action_just_pressed("ui_up"):
		_send_udp_input(OPCODE_JUMP)

	# Left movement - swap left/right to fix inverted controls
	if Input.is_action_just_pressed("ui_left"):
		_send_udp_input(OPCODE_RIGHT_PRESSED)
	if Input.is_action_just_released("ui_left"):
		_send_udp_input(OPCODE_RIGHT_RELEASED)

	# Right movement - swap left/right to fix inverted controls
	if Input.is_action_just_pressed("ui_right"):
		_send_udp_input(OPCODE_LEFT_PRESSED)
	if Input.is_action_just_released("ui_right"):
		_send_udp_input(OPCODE_LEFT_RELEASED)


func _send_udp_input(opcode: PackedByteArray) -> void:
	var packet := _build_udp_packet(opcode)
	_send_fast(packet)


func _build_udp_packet(opcode: PackedByteArray) -> PackedByteArray:
	# Build 32-byte packet:
	# magic (6) + opcode (2) + player_id (8) + board_id (8) + padding (8)
	var packet := PackedByteArray()
	packet.append_array(MAGIC_HEADER)
	packet.append_array(opcode)
	packet.append_array(_int64_to_bytes(player_id))
	packet.append_array(_int64_to_bytes(board_id))
	packet.resize(32)  # Ensure exactly 32 bytes
	return packet


# Utility functions for byte conversion (little-endian)
func _int64_to_bytes(value: int) -> PackedByteArray:
	var bytes := PackedByteArray()
	bytes.resize(8)
	bytes.encode_s64(0, value)
	return bytes


func _bytes_to_int64(bytes: PackedByteArray) -> int:
	return bytes.decode_s64(0)


func _bytes_to_int32(bytes: PackedByteArray) -> int:
	return bytes.decode_s32(0)


func _bytes_to_float(bytes: PackedByteArray) -> float:
	return bytes.decode_float(0)


func disconnect_from_server() -> void:
	tcp_stream.disconnect_from_host()
	udp_peer.close()
	ws_peer.close()
	is_server_connected = false
	game_started = false
	player_id = 0
	board_id = 0
	opponent_id = 0


func _exit_tree() -> void:
	disconnect_from_server()


#extends Node3D
#
#var socket = StreamPeerTCP.new()
#
## Called when the node enters the scene tree for the first time.
#func _ready():
	#var res = socket.connect_to_host("127.0.0.1", 12541)
	#if res == OK:
		#print("tcp socket, start connection")
	#else:
		#print("tcp connect error: ", res)
#
#
## Called every frame. 'delta' is the elapsed time since the previous frame.
#func _process(_delta):
	#while socket.get_available_bytes() > 0:
		#print("read data")
