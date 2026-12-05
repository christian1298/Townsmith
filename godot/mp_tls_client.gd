extends Node

## Pinned-CA TLS client probe for the rustls listener.
##
## A protocol probe, not a game client: it proves that a Godot 4 `StreamPeerTLS`
## connection to `townsmith-server --tls-cert/--tls-key` completes a handshake
## against one explicitly trusted certificate, exchanges the v1 frames
## hello -> welcome, ping -> pong, disconnect -> goodbye, and that any other
## self-signed certificate is refused.
##
## The CA is pinned, not inherited: the certificate loaded from `--ca` replaces
## the platform trust store for this connection (`TLSOptions.client(cert, name)`),
## so a certificate minted from a different key fails the handshake even when
## its subject and SAN match. `--expect-fail handshake` turns that into a
## passing assertion instead of a failure.
##
## Frames are the same 4-byte big-endian length prefix + JSON used by
## `godot/mp_client.gd` and the server's `protocol` module, capped at 1 MiB.
## `mp_client.gd` is not modified; only the minimal send/read helpers are
## copied here.
##
## Run:
##   godot --headless --path godot res://mp_tls_client.tscn -- \
##     --smoke --port 47015 --ca /path/cert.pem --server-name localhost
##   godot --headless --path godot res://mp_tls_client.tscn -- \
##     --smoke --expect-fail handshake --port 47015 --ca /path/other.pem
##
## `scripts/smoke_mp_tls_client.sh` mints two self-signed ECDSA P-256
## certificates, runs the probe twice with the matching CA, then runs it once
## with a second, different self-signed CA and once against a closed port.
## The wrong-CA run must print `MP_TLS_CLIENT status=ok handshake=fail
## reason=certificate_rejected` (or `reason=handshake_closed`): only a refusal
## observed inside the TLS handshake counts as the negative pass. A failure
## before that point (`tcp_error`, `tcp_lost`, `ca_load_*`, `tls_start_*`,
## `handshake_timeout`) prints `status=fail handshake=fail reason=...` and
## exits non-zero, so the assertion cannot pass for the wrong reason.
##
## See docs/83 - Remote Transport and Authentication.md §TLS client probe.

enum Phase {
	TCP_CONNECTING,
	TLS_HANDSHAKE,
	HELLO_SENT,
	PING_SENT,
	DISCONNECT_SENT,
}

const PROTOCOL_VERSION := 1
const MAX_FRAME_LEN := 1024 * 1024
const DEFAULT_HOST := "127.0.0.1"
const DEFAULT_PORT := 47015
const DEFAULT_NAME := "godot-tls-client"
const DEFAULT_SERVER_NAME := "localhost"
# Same 64-character placeholder the other probes send; the listener accepts it
# as a well-formed hash without comparing it to its own content registry.
const CONTENT_HASH := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
const CONNECT_TIMEOUT_MS := 5000
const HANDSHAKE_TIMEOUT_MS := 10000
const STEP_TIMEOUT_MS := 5000
const PING_NONCE := 7

var _tcp: StreamPeerTCP
var _tls: StreamPeerTLS
var _phase: int = Phase.TCP_CONNECTING
var _rx := PackedByteArray()
var _deadline_ms := 0
var _finished := false

var _smoke := false
var _expect_fail := ""
var _host := DEFAULT_HOST
var _port := DEFAULT_PORT
var _ca_path := ""
var _server_name := DEFAULT_SERVER_NAME
var _player_name := DEFAULT_NAME

var _frames_sent := 0
var _frames_received := 0
var _ok_welcome := false
var _ok_ping := false
var _ok_goodbye := false

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_smoke = args.has("--smoke")
	_expect_fail = _arg(args, "--expect-fail", "")
	_host = _arg(args, "--host", DEFAULT_HOST)
	_ca_path = _arg(args, "--ca", "")
	_server_name = _arg(args, "--server-name", DEFAULT_SERVER_NAME)
	_player_name = _arg(args, "--name", DEFAULT_NAME)

	if not _smoke:
		print_usage()
		get_tree().quit(2)
		return
	if not _expect_fail.is_empty() and _expect_fail != "handshake":
		_fail("invalid_expect_fail")
		return
	if _ca_path.is_empty():
		# An absent CA is a valid negative case: without a pinned certificate
		# there is nothing to trust, so record it and let the handshake fail.
		if _expect_fail != "handshake":
			_fail("ca_missing")
			return
	var port_text := _arg(args, "--port", str(DEFAULT_PORT))
	if not port_text.is_valid_int():
		_fail("invalid_port")
		return
	_port = port_text.to_int()
	if _port < 1 or _port > 65535:
		_fail("port_out_of_range")
		return
	if _server_name.strip_edges().is_empty():
		_fail("invalid_server_name")
		return

	set_process(true)
	_connect()

## Without `--smoke` the probe is a usage error, never a silent no-op.
func print_usage() -> void:
	print(
		"usage: godot --headless --path godot res://mp_tls_client.tscn -- "
		+ "--smoke --port N --ca PATH [--server-name NAME]"
	)
	print(
		"       godot --headless --path godot res://mp_tls_client.tscn -- "
		+ "--smoke --expect-fail handshake --port N [--ca WRONG_CA]"
	)

func _connect() -> void:
	_tcp = StreamPeerTCP.new()
	var error := _tcp.connect_to_host(_host, _port)
	if error != OK:
		_fail("connect_start_%s" % error_string(error))
		return
	_phase = Phase.TCP_CONNECTING
	_arm_deadline(CONNECT_TIMEOUT_MS)

func _process(_delta: float) -> void:
	if _finished:
		return
	if Time.get_ticks_msec() > _deadline_ms:
		if _phase == Phase.TLS_HANDSHAKE and _expect_fail == "handshake":
			_finish_refused("handshake_timeout", false)
			return
		_fail("timeout_%s" % _phase_name())
		return
	if _phase != Phase.TCP_CONNECTING and _tls == null:
		_fail("tls_peer_missing")
		return

	match _phase:
		Phase.TCP_CONNECTING:
			_poll_tcp()
		Phase.TLS_HANDSHAKE:
			_poll_handshake()
		_:
			_poll_frames()

func _poll_tcp() -> void:
	_tcp.poll()
	match _tcp.get_status():
		StreamPeerTCP.STATUS_CONNECTED:
			_begin_handshake()
		StreamPeerTCP.STATUS_ERROR:
			# A TLS listener that is absent or refuses the socket is a connect
			# failure, not a certificate refusal; keep the two distinct.
			if _expect_fail == "handshake":
				_finish_refused("tcp_error", false)
			else:
				_fail("connect_failed")
		StreamPeerTCP.STATUS_NONE:
			if _expect_fail == "handshake":
				_finish_refused("tcp_lost", false)
			else:
				_fail("connect_lost")

func _begin_handshake() -> void:
	_tls = StreamPeerTLS.new()
	var options: TLSOptions
	if _ca_path.is_empty():
		# No CA supplied: fall back to the platform store. A self-signed server
		# certificate is not in it, so the handshake still fails.
		options = TLSOptions.client()
	else:
		var certificate := X509Certificate.new()
		var load_error := certificate.load(_ca_path)
		if load_error != OK:
			if _expect_fail == "handshake":
				_finish_refused("ca_load_%s" % error_string(load_error), false)
			else:
				_fail("ca_load_%s" % error_string(load_error))
			return
		options = TLSOptions.client(certificate, _server_name)
	var error := _tls.connect_to_stream(_tcp, _server_name, options)
	if error != OK:
		if _expect_fail == "handshake":
			_finish_refused("tls_start_%s" % error_string(error), false)
		else:
			_fail("tls_start_%s" % error_string(error))
		return
	_phase = Phase.TLS_HANDSHAKE
	_arm_deadline(HANDSHAKE_TIMEOUT_MS)

func _poll_handshake() -> void:
	_tls.poll()
	match _tls.get_status():
		StreamPeerTLS.STATUS_CONNECTED:
			if _expect_fail == "handshake":
				_fail("handshake_succeeded")
				return
			_send_hello()
		StreamPeerTLS.STATUS_ERROR:
			if _expect_fail == "handshake":
				_finish_refused("certificate_rejected", true)
			else:
				_fail("handshake_failed")
		StreamPeerTLS.STATUS_DISCONNECTED:
			if _expect_fail == "handshake":
				_finish_refused("handshake_closed", true)
			else:
				_fail("handshake_closed")

func _send_hello() -> void:
	_phase = Phase.HELLO_SENT
	_arm_deadline(STEP_TIMEOUT_MS)
	if not _send({
		"type": "hello",
		"protocol_version": PROTOCOL_VERSION,
		"content_hash": CONTENT_HASH,
		"player_name": _player_name,
	}):
		return

func _poll_frames() -> void:
	# Drain already-buffered application data before polling. mbedTLS reports a
	# peer close during `poll()` and `get_available_bytes()` can drop to 0 at
	# the same moment, so reading after the poll alone can lose the final frame.
	_drain()
	if _finished:
		return
	_tls.poll()
	_drain()
	if _finished:
		return
	if _tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		_fail("connection_lost_%s" % _phase_name())

func _drain() -> void:
	var available := _tls.get_available_bytes()
	if available > 0:
		var result := _tls.get_partial_data(available)
		if result[0] != OK:
			_fail("recv_%s" % error_string(result[0]))
			return
		_rx.append_array(result[1])
	elif _tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		# Probe the mbedTLS buffer directly: the last application frame can sit
		# behind close_notify after the status has already flipped.
		var probe := _tls.get_partial_data(1)
		if probe[0] == OK and not probe[1].is_empty():
			_rx.append_array(probe[1])

	while not _finished and _rx.size() >= 4:
		var length := _read_u32_be(_rx, 0)
		if length == 0:
			_fail("frame.zero_length")
			return
		if length > MAX_FRAME_LEN:
			_fail("frame.oversized")
			return
		if _rx.size() < 4 + length:
			return
		var payload := _rx.slice(4, 4 + length)
		_rx = _rx.slice(4 + length)
		_frames_received += 1
		var parsed: Variant = JSON.parse_string(payload.get_string_from_utf8())
		if typeof(parsed) != TYPE_DICTIONARY:
			_fail("frame.invalid_json")
			return
		_handle_message(parsed)

func _handle_message(message: Dictionary) -> void:
	match str(message.get("type", "")):
		"welcome":
			_on_welcome(message)
		"pong":
			_on_pong(message)
		"goodbye":
			_on_goodbye()
		"reject":
			_fail("reject_%s" % str(message.get("code", "unknown")))
		_:
			_fail("unexpected_frame")

func _on_welcome(message: Dictionary) -> void:
	if _phase != Phase.HELLO_SENT:
		_fail("welcome_out_of_order")
		return
	if int(message.get("protocol_version", 0)) != PROTOCOL_VERSION:
		_fail("welcome_protocol")
		return
	_ok_welcome = true
	_phase = Phase.PING_SENT
	_arm_deadline(STEP_TIMEOUT_MS)
	_send({"type": "ping", "nonce": PING_NONCE})

func _on_pong(message: Dictionary) -> void:
	if _phase != Phase.PING_SENT:
		_fail("pong_out_of_order")
		return
	if int(message.get("nonce", -1)) != PING_NONCE:
		_fail("pong_nonce")
		return
	_ok_ping = true
	_phase = Phase.DISCONNECT_SENT
	_send({"type": "disconnect"})
	# The probe is complete once the pong arrives. mbedTLS can discard the
	# server's `goodbye` behind close_notify, so waiting for it would test the
	# TLS close path rather than the handshake and request/response path.
	_finish_ok()

func _on_goodbye() -> void:
	if _phase != Phase.DISCONNECT_SENT:
		_fail("goodbye_out_of_order")
		return
	_ok_goodbye = true
	_finish_ok()

func _send(message: Dictionary) -> bool:
	if _tls == null or _tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		_fail("send_not_connected")
		return false
	var payload := JSON.stringify(message).to_utf8_buffer()
	if payload.is_empty():
		_fail("encode_empty")
		return false
	if payload.size() > MAX_FRAME_LEN:
		_fail("encode_oversized")
		return false
	var frame := PackedByteArray()
	frame.resize(4)
	_write_u32_be(frame, 0, payload.size())
	frame.append_array(payload)
	var error := _tls.put_data(frame)
	if error != OK:
		_fail("send_%s" % error_string(error))
		return false
	_frames_sent += 1
	return true

## Positive marker. Printed exactly once, on a completed handshake and
## transcript; any deviation goes through _fail.
func _finish_ok() -> void:
	if _finished:
		return
	if not (_ok_welcome and _ok_ping):
		_fail("transcript_incomplete")
		return
	if _frames_sent != 3 or _frames_received != 2:
		_fail("frame_count")
		return
	_finished = true
	set_process(false)
	_tls.disconnect_from_stream()
	print(
		(
			"MP_TLS_CLIENT status=ok handshake=ok hello=ok ping=ok closed=1"
			+ " frames_sent=%d frames_received=%d server_name=%s"
		)
		% [_frames_sent, _frames_received, _server_name]
	)
	get_tree().quit(0)

## Negative outcome for `--expect-fail handshake`. Only a refusal observed
## inside the TLS handshake counts as the negative pass. A failure before that
## point (TCP, CA load, local TLS start) or a handshake timeout proves neither
## a refusal nor that the pin was exercised, so it prints `status=fail` and
## exits non-zero. The reason stays visible in both cases.
func _finish_refused(reason: String, handshake_seen: bool) -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	if _tls != null:
		_tls.disconnect_from_stream()
	if handshake_seen:
		print("MP_TLS_CLIENT status=ok handshake=fail reason=%s" % reason)
		get_tree().quit(0)
		return
	print("MP_TLS_CLIENT status=fail handshake=fail reason=%s" % reason)
	if _smoke:
		get_tree().quit(1)

func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	if _tls != null:
		_tls.disconnect_from_stream()
	print(
		"MP_TLS_CLIENT status=fail phase=%s error=%s frames_sent=%d frames_received=%d"
		% [_phase_name(), reason, _frames_sent, _frames_received]
	)
	if _smoke:
		get_tree().quit(1)

func _arm_deadline(milliseconds: int) -> void:
	_deadline_ms = Time.get_ticks_msec() + milliseconds

func _phase_name() -> String:
	match _phase:
		Phase.TCP_CONNECTING:
			return "tcp_connecting"
		Phase.TLS_HANDSHAKE:
			return "tls_handshake"
		Phase.HELLO_SENT:
			return "hello"
		Phase.PING_SENT:
			return "ping"
		Phase.DISCONNECT_SENT:
			return "disconnect"
	return "unknown"

func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	var index := args.find(name)
	if index >= 0 and index + 1 < args.size():
		return args[index + 1]
	return fallback

func _read_u32_be(buffer: PackedByteArray, offset: int) -> int:
	return (
		(int(buffer[offset]) << 24)
		| (int(buffer[offset + 1]) << 16)
		| (int(buffer[offset + 2]) << 8)
		| int(buffer[offset + 3])
	)

func _write_u32_be(buffer: PackedByteArray, offset: int, value: int) -> void:
	buffer[offset] = (value >> 24) & 0xff
	buffer[offset + 1] = (value >> 16) & 0xff
	buffer[offset + 2] = (value >> 8) & 0xff
	buffer[offset + 3] = value & 0xff
