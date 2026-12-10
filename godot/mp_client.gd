extends Control

## Multiplayer protocol v0 client.
##
## Speaks the server's length-prefixed JSON protocol end to end over
## `StreamPeerTCP`: hello -> welcome, ping -> pong, set_tax -> snapshot,
## invalid set_tax -> reject, place_road -> snapshot, set_interest ->
## snapshot + interest_view, disconnect -> goodbye.
##
## `--reconnect` runs the session-resume path instead: the first connection
## sends hello, ping, and place_road, captures the session token and last tick,
## then disconnects. A second connection to the same server process sends
## `resume {session_id, last_tick}`, expects `welcome {resumed:true}` followed
## by a snapshot at or past `last_tick`, pings, and disconnects again. The
## server must be started with `--sessions 2` (or left uncapped).
##
## `--auth ACCOUNT:PASSWORD` opts into the authenticated join on a server
## started with `--accounts PATH`. The first connection sends a plain `hello`
## and requires the `auth.required` reject, then sends
## `auth_join {account, credential}` and requires `auth_joined` with a
## non-empty session token, `player_id >= 1`, a `local:` account id, and a
## future `expires_at`. It then runs the same probe as the non-auth path.
## With `--reconnect`, `resume` carries the token from `auth_joined` and the
## resumed welcome must rotate it (a different token). A third connection
## replays the first token and must be rejected with `resume.revoked`.
## The token and password are never printed; the reconnect marker reports
## `token=redacted`.
##
## `--tls --ca PATH` layers the same pinned-CA `StreamPeerTLS` transport used by
## `godot/mp_tls_client.gd` under every connection (initial, resume, revoke).
## The certificate from `--ca` replaces the platform trust store for this
## client (`TLSOptions.client(cert, name)`), and `--server-name` (default
## `localhost`) is the name the certificate must match. `--tls` without `--ca`
## fails closed. In TLS mode the client prints one extra line after the auth
## marker:
##
## ```text
## MP_CLIENT_TLS_AUTH status=ok handshake=ok account_id=<id> player_id=<n> \
##   token_rotated=true old_token=revoked frames_sent=<n> frames_received=<n>
## ```
##
## Plain mode is unchanged: same frames, the same `MP_CLIENT_AUTH` marker, and
## the same exit path. mbedTLS reports a peer close during `poll()` and can
## refuse to hand back already-decrypted bytes afterwards, so TLS mode drains
## before polling and treats a `goodbye` eaten by `close_notify` as the
## farewell that was the only outstanding frame in that phase.
##
## The client is deliberately a protocol probe, not a game client: it has no
## production render integration, roles, entity streaming, or delta
## snapshots. The one visual is a bounded flat top-down preview of the received
## `interest_view` road set (`mp_interest_canvas.gd`), so viewport filtering is
## visible without implicating the world renderer or streaming terrain.
## v0 is loopback-only and the server serves one connection at a time.
##
## Run:
##   godot --headless --path godot res://mp_client.tscn -- \
##     --smoke --port 47015
##   godot --headless --path godot res://mp_client.tscn -- \
##     --smoke --reconnect --port 47015
##   godot --headless --path godot res://mp_client.tscn -- \
##     --smoke --reconnect --auth alice:secret --port 47015
##   godot --headless --path godot res://mp_client.tscn -- \
##     --smoke --reconnect --auth alice:secret --tls --ca /path/cert.pem \
##     --server-name localhost --port 47015
##   godot --headless --path godot res://mp_client.tscn -- --self-test
##
## `scripts/smoke_mp_client.sh` runs the pure-helper self-test first, then starts
## `townsmith-server --listen PORT`, waits for the port with a bounded connect
## loop, runs the headless smoke, and asserts the `MP_CLIENT status=ok ...`
## marker including `interest_render=ok roads=N checksum=<16hex>`. It then
## starts a second server with `--sessions 2`, runs `--reconnect`, and asserts
## `MP_CLIENT_RECONNECT status=ok resumed=true tick=... checksum=...`.
## `scripts/smoke_mp_auth_client.sh` starts an account-enabled server and
## asserts `MP_CLIENT_AUTH ... token_rotated=true auth_required=ok
## old_token=revoked` plus the redacted reconnect marker.
## `scripts/smoke_mp_auth_tls.sh` starts the same account server behind the
## rustls listener, runs this client with `--tls --ca`, and asserts the
## unchanged `MP_CLIENT_AUTH` line plus exactly one `MP_CLIENT_TLS_AUTH` line
## per run.
##
## See docs/05 - Multiplayer.md §Protocol v0 and §Session resume v0, and
## docs/83 - Remote Transport and Authentication.md §Client authentication probe.

const InterestRender = preload("res://mp_interest_render.gd")
const InterestCanvas = preload("res://mp_interest_canvas.gd")
const ContentMismatchScene = preload("res://content_mismatch_screen.tscn")

enum Phase {
	CONNECTING,
	HELLO_SENT,
	AUTH_HELLO_SENT,
	AUTH_JOIN_SENT,
	PING_SENT,
	TAX_SENT,
	TAX_REJECT_WAIT,
	ROAD_SENT,
	INTEREST_SENT,
	INTEREST_VIEW_WAIT,
	SOAK_HOLD,
	DISCONNECT_SENT,
	RECONNECT_CONNECTING,
	RESUME_WELCOME_WAIT,
	RESUME_SNAPSHOT_WAIT,
	RESUME_PING_WAIT,
	RESUME_DISCONNECT_WAIT,
	REVOKE_CONNECTING,
	REVOKE_WAIT,
}

const PROTOCOL_VERSION := 1
const MAX_FRAME_LEN := 1024 * 1024
const DEFAULT_HOST := "127.0.0.1"
const DEFAULT_PORT := 47015
const DEFAULT_NAME := "godot-client"
const DEFAULT_SERVER_NAME := "localhost"
const CONNECT_TIMEOUT_MS := 5000
const HANDSHAKE_TIMEOUT_MS := 10000
const STEP_TIMEOUT_MS := 5000
const PING_NONCE := 20261123
# Same 64-character placeholder hash the Rust loopback harness uses.
const CONTENT_HASH := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

var _peer: StreamPeerTCP
var _tls: StreamPeerTLS
var _tls_enabled := false
var _tls_ready := false
var _tls_handshakes := 0
var _ca_path := ""
var _server_name := DEFAULT_SERVER_NAME
var _phase: int = Phase.CONNECTING
var _rx := PackedByteArray()
var _deadline_ms := 0
var _finished := false

var _smoke := false
var _reconnect := false
var _host := DEFAULT_HOST
var _port := DEFAULT_PORT
var _player_name := DEFAULT_NAME
var _timeout_ms := STEP_TIMEOUT_MS

var _auth := false
var _auth_account := ""
var _auth_credential := ""

var _frames_sent := 0
var _frames_received := 0
var _ok_welcome := false
var _ok_ping := false
var _ok_snapshot := false
var _ok_reject := false
var _ok_road := false
var _soak := false
var _hold_seconds := 30.0
var _soak_start_ms := 0
var _soak_last_ping_ms := 0
var _soak_pings := 0
var _ok_interest := false
var _ok_resumed := false
var _ok_resume_snapshot := false
var _ok_resume_ping := false
var _ok_auth_required := false
var _ok_auth := false
var _ok_revoked := false
var _token_rotated := false
var _account_id := ""
var _player_id := -1
var _auth_first_token := ""
var _interest_roads := -1
var _interest_truncated := true
var _interest_render_checksum := ""
var _interest_rendered := -1
var _interest_cleared := false
var _session_id := ""
var _session_token := ""
var _last_tick := -1
var _last_population := -1
var _last_balance := 0
var _last_checksum := ""

var _status_label: Label
var _session_label: Label
var _tick_label: Label
var _population_label: Label
var _balance_label: Label
var _checksum_label: Label
var _frames_label: Label
var _interest_label: Label
var _interest_checksum_label: Label
var _interest_canvas
var _content_mismatch_screen

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_smoke = args.has("--smoke")
	_soak = args.has("--soak")
	if _soak:
		_smoke = true
		_hold_seconds = maxf(1.0, float(_arg(args, "--hold-seconds", "30")))
	_reconnect = args.has("--reconnect")
	_host = _arg(args, "--host", DEFAULT_HOST)
	_player_name = _arg(args, "--name", DEFAULT_NAME)
	_timeout_ms = _positive_int(_arg(args, "--timeout-ms", ""), STEP_TIMEOUT_MS)
	_tls_enabled = args.has("--tls")
	_ca_path = _arg(args, "--ca", "")
	_server_name = _arg(args, "--server-name", DEFAULT_SERVER_NAME)
	if args.has("--self-test"):
		_run_self_test()
		return
	_build_ui()

	var port_text := _arg(args, "--port", str(DEFAULT_PORT))
	if not port_text.is_valid_int():
		_fail("invalid_port")
		return
	_port = port_text.to_int()
	if _port < 1 or _port > 65535:
		_fail("port_out_of_range")
		return
	if _player_name.strip_edges().is_empty() or _player_name.length() > 32:
		_fail("invalid_player_name")
		return
	if not _parse_auth_flag(_arg(args, "--auth", "")):
		return
	if _tls_enabled and _ca_path.strip_edges().is_empty():
		# A pinned CA is the point of `--tls`: without one there is nothing to
		# trust, and the platform store would silently accept a public CA.
		_fail("tls_ca_missing")
		return
	if _tls_enabled and _server_name.strip_edges().is_empty():
		_fail("invalid_server_name")
		return

	_peer = StreamPeerTCP.new()
	var error := _peer.connect_to_host(_host, _port)
	if error != OK:
		_fail("connect_start_%s" % error_string(error))
		return
	_arm_deadline(CONNECT_TIMEOUT_MS)
	_set_status("Connecting to %s:%d..." % [_host, _port])

func _process(_delta: float) -> void:
	if _finished:
		return
	if Time.get_ticks_msec() > _deadline_ms:
		_fail("timeout_%s" % _phase_name())
		return
	if _peer == null:
		_fail("peer_missing")
		return

	# mbedTLS reports the peer close during `poll()` and can refuse to hand back
	# already-decrypted bytes afterwards, so read what an earlier poll buffered
	# before polling again (`mp_tls_client.gd` documents the same race). Plain
	# mode has no such race and keeps the single drain below.
	if _tls_enabled and _tls_ready:
		_drain()
		if _finished:
			return
	_poll_peer()
	if _tls_enabled and not _tls_ready:
		_poll_tls_handshake()
		return
	if (
		_phase == Phase.CONNECTING
		or _phase == Phase.RECONNECT_CONNECTING
		or _phase == Phase.REVOKE_CONNECTING
	):
		match _peer.get_status():
			StreamPeerTCP.STATUS_CONNECTED:
				_on_connected()
			StreamPeerTCP.STATUS_ERROR:
				_fail(
					"connect_failed"
					if _phase == Phase.CONNECTING
					else ("reconnect_failed" if _phase == Phase.RECONNECT_CONNECTING else "revoke_failed")
				)
			StreamPeerTCP.STATUS_NONE:
				_fail(
					"connect_lost"
					if _phase == Phase.CONNECTING
					else ("reconnect_lost" if _phase == Phase.RECONNECT_CONNECTING else "revoke_lost")
				)
		return

	_drain()
	if _finished:
		return
	if _phase == Phase.SOAK_HOLD:
		_soak_tick()
		return
	if _phase == Phase.RECONNECT_CONNECTING or _phase == Phase.REVOKE_CONNECTING:
		# A goodbye in reconnect mode already replaced the peer; the next
		# poll connects the new socket.
		return
	if not _stream_connected():
		# Read the goodbye or final reject before treating FIN as a failure.
		_drain()
		if _finished:
			return
		if _can_tolerate_lost_goodbye():
			# mbedTLS consumed the server's `goodbye` behind `close_notify` (the
			# same close path `mp_tls_client.gd` documents). In this phase every
			# other response already arrived, so the exchange is complete.
			_on_goodbye()
			return
		_fail("connection_lost_%s" % _phase_name())

## Poll whichever stream owns the connection. The raw socket is always polled;
## the TLS peer is polled only after its handshake completes.
func _poll_peer() -> void:
	if _peer != null:
		_peer.poll()
	if _tls != null and _tls_ready:
		_tls.poll()

## True when the application stream is usable. Plain mode keeps the exact
## `StreamPeerTCP` check it always had; TLS requires the completed handshake.
func _stream_connected() -> bool:
	if _tls_enabled:
		return _tls != null and _tls.get_status() == StreamPeerTLS.STATUS_CONNECTED
	return _peer != null and _peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

## The stream application frames are read from and written to.
func _stream_peer() -> StreamPeer:
	if _tls_enabled and _tls_ready:
		return _tls
	return _peer

## Advance the TLS client handshake after the raw TCP socket connects. The
## phase machine stays in the connect phase until the encrypted stream is ready,
## so `_on_connected` still owns hello, resume, and revoke.
func _poll_tls_handshake() -> void:
	var first := _phase == Phase.CONNECTING
	var second := _phase == Phase.RECONNECT_CONNECTING
	if _tls == null:
		match _peer.get_status():
			StreamPeerTCP.STATUS_CONNECTED:
				_start_tls()
			StreamPeerTCP.STATUS_ERROR:
				_fail("connect_failed" if first else ("reconnect_failed" if second else "revoke_failed"))
			StreamPeerTCP.STATUS_NONE:
				_fail("connect_lost" if first else ("reconnect_lost" if second else "revoke_lost"))
		return
	_tls.poll()
	match _tls.get_status():
		StreamPeerTLS.STATUS_CONNECTED:
			_tls_ready = true
			_tls_handshakes += 1
			_on_connected()
		StreamPeerTLS.STATUS_ERROR:
			_fail("tls_handshake_failed")
		StreamPeerTLS.STATUS_DISCONNECTED:
			_fail("tls_handshake_closed")

## Start the client handshake with the certificate from `--ca` as the only trust
## anchor. `TLSOptions.client(cert, name)` also checks the certificate name, so
## a different self-signed key fails even with a matching subject/SAN.
func _start_tls() -> void:
	var certificate := X509Certificate.new()
	var load_error := certificate.load(_ca_path)
	if load_error != OK:
		_fail("tls_ca_load_%s" % error_string(load_error))
		return
	_tls = StreamPeerTLS.new()
	var error := _tls.connect_to_stream(
		_peer, _server_name, TLSOptions.client(certificate, _server_name)
	)
	if error != OK:
		_fail("tls_start_%s" % error_string(error))
		return
	_arm_deadline(HANDSHAKE_TIMEOUT_MS)

## Close whichever transports exist. Plain mode is the original
## `disconnect_from_host()`; TLS also closes the encrypted stream first.
func _close_stream() -> void:
	if _tls != null:
		_tls.disconnect_from_stream()
	_tls = null
	_tls_ready = false
	if _peer != null:
		_peer.disconnect_from_host()

## True when the only frame still outstanding is the server's `goodbye`, so a
## TLS close that ate it does not look like a dropped exchange. Plain mode never
## qualifies: its close path delivers the farewell or fails the probe.
func _can_tolerate_lost_goodbye() -> bool:
	if not _tls_enabled or _tls == null:
		return false
	if _phase == Phase.RESUME_DISCONNECT_WAIT:
		# The resumed pong already arrived; only `goodbye` is outstanding.
		return _ok_resume_ping
	if _phase == Phase.DISCONNECT_SENT:
		# Reconnect: the road snapshot arrived. Probe: the interest view did.
		return _ok_road if _reconnect else _ok_interest
	return false

func _on_connected() -> void:
	if _phase == Phase.REVOKE_CONNECTING:
		_set_status("Replaying the first token to confirm the family is revoked.")
		if not _send({
			"type": "resume",
			"session_id": _auth_first_token,
			"last_tick": _last_tick,
		}):
			return
		_phase = Phase.REVOKE_WAIT
		_arm_deadline(_timeout_ms)
		return
	if _phase == Phase.RECONNECT_CONNECTING:
		_set_status("Reconnected; sending resume for tick %d." % _last_tick)
		if not _send({
			"type": "resume",
			"session_id": _session_token,
			"last_tick": _last_tick,
		}):
			return
		_phase = Phase.RESUME_WELCOME_WAIT
		_arm_deadline(_timeout_ms)
		return
	if _auth:
		# Confirm the server refuses anonymous identity before presenting the
		# credential. The reject is expected and leaves the connection open.
		_set_status("Connected; sending hello to confirm auth is required.")
		if not _send({
			"type": "hello",
			"protocol_version": PROTOCOL_VERSION,
			"content_hash": CONTENT_HASH,
			"player_name": _player_name,
		}):
			return
		_phase = Phase.AUTH_HELLO_SENT
		_arm_deadline(_timeout_ms)
		return
	_set_status("Connected; sending hello.")
	if not _send({
		"type": "hello",
		"protocol_version": PROTOCOL_VERSION,
		"content_hash": CONTENT_HASH,
		"player_name": _player_name,
	}):
		return
	_phase = Phase.HELLO_SENT
	_arm_deadline(_timeout_ms)

func _drain() -> void:
	var stream := _stream_peer()
	if stream == null:
		return
	if _tls_enabled and not _stream_connected():
		# mbedTLS refuses a read once the peer close is observed, and probing it
		# only logs engine errors. The pre-poll drain above is what recovers the
		# final frame; a genuinely lost `goodbye` is handled by the narrow
		# `_can_tolerate_lost_goodbye()` fallback. Plain mode never enters here.
		return
	else:
		var available := stream.get_available_bytes()
		if available > 0:
			var result := stream.get_partial_data(available)
			if result[0] != OK:
				_fail("recv_%s" % error_string(result[0]))
				return
			_rx.append_array(result[1])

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
	var tag := str(message.get("type", ""))
	match tag:
		"welcome":
			_on_welcome(message)
		"auth_joined":
			_on_auth_joined(message)
		"pong":
			_on_pong(message)
		"snapshot":
			_on_snapshot(message)
		"interest_view":
			_on_interest_view(message)
		"reject":
			_on_reject(message)
		"goodbye":
			_on_goodbye()
		_:
			_fail("unexpected_message_%s" % (tag if tag != "" else "missing_type"))

func _on_welcome(message: Dictionary) -> void:
	if _phase == Phase.RESUME_WELCOME_WAIT:
		_on_resume_welcome(message)
		return
	if _phase != Phase.HELLO_SENT:
		_fail("welcome_in_%s" % _phase_name())
		return
	var protocol_version := int(message.get("protocol_version", -1))
	if protocol_version != PROTOCOL_VERSION:
		_fail("protocol_version_%d" % protocol_version)
		return
	_session_id = str(message.get("session_id", ""))
	if _session_id.is_empty():
		_fail("welcome_session")
		return
	_session_token = str(message.get("session_token", ""))
	if _reconnect and _session_token.is_empty():
		_fail("welcome_session_token")
		return
	if bool(message.get("resumed", false)):
		_fail("unexpected_resumed_welcome")
		return
	_ok_welcome = true
	_set_status("Welcome %s; pinging." % _session_id)
	_refresh_ui()
	if not _send({"type": "ping", "nonce": PING_NONCE}):
		return
	_phase = Phase.PING_SENT
	_arm_deadline(_timeout_ms)

func _on_resume_welcome(message: Dictionary) -> void:
	if not bool(message.get("resumed", false)):
		_fail("resume_not_resumed")
		return
	var protocol_version := int(message.get("protocol_version", -1))
	if protocol_version != PROTOCOL_VERSION:
		_fail("resume_protocol_version_%d" % protocol_version)
		return
	var resumed_session_id := str(message.get("session_id", ""))
	if _auth:
		if resumed_session_id.is_empty():
			_fail("resume_session_id")
			return
		_session_id = resumed_session_id
	elif resumed_session_id != _session_id:
		_fail("resume_session_id")
		return
	var resumed_token := str(message.get("session_token", ""))
	if _auth:
		if resumed_token.is_empty() or resumed_token == _session_token:
			_fail("resume_token_not_rotated")
			return
		_token_rotated = true
		_session_token = resumed_token
	elif resumed_token != _session_token:
		_fail("resume_session_token")
		return
	var tick := int(message.get("tick", -1))
	if tick < _last_tick:
		_fail("resume_welcome_tick_%d" % tick)
		return
	_ok_resumed = true
	_set_status("Resumed at tick %d; awaiting the snapshot." % tick)
	_refresh_ui()
	_phase = Phase.RESUME_SNAPSHOT_WAIT
	_arm_deadline(_timeout_ms)

func _on_auth_joined(message: Dictionary) -> void:
	if _phase != Phase.AUTH_JOIN_SENT:
		_fail("auth_joined_in_%s" % _phase_name())
		return
	_account_id = str(message.get("account_id", ""))
	_player_id = int(message.get("player_id", -1))
	var token := str(message.get("session_token", ""))
	var expires_at := int(message.get("expires_at", 0))
	var now := int(Time.get_unix_time_from_system())
	if (
		not _account_id.begins_with("local:")
		or _player_id < 1
		or token.is_empty()
		or expires_at <= now
	):
		_fail("auth_joined_fields")
		return
	_auth_first_token = token
	_session_token = token
	_ok_auth = true
	_ok_welcome = true
	_set_status("Authenticated; pinging.")
	_refresh_ui()
	if not _send({"type": "ping", "nonce": PING_NONCE}):
		return
	_phase = Phase.PING_SENT
	_arm_deadline(_timeout_ms)

func _parse_auth_flag(value: String) -> bool:
	if value.is_empty():
		return true
	var split := value.split(":", true, 1)
	if split.size() != 2:
		_fail("auth_flag_format")
		return false
	_auth_account = split[0]
	_auth_credential = split[1]
	if _auth_account.strip_edges().is_empty() or _auth_credential.is_empty():
		_fail("auth_flag_empty")
		return false
	_auth = true
	return true

func _on_pong(message: Dictionary) -> void:
	if _phase == Phase.SOAK_HOLD:
		if int(message.get("nonce", -1)) != PING_NONCE:
			_fail("soak_pong_nonce")
			return
		_ok_ping = true
		return
	if _phase == Phase.RESUME_PING_WAIT:
		if int(message.get("nonce", -1)) != PING_NONCE:
			_fail("resume_pong_nonce")
			return
		_ok_resume_ping = true
		_set_status("Resumed pong; disconnecting.")
		_refresh_ui()
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.RESUME_DISCONNECT_WAIT
		_arm_deadline(_timeout_ms)
		return
	if _phase != Phase.PING_SENT:
		_fail("pong_in_%s" % _phase_name())
		return
	if int(message.get("nonce", -1)) != PING_NONCE:
		_fail("pong_nonce")
		return
	_ok_ping = true
	_set_status("Pong; setting tax." if not _reconnect else "Pong; placing a road.")
	_refresh_ui()
	if _reconnect:
		if not _send({"type": "place_road", "start": [0, 0], "end": [8, 0]}):
			return
		_phase = Phase.ROAD_SENT
		_arm_deadline(_timeout_ms)
		return
	if not _send({"type": "set_tax", "resident_rate": 10, "business_rate": 15}):
		return
	_phase = Phase.TAX_SENT
	_arm_deadline(_timeout_ms)

func _on_snapshot(message: Dictionary) -> void:
	var tick := int(message.get("tick", -1))
	var population := int(message.get("population", -1))
	var balance := int(message.get("balance", 0))
	var checksum := str(message.get("checksum", ""))
	if tick < 1 or population < 1 or not _is_hex16(checksum):
		_fail("snapshot_fields")
		return

	if _phase == Phase.RESUME_SNAPSHOT_WAIT:
		# `resume` must answer with a snapshot at or past the tick the client
		# last saw; it may not rewind the world.
		if tick < _last_tick:
			_fail("resume_snapshot_tick_%d" % tick)
			return
		_ok_resume_snapshot = true
		_last_tick = tick
		_last_population = population
		_last_balance = balance
		_last_checksum = checksum
		_set_status("Resumed snapshot at tick %d; pinging." % tick)
		_refresh_ui()
		if not _send({"type": "ping", "nonce": PING_NONCE}):
			return
		_phase = Phase.RESUME_PING_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.TAX_SENT:
		_ok_snapshot = true
		_last_tick = tick
		_last_population = population
		_last_balance = balance
		_last_checksum = checksum
		_set_status("Snapshot received; sending invalid tax.")
		_refresh_ui()
		# Deliberately invalid: 101 percent exceeds the v0 0-100 range.
		if not _send({"type": "set_tax", "resident_rate": 101, "business_rate": 10}):
			return
		_phase = Phase.TAX_REJECT_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.ROAD_SENT:
		if tick <= _last_tick:
			_fail("road_tick_did_not_advance")
			return
		_ok_road = true
		_last_tick = tick
		_last_population = population
		_last_balance = balance
		_last_checksum = checksum
		if _reconnect:
			# The first connection establishes the token and tick. Close it
			# cleanly so the server opens the resume window, then reconnect.
			_set_status("Road accepted; disconnecting to resume the session.")
			_refresh_ui()
			if not _send({"type": "disconnect"}):
				return
			_phase = Phase.DISCONNECT_SENT
			_arm_deadline(_timeout_ms)
			return
		_set_status("Road accepted; requesting the interest view.")
		_refresh_ui()
		if not _send({"type": "set_interest", "center_x": 0.0, "center_z": 0.0, "radius_m": 16.0}):
			return
		_phase = Phase.INTEREST_SENT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.INTEREST_SENT:
		# set_interest is view-only: the snapshot must not advance the tick or
		# move the checksum, and it carries the accepted viewport.
		if tick != _last_tick:
			_fail("interest_tick_changed")
			return
		if checksum != _last_checksum:
			_fail("interest_checksum_changed")
			return
		if int(message.get("visible_roads", -1)) != 1:
			_fail("interest_visible_roads")
			return
		if not _is_pair(message.get("interest_center", null), 0, 0):
			_fail("interest_center")
			return
		if absf(float(message.get("interest_radius_m", -1.0)) - 16.0) > 0.001:
			_fail("interest_radius")
			return
		_phase = Phase.INTEREST_VIEW_WAIT
		_set_status("Interest snapshot received; awaiting the road view.")
		_arm_deadline(_timeout_ms)
		return

	_fail("snapshot_in_%s" % _phase_name())

func _on_interest_view(message: Dictionary) -> void:
	if _phase != Phase.INTEREST_VIEW_WAIT:
		_fail("interest_view_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	var radius_m := float(message.get("radius_m", -1.0))
	var truncated := bool(message.get("truncated", true))
	var roads: Variant = message.get("roads", null)
	if tick != _last_tick:
		_fail("interest_view_tick")
		return
	if not _is_pair(message.get("center", null), 0, 0):
		_fail("interest_view_center")
		return
	if absf(radius_m - 16.0) > 0.001:
		_fail("interest_view_radius")
		return
	if typeof(roads) != TYPE_ARRAY:
		_fail("interest_view_roads")
		return
	if roads.size() != 1:
		_fail("interest_view_road_count_%d" % roads.size())
		return
	var road: Variant = roads[0]
	if typeof(road) != TYPE_DICTIONARY:
		_fail("interest_view_road")
		return
	if int(road.get("id", -1)) != 1:
		_fail("interest_view_road_id")
		return
	if not _is_pair(road.get("start", null), 0, 0):
		_fail("interest_view_road_start")
		return
	if not _is_pair(road.get("end", null), 8, 0):
		_fail("interest_view_road_end")
		return
	if int(road.get("width_m", -1)) != 6:
		_fail("interest_view_road_width")
		return
	if truncated:
		_fail("interest_view_truncated")
		return
	if _interest_canvas == null:
		_fail("interest_canvas_missing")
		return
	var view_center: Variant = message.get("center", null)
	var parsed_roads: int = _interest_canvas.set_view(
		Vector2(float(view_center[0]), float(view_center[1])), radius_m, roads, truncated
	)
	if parsed_roads != roads.size():
		_fail("interest_render_parse_%d" % parsed_roads)
		return
	var rendered: int = _interest_canvas.line_count()
	if rendered != roads.size():
		_fail("interest_render_lines_%d" % rendered)
		return
	_interest_render_checksum = _interest_canvas.road_checksum()
	if not _is_hex16(_interest_render_checksum):
		_fail("interest_render_checksum")
		return
	_ok_interest = true
	_interest_roads = roads.size()
	_interest_truncated = truncated
	_interest_rendered = rendered
	_set_status("Interest view received; disconnecting.")
	_refresh_ui()
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

func _on_reject(message: Dictionary) -> void:
	var code := str(message.get("code", ""))
	if code == "content_hash.mismatch":
		_show_content_mismatch(message)
		return
	if _phase == Phase.AUTH_HELLO_SENT:
		if code != "auth.required":
			_fail("auth_hello_code=%s" % (code if code != "" else "missing"))
			return
		_ok_auth_required = true
		_set_status("Hello rejected as expected; joining with an account.")
		_refresh_ui()
		if not _send({
			"type": "auth_join",
			"account": _auth_account,
			"credential": _auth_credential,
		}):
			return
		_phase = Phase.AUTH_JOIN_SENT
		_arm_deadline(_timeout_ms)
		return
	if _phase == Phase.REVOKE_WAIT:
		if code != "resume.revoked":
			_fail("revoke_code=%s" % (code if code != "" else "missing"))
			return
		_finish_auth_ok()
		return
	if _phase != Phase.TAX_REJECT_WAIT:
		_fail("reject_%s_code=%s" % [_phase_name(), code if code != "" else "missing"])
		return
	if code != "tax.rate_out_of_range":
		_fail("reject_code_%s" % (code if code != "" else "missing"))
		return
	_ok_reject = true
	if _soak:
		_set_status("Rejected tax as expected; holding the soak connection.")
		_phase = Phase.SOAK_HOLD
		_soak_start_ms = Time.get_ticks_msec()
		_soak_last_ping_ms = _soak_start_ms
		_arm_deadline(int((_hold_seconds + 30.0) * 1000.0))
		return
	_set_status("Rejected tax as expected; placing a road.")
	_refresh_ui()
	if not _send({"type": "place_road", "start": [0, 0], "end": [8, 0]}):
		return
	_phase = Phase.ROAD_SENT
	_arm_deadline(_timeout_ms)

## The server refused `hello` because the content registries differ. Show the
## dedicated screen and stop: no welcome, session, world state, or fallback hash.
## Unlike `_fail`, this does not write the generic protocol status line.
func _show_content_mismatch(message: Dictionary) -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	if _content_mismatch_screen == null:
		_content_mismatch_screen = ContentMismatchScene.instantiate()
		_content_mismatch_screen.name = "ContentMismatch"
		add_child(_content_mismatch_screen)
	_content_mismatch_screen.set_failure(
		"content_hash.mismatch", str(message.get("message", "")), CONTENT_HASH
	)
	if _peer != null:
		_close_stream()
	print(
		(
			"MP_CLIENT status=fail %s error=content_hash.mismatch content_hash=%s"
			+ " frames_sent=%d frames_received=%d"
		)
		% [_flags_text(), CONTENT_HASH, _frames_sent, _frames_received]
	)
	if _smoke:
		get_tree().quit(1)

func _on_goodbye() -> void:
	if _phase == Phase.RESUME_DISCONNECT_WAIT:
		if _auth:
			_finish_reconnect_marker()
			_start_revoke()
			return
		_finish_reconnect_ok()
		return
	if _phase != Phase.DISCONNECT_SENT:
		_fail("goodbye_in_%s" % _phase_name())
		return
	if _reconnect:
		_start_reconnect()
		return
	_finish_ok()

func _start_reconnect() -> void:
	if _session_token.is_empty() or _last_tick < 0:
		_fail("reconnect_state_missing")
		return
	if _peer != null:
		_close_stream()
	_peer = StreamPeerTCP.new()
	_rx = PackedByteArray()
	var error := _peer.connect_to_host(_host, _port)
	if error != OK:
		_fail("reconnect_start_%s" % error_string(error))
		return
	_phase = Phase.RECONNECT_CONNECTING
	_arm_deadline(CONNECT_TIMEOUT_MS)
	_set_status("Reconnecting to %s:%d for tick %d..." % [_host, _port, _last_tick])

func _finish_reconnect_ok() -> void:
	if _finished:
		return
	if not _reconnect_complete():
		return
	_finished = true
	set_process(false)
	_set_status("Session resumed and closed.")
	_refresh_ui()
	_print_reconnect_marker()
	if _smoke:
		get_tree().quit(0)

func _reconnect_complete() -> bool:
	if (
		_ok_welcome
		and _ok_ping
		and _ok_road
		and _ok_resumed
		and _ok_resume_snapshot
		and _ok_resume_ping
	):
		return true
	_fail("reconnect_incomplete")
	return false

func _finish_reconnect_marker() -> void:
	if _finished:
		return
	if not _reconnect_complete():
		return
	_set_status("Session resumed; checking that the first token is revoked.")
	_refresh_ui()
	_print_reconnect_marker()

func _print_reconnect_marker() -> void:
	var frames := _frames_sent + _frames_received
	var token_text := "redacted" if _auth else _session_token
	print(
		(
			"MP_CLIENT_RECONNECT status=ok resumed=true"
			+ " token=%s session=%s tick=%d snapshot_checksum=%s"
			+ " frames_sent=%d frames_received=%d frames=%d"
		)
		% [
			token_text,
			_session_id,
			_last_tick,
			_last_checksum,
			_frames_sent,
			_frames_received,
			frames,
		]
	)

func _start_revoke() -> void:
	if _auth_first_token.is_empty():
		_fail("revoke_token_missing")
		return
	if _peer != null:
		_close_stream()
	_peer = StreamPeerTCP.new()
	_rx = PackedByteArray()
	var error := _peer.connect_to_host(_host, _port)
	if error != OK:
		_fail("revoke_start_%s" % error_string(error))
		return
	_phase = Phase.REVOKE_CONNECTING
	_arm_deadline(CONNECT_TIMEOUT_MS)

func _finish_auth_ok() -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	_set_status("First token rejected as revoked.")
	_refresh_ui()
	if _peer != null:
		_close_stream()
	print(
		(
			"MP_CLIENT_AUTH status=ok account_id=%s player_id=%d"
			+ " token_rotated=%s auth_required=%s old_token=revoked"
			+ " frames_sent=%d frames_received=%d"
		)
		% [
			_account_id,
			_player_id,
			str(_token_rotated),
			str(_ok_auth_required),
			_frames_sent,
			_frames_received,
		]
	)
	if _tls_enabled:
		print(
			(
				"MP_CLIENT_TLS_AUTH status=ok handshake=ok account_id=%s player_id=%d"
				+ " token_rotated=%s old_token=revoked"
				+ " frames_sent=%d frames_received=%d"
			)
			% [
				_account_id,
				_player_id,
				str(_token_rotated),
				_frames_sent,
				_frames_received,
			]
		)
	if _smoke:
		get_tree().quit(0)

func _send(message: Dictionary) -> bool:
	var stream := _stream_peer()
	if stream == null or not _stream_connected():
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
	var error := stream.put_data(frame)
	if error != OK:
		_fail("send_%s" % error_string(error))
		return false
	_frames_sent += 1
	return true

func _finish_ok() -> void:
	if _finished:
		return
	if _interest_canvas == null:
		_fail("interest_canvas_missing")
		return
	var rendered: int = _interest_canvas.line_count()
	_interest_canvas.clear_view()
	var cleared: bool = _interest_canvas.line_count() == 0 and not _interest_canvas.has_view
	if rendered != _interest_roads or _interest_render_checksum.is_empty() or not cleared:
		_fail("interest_render_teardown")
		return
	_interest_rendered = rendered
	_interest_cleared = cleared
	_finished = true
	set_process(false)
	_set_status("Protocol v0 exchange complete.")
	_refresh_ui()
	if _peer != null:
		_close_stream()
	print(
		(
			"MP_CLIENT status=ok welcome=ok ping=ok snapshot=ok reject=ok road=ok interest=ok"
			+ " roads=%d truncated=%s"
			+ " interest_render=ok roads=%d checksum=%s rendered=%d cleared=%s"
			+ " tick=%d population=%d balance=%d snapshot_checksum=%s session=%s"
			+ " frames_sent=%d frames_received=%d"
		)
		% [
			_interest_roads,
			str(_interest_truncated),
			_interest_rendered,
			_interest_render_checksum,
			_interest_rendered,
			str(_interest_cleared),
			_last_tick,
			_last_population,
			_last_balance,
			_last_checksum,
			_session_id,
			_frames_sent,
			_frames_received,
		]
	)
	if _smoke:
		get_tree().quit(0)

func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	if _interest_canvas != null:
		_interest_canvas.clear_view()
	_set_status("Protocol v0 failed: " + reason)
	_refresh_ui()
	if _peer != null:
		_close_stream()
	print(
		"MP_CLIENT status=fail %s error=%s frames_sent=%d frames_received=%d"
		% [_flags_text(), reason, _frames_sent, _frames_received]
	)
	if _smoke:
		get_tree().quit(1)

func _flags_text() -> String:
	var text := "welcome=%s ping=%s snapshot=%s reject=%s road=%s interest=%s" % [
		_ok_text(_ok_welcome),
		_ok_text(_ok_ping),
		_ok_text(_ok_snapshot),
		_ok_text(_ok_reject),
		_ok_text(_ok_road),
		_ok_text(_ok_interest),
	]
	if _reconnect:
		text += " resumed=%s resume_snapshot=%s resume_ping=%s" % [
			_ok_text(_ok_resumed),
			_ok_text(_ok_resume_snapshot),
			_ok_text(_ok_resume_ping),
		]
	return text

func _ok_text(ok: bool) -> String:
	return "ok" if ok else "pending"

func _soak_tick() -> void:
	var now := Time.get_ticks_msec()
	if now - _soak_last_ping_ms >= 1000:
		_soak_last_ping_ms = now
		_soak_pings += 1
		if not _send({"type": "ping", "nonce": PING_NONCE}):
			return
	if float(now - _soak_start_ms) / 1000.0 >= _hold_seconds:
		print("MP_CLIENT_SOAK status=ok pings=%d tick=%d checksum=%s session=%s" % [
			_soak_pings, _last_tick, str(_last_checksum), _session_id])
		get_tree().quit(0)


func _phase_name() -> String:
	if _tls_enabled and not _tls_ready and (
		_phase == Phase.CONNECTING
		or _phase == Phase.RECONNECT_CONNECTING
		or _phase == Phase.REVOKE_CONNECTING
	):
		return "tls_handshake"
	match _phase:
		Phase.CONNECTING:
			return "connecting"
		Phase.HELLO_SENT:
			return "hello_sent"
		Phase.AUTH_HELLO_SENT:
			return "auth_hello_sent"
		Phase.AUTH_JOIN_SENT:
			return "auth_join_sent"
		Phase.PING_SENT:
			return "ping_sent"
		Phase.TAX_SENT:
			return "tax_sent"
		Phase.TAX_REJECT_WAIT:
			return "tax_reject_wait"
		Phase.ROAD_SENT:
			return "road_sent"
		Phase.INTEREST_SENT:
			return "interest_sent"
		Phase.SOAK_HOLD:
			return "soak_hold"
		Phase.INTEREST_VIEW_WAIT:
			return "interest_view_wait"
		Phase.DISCONNECT_SENT:
			return "disconnect_sent"
		Phase.RECONNECT_CONNECTING:
			return "reconnect_connecting"
		Phase.RESUME_WELCOME_WAIT:
			return "resume_welcome_wait"
		Phase.RESUME_SNAPSHOT_WAIT:
			return "resume_snapshot_wait"
		Phase.RESUME_PING_WAIT:
			return "resume_ping_wait"
		Phase.RESUME_DISCONNECT_WAIT:
			return "resume_disconnect_wait"
		Phase.REVOKE_CONNECTING:
			return "revoke_connecting"
		Phase.REVOKE_WAIT:
			return "revoke_wait"
		_:
			return "unknown"

func _arm_deadline(duration_ms: int) -> void:
	_deadline_ms = Time.get_ticks_msec() + duration_ms

func _is_pair(value: Variant, x: int, z: int) -> bool:
	if typeof(value) != TYPE_ARRAY:
		return false
	if value.size() != 2:
		return false
	return int(value[0]) == x and int(value[1]) == z

func _is_hex16(value: String) -> bool:
	if value.length() != 16:
		return false
	for index in range(value.length()):
		var character := value[index]
		if not (
			(character >= "0" and character <= "9")
			or (character >= "a" and character <= "f")
		):
			return false
	return true

func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	var index := args.find(name)
	if index >= 0 and index + 1 < args.size():
		return args[index + 1]
	return fallback

func _positive_int(value: String, fallback: int) -> int:
	if not value.is_valid_int():
		return fallback
	var number := value.to_int()
	return number if number > 0 else fallback

## Headless pure-helper assertions. No display, server, or scene layout needed.
func _run_self_test() -> void:
	_finished = true
	set_process(false)
	var failures: Array[String] = []
	var cases := 0

	var raw: Array = []
	for index in range(InterestRender.MAX_ROADS + 6):
		raw.append({"id": index + 1, "start": [0, 0], "end": [8, 0], "width_m": 6})
	cases += 1
	var bounded: Array = InterestRender.parse_roads(raw)
	if bounded.size() != InterestRender.MAX_ROADS:
		failures.append("bounded=%d" % bounded.size())

	var mixed: Array = [
		{"id": 2, "start": [8, 0], "end": [16, 0], "width_m": 6},
		{"id": 1, "start": [0, 0], "end": [8, 0], "width_m": 6},
		{"id": 3, "start": "bad", "end": [0, 0], "width_m": 6},
		{"id": 4, "start": [0, 0], "end": [1, 0], "width_m": "wide"},
		"junk",
	]
	cases += 1
	var parsed: Array = InterestRender.parse_roads(mixed)
	if parsed.size() != 3:
		failures.append("parse=%d" % parsed.size())
	elif int(parsed[0]["id"]) != 1 or int(parsed[1]["id"]) != 2 or int(parsed[2]["id"]) != 4:
		failures.append("order")
	elif float(parsed[2]["width_m"]) != InterestRender.DEFAULT_WIDTH_M:
		failures.append("width_default")

	var sample: Array = [
		{
			"id": 1,
			"start": Vector2(0, 0),
			"end": Vector2(8, 0),
			"width_m": 6.0,
		}
	]
	cases += 1
	var checksum_a := InterestRender.checksum(sample)
	var checksum_b := InterestRender.checksum(sample.duplicate(true))
	if not _is_hex16(checksum_a):
		failures.append("checksum_format")
	elif checksum_a != checksum_b:
		failures.append("checksum_unstable")
	var changed: Array = sample.duplicate(true)
	changed[0]["end"] = Vector2(9, 0)
	if InterestRender.checksum(changed) == checksum_a:
		failures.append("checksum_sensitive")

	cases += 1
	var panel := Vector2(100, 100)
	var center_px := InterestRender.project_point(Vector2.ZERO, Vector2.ZERO, 16.0, panel, 10.0)
	if center_px.distance_to(Vector2(50, 50)) > 0.001:
		failures.append("project_center=%.3f,%.3f" % [center_px.x, center_px.y])
	var edge_px := InterestRender.project_point(Vector2(16, 0), Vector2.ZERO, 16.0, panel, 10.0)
	if absf(edge_px.x - 90.0) > 0.001 or absf(edge_px.y - 50.0) > 0.001:
		failures.append("project_edge=%.3f,%.3f" % [edge_px.x, edge_px.y])

	cases += 1
	var segments := InterestRender.segments(sample, Vector2.ZERO, 16.0, panel, 10.0)
	if segments.size() != 1:
		failures.append("segments=%d" % segments.size())
	elif float(segments[0]["width_px"]) < InterestRender.MIN_LINE_WIDTH_PX:
		failures.append("segment_width")

	if failures.is_empty():
		print(
			"MP_INTEREST_HELPER status=ok cases=%d bounded=%d checksum=%s"
			% [cases, bounded.size(), checksum_a]
		)
		get_tree().quit(0)
		return
	print(
		"MP_INTEREST_HELPER status=fail cases=%d error=%s"
		% [cases, ",".join(failures)]
	)
	get_tree().quit(1)

func _build_ui() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var background := ColorRect.new()
	background.color = Color(0.055, 0.065, 0.08)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 36)
	margin.add_theme_constant_override("margin_top", 28)
	margin.add_theme_constant_override("margin_right", 36)
	margin.add_theme_constant_override("margin_bottom", 28)
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	var title := Label.new()
	title.text = "Multiplayer protocol v0"
	title.add_theme_font_size_override("font_size", 32)
	root.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "Loopback TCP, length-prefixed JSON. Protocol probe with a bounded flat viewport preview; no world renderer, auth, roles, entity streaming, or deltas."
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.add_theme_color_override("font_color", Color(0.70, 0.75, 0.82))
	subtitle.add_theme_font_size_override("font_size", 15)
	root.add_child(subtitle)

	_status_label = _add_row(root, "Status", "Connecting...")
	_session_label = _add_row(root, "Session", "-")
	_tick_label = _add_row(root, "Tick", "-")
	_population_label = _add_row(root, "Population", "-")
	_balance_label = _add_row(root, "Balance", "-")
	_checksum_label = _add_row(root, "Checksum", "-")
	_frames_label = _add_row(root, "Frames", "0 sent / 0 received")
	_interest_label = _add_row(root, "Interest view", "roads=0 truncated=false")
	_interest_checksum_label = _add_row(root, "Interest checksum", "-")

	_interest_canvas = InterestCanvas.new()
	_interest_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(_interest_canvas)

	# Fail-closed overlay: hidden until `_on_reject` sees `content_hash.mismatch`.
	_content_mismatch_screen = ContentMismatchScene.instantiate()
	_content_mismatch_screen.name = "ContentMismatch"
	_content_mismatch_screen.visible = false
	# A child scene must not run its own --smoke path when the parent probe is
	# the one under test; it only builds the UI and waits for set_failure().
	_content_mismatch_screen.configure(true)
	add_child(_content_mismatch_screen)

func _add_row(parent: VBoxContainer, key: String, value: String) -> Label:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	parent.add_child(row)

	var key_label := Label.new()
	key_label.text = key
	key_label.custom_minimum_size = Vector2(140.0, 0.0)
	key_label.add_theme_color_override("font_color", Color(0.66, 0.71, 0.78))
	key_label.add_theme_font_size_override("font_size", 16)
	row.add_child(key_label)

	var value_label := Label.new()
	value_label.text = value
	value_label.add_theme_font_size_override("font_size", 16)
	row.add_child(value_label)
	return value_label

func _set_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text

func _refresh_ui() -> void:
	if _session_label == null:
		return
	_session_label.text = _session_id if not _session_id.is_empty() else "-"
	_tick_label.text = str(_last_tick) if _last_tick >= 0 else "-"
	_population_label.text = str(_last_population) if _last_population >= 0 else "-"
	_balance_label.text = str(_last_balance) if _last_tick >= 0 else "-"
	_checksum_label.text = _last_checksum if not _last_checksum.is_empty() else "-"
	_frames_label.text = "%d sent / %d received" % [_frames_sent, _frames_received]
	if _interest_canvas != null:
		_interest_label.text = _interest_canvas.summary()
		_interest_checksum_label.text = (
			_interest_canvas.road_checksum()
			if _interest_canvas.has_view
			else (_interest_render_checksum if not _interest_render_checksum.is_empty() else "-")
		)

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
