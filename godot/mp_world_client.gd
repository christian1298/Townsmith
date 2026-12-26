extends Node3D

## Debug 3D multiplayer world client.
##
## This is the first client render integration for the live protocol v0 path:
## it connects to a loopback `townsmith-server`, sends `hello` and a
## deterministic `set_interest`, then draws the server's bounded `interest_view`
## road and building records in 3D world space (1 unit = 1 m). It is a debug
## client, not gameplay networking: there is no prediction, interpolation,
## terrain/chunk/entity/agent streaming, delta snapshot, or production camera.
##
## Flow:
##   hello -> welcome
##   six deterministic place_road commands -> six snapshots (server-authoritative)
##   set_interest {center 0,0 radius 96 m} -> snapshot + interest_view
##   build the 3D scene from the received view
##   --smoke only: set_interest {center 32,32 radius 16 m} -> snapshot +
##     interest_view with zero roads/buildings, proving the render clears
##   optional --place-hash: place_blueprint {blueprint_hash, x, z, rotation} ->
##     place_blueprint_result; render the authoritative placement box
##   optional --move-id/--move-x/--move-z [--move-rotation]: after the placement
##     (or the zero-view probe when no --place-hash is set), move_building ->
##     move_building_result or reject; refresh set_interest and re-render the
##     authoritative placement box, or record the refusal code
##   disconnect -> goodbye
##
## The scene draws a ground plane, a world-aligned grid with world axes, the
## interest ring, one flat box per road, and one box per bounded building
## record. Roads are 6 m wide and 0.24 m thick at their centreline; building
## boxes use the server's `radius_m` render hint as a footprint diameter (not an
## authoritative footprint). A HUD shows tick, population, balance, the
## authoritative time state (`RUNNING`/`PAUSED`), road and building counts, both
## truncation flags, and the server checksum. The time state comes from the
## additive `paused` field on every `snapshot` (missing means `false`; a non-bool
## value fails with the stable `snapshot_paused_type` code). A time-vote panel,
## when one is attached, receives the same value through `set_paused`, so the
## panel and the HUD cannot disagree.
##
## Time vote is an opt-in path: `--time-vote [--time-vote-script "..."]` runs
## authoritative `time_vote` commands after the main view (or after welcome with
## `--time-vote-peer`, for a second quorum session), feeds every server
## `time_vote_status` into the real `godot/time_vote_panel.tscn`, records
## `reject` replies without predicting or mutating server state, and refreshes
## the authoritative snapshot before printing `MP_TIME_VOTE ...` and the normal
## done marker. Script tokens are `call_pause`, `call_resume`, `yes`, `no`,
## `cancel`, and `wait:<path>` (bounded trigger wait; sends nothing). Without
## `--time-vote` neither the panel nor any vote command is created or sent.
##
## Structured content definitions are a fifth opt-in path:
## `--content-definition-script "kind:id;..."` (also repeated
## `--content-definition kind:id`). After `hello`/`welcome` the client sends
## `content_definition` commands one at a time in script order, validates the
## additive server fields (`kind`, `id`, `found`, `source`, `name`, `pack_id`,
## `pack_version`, `definition`) and exact authored values for the Copper Age
## cases, expects `content.definition_kind` refusals for syntactically valid
## unknown kinds, and prints one deterministic
## `MP_CONTENT_DEFINITION status=ok queries=<n> found=<n> missing=<n> bad_kind=<n> fields=1 pack=<id> pack_version=<v> checksum=<16 hex>`
## marker before continuing the unchanged road/interest flow and normal
## `MP_WORLD_CLIENT_DONE`. Malformed kinds, malformed ids, empty segments,
## duplicate queries, missing values, duplicate script flags, unknown
## `--content-definition*` flags, and conflicts with other opt-in flow modes
## fail before the socket opens. Reads never mutate world state, tick, or
## checksums; without the flags no content-definition command or marker exists.
##
## Screen-reader semantics: every persistent HUD field (status/error, session,
## tick/population/balance, pause state, interest viewport, counts, rendered
## instances, world checksum, render checksums, placement details, and the chat
## unread badge) exposes an `accessibility_name` and a bounded
## `accessibility_description`. Transparent, non-focusable proxy labels carry
## those semantics so the visible HUD text, layout, markers, and checksums stay
## unchanged. Pause transitions are a polite live region; a failed or
## disconnected status is assertive. `accessibility_snapshot()` exposes the
## property state, and the base smoke prints
## `MP_WORLD_A11Y status=ok checks=<n>` after `MP_WORLD_PAUSE`.
##
## Placement is opt-in: only `--place-hash <blake3:…|64 hex>` sends the D-032
## command after the zero-view probe. The box uses the authoritative
## `placement.center`, `placement.footprint_m`, and `placement.bounds_m` on the
## client ground (bottom at y=0); the server ground placeholder is 40 m, so the
## Y value is a render hint, never a server height. Without the flag the flow,
## markers, and frame counts are unchanged.
##
## Building move is opt-in: only `--move-id <id> --move-x <x> --move-z <z>
## [--move-rotation <deg>]` sends the additive `move_building` command. It runs
## after the authoritative `place_blueprint` result when `--place-hash` is also
## set (or after the zero-view probe against an already populated server), then
## refreshes `set_interest` and re-renders the placement box from the server's
## result. The move is never predicted or applied locally: an accepted result
## prints `MP_WORLD_MOVE status=ok ...` and a server rejection prints
## `MP_WORLD_MOVE status=refused ... code=<CODE>` before the normal clean
## disconnect. Without the move flags the flow, markers, frame counts, and
## checksums are unchanged. `--fixture-world` relaxes the synthetic main-view
## assertion for opt-in smoke runs against a deterministic placement-backed
## save fixture (completed buildings for accepted moves); without it the
## original synthetic pins are unchanged.
##
## Placement UI is a second opt-in path: `--place-ui --library <abs dir>
## [--place-ui-script "..."]`. It loads the local catalog through
## `TownsmithCore.blueprint_library_entries` (instantiated via `ClassDB`, never
## referenced statically), draws a translucent `BoxMesh` ghost from the entry's
## `bounds_m` on the 1 m grid, and keeps placement mode active through
## authoritative results and rejects. The zero-view probe is skipped; the first
## view and the existing `MP_WORLD_CLIENT` marker still run. A scripted
## `place` sends `place_blueprint`, renders the authoritative box, and refreshes
## with `set_interest`; `reject` records the server code and continues.
## Keyboard (interactive): Tab / Shift+Tab cycle entries, wheel cycles, arrows
## nudge 1 m, R rotates 90°, Enter places, Esc cancels. Esc/q cancels. Without
## `--place-ui` none of this code runs.
##
## The placement UI also offers a scripted completed-building move path:
## `select_building:<id>` selects a placement tracked from an authoritative
## `place_blueprint_result`, and `move_building:<x>,<z>[,<rotation>]` sends the
## exact `move_building { placement_id, x, z, rotation }` command. Non-completed
## (construction-site/unowned interest-view) and unknown records refuse locally
## with `MOVE_NOT_COMPLETED`/`MOVE_UNKNOWN_PLACEMENT` without touching the wire.
## Nothing moves locally before `move_building_result`; an accepted result
## updates the tracked placement, renders it, and refreshes with `set_interest`,
## while a server reject (`PLACEMENT_OVERLAP`, etc.) records the code with
## unchanged local state. Selection is cleared after every result or refusal;
## the extra `MP_PLACE_UI_SELECT*`, `MP_PLACE_UI_MOVE*`, and
## `MP_PLACE_UI_MOVE_DONE` lines are printed only when move tokens run, so
## existing placement scripts, markers, and frame counts are unchanged.
##
## Resource packs are a presentation-only opt-in: `--resource-packs <dir>`
## discovers pack roots (`resource_pack.json` in the directory itself or its
## immediate children), loads the stack through `godot/resource_packs.gd`, and
## applies the `world/road_albedo` and `world/building_albedo` textures to the
## road and building MultiMeshes. A declared key whose asset is missing uses the
## loader's generated checker placeholder, tinted magenta. The scene prints
## exactly one
## `RESOURCE_WORLD status=ok packs=N keys=N applied=N missing=N` marker; it adds
## no wire command and changes no checksum, frame count, or gameplay state.
## Without the flag no pack code runs and the scene output is unchanged.
##
## Chat is a third opt-in path: `--chat [--chat-script "..."]`. After the main
## interest view it skips the zero-view probe, sends `chat_since {after: 0}`,
## runs `say:<text>` / `poll` actions in order, and disconnects. The developer
## `godot/chat_panel.tscn` is instantiated as the transcript model; on a
## non-headless, non-smoke run it is also mounted bottom-left in its own
## `CanvasLayer`. The extra `MP_CHAT status=ok entries=N checksum=...` marker is
## printed before the normal done marker. Without `--chat` no chat code runs.
##
## `--chat-listen --chat-expect "<text>"` is the passive push probe: after
## `hello` it sends nothing (no `chat`, no `chat_since`) and waits for a
## server-pushed `chat_sent` from another session. On a matching text it prints
## `MP_CHAT_PUSH ...` and disconnects. A timeout or close before the match fails
## with `chat_push_timeout`. It cannot be combined with `--chat-script` or
## `--place-ui`. With `--chat`, incoming pushed lines are always applied to the
## panel and never advance the script; `chat_since` remains the catch-up path.
##
## `--chat-reconnect` (used with `--chat`) proves chat catch-up across a real
## session resume. The first connection sends one chat line (default
## `before-resume`, override with `--chat-text`), records its entry seq and the
## session token, then disconnects. The second connection sends
## `resume {session_id, last_tick}`; after the resumed welcome and snapshot it
## drops its in-memory transcript and sends `chat_since {after: 0}` so the
## server's retained log is the only catch-up source. It must return exactly the
## one pre-resume entry, which is merged and printed as
## `MP_CHAT_RECONNECT status=ok entries=1 last_seq=1 token_reused=true
## checksum=...` instead of `MP_CHAT`; the normal done marker still follows.
## The catch-up merge itself is presented once: only entries above the client's
## last-seen watermark are applied (duplicates are skipped, never re-added), the
## badge is pushed to zero once, the status line shows `catchup=<n>`, and
## `MP_CHAT_CATCHUP status=ok lines=<n> unread=<n>` is printed exactly once.
## The first message is never re-sent. It cannot be combined with
## `--chat-listen` (`chat_mode_conflict`) or `--chat-script`.
##
## Settlement surface is a fourth opt-in path: `--settlement-ui
## [--settlement-script "..."]`. After the main `MP_WORLD_CLIENT` marker it
## skips the zero-view probe and runs ordered `found:<name>[:x,z]`,
## `list[:<after_id>:<limit>]`, `at:<x,z>`, `rename:<name>`, `set_tax:<rate>`,
## `release`, `invite:<player_id>[:<role>]`, `set_role:<player_id>:<role>`,
## `remove:<player_id>`, `claim`, and `transfer:<player_id>` actions. A paged
## list replaces the panel/cache with the returned page and tracks
## `next_after`/`has_more`; `transfer` needs a recipient already registered in
## the server player registry. `--settlement-preseed` additionally prints the
## founded record's owner id so the smoke can set up a second player. The extra
## `MP_SETTLEMENT_UI status=ok settlements=N members=M at=<id|none>
## checksum=<16 hex>` marker is printed before the unchanged done marker.
## Without `--settlement-ui`/`--settlement-preseed` no settlement code runs.
##
## `godot/mp_interest_render.gd` is reused for road parsing, the 64-road wire
## cap, and the deterministic 16-hex road checksum. Buildings are parsed
## defensively here (cap 64, ascending id, malformed entries skipped) with a
## separate 16-hex checksum. Headless Godot returns identity transforms from
## `MultiMesh`, so the smoke asserts CPU-side transform mirrors, never the
## GPU-side copies.
##
## Generic reconnect/resume stays out of scope: `godot/mp_client.gd`
## (`--reconnect`) covers the resume wire path, and this scene is a one-shot
## render probe. `--chat-reconnect` only resumes so it can prove that a chat
## line sent before the disconnect is recovered from the server log; it does
## not fake or replay authoritative world state.
##
## Run:
##   godot --path godot res://mp_world_client.tscn -- --port 47015
##   godot --headless --path godot res://mp_world_client.tscn -- --smoke --port 47015
##   godot --headless --path godot res://mp_world_client.tscn -- --smoke --port 47015 \
##     --place-hash blake3:<64 hex> --place-x 32 --place-z 32 --place-rotation 0
##   godot --headless --path godot res://mp_world_client.tscn -- --tls \
##     --ca /path/cert.pem --tls-smoke --port 47015
##
## Transport is opt-in TLS: `--tls --ca <pem>` connects the same raw socket and
## then layers a `StreamPeerTLS` with `TLSOptions.client(cert, server_name)` on
## top, so the certificate in `--ca` replaces the platform trust store for that
## connection (pinned CA). `--ca` is required with `--tls`, and the framing is
## unchanged: the same 4-byte big-endian length prefix + JSON, 1 MiB cap.
## `--server-name` defaults to `localhost`. Plain mode opens the raw
## `StreamPeerTCP` exactly as before; no marker, frame count, or checksum moves.
## `--tls-smoke` implies `--smoke` and prints one extra line,
## `MP_WORLD_TLS status=ok handshake=ok roads=6 buildings=4 truncated=false
## server_name=localhost`, after the main `MP_WORLD_CLIENT` marker.
##
## `scripts/smoke_mp_world_client.sh` starts a fresh `--sessions 1` server per
## run and asserts identical `MP_WORLD_CLIENT` / `MP_WORLD_CLIENT_ZERO` markers
## across two runs. `scripts/smoke_mp_placement.sh` seeds a client fixture
## library, runs the same scene with `--place-hash`, and asserts the
## `MP_PLACEMENT` result plus 11/13 frame counts across two runs.
## `scripts/smoke_mp_move.sh` runs the same fixture with `--move-id` for an
## accepted move (13 commands/16 responses) and an unknown-id refusal
## (12 commands/14 responses), and requires identical markers across runs.
## `scripts/smoke_mp_placement_ui.sh` seeds separate client and server fixture
## libraries, runs `--place-ui` with a scripted place/overlap/cancel sequence,
## and asserts identical `MP_PLACE_UI*` markers across two fresh runs. Its
## retained-lock block reconnects with a fresh hello under the same display
## name and asserts the `MP_PLACE_UI_LOCKS_RETAINED` marker (same stable player
## id, same hash/owner/lease) before unlocking the retained hash.
## `scripts/smoke_mp_placement_move.sh` drives `--place-ui` with
## `select_building`/`move_building`: non-completed/unknown selections, two
## placements, an occupied-target refusal with unchanged checksums, an accepted
## moved-and-rotated building with refreshed interest view, an idempotent repeat,
## and identical markers across two fresh runs.
##
## Building-move UI is another opt-in path: `--move-ui [--move-ui-script ...]`.
## After the main authoritative interest view it mounts a focusable panel over
## the bounded viewport building list (id, name, centre, tracked rotation when
## known, optional recipe), grid-snaps pending targets to the shared 1 m
## placement grid, rotates in 90° steps, and sends `move_building` only on
## Apply/Confirm. Script tokens are `select:<id>`, `prev`, `next`,
## `move:<x>,<z>`, `nudge:<dx>,<dz>`, `rotate:<deg>`, `apply`/`confirm`, and
## `cancel`. Accepted results validate tick/id/hash/checksums/charge/geometry/
## rotation, update tracked state only from the payload, refresh `set_interest`,
## and verify the moved centre in the authoritative view; refusals keep the
## previous state and surface the code plus message honestly. Keyboard focus
## (Tab/arrows, Enter/Space/A, Esc/B, A/D building, R rotate) and gamepad focus
## navigation are supported; the panel has bounded EN/DE a11y text, live
## status announcements, LTR data rows, RTL root mirroring, and no animations.
## `scripts/smoke_mp_move_ui.sh` drives a `--move-fixture` completed save twice
## and asserts identical `MP_MOVE_UI*` markers plus an unchanged no-flag
## baseline. Without `--move-ui` nothing below runs.
##
## `scripts/smoke_mp_world_tls.sh` mints a development certificate with
## `scripts/gen_dev_tls.sh`, starts a TLS listener, and runs this scene twice
## with `--tls --ca … --tls-smoke`; it diffs the TLS marker and keeps every
## plain-path pin.
##
## See docs/05 - Multiplayer.md §Interest view 3D world client and §TLS world
## client.

const InterestRender = preload("res://mp_interest_render.gd")
const PlacementUI = preload("res://mp_placement_ui.gd")
const RecipeUIPanel = preload("res://recipe_ui_panel.gd")
const RoadWidthUIPanel = preload("res://road_width_ui_panel.gd")
const MoveUIPanel = preload("res://mp_move_ui_panel.gd")
const ChatScene = preload("res://chat_panel.tscn")
const TimeVoteScene = preload("res://time_vote_panel.tscn")
const ResourcePacks = preload("res://resource_packs.gd")
const WorldI18n = preload("res://world_i18n.gd")
const UiDirection = preload("res://ui_direction.gd")

enum Phase {
	CONNECTING,
	HELLO_SENT,
	CONTENT_DEFINITION_WAIT,
	ROAD_SENT,
	INTEREST_SENT,
	INTEREST_VIEW_WAIT,
	ZERO_INTEREST_SENT,
	ZERO_VIEW_WAIT,
	UI_SNAPSHOT_SENT,
	UI_VIEW_WAIT,
	UI_PLACE_WAIT,
	UI_MOVE_WAIT,
	UI_LOCK_WAIT,
	UI_UNLOCK_WAIT,
	UI_LOCKS_WAIT,
	UI_ACTIVE,
	RECIPE_ACTIVE,
	RECIPE_WAIT,
	RECIPE_SNAPSHOT_SENT,
	RECIPE_VIEW_WAIT,
	ROAD_WIDTH_ACTIVE,
	ROAD_WIDTH_WAIT,
	ROAD_WIDTH_SNAPSHOT_SENT,
	ROAD_WIDTH_VIEW_WAIT,
	MOVE_UI_ACTIVE,
	MOVE_UI_WAIT,
	MOVE_UI_SNAPSHOT_SENT,
	MOVE_UI_VIEW_WAIT,
	PLACE_SENT,
	MOVE_SENT,
	MOVE_SNAPSHOT_SENT,
	MOVE_VIEW_WAIT,
	CHAT_ACTIVE,
	CHAT_LISTEN,
	CHAT_RECONNECT_WAIT_SENT,
	CHAT_RECONNECT_WAIT_DISCONNECT,
	CHAT_RECONNECT_CONNECTING,
	CHAT_RESUME_WELCOME_WAIT,
	CHAT_RESUME_SNAPSHOT_WAIT,
	CHAT_RECONNECT_CATCHUP_WAIT,
	SETTLEMENT_FOUND_WAIT,
	SETTLEMENT_LIST_WAIT,
	SETTLEMENT_AT_WAIT,
	SETTLEMENT_UPDATE_WAIT,
	TIME_VOTE_WAIT_FILE,
	TIME_VOTE_REPLY_WAIT,
	TIME_VOTE_SNAPSHOT_SENT,
	TIME_VOTE_VIEW_WAIT,
	DISCONNECT_SENT,
}

const PROTOCOL_VERSION := 1
const MAX_FRAME_LEN := 1024 * 1024
const DEFAULT_HOST := "127.0.0.1"
const DEFAULT_PORT := 47015
const DEFAULT_NAME := "mp-world-client"
# Pinned-CA TLS (`--tls --ca`). The certificate loaded from `--ca` replaces the
# platform trust store for this connection, so only the configured server
# certificate completes the handshake. `--server-name` is the SNI and the
# certificate-name check.
const DEFAULT_SERVER_NAME := "localhost"
const CONNECT_TIMEOUT_MS := 5000
const HANDSHAKE_TIMEOUT_MS := 10000
# After `disconnect`, the server writes `goodbye` and closes. mbedTLS can report
# the peer close before the buffered frame is read, so a TLS run tolerates this
# many extra process ticks before treating the close as a lost connection.
const TLS_DISCONNECT_GRACE_TICKS := 2
const STEP_TIMEOUT_MS := 5000
# Stable failure code for a `snapshot.paused` value that is present but not a
# JSON boolean. A missing field is legacy `false`, never an error.
const SNAPSHOT_PAUSED_TYPE := "snapshot_paused_type"
# Number of deterministic pause checks the smoke covers: live HUD, paused true,
# paused false, legacy missing field, wrong type, and the panel mirror.
const PAUSE_CHECKS := 6
# Additive `interest_view.buildings[].placement_revision`. A missing field means
# the legacy "no accepted edits" 0; a present value must be an integer in
# `0..=u32::MAX`. Godot's JSON parser decodes every number as a float, so an
# integral float in range is the wire form of that integer and is accepted; a
# non-integral, non-finite, out-of-range, or non-numeric value is rejected with
# this stable code.
const INTEREST_REVISION_TYPE := "interest_revision_type"
const INTEREST_BUILDING_NAME_TYPE := "interest_building_name_type"
const INTEREST_BUILDING_RECIPE_TYPE := "interest_building_recipe_type"
const MAX_PLACEMENT_REVISION := 4294967295
# Number of deterministic revision checks: live view, missing, three accepted
# integers, five rejected values, and the parse accept/propagate pair.
const INTEREST_REVISION_CHECKS := 12
# Additive `placement_edits` reply for a placement-backed building. The client
# asks once per interest view for the retained page after the revision it has
# applied; malformed replies are rejected with these stable codes instead of
# being coerced. A transport-only server rejects the request with
# `blueprint.edit_unavailable`, which the client tolerates.
const PLACEMENT_DELTA_TYPE := "placement_delta_type"
const PLACEMENT_DELTA_REVISION := "placement_delta_revision"
const BLUEPRINT_EDIT_UNAVAILABLE := "blueprint.edit_unavailable"
# Number of deterministic delta checks: zero baseline, one accepted delta, one
# malformed reply, and one idempotent duplicate.
const PLACEMENT_DELTA_CHECKS := 4
# Screen-reader semantics. `Control.accessibility_live` values (Godot 4.7
# exposes the property but not named enum constants). The pause state is polite
# so a transition is announced; the status/error line is assertive on failure.
const A11Y_LIVE_OFF := 0
const A11Y_LIVE_POLITE := 1
const A11Y_LIVE_ASSERTIVE := 2
# Bounded single-sentence descriptions, matching the other screen-reader
# surfaces in this repository.
const A11Y_MAX_DESCRIPTION := 160
# Number of deterministic a11y checks the smoke covers: field completeness,
# running, paused, legacy missing field, error, restore, unread set/clear, and
# tick/checksum agreement.
const A11Y_CHECKS := 9
const A11Y_KEYS := [
	"hud",
	"status",
	"session",
	"tick",
	"state",
	"pause",
	"interest",
	"counts",
	"rendered",
	"checksum",
	"render_checksums",
	"placement",
	"chat_unread",
	"error",
]
# Placement-UI lock block (`--place-ui` only): field completeness, badge state,
# list state, quiet error, probed lock error, and restore. Its own marker keeps
# `MP_WORLD_A11Y` and the base checksum/frame contract unchanged.
const LOCK_A11Y_CHECKS := 6
const A11Y_LOCK_KEYS := ["badge", "list", "error"]
# Same 64-character placeholder hash the Rust loopback harness uses.
const CONTENT_HASH := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

const DEFAULT_CENTER := Vector2(0.0, 0.0)
const DEFAULT_RADIUS_M := 96.0
# Zero/narrow-viewport probe: no road midpoint or synthetic building centre is
# within 16 m of this point.
const ZERO_CENTER := Vector2(32.0, 32.0)
const ZERO_RADIUS_M := 16.0
const MAX_RADIUS_M := 2048.0

# Opt-in resource packs (`--resource-packs <dir>`). The scene consumes two
# logical presentation keys: the road MultiMesh albedo and the building
# MultiMesh albedo. Packs may declare either or both; undeclared keys leave the
# existing material untouched. Marker counts are the effective-map totals, so a
# pack can declare keys this scene does not draw without hiding them.
const RESOURCE_ROAD_KEY := "world/road_albedo"
const RESOURCE_BUILDING_KEY := "world/building_albedo"
# Tint multiplied over the generated checker texture so a missing override is
# visibly a placeholder rather than a plausible world material.
const RESOURCE_PLACEHOLDER_TINT := Color(1.0, 0.25, 1.0)

# Optional D-032 placement. The hash must be a canonical `blake3:` + 64
# lowercase hex, or bare 64 lowercase hex normalized to that form.
const BLUEPRINT_HASH_PREFIX := "blake3:"
const DEFAULT_PLACE_X := 32.0
const DEFAULT_PLACE_Z := 32.0
const DEFAULT_PLACE_ROTATION := 0

# Six axis-aligned roads forming a square with a cross. Every midpoint is
# inside the 96 m interest circle and each segment is a legal 128-cell road.
const ROAD_PLAN := [
	{"start": [-64, 0], "end": [64, 0]},
	{"start": [0, -64], "end": [0, 64]},
	{"start": [-64, -64], "end": [-64, 64]},
	{"start": [64, -64], "end": [64, 64]},
	{"start": [-64, -64], "end": [64, -64]},
	{"start": [-64, 64], "end": [64, 64]},
]

const MAX_BUILDINGS := 64
const DEFAULT_BUILDING_RADIUS_M := 8.0
const MIN_BUILDING_RADIUS_M := 0.5
const MAX_BUILDING_RADIUS_M := 256.0
const BUILDING_HEIGHT_RATIO := 0.5
const MIN_BUILDING_HEIGHT_M := 1.0
const MAX_BUILDING_HEIGHT_M := 12.0

const MIN_WIDTH_M := 0.5
const MAX_WIDTH_M := 64.0
const ROAD_HEIGHT_M := 0.24
const ROAD_Y_M := 0.12
const MIN_ROAD_LENGTH_M := 0.5
const GROUND_MARGIN := 3.0
const GRID_STEP_M := 16.0
const GRID_MIN_EXTENT_M := 64.0
const RING_SEGMENTS := 96
const CAMERA_FOV := 50.0

const COLOR_GROUND := Color(0.065, 0.082, 0.105)
const COLOR_GRID := Color(0.18, 0.23, 0.29)
const COLOR_AXIS_X := Color(0.90, 0.34, 0.30)
const COLOR_AXIS_Y := Color(0.36, 0.86, 0.46)
const COLOR_AXIS_Z := Color(0.32, 0.56, 0.96)
const COLOR_RING := Color(0.32, 0.44, 0.58)
const COLOR_CENTER := Color(1.0, 0.92, 0.62)
const COLOR_INSIDE := Color(0.96, 0.78, 0.32)
const COLOR_OUTSIDE := Color(0.92, 0.28, 0.22)
const COLOR_BUILDING_INSIDE := Color(0.30, 0.82, 0.92)
const COLOR_BUILDING_OUTSIDE := Color(0.86, 0.36, 0.94)
# Revision > 0: this placement has accepted voxel edits, so it leaves the
# teal/violet inside/outside palette.
const COLOR_BUILDING_EDITED := Color(0.55, 0.95, 0.40)
const COLOR_PLACEMENT := Color(0.98, 0.64, 0.24)
const COLOR_UI_GHOST := Color(0.40, 0.96, 0.72, 0.42)
const COLOR_UI_PLACEMENT := Color(0.98, 0.64, 0.24)
const UI_MOVE_STEP_M := 1.0
const UI_MAX_ACTIONS := 256
# Compact all-package lock block: header plus at most this many hash rows,
# then `+N more`.
const UI_LOCK_ROWS_MAX := 6

# Opt-in chat (`--chat`). Pipe-separated actions: `say:<text>` or `poll`.
# Text is validated through the chat panel's server-mirrored rules.
const DEFAULT_CHAT_SCRIPT := "say:hello|poll|say:world"
# `--chat-reconnect` sends exactly one line before the resume. The value is
# validated through the same panel `draft` rules as a scripted `say`.
const DEFAULT_CHAT_RECONNECT_TEXT := "before-resume"
const CHAT_MAX_ACTIONS := 64
const CHAT_LAYER := 2
const CHAT_MARGIN := 12.0
const CHAT_PANEL_WIDTH := 540.0
const CHAT_PANEL_HEIGHT := 430.0
const CHAT_UNREAD_MAX := 999

# Opt-in settlement surface (`--settlement-ui`). Pipe-separated actions:
# `found:<name>[:x,z]`, `list[:<after_id>:<limit>]`, `at:<x,z>`,
# `rename:<name>`, `set_tax:<rate>`, `release`, `invite:<player_id>[:<role>]`,
# `set_role:<player_id>:<role>`, `remove:<player_id>`, `claim`, or
# `transfer:<player_id>`. Every write is an existing D-033 command; the server
# remains authoritative. Bare `list` keeps the pre-paging all-records behavior.
const DEFAULT_SETTLEMENT_SCRIPT := "found:Harbor|list"
const SETTLEMENT_FOUND_RADIUS_M := 64
const SETTLEMENT_MAX_ACTIONS := 64
const SETTLEMENT_MAX_NAME_CHARS := 48
const SETTLEMENT_MAX_COORD := 1000000
# Mirrors `SETTLEMENT_LIST_PAGE_CAP` in crates/server/src/protocol.rs.
const SETTLEMENT_LIST_PAGE_MAX := 256
const SETTLEMENT_PANEL_ROWS := 8
const SETTLEMENT_LAYER := 1
const SETTLEMENT_MARGIN := 12.0
const SETTLEMENT_PANEL_WIDTH := 420.0

# Opt-in authoritative workshop-recipe UI (`--recipe-ui`). Script actions are
# `select:<placement_id>`, `recipe:<recipe_id>`, `next`, `prev`, `apply`, and
# `cancel`. Local pending choices never mutate the authoritative recipe; only
# `apply` sends `set_workshop_recipe` and waits for its result or reject.
const RECIPE_UI_MAX_ACTIONS := 64
const RECIPE_UI_MAX_RECIPE_CHARS := 64
const RECIPE_UI_RECIPES := ["planks", "clothing"]
const RECIPE_UI_LAYER := 1
const RECIPE_UI_MARGIN := 12.0
const RECIPE_UI_PANEL_WIDTH := 420.0
const RECIPE_UI_A11Y_LIMIT := 120
const RECIPE_UI_A11Y_KEYS := [
	"panel", "title", "placement", "current", "pending", "status", "hint",
	"prev", "next", "apply", "cancel",
]
const RECIPE_UI_BUTTON_KEYS := ["prev", "next", "apply", "cancel"]
const RECIPE_UI_DATA_KEYS := ["placement", "current", "pending", "status"]

# Opt-in authoritative road-width UI (`--road-width-ui`). Script actions are
# `select:<road_id>`, `prev`, `next`, `decrease`, `increase`, `apply`, and
# `cancel`. Local pending widths never mutate the authoritative width; only
# `apply` sends `set_road_width` and waits for its result or reject.
const ROAD_WIDTH_UI_MAX_ACTIONS := 64
const ROAD_WIDTH_UI_MIN_WIDTH_M := 2
const ROAD_WIDTH_UI_MAX_WIDTH_M := 24
const ROAD_WIDTH_UI_STEP_M := 1
const ROAD_WIDTH_UI_LAYER := 1
const ROAD_WIDTH_UI_MARGIN := 12.0
const ROAD_WIDTH_UI_PANEL_WIDTH := 420.0
const ROAD_WIDTH_UI_A11Y_LIMIT := 120
const ROAD_WIDTH_UI_A11Y_KEYS := [
	"panel", "title", "road", "current", "pending", "status", "hint",
	"prev_road", "next_road", "decrease", "increase", "apply", "cancel",
]
const ROAD_WIDTH_UI_BUTTON_KEYS := [
	"prev_road", "next_road", "decrease", "increase", "apply", "cancel",
]
const ROAD_WIDTH_UI_DATA_KEYS := ["road", "current", "pending", "status"]
const ROAD_WIDTH_VIEW_WIDTH_MISSING := "road_width_view_width_missing"
const ROAD_WIDTH_VIEW_WIDTH_TYPE := "road_width_view_width_type"
const ROAD_WIDTH_VIEW_WIDTH_RANGE := "road_width_view_width_range"
const ROAD_WIDTH_RESULT_WIDTH_MISSING := "road_width_result_width_missing"
const ROAD_WIDTH_RESULT_WIDTH_TYPE := "road_width_result_width_type"
const ROAD_WIDTH_RESULT_WIDTH_RANGE := "road_width_result_width_range"

# Opt-in authoritative building move UI (`--move-ui`). Script actions are
# `select:<id>`, `prev`, `next`, `move:<x>,<z>` (absolute grid-snapped target),
# `nudge:<dx>,<dz>` (relative grid steps), `rotate:<deg>`, `apply`/`confirm`,
# and `cancel`. Local pending targets never mutate the tracked authoritative
# building; only `apply` sends `move_building` and waits for result or reject.
const MOVE_UI_MAX_ACTIONS := 64
const MOVE_UI_GRID_M := 1.0
const MOVE_UI_MAX_COORD := 1000000.0
const MOVE_UI_MAX_BUILDING_ID := 1000000000000
const MOVE_UI_LAYER := 1
const MOVE_UI_MARGIN := 12.0
const MOVE_UI_PANEL_WIDTH := 420.0
const MOVE_UI_A11Y_LIMIT := 120
const MOVE_UI_A11Y_KEYS := [
	"panel", "title", "placement", "current", "pending", "status", "hint",
	"prev_building", "next_building", "nudge_x_minus", "nudge_x_plus",
	"nudge_z_minus", "nudge_z_plus", "rotate", "apply", "cancel",
]
const MOVE_UI_BUTTON_KEYS := [
	"prev_building", "next_building", "nudge_x_minus", "nudge_x_plus",
	"nudge_z_minus", "nudge_z_plus", "rotate", "apply", "cancel",
]
const MOVE_UI_BUTTON_PATHS := {
	"prev_building": "MoveUIRows/MoveUISelectRow/MoveUIPrev",
	"next_building": "MoveUIRows/MoveUISelectRow/MoveUINext",
	"nudge_x_minus": "MoveUIRows/MoveUIMoveRow/MoveUIXMinus",
	"nudge_x_plus": "MoveUIRows/MoveUIMoveRow/MoveUIXPlus",
	"nudge_z_minus": "MoveUIRows/MoveUIMoveRow/MoveUIZMinus",
	"nudge_z_plus": "MoveUIRows/MoveUIMoveRow/MoveUIZPlus",
	"rotate": "MoveUIRows/MoveUIRotateRow/MoveUIRotate",
	"apply": "MoveUIRows/MoveUIActionRow/MoveUIApply",
	"cancel": "MoveUIRows/MoveUIActionRow/MoveUICancel",
}
const MOVE_UI_DATA_KEYS := ["placement", "current", "pending", "status"]

# Opt-in authoritative time-vote path (`--time-vote`). `;`/`|`-separated
# actions are `call_pause`, `call_resume`, `yes`, `no`, `cancel`, or
# `wait:<path>` (a bounded trigger-file wait that sends no wire command).
const DEFAULT_TIME_VOTE_SCRIPT := "call_pause;yes"
const TIME_VOTE_MAX_ACTIONS := 64
const TIME_VOTE_SCRIPT_ACTIONS := [
	"call_pause", "call_resume", "yes", "no", "cancel"
]

# Opt-in structured content definitions (`--content-definition` /
# `--content-definition-script`). Queries are `kind:id` where the kind is a
# lowercase kind label and the id is a two-part namespaced id. A syntactically
# valid unknown kind is sent so the server's `content.definition_kind` refusal
# is exercised; malformed syntax fails before connect.
const CONTENT_DEFINITION_KINDS := [
	"materials", "props", "rooms", "recipes", "buildings", "tech"
]
const CONTENT_DEFINITION_MAX_QUERIES := 64
const CONTENT_DEFINITION_KIND_CODE := "content.definition_kind"
const CONTENT_DEFINITION_PACK_ID := "copper:age"
const CONTENT_DEFINITION_PACK_VERSION := "0.1.0"

var _peer: StreamPeerTCP
var _tls: StreamPeerTLS
var _tls_enabled := false
var _tls_ready := false
var _tls_smoke := false
var _disconnect_lost_ticks := 0
var _ca_path := ""
var _server_name := DEFAULT_SERVER_NAME
var _phase: int = Phase.CONNECTING
var _rx := PackedByteArray()
var _deadline_ms := 0
var _finished := false
# True once `_fail` runs, so the status/error live region can switch from polite
# to assertive without changing the visible text or the failure marker.
var _failed := false
var _status_text := "Connecting..."

var _smoke := false
var _host := DEFAULT_HOST
var _port := DEFAULT_PORT
var _player_name := DEFAULT_NAME
var _timeout_ms := STEP_TIMEOUT_MS
var _center := DEFAULT_CENTER
var _radius_m := DEFAULT_RADIUS_M

var _frames_sent := 0
var _frames_received := 0
var _road_index := 0
var _session_id := ""
var _session_token := ""
var _last_tick := -1
var _last_population := -1
var _last_balance := 0
var _last_checksum := ""
# Authoritative pause flag from the latest `snapshot` envelope. Legacy payloads
# without the field leave this `false`; only `SNAPSHOT_PAUSED_TYPE` rejects.
var _last_paused := false
var _visible_roads := -1

var _container: Node3D
var _hud_layer: CanvasLayer
var _hud_root: Control
var _hud_panel: PanelContainer
var _hud_label: Label
## Developer client stays English-only (docs/69); `_i18n` supplies the active
## layout direction for the placement HUD/lock presentation (docs/16 §11c).
var _i18n = WorldI18n.new("en")
## Test-only hook: build the real placement HUD and skip the socket/protocol so
## the RTL contract can drive this client without a server.
var _rtl_smoke_mode := false
# Screen-reader-only proxies. Each transparent, non-focusable Label mirrors one
# persistent HUD field, so the visible `_hud_label` block keeps its exact text
# and layout while a screen reader gets per-field names and descriptions.
var _a11y_status: Label
var _a11y_session: Label
var _a11y_tick: Label
var _a11y_state: Label
var _a11y_interest: Label
var _a11y_counts: Label
var _a11y_rendered: Label
var _a11y_checksum: Label
var _a11y_render_checksums: Label
var _a11y_placement: Label
# Placement-UI lock block (`--place-ui` only). Badge and list announce normal
# lock state politely; the error proxy is assertive.
var _a11y_lock_badge: Label
var _a11y_lock_list: Label
var _a11y_lock_error: Label
# Optional developer time-vote panel. In `--time-vote` runs this client
# instantiates `time_vote_panel.tscn`, feeds every `time_vote_status`/`reject`
# reply into it, and mirrors the authoritative snapshot `paused` value. Without
# the flag no panel is created and no vote command is sent.
var _time_vote_panel = null
var _time_vote_enabled := false
var _time_vote_peer := false
var _time_vote_script := DEFAULT_TIME_VOTE_SCRIPT
var _time_vote_actions: Array = []
var _time_vote_action_index := 0
var _time_vote_actions_run := 0
var _time_vote_current_action := ""
var _time_vote_current_index := -1
var _time_vote_wait_path := ""
var _time_vote_transcript: Array = []
var _time_vote_accepted := 0
var _time_vote_rejected := 0
var _time_vote_has_status := false
var _time_vote_last_server_checksum := ""
var _time_vote_marker := ""
var _time_vote_args_error := ""
# Opt-in structured content definitions (`--content-definition*`). Inert
# without the flags: no query is sent, no marker printed, and the normal flow
# is byte-identical.
var _content_definition_enabled := false
var _content_definition_args_error := ""
var _content_definition_queries: Array = []
var _content_definition_index := 0
var _content_definition_current: Dictionary = {}
var _content_definition_found := 0
var _content_definition_missing := 0
var _content_definition_bad_kind := 0
var _content_definition_lines: Array = []
var _content_definition_pack_id := "none"
var _content_definition_pack_version := "none"
var _content_definition_marker := ""
var _camera: Camera3D
var _road_multimesh: MultiMesh
var _building_multimesh: MultiMesh
var _roads: Array = []
var _buildings: Array = []
var _road_transforms: Array = []
var _building_transforms: Array = []
var _truncated := false
var _buildings_truncated := false
var _road_checksum := ""
var _building_checksum := ""
var _inside := 0
var _outside := 0
var _buildings_inside := 0
var _buildings_outside := 0
var _buildings_edited := 0
var _placement_edit_revision := {}
var _placement_edit_revision_max := 0
var _placement_delta_total := 0
var _last_delta_request := 0
var _view_tick := -1
var _view_center := Vector2.ZERO
var _view_radius_m := 0.0
var _has_view := false
var _grid_lines := 0
var _main_marker := ""
var _zero_marker := ""

# Opt-in resource packs. Null without `--resource-packs`, so the legacy scene
# path (materials, markers, frame counts, checksums) is unchanged.
var _resource_packs = null
var _resource_status: Dictionary = {}
var _resource_marker_printed := false
var _resource_applied := 0
var _resource_missing := 0
var _resource_applied_keys: Dictionary = {}

var _place_hash := ""
var _place_x := DEFAULT_PLACE_X
var _place_z := DEFAULT_PLACE_Z
var _place_rotation := DEFAULT_PLACE_ROTATION
var _has_placement := false
var _placement_id := 0
var _placement_hash := ""
var _placement_checksum := ""
var _placement_world_checksum := ""
var _placement_center := Vector2.ZERO
var _placement_footprint := Vector2.ZERO
var _placement_bounds := Vector3.ZERO
var _placement_transform := Transform3D.IDENTITY
var _placement_size := Vector3.ZERO
var _placement_marker := ""
# Opt-in authoritative move (`--move-id` family). Inert without the flags.
var _move_enabled := false
var _move_id := 0
var _move_x := 0.0
var _move_z := 0.0
var _move_rotation := 0
var _move_marker := ""
var _move_result_rotation := 0
# Opt-in smoke flag for a placement-backed fixture save (e.g. --move-fixture).
var _fixture_world := false

# Opt-in placement UI (`--place-ui`). Everything below is inert without the
# flag, so the legacy markers, frame counts, and checksums stay unchanged.
var _place_ui := false
var _library_root := ""
var _place_ui_script := ""
var _ui_actions: Array = []
var _ui_action_index := 0
var _ui_actions_run := 0
var _ui_core: Object = null
var _ui_entries: Array = []
var _ui_catalog_checksum := ""
var _ui_selected := 0
var _ui_center := Vector2.ZERO
var _ui_rotation := 0
var _ui_root: Node3D
var _ui_ghost: MeshInstance3D
var _ui_ghost_transform := Transform3D.IDENTITY
var _ui_ghost_size := Vector3.ZERO
var _ui_placements: Array = []
var _ui_placement_transforms: Array = []
var _ui_accepted := 0
var _ui_rejected := 0
var _ui_last_error := ""
var _ui_pending_hash := ""
var _ui_pending_center := Vector2.ZERO
var _ui_pending_rotation := 0
# Completed-building move tool (`--place-ui` script actions only). Selection
# is an authoritative placement id recorded from place_blueprint_result; it is
# cleared after every move result or refusal. Pending values never mutate the
# tracked placement before the server accepts.
var _ui_selected_building := 0
var _ui_move_pending_id := 0
var _ui_move_pending_x := 0
var _ui_move_pending_z := 0
var _ui_move_pending_rotation := 0
var _ui_move_tokens_run := 0
var _ui_moves_accepted := 0
var _ui_moves_refused := 0
var _ui_move_view_id := 0
var _ui_move_view_center := Vector2.ZERO
var _ui_move_view_rotation := 0
# Advisory blueprint locks (`blueprint_locks` once after welcome). The map is
# hash -> {player_id, player, tick, expires_tick}; `_ui_own_locks` marks hashes
# this session locked, so the HUD can say "LOCKED you" without trusting a
# display name.
var _ui_locks := {}
var _ui_own_locks := {}
var _ui_lock_checksum := ""
var _ui_lock_pending_hash := ""
# Last lock/unlock failure code (never a placement reject). Drives the lock
# block's assertive error proxy; cleared by a successful lock or unlock.
var _ui_lock_error := ""
var _ui_locks_taken := 0
var _ui_locks_released := 0
# First `blueprint_locks` of the connection. It is requested once per welcome
# and the reply is the only list that can prove locks survived a disconnect
# (`MP_PLACE_UI_LOCKS_RETAINED`); later scripted refreshes never reprint it.
var _ui_locks_sent := false
var _ui_locks_welcome_pending := false
# Lock/unlock results carry only the lock-table checksum, not the world
# checksum; the next placement refresh may legitimately move it.
var _ui_checksum_stale := false
var _ui_main_marker := ""
var _ui_done_marker := ""
var _ui_place_markers: Array = []
var _ui_reject_markers: Array = []

# Opt-in workshop-recipe UI (`--recipe-ui`). Inert without the flag.
var _recipe_ui := false
var _recipe_ui_script := ""
var _recipe_actions: Array = []
var _recipe_action_index := 0
var _recipe_actions_run := 0
var _recipe_actions_total := 0
var _recipe_commands_sent := 0
var _recipe_selected_id := 0
var _recipe_selected_name := ""
var _recipe_current_id := ""
var _recipe_current_name := ""
var _recipe_pending_id := ""
var _recipe_accepted := 0
var _recipe_refused := 0
var _recipe_last_code := ""
var _recipe_last_message := ""
var _recipe_pending_placement_id := 0
var _recipe_pending_recipe_id := ""
var _recipe_panel = null
var _recipe_layer: CanvasLayer = null
var _recipe_panel_status: Dictionary = {"kind": "idle", "recipe": "", "code": "", "message": ""}
var _recipe_marker := ""

# Opt-in road-width UI (`--road-width-ui`). Inert without the flag.
var _road_width_ui := false
var _road_width_ui_script := ""
var _road_width_actions: Array = []
var _road_width_action_index := 0
var _road_width_actions_run := 0
var _road_width_actions_total := 0
var _road_width_commands_sent := 0
var _road_width_selected_id := 0
var _road_width_selected_start := Vector2.ZERO
var _road_width_selected_end := Vector2.ZERO
var _road_width_current_width := 0
var _road_width_pending_width := 0
var _road_width_inflight_id := 0
var _road_width_inflight_width := 0
var _road_width_accepted := 0
var _road_width_changed := 0
var _road_width_unchanged := 0
var _road_width_refused := 0
var _road_width_last_code := ""
var _road_width_last_message := ""
var _road_width_panel = null
var _road_width_layer: CanvasLayer = null
var _road_width_panel_status: Dictionary = {
	"kind": "idle", "width": 0, "code": "", "message": "",
}
var _road_width_marker := ""

# Opt-in building-move UI (`--move-ui`). Inert without the flag.
var _move_ui := false
var _move_ui_script := ""
var _move_ui_actions: Array = []
var _move_ui_action_index := 0
var _move_ui_actions_run := 0
var _move_ui_commands_sent := 0
var _move_ui_selected_id := 0
var _move_ui_selected_name := ""
var _move_ui_pending_x := 0.0
var _move_ui_pending_z := 0.0
var _move_ui_pending_rotation := 0
var _move_ui_inflight_id := 0
var _move_ui_inflight_x := 0.0
var _move_ui_inflight_z := 0.0
var _move_ui_inflight_rotation := 0
# id -> {center: Vector2, rotation: int, hash: String, placement_checksum:
# String, world_checksum: String, tick: int}. Updated only from validated
# move_building_result payloads or the authoritative interest view centre.
var _move_ui_tracked: Dictionary = {}
var _move_ui_accepted := 0
var _move_ui_changed := 0
var _move_ui_unchanged := 0
var _move_ui_refused := 0
var _move_ui_select_refused := 0
var _move_ui_last_code := ""
var _move_ui_last_message := ""
var _move_ui_expected_view_id := 0
var _move_ui_expected_view_center := Vector2.ZERO
var _move_ui_panel = null
var _move_ui_layer: CanvasLayer = null
var _move_ui_panel_status: Dictionary = {
	"kind": "idle", "id": 0, "x": 0.0, "z": 0.0, "rotation": 0,
	"code": "", "message": "",
}
var _move_ui_marker := ""

# Opt-in chat (`--chat`) and the passive push listener (`--chat-listen`).
# Inert without either flag.
var _chat_enabled := false
var _chat_listen := false
var _chat_reconnect := false
var _chat_expect := ""
var _chat_script_given := false
var _chat_script := DEFAULT_CHAT_SCRIPT
var _chat_reconnect_text := DEFAULT_CHAT_RECONNECT_TEXT
var _chat_reconnect_first_seq := 0
var _chat_reconnect_token_reused := false
## Catch-up watermark: the highest seq already merged by this client. The
## resumed session drops its transcript, so the floor starts at 0 and the whole
## retained log is applied once; a replayed reply would be skipped, not doubled.
var _chat_catchup_floor := 0
var _chat_catchup_merged := 0
var _chat_catchup_reported := false
var _chat_actions: Array = []
var _chat_action_index := 0
var _chat_awaiting := ""
var _chat_panel = null
var _chat_marker := ""
# Pushed `chat_sent` lines observed while the transcript is not being read.
# Debug English only; this client is not localized.
var _chat_unread := 0
var _chat_pushes := 0
var _chat_unread_label: Label

# Opt-in settlement surface (`--settlement-ui`). Inert without the flag.
var _settlement_ui := false
var _settlement_preseed := false
var _skip_roads := false
# Opt-in fresh-hello reuse (`--reuse-world` with `--place-ui`): the deterministic
# roads and zero-view probe already exist in the live world this same display
# name set up, so skip the road replay and seed the checksum from the first view.
var _reuse_world := false
var _settlement_script := DEFAULT_SETTLEMENT_SCRIPT
var _settlement_actions: Array = []
var _settlement_action_index := 0
var _settlement_records: Dictionary = {}
var _settlement_at_set := false
var _settlement_at_found := false
var _settlement_at_x := 0
var _settlement_at_z := 0
var _settlement_at_id := 0
var _settlement_at_name := ""
var _settlement_target_id := 0
var _settlement_actions_total := 0
var _settlement_accepted := 0
var _settlement_rejected := 0
var _settlement_last_action := ""
var _settlement_marker := ""
var _settlement_panel: PanelContainer
var _settlement_title: Label
var _settlement_body: RichTextLabel
var _settlement_at_label: Label
var _settlement_page_label: Label
# Last `settlement_list` request/response page, used by the panel and the
# additive `MP_SETTLEMENT_PAGE` marker. A paged list replaces `_settlement_records`.
var _settlement_page_seen := false
var _settlement_page_index := 0
var _settlement_page_after := 0
var _settlement_page_next := 0
var _settlement_page_matched := 0
var _settlement_page_count := 0
var _settlement_page_more := false
var _settlement_page_limited := false
var _settlement_list_after := 0
var _settlement_list_limit := 0
var _settlement_list_limited := false
var _settlement_transfer_from := 0

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_smoke = args.has("--smoke")
	_tls_smoke = args.has("--tls-smoke")
	# `--tls-smoke` is the headless TLS variant of `--smoke`; it never relaxes an
	# assertion, it only requires the TLS transport and adds one marker line.
	_tls_enabled = args.has("--tls") or _tls_smoke
	if _tls_smoke:
		_smoke = true
	_ca_path = _arg(args, "--ca", "")
	_server_name = _arg(args, "--server-name", DEFAULT_SERVER_NAME)
	_host = _arg(args, "--host", DEFAULT_HOST)
	_player_name = _arg(args, "--name", DEFAULT_NAME)
	_timeout_ms = _positive_int(_arg(args, "--timeout-ms", ""), STEP_TIMEOUT_MS)
	_center = Vector2(
		_float_arg(args, "--center-x", DEFAULT_CENTER.x),
		_float_arg(args, "--center-z", DEFAULT_CENTER.y)
	)
	_radius_m = _float_arg(args, "--radius-m", DEFAULT_RADIUS_M)
	var place_hash_text := _arg(args, "--place-hash", "")
	_place_hash = _canonical_place_hash(place_hash_text)
	_place_x = _float_arg(args, "--place-x", DEFAULT_PLACE_X)
	_place_z = _float_arg(args, "--place-z", DEFAULT_PLACE_Z)
	_place_rotation = _int_arg(args, "--place-rotation", DEFAULT_PLACE_ROTATION)
	var move_id_text := _arg(args, "--move-id", "")
	var move_x_text := _arg(args, "--move-x", "")
	var move_z_text := _arg(args, "--move-z", "")
	var move_rotation_text := _arg(args, "--move-rotation", "")
	var move_flag_given := (
		args.has("--move-id")
		or args.has("--move-x")
		or args.has("--move-z")
		or args.has("--move-rotation")
	)

	_place_ui = args.has("--place-ui") or _rtl_smoke_mode
	_fixture_world = args.has("--fixture-world")
	_library_root = _arg(args, "--library", "")
	_place_ui_script = _arg(args, "--place-ui-script", "")
	var resource_packs_path := _arg(args, "--resource-packs", "")

	_chat_listen = args.has("--chat-listen")
	_chat_reconnect = args.has("--chat-reconnect")
	_chat_expect = _arg(args, "--chat-expect", "")
	_chat_script_given = args.has("--chat-script")
	_chat_enabled = args.has("--chat") or _chat_listen or _chat_reconnect
	_chat_script = _arg(args, "--chat-script", DEFAULT_CHAT_SCRIPT)
	_chat_reconnect_text = _arg(args, "--chat-text", DEFAULT_CHAT_RECONNECT_TEXT)

	_settlement_ui = args.has("--settlement-ui") or args.has("--settlement-preseed")
	_settlement_preseed = args.has("--settlement-preseed")
	_skip_roads = args.has("--skip-roads")
	_reuse_world = args.has("--reuse-world")
	_settlement_script = _arg(args, "--settlement-script", DEFAULT_SETTLEMENT_SCRIPT)

	_recipe_ui = args.has("--recipe-ui")
	_recipe_ui_script = _arg(args, "--recipe-ui-script", "")

	_road_width_ui = args.has("--road-width-ui")
	_road_width_ui_script = _arg(args, "--road-width-ui-script", "")

	_move_ui = args.has("--move-ui")
	_move_ui_script = _arg(args, "--move-ui-script", "")

	_time_vote_peer = args.has("--time-vote-peer")
	_time_vote_enabled = args.has("--time-vote") or _time_vote_peer
	_time_vote_script = _arg(args, "--time-vote-script", DEFAULT_TIME_VOTE_SCRIPT)
	_time_vote_args_error = _check_time_vote_args(args)
	var content_definition_parsed := _parse_content_definition_args(args)
	_content_definition_args_error = str(content_definition_parsed.get("error", ""))
	_content_definition_queries = content_definition_parsed.get("queries", [])
	_content_definition_enabled = (
		_content_definition_args_error.is_empty()
		and not _content_definition_queries.is_empty()
	)

	_container = Node3D.new()
	_container.name = "WorldClientRoot"
	add_child(_container)
	if _place_ui:
		_ui_root = Node3D.new()
		_ui_root.name = "WorldClientPlacementUI"
		add_child(_ui_root)
	_build_hud()
	if _i18n != null and not _i18n.locale_changed.is_connected(_on_locale_changed):
		_i18n.locale_changed.connect(_on_locale_changed)
	_apply_ui_direction()
	if not _time_vote_args_error.is_empty():
		_fail(_time_vote_args_error)
		return
	if not _content_definition_args_error.is_empty():
		_fail(_content_definition_args_error)
		return
	if _content_definition_enabled and (
		_place_ui
		or not _place_hash.is_empty()
		or _chat_enabled
		or _settlement_ui
		or _time_vote_enabled
		or _recipe_ui
		or _road_width_ui
		or _move_ui
		or _reuse_world
		or _skip_roads
	):
		_fail("content_definition_conflict")
		return
	if _rtl_smoke_mode:
		_phase = Phase.UI_ACTIVE
		_finished = true
		set_process(false)
		_refresh_hud()
		return

	if not resource_packs_path.strip_edges().is_empty():
		if not _prepare_resource_packs(resource_packs_path):
			return

	if _reuse_world and not _place_ui:
		_fail("reuse_world_requires_place_ui")
		return

	if _settlement_ui and not _prepare_settlement_ui():
		return

	if _chat_enabled and not _prepare_chat():
		return
	if _smoke and _chat_enabled:
		_assert_chat_reject_feedback()
	if _time_vote_enabled and not _prepare_time_vote():
		return

	var port_text := _arg(args, "--port", str(DEFAULT_PORT))
	if not port_text.is_valid_int():
		_fail("invalid_port")
		return
	_port = port_text.to_int()
	if _port < 1 or _port > 65535:
		_fail("port_out_of_range")
		return
	# A pinned CA is the point of `--tls`: without one there is nothing to trust,
	# so fail before opening the socket instead of falling back to the platform
	# store (which would silently accept any public certificate).
	if _tls_enabled and _ca_path.strip_edges().is_empty():
		_fail("tls_ca_missing")
		return
	if _tls_enabled and _server_name.strip_edges().is_empty():
		_fail("invalid_server_name")
		return
	if _player_name.strip_edges().is_empty() or _player_name.length() > 32:
		_fail("invalid_player_name")
		return
	if not place_hash_text.is_empty() and _place_hash.is_empty():
		_fail("invalid_place_hash")
		return
	if not _place_hash.is_empty() and (
		not is_finite(_place_x) or not is_finite(_place_z) or _place_rotation % 90 != 0
	):
		_fail("invalid_placement")
		return
	if move_flag_given:
		if (
			not move_id_text.is_valid_int()
			or move_id_text.to_int() < 1
			or not move_x_text.is_valid_float()
			or not move_z_text.is_valid_float()
		):
			_fail("invalid_move")
			return
		var rotation_text := move_rotation_text if not move_rotation_text.is_empty() else "0"
		if not rotation_text.is_valid_int():
			_fail("invalid_move")
			return
		_move_id = move_id_text.to_int()
		_move_x = move_x_text.to_float()
		_move_z = move_z_text.to_float()
		_move_rotation = rotation_text.to_int()
		if (
			not is_finite(_move_x)
			or not is_finite(_move_z)
			or absf(_move_x) > 1000000.0
			or absf(_move_z) > 1000000.0
			or _move_rotation % 90 != 0
		):
			_fail("invalid_move")
			return
		_move_enabled = true
	if not _is_valid_view(_center, _radius_m):
		_fail("invalid_interest")
		return
	if _move_enabled and (
		_place_ui or _settlement_ui or _chat_enabled or _recipe_ui or _road_width_ui
		or _move_ui
	):
		_fail("invalid_move")
		return
	if _content_definition_enabled and _move_enabled:
		_fail("content_definition_conflict")
		return
	if _recipe_ui and not _prepare_recipe_ui():
		return
	if _road_width_ui and not _prepare_road_width_ui():
		return
	if _move_ui and not _prepare_move_ui():
		return
	if _place_ui and not _prepare_place_ui():
		return

	_peer = StreamPeerTCP.new()
	var error := _open_peer()
	if error != OK:
		_fail("connect_start_%s" % error_string(error))
		return
	_arm_deadline(CONNECT_TIMEOUT_MS)
	_set_status("Connecting to %s:%d..." % [_host, _port])

## Load the opt-in resource-pack stack for `--resource-packs <dir>`.
##
## The directory may be a `res://` path or an absolute/relative filesystem path
## inside the Godot project; the pack layer itself only accepts `res://` roots,
## so the path is translated here. A directory with its own
## `resource_pack.json` is a single pack root; otherwise every immediate child
## containing a manifest is a pack root, in sorted name order (the stack sorts
## by pack ID regardless). Nothing is written.
func _prepare_resource_packs(raw_dir: String) -> bool:
	var root := _resource_dir_to_res(raw_dir)
	if root.is_empty():
		_fail("resource_packs_path")
		return false
	var roots := _discover_resource_pack_roots(root)
	if roots.is_empty():
		_fail("resource_packs_empty")
		return false
	var packs := ResourcePacks.new()
	var status: Dictionary = packs.load_stack(roots)
	if not bool(status.get("ok", false)):
		_fail("resource_pack_%s" % str(status.get("error_code", "invalid")))
		return false
	_resource_packs = packs
	_resource_status = status
	return true

## Translate an operator-supplied pack directory into a safe `res://` path.
## Paths outside the project are rejected instead of escaping the resource
## filesystem; `resource_packs.gd` then applies its own component rules.
func _resource_dir_to_res(raw_dir: String) -> String:
	var value := raw_dir.strip_edges().replace("\\", "/")
	if value.is_empty():
		return ""
	if value.begins_with("res://"):
		var relative := value.substr(6).trim_suffix("/")
		if relative.is_empty() or relative.begins_with("/"):
			return ""
		return "res://" + relative
	var project := ProjectSettings.globalize_path("res://").replace("\\", "/")
	if not project.ends_with("/"):
		project += "/"
	var absolute := value
	if not absolute.begins_with("/"):
		absolute = project + value
	absolute = absolute.simplify_path()
	var normalized_project := project.simplify_path()
	if not normalized_project.ends_with("/"):
		normalized_project += "/"
	if not absolute.begins_with(normalized_project):
		return ""
	return "res://" + absolute.substr(normalized_project.length())

## Immediate pack roots under `dir`, sorted by directory name. A manifest in
## `dir` itself makes it a single pack root.
func _discover_resource_pack_roots(dir: String) -> Array:
	var roots: Array = []
	if FileAccess.file_exists(dir.path_join(ResourcePacks.MANIFEST_FILE)):
		roots.append(dir)
		return roots
	var handle := DirAccess.open(dir)
	if handle == null:
		return roots
	var names: Array = []
	handle.list_dir_begin()
	var name := handle.get_next()
	while name != "":
		if not name.begins_with(".") and handle.current_is_dir():
			var candidate := dir.path_join(name)
			if FileAccess.file_exists(candidate.path_join(ResourcePacks.MANIFEST_FILE)):
				names.append(name)
		name = handle.get_next()
	handle.list_dir_end()
	names.sort()
	for child in names:
		roots.append(dir.path_join(String(child)))
	return roots

## The single opt-in marker. `packs`/`keys` are the pack-loader totals;
## `applied`/`missing` count the world surfaces this scene actually drew, so a
## declared key that is not a world surface is never reported as applied.
func _resource_marker_text() -> String:
	return "RESOURCE_WORLD status=ok packs=%d keys=%d applied=%d missing=%d" % [
		int(_resource_status.get("packs", 0)),
		int(_resource_status.get("keys", 0)),
		_resource_applied,
		_resource_missing,
	]

## Apply one declared logical key to a surface material. Undeclared keys keep
## the existing material. A declared key whose asset is absent resolves to the
## pack layer's generated checker and is tinted so the fallback is obvious.
## Counts are keyed by logical key so a rebuilt scene cannot double-count.
func _apply_resource_texture(material: StandardMaterial3D, key: String) -> void:
	if _resource_packs == null:
		return
	if not _resource_packs.all_keys().has(key):
		return
	material.albedo_texture = _resource_packs.resolve(key)
	var missing: bool = _resource_packs.is_missing(key)
	if missing:
		material.albedo_color = RESOURCE_PLACEHOLDER_TINT
	if _resource_applied_keys.has(key):
		return
	_resource_applied_keys[key] = true
	if missing:
		_resource_missing += 1
	else:
		_resource_applied += 1

## Validate the opt-in placement UI arguments before opening the socket. The
## script is parsed up front so a typo fails fast with a stable marker.
func _prepare_place_ui() -> bool:
	if _recipe_ui or _road_width_ui or _move_ui or not _place_hash.is_empty():
		_fail("place_ui_conflict")
		return false
	if _library_root.strip_edges().is_empty():
		_fail("place_ui_library_missing")
		return false
	if (
		not is_finite(_place_x)
		or not is_finite(_place_z)
		or absf(_place_x) > 1000000.0
		or absf(_place_z) > 1000000.0
	):
		_fail("place_ui_center_invalid")
		return false
	var rotation := PlacementUI.canonical_rotation(_place_rotation)
	if rotation < 0:
		_fail("place_ui_rotation_invalid")
		return false
	var parsed := _parse_place_ui_script(_place_ui_script)
	if not bool(parsed.get("ok", false)):
		_fail("place_ui_script_%s" % str(parsed.get("error", "invalid")))
		return false
	_ui_actions = parsed.get("actions", [])
	if _ui_actions.size() > UI_MAX_ACTIONS:
		_fail("place_ui_script_too_long")
		return false
	if _smoke and _ui_actions.is_empty():
		_fail("place_ui_script_empty")
		return false
	_ui_center = Vector2(roundf(_place_x), roundf(_place_z))
	_ui_rotation = rotation
	return true

## Validate the opt-in recipe UI arguments and build the panel before the
## socket opens. The parsed script controls only local selection and apply
## actions; no command is sent until an `apply` action runs.
func _prepare_recipe_ui() -> bool:
	if (
		_place_ui
		or not _place_hash.is_empty()
		or _chat_enabled
		or _settlement_ui
		or _time_vote_enabled
		or _move_enabled
		or _content_definition_enabled
		or _road_width_ui
		or _move_ui
		or _reuse_world
		or _skip_roads
	):
		_fail("recipe_ui_conflict")
		return false
	var parsed := _parse_recipe_ui_script(_recipe_ui_script)
	if not bool(parsed.get("ok", false)):
		_fail("recipe_ui_script_%s" % str(parsed.get("error", "invalid")))
		return false
	_recipe_actions = parsed.get("actions", [])
	if _recipe_actions.size() > RECIPE_UI_MAX_ACTIONS:
		_fail("recipe_ui_script_too_long")
		return false
	if _smoke and _recipe_actions.is_empty():
		_fail("recipe_ui_script_empty")
		return false
	_build_recipe_panel()
	return true

## Parse `select:<id>;recipe:<id>;next;prev;apply;cancel` (also `|`-separated).
## Selectors are validated up front; `recipe` accepts any 1–64 printable
## characters so an unknown id can reach the server and surface its refusal.
func _parse_recipe_ui_script(text: String) -> Dictionary:
	var actions: Array = []
	if text.strip_edges().is_empty():
		return {"ok": true, "error": "", "actions": actions}
	var normalized := text.replace("|", ";")
	for raw in normalized.split(";", true):
		var token := str(raw).strip_edges()
		if token.is_empty():
			return {"ok": false, "error": "empty_action", "actions": []}
		if token == "apply" or token == "cancel" or token == "next" or token == "prev":
			actions.append({"kind": token})
			continue
		if token.begins_with("select:"):
			var id_text := token.substr(7).strip_edges()
			if not id_text.is_valid_int():
				return {"ok": false, "error": "select_invalid", "actions": []}
			var placement_id := id_text.to_int()
			if placement_id < 1:
				return {"ok": false, "error": "select_invalid", "actions": []}
			actions.append({"kind": "select", "id": placement_id})
			continue
		if token.begins_with("recipe:"):
			var recipe_id := token.substr(7).strip_edges()
			if not _recipe_script_id_valid(recipe_id):
				return {"ok": false, "error": "recipe_invalid", "actions": []}
			actions.append({"kind": "recipe", "recipe": recipe_id})
			continue
		return {"ok": false, "error": "action_invalid", "actions": []}
	if actions.size() > RECIPE_UI_MAX_ACTIONS:
		return {"ok": false, "error": "too_long", "actions": []}
	return {"ok": true, "error": "", "actions": actions}

func _recipe_script_id_valid(value: String) -> bool:
	if value.is_empty() or value.length() > RECIPE_UI_MAX_RECIPE_CHARS:
		return false
	for index in range(value.length()):
		var codepoint := value.unicode_at(index)
		if codepoint < 32 or codepoint == 127:
			return false
	return true

func _build_recipe_panel() -> void:
	_recipe_layer = CanvasLayer.new()
	_recipe_layer.name = "WorldClientRecipeUI"
	_recipe_layer.layer = RECIPE_UI_LAYER
	add_child(_recipe_layer)
	_recipe_panel = RecipeUIPanel.new()
	_recipe_panel.name = "WorldClientRecipeUIPanel"
	_recipe_panel.anchor_left = 1.0
	_recipe_panel.anchor_right = 1.0
	_recipe_panel.anchor_top = 0.0
	_recipe_panel.anchor_bottom = 0.0
	_recipe_panel.offset_left = -RECIPE_UI_PANEL_WIDTH - RECIPE_UI_MARGIN
	_recipe_panel.offset_right = -RECIPE_UI_MARGIN
	_recipe_panel.offset_top = RECIPE_UI_MARGIN
	_recipe_panel.offset_bottom = RECIPE_UI_MARGIN
	_recipe_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_recipe_panel.grow_vertical = Control.GROW_DIRECTION_END
	_recipe_panel.visible = false
	_recipe_layer.add_child(_recipe_panel)
	_recipe_panel.pending_changed.connect(_on_recipe_pending_changed)
	_recipe_panel.apply_requested.connect(_on_recipe_apply_requested)
	_recipe_panel.cancel_requested.connect(_on_recipe_cancel_requested)
	_recipe_panel.set_locale(str(_i18n.locale()))
	_recipe_panel.apply_direction(ui_direction())

## Validate the opt-in road-width UI arguments and build the panel before the
## socket opens. The parsed script controls only local selection and apply
## actions; no command is sent until an `apply` action runs.
func _prepare_road_width_ui() -> bool:
	if (
		_place_ui
		or not _place_hash.is_empty()
		or _chat_enabled
		or _settlement_ui
		or _time_vote_enabled
		or _move_enabled
		or _content_definition_enabled
		or _recipe_ui
		or _move_ui
		or _reuse_world
	):
		_fail("road_width_ui_conflict")
		return false
	var parsed := _parse_road_width_ui_script(_road_width_ui_script)
	if not bool(parsed.get("ok", false)):
		_fail("road_width_ui_script_%s" % str(parsed.get("error", "invalid")))
		return false
	_road_width_actions = parsed.get("actions", [])
	if _road_width_actions.size() > ROAD_WIDTH_UI_MAX_ACTIONS:
		_fail("road_width_ui_script_too_long")
		return false
	if _smoke and _road_width_actions.is_empty():
		_fail("road_width_ui_script_empty")
		return false
	_build_road_width_panel()
	return true

## Parse `select:<road_id>;prev;next;decrease;increase;apply;cancel` (also
## `|`-separated). Selectors are validated up front; ids must be positive
## integers and are matched against the authoritative interest-view roads when
## the action runs.
func _parse_road_width_ui_script(text: String) -> Dictionary:
	var actions: Array = []
	if text.strip_edges().is_empty():
		return {"ok": true, "error": "", "actions": actions}
	var normalized := text.replace("|", ";")
	for raw in normalized.split(";", true):
		var token := str(raw).strip_edges()
		if token.is_empty():
			return {"ok": false, "error": "empty_action", "actions": []}
		if (
			token == "apply"
			or token == "cancel"
			or token == "next"
			or token == "prev"
			or token == "increase"
			or token == "decrease"
		):
			actions.append({"kind": token})
			continue
		if token.begins_with("select:"):
			var id_text := token.substr(7).strip_edges()
			if not id_text.is_valid_int():
				return {"ok": false, "error": "select_invalid", "actions": []}
			var road_id := id_text.to_int()
			if road_id < 1:
				return {"ok": false, "error": "select_invalid", "actions": []}
			actions.append({"kind": "select", "id": road_id})
			continue
		return {"ok": false, "error": "action_invalid", "actions": []}
	if actions.size() > ROAD_WIDTH_UI_MAX_ACTIONS:
		return {"ok": false, "error": "too_long", "actions": []}
	return {"ok": true, "error": "", "actions": actions}

func _build_road_width_panel() -> void:
	_road_width_layer = CanvasLayer.new()
	_road_width_layer.name = "WorldClientRoadWidthUI"
	_road_width_layer.layer = ROAD_WIDTH_UI_LAYER
	add_child(_road_width_layer)
	_road_width_panel = RoadWidthUIPanel.new()
	_road_width_panel.name = "WorldClientRoadWidthUIPanel"
	_road_width_panel.anchor_left = 1.0
	_road_width_panel.anchor_right = 1.0
	_road_width_panel.anchor_top = 0.0
	_road_width_panel.anchor_bottom = 0.0
	_road_width_panel.offset_left = -ROAD_WIDTH_UI_PANEL_WIDTH - ROAD_WIDTH_UI_MARGIN
	_road_width_panel.offset_right = -ROAD_WIDTH_UI_MARGIN
	_road_width_panel.offset_top = ROAD_WIDTH_UI_MARGIN
	_road_width_panel.offset_bottom = ROAD_WIDTH_UI_MARGIN
	_road_width_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_road_width_panel.grow_vertical = Control.GROW_DIRECTION_END
	_road_width_panel.visible = false
	_road_width_layer.add_child(_road_width_panel)
	_road_width_panel.road_step_requested.connect(_on_road_width_road_step_requested)
	_road_width_panel.pending_changed.connect(_on_road_width_pending_changed)
	_road_width_panel.apply_requested.connect(_on_road_width_apply_requested)
	_road_width_panel.cancel_requested.connect(_on_road_width_cancel_requested)
	_road_width_panel.set_locale(str(_i18n.locale()))
	_road_width_panel.apply_direction(ui_direction())

## Validate the opt-in building-move UI arguments and build the panel before
## the socket opens. The parsed script controls only local selection/edits and
## apply actions; no command is sent until an `apply`/`confirm` action runs.
func _prepare_move_ui() -> bool:
	if (
		_place_ui
		or not _place_hash.is_empty()
		or _chat_enabled
		or _settlement_ui
		or _time_vote_enabled
		or _move_enabled
		or _content_definition_enabled
		or _recipe_ui
		or _road_width_ui
		or _reuse_world
		or _skip_roads
	):
		_fail("move_ui_conflict")
		return false
	var parsed := _parse_move_ui_script(_move_ui_script)
	if not bool(parsed.get("ok", false)):
		_fail("move_ui_script_%s" % str(parsed.get("error", "invalid")))
		return false
	_move_ui_actions = parsed.get("actions", [])
	if _move_ui_actions.size() > MOVE_UI_MAX_ACTIONS:
		_fail("move_ui_script_too_long")
		return false
	if _smoke and _move_ui_actions.is_empty():
		_fail("move_ui_script_empty")
		return false
	_build_move_ui_panel()
	return true

## Parse `select:<id>;prev;next;move:<x>,<z>;nudge:<dx>,<dz>;rotate:<deg>;
## apply|confirm;cancel` (also `|`-separated). Coordinates are finite and
## bounded to ±1,000,000 m, then snapped to the shared 1 m placement grid;
## rotations must be multiples of 90° and normalize to 0/90/180/270.
func _parse_move_ui_script(text: String) -> Dictionary:
	var actions: Array = []
	if text.strip_edges().is_empty():
		return {"ok": true, "error": "", "actions": actions}
	var normalized := text.replace("|", ";")
	for raw in normalized.split(";", true):
		var token := str(raw).strip_edges()
		if token.is_empty():
			return {"ok": false, "error": "empty_action", "actions": []}
		if token == "apply" or token == "confirm" or token == "cancel" \
				or token == "prev" or token == "next":
			var kind := "apply" if token == "confirm" else token
			actions.append({"kind": kind})
			continue
		if token.begins_with("select:"):
			var id_text := token.substr(7).strip_edges()
			if not id_text.is_valid_int():
				return {"ok": false, "error": "select_invalid", "actions": []}
			var placement_id := id_text.to_int()
			if placement_id < 1 or placement_id > MOVE_UI_MAX_BUILDING_ID:
				return {"ok": false, "error": "select_invalid", "actions": []}
			actions.append({"kind": "select", "id": placement_id})
			continue
		if token.begins_with("move:"):
			var move_parts := token.substr(5).split(",", true)
			if move_parts.size() != 2:
				return {"ok": false, "error": "move_invalid", "actions": []}
			var move_x := _parse_move_ui_coord(str(move_parts[0]))
			var move_z := _parse_move_ui_coord(str(move_parts[1]))
			if not bool(move_x.get("ok", false)) or not bool(move_z.get("ok", false)):
				return {"ok": false, "error": "move_invalid", "actions": []}
			actions.append({
				"kind": "move",
				"x": float(move_x.get("value", 0.0)),
				"z": float(move_z.get("value", 0.0)),
			})
			continue
		if token.begins_with("nudge:"):
			var nudge_parts := token.substr(6).split(",", true)
			if nudge_parts.size() != 2:
				return {"ok": false, "error": "nudge_invalid", "actions": []}
			var dx_text := str(nudge_parts[0]).strip_edges()
			var dz_text := str(nudge_parts[1]).strip_edges()
			if not dx_text.is_valid_int() or not dz_text.is_valid_int():
				return {"ok": false, "error": "nudge_invalid", "actions": []}
			var dx := dx_text.to_int()
			var dz := dz_text.to_int()
			if absi(dx) > 1000000 or absi(dz) > 1000000:
				return {"ok": false, "error": "nudge_invalid", "actions": []}
			actions.append({"kind": "nudge", "dx": dx, "dz": dz})
			continue
		if token.begins_with("rotate:"):
			var rotation_text := token.substr(7).strip_edges()
			if not rotation_text.is_valid_int():
				return {"ok": false, "error": "rotate_invalid", "actions": []}
			var rotation := PlacementUI.canonical_rotation(rotation_text.to_int())
			if rotation < 0:
				return {"ok": false, "error": "rotate_invalid", "actions": []}
			actions.append({"kind": "rotate", "rotation": rotation})
			continue
		return {"ok": false, "error": "action_invalid", "actions": []}
	if actions.size() > MOVE_UI_MAX_ACTIONS:
		return {"ok": false, "error": "too_long", "actions": []}
	return {"ok": true, "error": "", "actions": actions}

## Parse and grid-snap one absolute target coordinate for `move:<x>,<z>`.
func _parse_move_ui_coord(text: String) -> Dictionary:
	var trimmed := text.strip_edges()
	if trimmed.is_empty() or not trimmed.is_valid_float():
		return {"ok": false, "value": 0.0}
	var value := trimmed.to_float()
	if not is_finite(value) or absf(value) > MOVE_UI_MAX_COORD:
		return {"ok": false, "value": 0.0}
	var snapped := clampf(
		roundf(value / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	return {"ok": true, "value": snapped}

func _build_move_ui_panel() -> void:
	_move_ui_layer = CanvasLayer.new()
	_move_ui_layer.name = "WorldClientMoveUI"
	_move_ui_layer.layer = MOVE_UI_LAYER
	add_child(_move_ui_layer)
	_move_ui_panel = MoveUIPanel.new()
	_move_ui_panel.name = "WorldClientMoveUIPanel"
	_move_ui_panel.anchor_left = 1.0
	_move_ui_panel.anchor_right = 1.0
	_move_ui_panel.anchor_top = 0.0
	_move_ui_panel.anchor_bottom = 0.0
	_move_ui_panel.offset_left = -MOVE_UI_PANEL_WIDTH - MOVE_UI_MARGIN
	_move_ui_panel.offset_right = -MOVE_UI_MARGIN
	_move_ui_panel.offset_top = MOVE_UI_MARGIN
	_move_ui_panel.offset_bottom = MOVE_UI_MARGIN
	_move_ui_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_move_ui_panel.grow_vertical = Control.GROW_DIRECTION_END
	_move_ui_panel.visible = false
	_move_ui_layer.add_child(_move_ui_panel)
	_move_ui_panel.building_step_requested.connect(_on_move_ui_building_step_requested)
	_move_ui_panel.pending_changed.connect(_on_move_ui_pending_changed)
	_move_ui_panel.apply_requested.connect(_on_move_ui_apply_requested)
	_move_ui_panel.cancel_requested.connect(_on_move_ui_cancel_requested)
	_move_ui_panel.set_locale(str(_i18n.locale()))
	_move_ui_panel.apply_direction(ui_direction())

## Extend the shared `PlacementUI.parse_script` grammar with `lock`, `unlock`,
## and `locks`, plus optional `lock:<hash>`/`unlock:<hash>` targets. The tokens
## are parsed as `cancel` so the shared parser owns every other validation and
## error index, then restored by position. Empty segments are skipped by the
## shared parser, so only non-empty tokens are walked.
func _parse_place_ui_script(text: String) -> Dictionary:
	var source: Array = text.split(";", true)
	var transformed: Array = []
	var kinds: Array = []
	var hashes: Array = []
	for raw in source:
		var token := str(raw).strip_edges()
		var kind := ""
		var hash := ""
		if token == "lock" or token == "unlock" or token == "locks":
			kind = token
		elif token.begins_with("lock:") or token.begins_with("unlock:"):
			kind = token.get_slice(":", 0)
			hash = PlacementUI.canonical_hash(token.substr(token.find(":") + 1))
			if hash.is_empty():
				return {"ok": false, "error": "action_invalid", "actions": []}
		if kind.is_empty():
			transformed.append(raw)
			kinds.append("")
			hashes.append("")
		else:
			transformed.append("cancel")
			kinds.append(kind)
			hashes.append(hash)
	var parsed := PlacementUI.parse_script(";".join(transformed))
	if not bool(parsed.get("ok", false)):
		return parsed
	var actions: Array = parsed.get("actions", [])
	var kind_index := 0
	for token_index in range(source.size()):
		if str(source[token_index]).strip_edges().is_empty():
			continue
		if kind_index >= actions.size():
			return {"ok": false, "error": "action_%d_invalid" % token_index, "actions": []}
		if not str(kinds[token_index]).is_empty():
			var action := {"kind": str(kinds[token_index])}
			if not str(hashes[token_index]).is_empty():
				action["hash"] = str(hashes[token_index])
			actions[kind_index] = action
		kind_index += 1
	return {"ok": true, "error": "", "actions": actions}

## Validate the opt-in chat arguments and build the transcript model before the
## socket opens. A bad script fails fast with `chat_script_invalid`; the chat
## probe cannot be combined with either placement flow because it skips the
## zero-view step those flows depend on. Listener mode requires an expected
## text and rejects the scripted/placement combinations it cannot run.
func _prepare_chat() -> bool:
	if _chat_reconnect and _chat_listen:
		_fail("chat_mode_conflict")
		return false
	if _chat_reconnect:
		if _place_ui or _recipe_ui or _road_width_ui or _move_ui or not _place_hash.is_empty():
			_fail("chat_conflict")
			return false
		if _chat_script_given:
			_fail("chat_reconnect_script")
			return false
		_chat_panel = ChatScene.instantiate()
		var reconnect_result: Dictionary = _chat_panel.draft(_chat_reconnect_text)
		if not bool(reconnect_result.get("ok", false)):
			_fail("chat_reconnect_text_invalid")
			return false
		_chat_reconnect_text = str(
			reconnect_result.get("command", {}).get("text", "")
		)
		_chat_panel.command_issued.connect(_on_chat_command)
		if not _smoke and DisplayServer.get_name() != "headless":
			_mount_chat_panel()
		return true
	if _chat_listen:
		if _place_ui or _recipe_ui or _road_width_ui or _move_ui or not _place_hash.is_empty() or _chat_script_given:
			_fail("chat_listen_conflict")
			return false
		if _chat_expect.strip_edges().is_empty():
			_fail("chat_expect_missing")
			return false
		_chat_panel = ChatScene.instantiate()
		var expect_result: Dictionary = _chat_panel.draft(_chat_expect)
		if not bool(expect_result.get("ok", false)):
			_fail("chat_expect_invalid")
			return false
		_chat_expect = str(expect_result.get("command", {}).get("text", ""))
		_chat_panel.command_issued.connect(_on_chat_command)
		return true
	_chat_panel = ChatScene.instantiate()
	var parsed := _parse_chat_script(_chat_script)
	if not bool(parsed.get("ok", false)):
		_fail("chat_script_invalid")
		return false
	_chat_actions = parsed.get("actions", [])
	if _place_ui or _recipe_ui or _road_width_ui or _move_ui or not _place_hash.is_empty():
		_fail("chat_conflict")
		return false
	_chat_panel.command_issued.connect(_on_chat_command)
	if not _smoke and DisplayServer.get_name() != "headless":
		_mount_chat_panel()
	return true

## Parse `say:<text>|poll|...` into ordered actions. Each `say` text is checked
## with the panel's `draft`, which mirrors the server's trim/length/control
## rules, so an invalid script never reaches the wire.
func _parse_chat_script(text: String) -> Dictionary:
	var actions: Array = []
	if text.strip_edges().is_empty():
		return {"ok": false, "actions": actions}
	for raw in text.split("|", true):
		var action := raw.strip_edges()
		if action == "poll":
			actions.append({"type": "poll"})
			continue
		if not action.begins_with("say:"):
			return {"ok": false, "actions": actions}
		var message := action.substr(4).strip_edges()
		if message.is_empty():
			return {"ok": false, "actions": actions}
		var draft: Dictionary = _chat_panel.draft(message)
		if not bool(draft.get("ok", false)):
			return {"ok": false, "actions": actions}
		var command: Dictionary = draft.get("command", {})
		actions.append({"type": "say", "text": str(command.get("text", ""))})
	if actions.is_empty() or actions.size() > CHAT_MAX_ACTIONS:
		return {"ok": false, "actions": actions}
	return {"ok": true, "actions": actions}

## Mount the developer panel bottom-left. `chat_panel.gd` runs its own headless
## smoke when `_ready` sees `--smoke`, so the smoke path keeps the panel as a
## tree-less model and only a real display gets a mounted Control.
func _mount_chat_panel() -> void:
	var layer := CanvasLayer.new()
	layer.name = "WorldClientChat"
	layer.layer = CHAT_LAYER
	add_child(layer)
	_chat_panel.name = "WorldClientChatPanel"
	layer.add_child(_chat_panel)
	_chat_panel.anchor_left = 0.0
	_chat_panel.anchor_top = 1.0
	_chat_panel.anchor_right = 0.0
	_chat_panel.anchor_bottom = 1.0
	_chat_panel.offset_left = CHAT_MARGIN
	_chat_panel.offset_top = -CHAT_PANEL_HEIGHT - CHAT_MARGIN
	_chat_panel.offset_right = CHAT_MARGIN + CHAT_PANEL_WIDTH
	_chat_panel.offset_bottom = -CHAT_MARGIN

## Validate the opt-in settlement readout arguments before opening the socket.
## The script is parsed up front so a typo fails fast with the requested stable
## marker. Settlement mode skips the zero-view probe, so it cannot be combined
## with the placement/chat modes that own the post-view flow.
func _prepare_settlement_ui() -> bool:
	if _place_ui or _recipe_ui or _road_width_ui or _move_ui or not _place_hash.is_empty() or _chat_enabled:
		_fail("settlement_ui_conflict")
		return false
	var parsed := _parse_settlement_script(_settlement_script)
	if not bool(parsed.get("ok", false)):
		_fail("settlement_script_invalid")
		return false
	_settlement_actions = parsed.get("actions", [])
	if _settlement_actions.is_empty() or _settlement_actions.size() > SETTLEMENT_MAX_ACTIONS:
		_fail("settlement_script_invalid")
		return false
	_build_settlement_panel()
	return true

## Parse `found:<name>[:x,z]|list|at:<x,z>` into ordered read-only actions.
## Empty segments, an empty name, a colon suffix that is not an integer pair,
## and unknown tokens all reject the whole script.
func _parse_settlement_script(text: String) -> Dictionary:
	var actions: Array = []
	if text.strip_edges().is_empty():
		return {"ok": false, "actions": actions}
	for raw in text.split("|", true):
		var token := str(raw).strip_edges()
		if token.is_empty():
			return {"ok": false, "actions": actions}
		if token == "list":
			actions.append({"type": "list"})
			continue
		if token.begins_with("list:"):
			var list_parts := token.substr(5).split(":", true)
			if list_parts.size() != 2:
				return {"ok": false, "actions": actions}
			var list_after_text := str(list_parts[0]).strip_edges()
			var list_limit_text := str(list_parts[1]).strip_edges()
			if not list_after_text.is_valid_int() or not list_limit_text.is_valid_int():
				return {"ok": false, "actions": actions}
			var list_after := list_after_text.to_int()
			var list_limit := list_limit_text.to_int()
			if list_after < 0 or list_limit < 1 or list_limit > SETTLEMENT_LIST_PAGE_MAX:
				return {"ok": false, "actions": actions}
			actions.append({"type": "list", "after": list_after, "limit": list_limit})
			continue
		if token.begins_with("at:"):
			var at_coords := _parse_settlement_coords(token.substr(3))
			if at_coords.is_empty():
				return {"ok": false, "actions": actions}
			actions.append({"type": "at", "x": at_coords[0], "z": at_coords[1]})
			continue
		if token.begins_with("found:"):
			var rest := token.substr(6)
			var name := rest
			var x := 0
			var z := 0
			var split := rest.rfind(":")
			if split >= 0:
				var found_coords := _parse_settlement_coords(rest.substr(split + 1))
				if found_coords.is_empty():
					return {"ok": false, "actions": actions}
				name = rest.substr(0, split)
				x = found_coords[0]
				z = found_coords[1]
			name = name.strip_edges()
			if not _settlement_name_valid(name):
				return {"ok": false, "actions": actions}
			actions.append({"type": "found", "name": name, "x": x, "z": z})
			continue
		if token == "release" or token == "claim":
			actions.append({"type": token})
			continue
		if token.begins_with("rename:"):
			var rename := token.substr(7).strip_edges()
			if not _settlement_name_valid(rename):
				return {"ok": false, "actions": actions}
			actions.append({"type": "rename", "name": rename})
			continue
		if token.begins_with("set_tax:"):
			var tax_text := token.substr(8).strip_edges()
			if not tax_text.is_valid_int():
				return {"ok": false, "actions": actions}
			var tax := tax_text.to_int()
			if tax < 0 or tax > 100:
				return {"ok": false, "actions": actions}
			actions.append({"type": "set_tax", "rate": tax})
			continue
		if token.begins_with("invite:"):
			var invite_rest := token.substr(7)
			var invite_parts := invite_rest.split(":", true)
			if invite_parts.size() < 1 or invite_parts.size() > 2:
				return {"ok": false, "actions": actions}
			var invite_player := _parse_settlement_player(str(invite_parts[0]))
			if invite_player < 1:
				return {"ok": false, "actions": actions}
			var invite_role := "member"
			if invite_parts.size() == 2:
				invite_role = _parse_settlement_role(str(invite_parts[1]))
				if invite_role.is_empty():
					return {"ok": false, "actions": actions}
			actions.append({"type": "invite", "player": invite_player, "role": invite_role})
			continue
		if token.begins_with("set_role:"):
			var role_parts := token.substr(9).split(":", true)
			if role_parts.size() != 2:
				return {"ok": false, "actions": actions}
			var role_player := _parse_settlement_player(str(role_parts[0]))
			var role := _parse_settlement_role(str(role_parts[1]))
			if role_player < 1 or role.is_empty():
				return {"ok": false, "actions": actions}
			actions.append({"type": "set_role", "player": role_player, "role": role})
			continue
		if token.begins_with("remove:"):
			var remove_player := _parse_settlement_player(token.substr(7))
			if remove_player < 1:
				return {"ok": false, "actions": actions}
			actions.append({"type": "remove", "player": remove_player})
			continue
		if token.begins_with("transfer:"):
			var transfer_player := _parse_settlement_player(token.substr(9))
			if transfer_player < 1:
				return {"ok": false, "actions": actions}
			actions.append({"type": "transfer", "player": transfer_player})
			continue
		return {"ok": false, "actions": actions}
	if actions.is_empty() or actions.size() > SETTLEMENT_MAX_ACTIONS:
		return {"ok": false, "actions": actions}
	return {"ok": true, "actions": actions}

## Return `[x, z]` for a canonical integer pair, or `[]` when either component
## is missing, non-integer, or outside the server's practical coordinate range.
func _parse_settlement_coords(text: String) -> Array:
	var parts := text.split(",", true)
	if parts.size() != 2:
		return []
	var x_text := str(parts[0]).strip_edges()
	var z_text := str(parts[1]).strip_edges()
	if not x_text.is_valid_int() or not z_text.is_valid_int():
		return []
	var x := x_text.to_int()
	var z := z_text.to_int()
	if absi(x) > SETTLEMENT_MAX_COORD or absi(z) > SETTLEMENT_MAX_COORD:
		return []
	return [x, z]

## Mirror the core's settlement name rule: 1–48 characters, no control chars.
func _settlement_name_valid(name: String) -> bool:
	if name.is_empty() or name.length() > SETTLEMENT_MAX_NAME_CHARS:
		return false
	for index in range(name.length()):
		var codepoint := name.unicode_at(index)
		if codepoint < 32 or codepoint == 127:
			return false
	return true

func _parse_settlement_player(text: String) -> int:
	var trimmed := text.strip_edges()
	if not trimmed.is_valid_int():
		return 0
	var player := trimmed.to_int()
	return player if player > 0 else 0

func _parse_settlement_role(text: String) -> String:
	var role := text.strip_edges().to_lower()
	if role == "manager" or role == "builder" or role == "member":
		return role
	return ""

## Strict argument check for the opt-in time-vote flags. Unknown `--time-vote*`
## flags, duplicate flags, missing script values, and a script without the
## enabling flag fail before any socket is opened.
func _check_time_vote_args(args: PackedStringArray) -> String:
	var seen: Dictionary = {}
	for index in range(args.size()):
		var arg := str(args[index])
		if not arg.begins_with("--time-vote"):
			continue
		if arg == "--time-vote" or arg == "--time-vote-peer":
			if seen.has(arg):
				return "time_vote_flag_duplicate"
			seen[arg] = true
			continue
		if arg == "--time-vote-script":
			if seen.has(arg):
				return "time_vote_flag_duplicate"
			if index + 1 >= args.size() or str(args[index + 1]).begins_with("--"):
				return "time_vote_script_missing"
			seen[arg] = true
			continue
		return "time_vote_unknown_flag"
	if seen.has("--time-vote-script") and not seen.has("--time-vote") and not seen.has("--time-vote-peer"):
		return "time_vote_flag_missing"
	return ""

## Validate the time-vote script and create the real developer panel model
## before the socket opens. Any conflict with the other opt-in flows fails
## fast with a stable code.
func _prepare_time_vote() -> bool:
	if (
		_place_ui
		or not _place_hash.is_empty()
		or _chat_enabled
		or _settlement_ui
		or _move_enabled
		or _recipe_ui
		or _road_width_ui
		or _move_ui
	):
		_fail("time_vote_conflict")
		return false
	var parsed := _parse_time_vote_script(_time_vote_script)
	if not bool(parsed.get("ok", false)):
		_fail("time_vote_script_%s" % str(parsed.get("error", "invalid")))
		return false
	_time_vote_actions = parsed.get("actions", [])
	_time_vote_panel = TimeVoteScene.instantiate()
	_time_vote_panel.name = "WorldClientTimeVotePanel"
	_time_vote_panel.visible = false
	_hud_layer.add_child(_time_vote_panel)
	_time_vote_panel.command_issued.connect(_on_time_vote_panel_command)
	attach_time_vote_panel(_time_vote_panel)
	return true

## Parse and strictly validate `call_pause;yes;wait:<path>;...`. Both `;` and
## `|` are accepted as separators; empty segments and any unknown action reject
## the whole script before connect.
func _parse_time_vote_script(text: String) -> Dictionary:
	var actions: Array = []
	if text.strip_edges().is_empty():
		return {"ok": false, "error": "empty", "actions": actions}
	var normalized := text.replace("|", ";")
	for raw in normalized.split(";", true):
		var token := str(raw).strip_edges()
		if token.is_empty():
			return {"ok": false, "error": "empty_action", "actions": actions}
		if token in TIME_VOTE_SCRIPT_ACTIONS:
			match token:
				"call_pause":
					actions.append({
						"kind": "time_vote",
						"label": "call_pause",
						"command": {"type": "time_vote", "action": "call", "time": "pause"},
					})
				"call_resume":
					actions.append({
						"kind": "time_vote",
						"label": "call_resume",
						"command": {"type": "time_vote", "action": "call", "time": "resume"},
					})
				"yes":
					actions.append({
						"kind": "time_vote",
						"label": "yes",
						"command": {"type": "time_vote", "action": "yes", "time": null},
					})
				"no":
					actions.append({
						"kind": "time_vote",
						"label": "no",
						"command": {"type": "time_vote", "action": "no", "time": null},
					})
				"cancel":
					actions.append({
						"kind": "time_vote",
						"label": "cancel",
						"command": {"type": "time_vote", "action": "cancel", "time": null},
					})
			continue
		if token.begins_with("wait:"):
			var path := token.substr(5).strip_edges()
			if path.is_empty():
				return {"ok": false, "error": "wait_path_invalid", "actions": actions}
			for char_index in range(path.length()):
				var codepoint := path.unicode_at(char_index)
				if codepoint < 32 or codepoint == 127:
					return {"ok": false, "error": "wait_path_invalid", "actions": actions}
			actions.append({"kind": "wait", "path": path})
			continue
		return {"ok": false, "error": "action_invalid", "actions": actions}
	if actions.is_empty() or actions.size() > TIME_VOTE_MAX_ACTIONS:
		return {"ok": false, "error": "too_long", "actions": actions}
	return {"ok": true, "error": "", "actions": actions}

func _time_vote_begin() -> void:
	_time_vote_action_index = 0
	_time_vote_actions_run = 0
	_time_vote_accepted = 0
	_time_vote_rejected = 0
	_time_vote_has_status = false
	_time_vote_last_server_checksum = ""
	_time_vote_current_action = ""
	_time_vote_current_index = -1
	_time_vote_wait_path = ""
	_time_vote_transcript.clear()
	if _time_vote_panel != null:
		_time_vote_panel.clear_error()
	_set_status("Time-vote script starting.")
	_time_vote_advance()

## Dispatch the next scripted action. `wait:<path>` is a bounded local trigger
## wait and sends nothing; every other token goes over the socket as one
## authoritative `time_vote` command and waits for `time_vote_status`/`reject`.
func _time_vote_advance() -> void:
	while _time_vote_action_index < _time_vote_actions.size():
		var action: Dictionary = _time_vote_actions[_time_vote_action_index]
		var kind := str(action.get("kind", ""))
		if kind == "wait":
			var path := str(action.get("path", ""))
			if FileAccess.file_exists(path):
				_time_vote_action_index += 1
				continue
			_time_vote_wait_path = path
			_phase = Phase.TIME_VOTE_WAIT_FILE
			_set_status("Time-vote trigger wait: %s." % path)
			_arm_deadline(_timeout_ms)
			return
		if kind != "time_vote":
			_fail("time_vote_script_invalid")
			return
		var command: Dictionary = action.get("command", {})
		_time_vote_current_action = str(action.get("label", ""))
		_time_vote_current_index = _time_vote_actions_run
		_time_vote_actions_run += 1
		_time_vote_action_index += 1
		if not _send(command.duplicate(true)):
			return
		_phase = Phase.TIME_VOTE_REPLY_WAIT
		_set_status("Time-vote action: %s." % _time_vote_current_action)
		_arm_deadline(_timeout_ms)
		return
	_time_vote_begin_refresh()

## Ask for a fresh authoritative view/snapshot after the script. Vote results
## never mutate local pause state; the snapshot `paused` field is the only
## source the HUD and panel mirror.
func _time_vote_begin_refresh() -> void:
	_set_status("Time-vote script complete; refreshing the authoritative snapshot.")
	if not _send({
		"type": "set_interest",
		"center_x": _center.x,
		"center_z": _center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.TIME_VOTE_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

func _on_time_vote_panel_command(command: Dictionary) -> void:
	if not _time_vote_enabled or _finished:
		return
	if str(command.get("type", "")) != "time_vote":
		return
	if _phase == Phase.DISCONNECT_SENT or _phase == Phase.TIME_VOTE_WAIT_FILE:
		return
	if not _send(command):
		return
	_time_vote_current_action = "panel:%s" % str(command.get("action", "?"))
	_time_vote_current_index = _time_vote_actions_run
	_time_vote_actions_run += 1
	_phase = Phase.TIME_VOTE_REPLY_WAIT
	_arm_deadline(_timeout_ms)

func _time_vote_integral(value: Variant) -> bool:
	if typeof(value) == TYPE_INT:
		return true
	if typeof(value) == TYPE_FLOAT:
		return is_finite(value) and value == floorf(value)
	return false

## Parse and validate one protocol `TimeVoteStatus` dictionary. JSON numbers
## decode as floats in Godot, so only integral non-negative numbers pass.
func _read_time_vote_status(message: Dictionary) -> Dictionary:
	for key in [
		"vote_id", "yes", "no", "online", "started_tick", "ends_tick",
		"cooldown_until", "clock"
	]:
		var raw: Variant = message.get(key, null)
		if not _time_vote_integral(raw) or int(raw) < 0:
			return {"ok": false, "error": "time_vote_status_invalid"}
	var state := str(message.get("state", ""))
	if not state in ["idle", "open", "passed", "failed", "cancelled"]:
		return {"ok": false, "error": "time_vote_status_invalid"}
	var action_raw: Variant = message.get("action", null)
	if action_raw != null and typeof(action_raw) != TYPE_STRING:
		return {"ok": false, "error": "time_vote_status_invalid"}
	var action := "" if action_raw == null else str(action_raw)
	if action != "" and action != "pause" and action != "resume":
		return {"ok": false, "error": "time_vote_status_invalid"}
	if typeof(message.get("initiator", null)) != TYPE_STRING:
		return {"ok": false, "error": "time_vote_status_invalid"}
	if typeof(message.get("paused", null)) != TYPE_BOOL:
		return {"ok": false, "error": "time_vote_status_invalid"}
	var checksum := str(message.get("checksum", ""))
	if not _is_hex16(checksum):
		return {"ok": false, "error": "time_vote_status_invalid"}
	return {
		"ok": true,
		"error": "",
		"vote_id": int(message.get("vote_id", 0)),
		"state": state,
		"action": action,
		"initiator": str(message.get("initiator", "")),
		"yes": int(message.get("yes", 0)),
		"no": int(message.get("no", 0)),
		"online": int(message.get("online", 0)),
		"started_tick": int(message.get("started_tick", 0)),
		"ends_tick": int(message.get("ends_tick", 0)),
		"cooldown_until": int(message.get("cooldown_until", 0)),
		"paused": bool(message.get("paused", false)),
		"clock": int(message.get("clock", 0)),
		"checksum": checksum,
	}

## Confirm the real panel's rendered snapshot matches the authoritative status
## fields the client just fed it, including derived window/cooldown values.
func _verify_time_vote_panel(parsed: Dictionary) -> String:
	var snapshot: Dictionary = _time_vote_panel.snapshot()
	if int(snapshot.get("vote_id", -1)) != int(parsed.get("vote_id", -1)):
		return "time_vote_panel_vote_id"
	if str(snapshot.get("state", "")) != str(parsed.get("state", "")):
		return "time_vote_panel_state"
	if str(snapshot.get("target", "")) != str(parsed.get("action", "")):
		return "time_vote_panel_action"
	if str(snapshot.get("initiator", "")) != str(parsed.get("initiator", "")):
		return "time_vote_panel_initiator"
	if int(snapshot.get("yes", -1)) != int(parsed.get("yes", -1)):
		return "time_vote_panel_yes"
	if int(snapshot.get("no", -1)) != int(parsed.get("no", -1)):
		return "time_vote_panel_no"
	if int(snapshot.get("online", -1)) != int(parsed.get("online", -1)):
		return "time_vote_panel_online"
	if int(snapshot.get("clock", -1)) != int(parsed.get("clock", -1)):
		return "time_vote_panel_clock"
	if bool(snapshot.get("paused", not bool(parsed.get("paused", false)))) != bool(parsed.get("paused", false)):
		return "time_vote_panel_paused"
	if str(snapshot.get("server_checksum", "")) != str(parsed.get("checksum", "")):
		return "time_vote_panel_checksum"
	var clock := int(parsed.get("clock", 0))
	var expected_end := 0
	if str(parsed.get("state", "")) == "open":
		expected_end = maxi(int(parsed.get("ends_tick", 0)) - clock, 0)
	if int(snapshot.get("ticks_to_end", -1)) != expected_end:
		return "time_vote_panel_window"
	var expected_cooldown := maxi(int(parsed.get("cooldown_until", 0)) - clock, 0)
	if int(snapshot.get("cooldown_remaining", -1)) != expected_cooldown:
		return "time_vote_panel_cooldown"
	return ""

func _on_time_vote_status(message: Dictionary) -> void:
	if not _time_vote_enabled:
		_fail("unexpected_message_time_vote_status")
		return
	if _phase != Phase.TIME_VOTE_REPLY_WAIT:
		_fail("time_vote_status_in_%s" % _phase_name())
		return
	if _time_vote_panel == null:
		_fail("time_vote_panel_missing")
		return
	var parsed := _read_time_vote_status(message)
	if not bool(parsed.get("ok", false)):
		_fail(str(parsed.get("error", "time_vote_status_invalid")))
		return
	_time_vote_panel.clear_error()
	_time_vote_panel.set_status(message)
	var mismatch := _verify_time_vote_panel(parsed)
	if not mismatch.is_empty():
		_fail(mismatch)
		return
	_time_vote_accepted += 1
	_time_vote_has_status = true
	_time_vote_last_server_checksum = str(parsed.get("checksum", ""))
	var target := str(parsed.get("action", ""))
	if target.is_empty():
		target = "none"
	var state := str(parsed.get("state", ""))
	var paused_text := "true" if bool(parsed.get("paused", false)) else "false"
	print(
		"MP_TIME_VOTE_STEP index=%d action=%s ok=1 vote_id=%d state=%s target=%s yes=%d no=%d online=%d paused=%s server_checksum=%s"
		% [
			_time_vote_current_index,
			_time_vote_current_action,
			int(parsed.get("vote_id", 0)),
			state,
			target,
			int(parsed.get("yes", 0)),
			int(parsed.get("no", 0)),
			int(parsed.get("online", 0)),
			paused_text,
			str(parsed.get("checksum", "")),
		]
	)
	_time_vote_transcript.append(
		"status|action=%s|vote_id=%d|state=%s|target=%s|initiator=%s|yes=%d|no=%d|online=%d|paused=%s|server_checksum=%s"
		% [
			_time_vote_current_action,
			int(parsed.get("vote_id", 0)),
			state,
			target,
			str(parsed.get("initiator", "")),
			int(parsed.get("yes", 0)),
			int(parsed.get("no", 0)),
			int(parsed.get("online", 0)),
			paused_text,
			str(parsed.get("checksum", "")),
		]
	)
	_set_status("Time-vote status: %s." % state)
	_time_vote_advance()

## Record a server refusal deterministically: no vote state is invented, the
## panel shows the stable code-keyed error line, and the script advances.
func _on_time_vote_reject(message: Dictionary) -> void:
	if _phase != Phase.TIME_VOTE_REPLY_WAIT:
		_fail("time_vote_reject_in_%s" % _phase_name())
		return
	if _time_vote_panel == null:
		_fail("time_vote_panel_missing")
		return
	var code := str(message.get("code", ""))
	if code.is_empty():
		_fail("time_vote_reject_code")
		return
	_time_vote_panel.set_error(code, str(message.get("message", "")))
	var snapshot: Dictionary = _time_vote_panel.snapshot()
	if str(snapshot.get("error_code", "")) != code:
		_fail("time_vote_panel_error_mismatch")
		return
	_time_vote_rejected += 1
	print(
		"MP_TIME_VOTE_REJECT index=%d action=%s code=%s"
		% [_time_vote_current_index, _time_vote_current_action, code]
	)
	_time_vote_transcript.append(
		"reject|action=%s|code=%s" % [_time_vote_current_action, code]
	)
	_set_status("Time-vote rejected: %s." % code)
	_time_vote_advance()

func _time_vote_digest() -> String:
	var lines: Array = _time_vote_transcript.duplicate()
	lines.append(
		"snapshot|paused=%s|tick=%d|world_checksum=%s"
		% [
			"true" if _last_paused else "false",
			_last_tick,
			_last_checksum,
		]
	)
	return "\n".join(lines).sha256_text().substr(0, 16)

func _time_vote_marker_text() -> String:
	var state := "none"
	var target := "none"
	var initiator := "none"
	var vote_id := 0
	var yes := 0
	var no := 0
	var online := 0
	if _time_vote_has_status and _time_vote_panel != null:
		var snapshot: Dictionary = _time_vote_panel.snapshot()
		state = str(snapshot.get("state", ""))
		if state.is_empty():
			state = "none"
		target = str(snapshot.get("target", ""))
		if target.is_empty():
			target = "none"
		initiator = str(snapshot.get("initiator", ""))
		if initiator.is_empty():
			initiator = "none"
		vote_id = int(snapshot.get("vote_id", 0))
		yes = int(snapshot.get("yes", 0))
		no = int(snapshot.get("no", 0))
		online = int(snapshot.get("online", 0))
	var server_checksum := _time_vote_last_server_checksum
	if server_checksum.is_empty():
		server_checksum = "none"
	return (
		"MP_TIME_VOTE status=ok mode=%s actions=%d accepted=%d rejected=%d vote_id=%d state=%s action=%s initiator=%s yes=%d no=%d online=%d paused=%s server_checksum=%s checksum=%s"
		% [
			"peer" if _time_vote_peer else "main",
			_time_vote_actions_run,
			_time_vote_accepted,
			_time_vote_rejected,
			vote_id,
			state,
			target,
			initiator,
			yes,
			no,
			online,
			"true" if _last_paused else "false",
			server_checksum,
			_time_vote_digest(),
		]
	)

## Print the additive marker after the authoritative snapshot refresh, then
## let the normal clean disconnect/goodbye path print `MP_WORLD_CLIENT_DONE`.
func _time_vote_finish() -> void:
	if _time_vote_panel == null:
		_fail("time_vote_panel_missing")
		return
	if bool(_time_vote_panel.snapshot().get("paused", not _last_paused)) != _last_paused:
		_fail("time_vote_panel_paused_mismatch")
		return
	_time_vote_marker = _time_vote_marker_text()
	print(_time_vote_marker)
	_set_status("Time-vote exchange complete; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

# --- Opt-in structured content definitions --------------------------------

## Parse and strictly validate `--content-definition kind:id` (repeatable) and
## `--content-definition-script "kind:id;..."`. Returns the ordered queries or
## a stable error before the socket opens.
func _parse_content_definition_args(args: PackedStringArray) -> Dictionary:
	var queries: Array = []
	var seen_queries: Dictionary = {}
	var script_seen := false
	var index := 0
	while index < args.size():
		var arg := str(args[index])
		if arg == "--content-definition-script":
			if script_seen:
				return {"error": "content_definition_flag_duplicate", "queries": []}
			script_seen = true
			if index + 1 >= args.size() or str(args[index + 1]).begins_with("--"):
				return {"error": "content_definition_value_missing", "queries": []}
			var script := str(args[index + 1])
			if script.strip_edges().is_empty():
				return {"error": "content_definition_script_empty", "queries": []}
			var normalized := script.replace("|", ";")
			for raw in normalized.split(";", true):
				var token := str(raw).strip_edges()
				if token.is_empty():
					return {"error": "content_definition_script_invalid", "queries": []}
				var parsed := _parse_content_definition_token(token)
				if not bool(parsed.get("ok", false)):
					return {
						"error": str(parsed.get("error", "content_definition_script_invalid")),
						"queries": [],
					}
				var query: Dictionary = parsed.get("query", {})
				var key := "%s|%s" % [str(query.get("kind", "")), str(query.get("id", ""))]
				if seen_queries.has(key):
					return {"error": "content_definition_query_duplicate", "queries": []}
				seen_queries[key] = true
				queries.append(query)
				if queries.size() > CONTENT_DEFINITION_MAX_QUERIES:
					return {"error": "content_definition_script_too_long", "queries": []}
			index += 2
			continue
		if arg == "--content-definition":
			if index + 1 >= args.size() or str(args[index + 1]).begins_with("--"):
				return {"error": "content_definition_value_missing", "queries": []}
			var token := str(args[index + 1]).strip_edges()
			var parsed := _parse_content_definition_token(token)
			if not bool(parsed.get("ok", false)):
				return {
					"error": str(parsed.get("error", "content_definition_script_invalid")),
					"queries": [],
				}
			var query: Dictionary = parsed.get("query", {})
			var key := "%s|%s" % [str(query.get("kind", "")), str(query.get("id", ""))]
			if seen_queries.has(key):
				return {"error": "content_definition_query_duplicate", "queries": []}
			seen_queries[key] = true
			queries.append(query)
			if queries.size() > CONTENT_DEFINITION_MAX_QUERIES:
				return {"error": "content_definition_script_too_long", "queries": []}
			index += 2
			continue
		if arg.begins_with("--content-definition"):
			return {"error": "content_definition_unknown_flag", "queries": []}
		index += 1
	if not seen_queries.is_empty() and queries.is_empty():
		return {"error": "content_definition_script_empty", "queries": []}
	return {"error": "", "queries": queries}

## Split one `kind:id` token and validate the syntax of both halves. Unknown
## kinds stay syntactically valid so the server refusal path is exercised.
func _parse_content_definition_token(token: String) -> Dictionary:
	if token.is_empty():
		return {"ok": false, "error": "content_definition_script_invalid"}
	var colon := token.find(":")
	if colon <= 0 or colon >= token.length() - 1:
		return {"ok": false, "error": "content_definition_script_invalid"}
	var kind := token.substr(0, colon)
	var id := token.substr(colon + 1)
	if not _content_definition_kind_syntax_valid(kind):
		return {"ok": false, "error": "content_definition_kind_invalid"}
	if not _content_definition_id_syntax_valid(id):
		return {"ok": false, "error": "content_definition_id_invalid"}
	return {"ok": true, "error": "", "query": {"kind": kind, "id": id}}

func _content_definition_kind_syntax_valid(kind: String) -> bool:
	if kind.is_empty() or kind.length() > 32:
		return false
	for index in range(kind.length()):
		var codepoint := kind.unicode_at(index)
		if not ((codepoint >= 97 and codepoint <= 122) or codepoint == 95):
			return false
	return true

func _content_definition_id_syntax_valid(id: String) -> bool:
	if id.is_empty() or id.length() > 128:
		return false
	var parts := id.split(":", true)
	if parts.size() != 2:
		return false
	for part in parts:
		var text := str(part)
		if text.is_empty() or text.length() > 64:
			return false
		for index in range(text.length()):
			var codepoint := text.unicode_at(index)
			var alnum := (
				(codepoint >= 48 and codepoint <= 57)
				or (codepoint >= 65 and codepoint <= 90)
				or (codepoint >= 97 and codepoint <= 122)
			)
			if not (alnum or codepoint == 45 or codepoint == 46 or codepoint == 95):
				return false
	return true

func _content_definition_begin() -> void:
	_content_definition_index = 0
	_content_definition_current = {}
	_content_definition_found = 0
	_content_definition_missing = 0
	_content_definition_bad_kind = 0
	_content_definition_lines.clear()
	_content_definition_pack_id = "none"
	_content_definition_pack_version = "none"
	_content_definition_begin_advance()

## Send the next query one at a time so replies are matched strictly in order.
func _content_definition_begin_advance() -> void:
	if _content_definition_index >= _content_definition_queries.size():
		_content_definition_finish()
		return
	var query: Dictionary = _content_definition_queries[_content_definition_index]
	_content_definition_current = query
	if not _send({
		"type": "content_definition",
		"kind": str(query.get("kind", "")),
		"id": str(query.get("id", "")),
	}):
		return
	_phase = Phase.CONTENT_DEFINITION_WAIT
	_set_status(
		"Reading content definition %d/%d."
		% [_content_definition_index + 1, _content_definition_queries.size()]
	)
	_arm_deadline(_timeout_ms)

func _content_definition_finish() -> void:
	var checksum := "\n".join(_content_definition_lines).sha256_text().substr(0, 16)
	_content_definition_marker = (
		"MP_CONTENT_DEFINITION status=ok queries=%d found=%d missing=%d bad_kind=%d"
		+ " fields=1 pack=%s pack_version=%s checksum=%s"
	) % [
		_content_definition_queries.size(),
		_content_definition_found,
		_content_definition_missing,
		_content_definition_bad_kind,
		_content_definition_pack_id,
		_content_definition_pack_version,
		checksum,
	]
	print(_content_definition_marker)
	_set_status("Content definitions verified; placing deterministic roads.")
	_refresh_hud()
	_send_next_road()

## Expected authored values for the committed Copper Age fixture and its
## missing-id shape. Every value matches the shared core `definition_value`
## serialization also used by the bridge smoke.
func _expected_content_definition(kind: String, id: String) -> Dictionary:
	var key := "%s:%s" % [kind, id]
	match key:
		"materials:copper:copper_ingot":
			return {
				"known": true,
				"found": true,
				"name": "content.material.copper_ingot",
				"definition": {
					"id": "copper:copper_ingot",
					"name_key": "content.material.copper_ingot",
					"category": "metal",
					"density_kg_m3": 8960.0,
					"color": [0.72, 0.42, 0.24],
					"cost_per_litre": 0.3,
					"tags": ["metal", "copper", "ingot", "conductive"],
					"draft": true,
				},
			}
		"props:copper:smelting_furnace":
			return {
				"known": true,
				"found": true,
				"name": "content.prop.smelting_furnace",
				"definition": {
					"id": "copper:smelting_furnace",
					"name_key": "content.prop.smelting_furnace",
					"footprint_m": [2.0, 2.0],
					"height_m": 2.4,
					"cost": 800.0,
					"allowed_rooms": ["copper:smelter_floor"],
					"tags": ["craft", "heat", "copper"],
					"draft": true,
				},
			}
		"rooms:copper:smelter_floor":
			return {
				"known": true,
				"found": true,
				"name": "content.room.smelter_floor",
				"definition": {
					"id": "copper:smelter_floor",
					"name_key": "content.room.smelter_floor",
					"category": "work",
					"min_area_m2": 30.0,
					"required_tags": ["smelter"],
					"draft": true,
				},
			}
		"recipes:copper:smelt_copper_ingot":
			return {
				"known": true,
				"found": true,
				"name": "content.recipe.smelt_copper_ingot",
				"definition": {
					"id": "copper:smelt_copper_ingot",
					"name_key": "content.recipe.smelt_copper_ingot",
					"inputs": [{"material": "copper:copper_ore", "quantity": 4}],
					"outputs": [{"material": "copper:copper_ingot", "quantity": 1}],
					"seconds": 45,
				},
			}
		"buildings:copper:smelter_house":
			return {
				"known": true,
				"found": true,
				"name": "content.building.smelter_house",
				"definition": {
					"id": "copper:smelter_house",
					"name_key": "content.building.smelter_house",
					"footprint": [3, 4],
					"stories": 1,
					"rooms": ["copper:smelter_floor", "copper:ingot_store"],
					"materials": [
						{"material": "copper:copper_ingot", "quantity": 40},
						{"material": "copper:patinated_copper_roof", "quantity": 16},
					],
				},
			}
		"tech:copper:copper_smelting":
			return {
				"known": true,
				"found": true,
				"name": "content.tech.copper_smelting",
				"definition": {
					"id": "copper:copper_smelting",
					"name_key": "content.tech.copper_smelting",
					"cost": 1200,
					"requires": [],
					"unlocks": ["copper:smelter_house"],
				},
			}
		"materials:copper:absent":
			return {"known": true, "found": false}
		_:
			return {"known": false}

func _content_json_numeric_equal(a: float, b: float) -> bool:
	return is_finite(a) and is_finite(b) and absf(a - b) <= 0.000001

func _content_json_equal(a: Variant, b: Variant) -> bool:
	var a_num := typeof(a) == TYPE_INT or typeof(a) == TYPE_FLOAT
	var b_num := typeof(b) == TYPE_INT or typeof(b) == TYPE_FLOAT
	if a_num and b_num:
		return _content_json_numeric_equal(float(a), float(b))
	if typeof(a) != typeof(b):
		return false
	if typeof(a) == TYPE_DICTIONARY:
		if a.size() != b.size():
			return false
		for key in a.keys():
			if not b.has(key):
				return false
			if not _content_json_equal(a[key], b[key]):
				return false
		return true
	if typeof(a) == TYPE_ARRAY:
		if a.size() != b.size():
			return false
		for index in range(a.size()):
			if not _content_json_equal(a[index], b[index]):
				return false
		return true
	return a == b

func _content_definition_canonical(value: Variant) -> String:
	if typeof(value) == TYPE_DICTIONARY:
		var keys: Array = value.keys()
		keys.sort_custom(func(left, right) -> bool: return str(left) < str(right))
		var parts: Array = []
		for key in keys:
			parts.append(
				"%s:%s"
				% [JSON.stringify(str(key)), _content_definition_canonical(value[key])]
			)
		return "{" + ",".join(parts) + "}"
	if typeof(value) == TYPE_ARRAY:
		var parts: Array = []
		for item in value:
			parts.append(_content_definition_canonical(item))
		return "[" + ",".join(parts) + "]"
	if typeof(value) == TYPE_FLOAT:
		if is_finite(value) and value == floorf(value) and absf(value) < 1000000000000000.0:
			return str(int(value))
		return String.num(value, 9)
	if typeof(value) == TYPE_STRING:
		return JSON.stringify(value)
	if typeof(value) == TYPE_BOOL:
		return "true" if value else "false"
	if value == null:
		return "null"
	return JSON.stringify(value)

func _on_content_definition(message: Dictionary) -> void:
	if _phase != Phase.CONTENT_DEFINITION_WAIT:
		_fail("content_definition_in_%s" % _phase_name())
		return
	var kind := str(_content_definition_current.get("kind", ""))
	var id := str(_content_definition_current.get("id", ""))
	if str(message.get("kind", "")) != kind or str(message.get("id", "")) != id:
		_fail("content_definition_echo_mismatch")
		return
	var found_value: Variant = message.get("found", null)
	if typeof(found_value) != TYPE_BOOL:
		_fail("content_definition_found_type")
		return
	var found: bool = found_value
	var source_value: Variant = message.get("source", null)
	var name_value: Variant = message.get("name", null)
	var pack_id_value: Variant = message.get("pack_id", null)
	var pack_version_value: Variant = message.get("pack_version", null)
	var definition_value: Variant = message.get("definition", null)
	for field in [
		["source", source_value],
		["name", name_value],
		["pack_id", pack_id_value],
		["pack_version", pack_version_value],
	]:
		var value: Variant = field[1]
		if value != null and typeof(value) != TYPE_STRING:
			_fail("content_definition_field_type_%s" % str(field[0]))
			return
	if definition_value != null and typeof(definition_value) != TYPE_DICTIONARY:
		_fail("content_definition_field_type_definition")
		return
	var expectation := _expected_content_definition(kind, id)
	var known := bool(expectation.get("known", false))
	if found:
		if known and not bool(expectation.get("found", false)):
			_fail("content_definition_expected_missing")
			return
		if (
			typeof(source_value) != TYPE_STRING
			or str(source_value) != "live"
			or typeof(name_value) != TYPE_STRING
			or str(name_value).is_empty()
			or typeof(pack_id_value) != TYPE_STRING
			or str(pack_id_value).is_empty()
			or typeof(pack_version_value) != TYPE_STRING
			or str(pack_version_value).is_empty()
			or typeof(definition_value) != TYPE_DICTIONARY
		):
			_fail("content_definition_found_shape")
			return
		var definition: Dictionary = definition_value
		if (
			str(definition.get("id", "")) != id
			or str(definition.get("name_key", "")) != str(name_value)
		):
			_fail("content_definition_definition_identity")
			return
		if known:
			if str(expectation.get("name", "")) != str(name_value):
				_fail("content_definition_expected_name")
				return
			if not _content_json_equal(definition, expectation.get("definition", {})):
				_fail("content_definition_expected_definition")
				return
			if str(pack_id_value) != CONTENT_DEFINITION_PACK_ID:
				_fail("content_definition_expected_pack_id")
				return
			if str(pack_version_value) != CONTENT_DEFINITION_PACK_VERSION:
				_fail("content_definition_expected_pack_version")
				return
		if (
			_content_definition_pack_id != "none"
			and (
				_content_definition_pack_id != str(pack_id_value)
				or _content_definition_pack_version != str(pack_version_value)
			)
		):
			_fail("content_definition_pack_mismatch")
			return
		_content_definition_pack_id = str(pack_id_value)
		_content_definition_pack_version = str(pack_version_value)
		_content_definition_found += 1
		_content_definition_lines.append(
			"found|%s|%s|%s|%s|%s|%s|%s"
			% [
				kind,
				id,
				str(source_value),
				str(name_value),
				str(pack_id_value),
				str(pack_version_value),
				_content_definition_canonical(definition),
			]
		)
	else:
		if known and bool(expectation.get("found", false)):
			_fail("content_definition_expected_found")
			return
		if (
			source_value != null
			or name_value != null
			or pack_id_value != null
			or pack_version_value != null
			or definition_value != null
		):
			_fail("content_definition_missing_shape")
			return
		_content_definition_missing += 1
		_content_definition_lines.append("missing|%s|%s" % [kind, id])
	_content_definition_index += 1
	_content_definition_begin_advance()

func _on_content_definition_reject(message: Dictionary) -> void:
	var kind := str(_content_definition_current.get("kind", ""))
	var id := str(_content_definition_current.get("id", ""))
	var code := str(message.get("code", ""))
	if code.is_empty():
		_fail("content_definition_reject_missing")
		return
	if kind in CONTENT_DEFINITION_KINDS:
		_fail("content_definition_unexpected_reject_%s" % code)
		return
	if code != CONTENT_DEFINITION_KIND_CODE:
		_fail("content_definition_reject_%s" % code)
		return
	_content_definition_bad_kind += 1
	_content_definition_lines.append("bad_kind|%s|%s|%s" % [kind, id, code])
	_content_definition_index += 1
	_content_definition_begin_advance()

func _process(_delta: float) -> void:
	if _finished:
		return
	if _phase == Phase.TIME_VOTE_WAIT_FILE:
		if FileAccess.file_exists(_time_vote_wait_path):
			_time_vote_wait_path = ""
			_time_vote_advance()
			if _finished:
				return
	if Time.get_ticks_msec() > _deadline_ms:
		# Interactive placement mode has no scripted clock; keep the session
		# alive while the player moves the ghost. Scripted/network waits still
		# time out normally.
		if _place_ui and _phase == Phase.UI_ACTIVE and _place_ui_script.is_empty():
			_arm_deadline(_timeout_ms)
		elif _move_ui and _phase == Phase.MOVE_UI_ACTIVE and _move_ui_actions.is_empty():
			_arm_deadline(_timeout_ms)
		elif _chat_listen and _phase == Phase.CHAT_LISTEN:
			_fail("chat_push_timeout")
			return
		elif _tls_enabled and not _tls_ready:
			_fail("tls_handshake_timeout")
			return
		else:
			_fail("timeout_%s" % _phase_name())
			return
	if _peer == null:
		_fail("peer_missing")
		return

	# mbedTLS reports the peer close during `poll()` and refuses to hand back
	# already-decrypted bytes afterwards, so read what a previous poll buffered
	# before polling again. This mirrors `godot/mp_tls_client.gd`; plain mode
	# has no such race and keeps the single drain below.
	if _tls_enabled and _tls_ready:
		_drain()
		if _finished:
			return
	_poll_peer()
	if _tls_enabled and not _tls_ready:
		_poll_tls_handshake()
		return
	if _phase == Phase.CONNECTING or _phase == Phase.CHAT_RECONNECT_CONNECTING:
		var first := _phase == Phase.CONNECTING
		match _peer.get_status():
			StreamPeerTCP.STATUS_CONNECTED:
				_on_connected()
			StreamPeerTCP.STATUS_ERROR:
				_fail("connect_failed" if first else "chat_reconnect_failed")
			StreamPeerTCP.STATUS_NONE:
				_fail("connect_lost" if first else "chat_reconnect_lost")
		return

	_drain()
	if _finished or _phase == Phase.CHAT_RECONNECT_CONNECTING:
		# The first-session goodbye already replaced the peer; the next poll
		# connects the resume socket.
		return
	if not _peer_connected():
		# Read the goodbye or final reject before treating FIN as a failure.
		_drain()
		if not _finished:
			if _chat_listen and _phase == Phase.CHAT_LISTEN:
				_fail("chat_push_timeout")
			elif (
				_tls_enabled
				and _phase == Phase.DISCONNECT_SENT
				and _disconnect_lost_ticks < TLS_DISCONNECT_GRACE_TICKS
			):
				# The server closed on the same tick it wrote `goodbye`; give the
				# buffered frame a couple more reads before calling it lost.
				_disconnect_lost_ticks += 1
				_arm_deadline(_timeout_ms)
			elif _tls_goodbye_lost():
				# mbedTLS consumes the server's final `goodbye` behind
				# close_notify and then refuses to hand back the buffered bytes
				# (`mp_tls_client.gd` documents the same close path). Every
				# earlier response arrived and the server logged the disconnect
				# command, so the exchange is complete.
				_finish_ok()
			else:
				_fail("connection_lost_%s" % _phase_name())

## True when a TLS run lost only the server's final `goodbye` to close_notify:
## every sent command except `disconnect` received exactly one response, so the
## missing frame is the one the close path ate. Plain mode never qualifies.
func _tls_goodbye_lost() -> bool:
	if not _tls_enabled or _phase != Phase.DISCONNECT_SENT:
		return false
	return _frames_received == _frames_sent + 1

## Open the transport. Plain mode is the unchanged raw TCP socket; `--tls` opens
## the same socket and layers a pinned-CA `StreamPeerTLS` on top before any
## application frame is written, so the hello never crosses in cleartext.
func _open_peer() -> Error:
	_tls = null
	_tls_ready = false
	_peer = StreamPeerTCP.new()
	return _peer.connect_to_host(_host, _port)

## Poll whichever stream owns the connection. The raw socket is always polled;
## the TLS peer is polled only after its handshake completes.
func _poll_peer() -> void:
	if _peer != null:
		_peer.poll()
	if _tls != null and _tls_ready:
		_tls.poll()

## True when the application stream is usable. Plain mode keeps the exact
## `StreamPeerTCP` check it always had; TLS requires the completed handshake.
func _peer_connected() -> bool:
	if _tls_enabled:
		return _tls != null and _tls.get_status() == StreamPeerTLS.STATUS_CONNECTED
	return _peer != null and _peer.get_status() == StreamPeerTCP.STATUS_CONNECTED

## The stream application frames are read from and written to.
func _stream_peer() -> StreamPeer:
	if _tls_enabled and _tls_ready:
		return _tls
	return _peer

## Advance the TLS client handshake after the raw TCP socket connects. The phase
## machine stays in `CONNECTING` until the encrypted stream is ready, so
## `_on_connected` still owns hello and the resume request.
func _poll_tls_handshake() -> void:
	var first := _phase == Phase.CONNECTING
	if _tls == null:
		match _peer.get_status():
			StreamPeerTCP.STATUS_CONNECTED:
				_start_tls()
			StreamPeerTCP.STATUS_ERROR:
				_fail("connect_failed" if first else "chat_reconnect_failed")
			StreamPeerTCP.STATUS_NONE:
				_fail("connect_lost" if first else "chat_reconnect_lost")
		return
	_tls.poll()
	match _tls.get_status():
		StreamPeerTLS.STATUS_CONNECTED:
			_tls_ready = true
			_on_connected()
		StreamPeerTLS.STATUS_ERROR:
			_fail("tls_handshake_failed")
		StreamPeerTLS.STATUS_DISCONNECTED:
			_fail("tls_handshake_closed")

## Start the client handshake with the certificate from `--ca` as the only trust
## anchor. `TLSOptions.client(cert, name)` also checks the certificate name, so a
## different self-signed key fails even with a matching subject/SAN.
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
func _close_peer() -> void:
	if _tls != null:
		_tls.disconnect_from_stream()
		_tls = null
		_tls_ready = false
	if _peer != null:
		_peer.disconnect_from_host()

func _on_connected() -> void:
	if _phase == Phase.CHAT_RECONNECT_CONNECTING:
		_set_status("Reconnected; resuming for tick %d." % _last_tick)
		if not _send({
			"type": "resume",
			"session_id": _session_token,
			"last_tick": _last_tick,
		}):
			return
		_phase = Phase.CHAT_RESUME_WELCOME_WAIT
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
	if _tls_enabled and not _peer_connected():
		# mbedTLS refuses `get_available_bytes`/`get_partial_data` once the peer
		# close is observed, even if already-decrypted bytes are still buffered.
		# The pre-poll drain above is what normally recovers the final frame;
		# here one bounded probe is worth trying, and ERR_UNCONFIGURED /
		# ERR_FILE_EOF on a closed peer are a normal close, never a failure.
		# Plain mode never enters this branch.
		while not _finished:
			var probe := stream.get_partial_data(1)
			if probe[0] == ERR_UNCONFIGURED or probe[0] == ERR_FILE_EOF:
				break
			if probe[0] != OK or probe[1].is_empty():
				break
			_rx.append_array(probe[1])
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
	if tag == "placement_edits":
		_on_placement_edits(message)
		return
	match tag:
		"welcome":
			_on_welcome(message)
		"content_definition":
			_on_content_definition(message)
		"snapshot":
			_on_snapshot(message)
		"interest_view":
			_on_interest_view(message)
		"place_blueprint_result":
			_on_place_blueprint_result(message)
		"move_building_result":
			_on_move_building_result(message)
		"blueprint_lock_list":
			_on_blueprint_lock_list(message)
		"blueprint_lock_result":
			_on_blueprint_lock_result(message)
		"blueprint_unlock_result":
			_on_blueprint_unlock_result(message)
		"chat_sent":
			_on_chat_sent(message)
		"chat_log":
			_on_chat_log(message)
		"settlement_found":
			_on_settlement_found(message)
		"settlement_list":
			_on_settlement_list(message)
		"settlement_at":
			_on_settlement_at(message)
		"settlement_updated":
			_on_settlement_updated(message)
		"time_vote_status":
			_on_time_vote_status(message)
		"set_workshop_recipe_result":
			_on_recipe_result(message)
		"set_road_width_result":
			_on_road_width_result(message)
		"reject":
			_on_reject(message)
		"goodbye":
			_on_goodbye()
		_:
			_fail("unexpected_message_%s" % (tag if tag != "" else "missing_type"))

func _on_welcome(message: Dictionary) -> void:
	if _phase == Phase.CHAT_RESUME_WELCOME_WAIT:
		_on_chat_resume_welcome(message)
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
	if bool(message.get("resumed", false)):
		_fail("unexpected_resumed_welcome")
		return
	var tick := int(message.get("tick", -1))
	if tick < 0:
		_fail("welcome_tick")
		return
	_last_tick = tick
	if _chat_enabled:
		_chat_panel.set_identity(0, _player_name)
	if _content_definition_enabled:
		_content_definition_begin()
		return
	if _time_vote_peer:
		print("MP_TIME_VOTE_READY status=ready mode=peer player=%s" % _player_name)
		_set_status("Time-vote peer ready.")
		_time_vote_begin()
		return
	if _chat_listen:
		print("MP_CHAT_LISTEN status=ready player=%s" % _player_name)
		_phase = Phase.CHAT_LISTEN
		_arm_deadline(_timeout_ms)
		_set_status("Chat push listener ready; waiting for a pushed line.")
		return
	if _place_ui and not _ui_request_welcome_locks():
		return
	if _reuse_world:
		# Fresh hello into the live world this name already populated: replaying
		# the road plan would be rejected as duplicates. The view is authoritative
		# for roads/buildings/checksum, so go straight to the interest request and
		# let the normal placement flow continue from there.
		_set_status("Welcome %s; reusing the deterministic world." % _session_id)
		_refresh_hud()
		if not _send({
			"type": "set_interest",
			"center_x": _center.x,
			"center_z": _center.y,
			"radius_m": _radius_m,
		}):
			return
		_phase = Phase.INTEREST_SENT
		_arm_deadline(_timeout_ms)
		return
	if _skip_roads:
		if _road_width_ui:
			# A loaded world already has the deterministic roads; request the
			# authoritative view and let the road-width UI continue from it.
			_set_status("Welcome %s; reusing the world roads." % _session_id)
			_refresh_hud()
			if not _send({
				"type": "set_interest",
				"center_x": _center.x,
				"center_z": _center.y,
				"radius_m": _radius_m,
			}):
				return
			_phase = Phase.INTEREST_SENT
			_arm_deadline(_timeout_ms)
			return
		# A resumed world already has the deterministic roads; jump straight to
		# the settlement script instead of replaying setup or re-checking a view.
		if not _settlement_ui:
			_fail("skip_roads_requires_settlement")
			return
		_set_status("Welcome %s; starting the settlement surface." % _session_id)
		_refresh_hud()
		_settlement_begin()
		return
	_set_status("Welcome %s; placing deterministic roads." % _session_id)
	_refresh_hud()
	_send_next_road()

## Send the next road in the deterministic plan, or the main set_interest once
## every road has been acknowledged.
func _send_next_road() -> void:
	if _road_index >= ROAD_PLAN.size():
		_set_status("Roads placed; requesting the %.0f m interest view." % _radius_m)
		if not _send({
			"type": "set_interest",
			"center_x": _center.x,
			"center_z": _center.y,
			"radius_m": _radius_m,
		}):
			return
		_phase = Phase.INTEREST_SENT
		_arm_deadline(_timeout_ms)
		return
	var plan: Dictionary = ROAD_PLAN[_road_index]
	var start: Array = plan.get("start", [0, 0])
	var end: Array = plan.get("end", [0, 0])
	if not _send({
		"type": "place_road",
		"start": [int(start[0]), int(start[1])],
		"end": [int(end[0]), int(end[1])],
	}):
		return
	_phase = Phase.ROAD_SENT
	_arm_deadline(_timeout_ms)

func _on_snapshot(message: Dictionary) -> void:
	var tick := int(message.get("tick", -1))
	var population := int(message.get("population", -1))
	var balance := int(message.get("balance", 0))
	var checksum := str(message.get("checksum", ""))
	if tick < 0 or population < 1 or not _is_hex16(checksum):
		_fail("snapshot_fields")
		return
	var paused_value := _read_paused(message)
	if not bool(paused_value.get("ok", false)):
		_fail(str(paused_value.get("error", SNAPSHOT_PAUSED_TYPE)))
		return
	var paused := bool(paused_value.get("value", false))
	_last_paused = paused
	_sync_time_vote_paused()

	if _phase == Phase.CHAT_RESUME_SNAPSHOT_WAIT:
		if tick < _last_tick:
			_fail("chat_resume_snapshot_tick_%d" % tick)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		# `after: 0` is deliberate: the chat seq is fresh and starts at 1, so
		# asking for everything avoids guessing whether the pre-resume line is
		# above or below a resume checkpoint. The handler asserts the returned
		# set holds exactly the one recorded pre-resume entry.
		if not _send({"type": "chat_since", "after": 0}):
			return
		_chat_awaiting = "log"
		_phase = Phase.CHAT_RECONNECT_CATCHUP_WAIT
		_set_status("Resumed at tick %d; catching up chat." % tick)
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.ROAD_SENT:
		if tick != _last_tick + 1:
			_fail("road_tick_%d_after_%d" % [tick, _last_tick])
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_road_index += 1
		_send_next_road()
		return

	if _phase == Phase.INTEREST_SENT:
		if not _check_view_snapshot(message, tick, checksum, _center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads != ROAD_PLAN.size():
			_fail("interest_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Interest snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.INTEREST_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.ZERO_INTEREST_SENT:
		if not _check_view_snapshot(message, tick, checksum, ZERO_CENTER, ZERO_RADIUS_M):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads != 0:
			_fail("zero_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Zero-viewport snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.ZERO_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.RECIPE_SNAPSHOT_SENT:
		if not _check_view_snapshot(message, tick, checksum, _center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads != ROAD_PLAN.size():
			_fail("recipe_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Recipe refresh snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.RECIPE_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.ROAD_WIDTH_SNAPSHOT_SENT:
		if not _check_view_snapshot(message, tick, checksum, _center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads != ROAD_PLAN.size():
			_fail("road_width_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Road width refresh snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.ROAD_WIDTH_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.MOVE_UI_SNAPSHOT_SENT:
		if not _check_view_snapshot(message, tick, checksum, _center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads != ROAD_PLAN.size():
			_fail("move_ui_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Move refresh snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.MOVE_UI_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.UI_SNAPSHOT_SENT:
		if not _check_view_snapshot(message, tick, checksum, _ui_center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads <= 0:
			_fail("ui_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Placement refresh snapshot received; awaiting the detail view.")
		_ui_checksum_stale = false
		_refresh_hud()
		_phase = Phase.UI_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.MOVE_SNAPSHOT_SENT:
		if not _check_view_snapshot(message, tick, checksum, _center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		if _visible_roads != ROAD_PLAN.size():
			_fail("move_visible_roads_%d" % _visible_roads)
			return
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Move refresh snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.MOVE_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.TIME_VOTE_SNAPSHOT_SENT:
		if _time_vote_peer and _last_checksum.is_empty():
			# The peer skips the deterministic road setup, so other sessions
			# may have advanced the tick and seeded the world checksum between
			# its welcome and this first authoritative snapshot.
			if tick < _last_tick:
				_fail("time_vote_snapshot_tick_%d_after_%d" % [tick, _last_tick])
				return
			if not _is_pair_close(message.get("interest_center", null), _center, 0.001):
				_fail("interest_center")
				return
			var peer_radius := float(message.get("interest_radius_m", -1.0))
			if absf(peer_radius - _radius_m) > 0.001:
				_fail("interest_radius_%.3f" % peer_radius)
				return
		elif not _check_view_snapshot(message, tick, checksum, _center, _radius_m):
			return
		_visible_roads = int(message.get("visible_roads", -1))
		_store_snapshot(tick, population, balance, checksum, paused)
		_set_status("Time-vote refresh snapshot received; awaiting the detail view.")
		_refresh_hud()
		_phase = Phase.TIME_VOTE_VIEW_WAIT
		_arm_deadline(_timeout_ms)
		return

	_fail("snapshot_in_%s" % _phase_name())

## Shared checks for a set_interest snapshot: the viewport is view-only, so the
## tick and checksum must not move and the echoed centre/radius must match.
func _check_view_snapshot(
	message: Dictionary, tick: int, checksum: String, center: Vector2, radius_m: float
) -> bool:
	if tick != _last_tick:
		_fail("interest_tick_%d_after_%d" % [tick, _last_tick])
		return false
	if checksum != _last_checksum:
		# A fresh hello into a reused world has no prior snapshot to compare
		# against, so the first main view seeds the world checksum.
		var seeds_reused_checksum := (
			(_reuse_world or (_skip_roads and _road_width_ui))
			and _last_checksum.is_empty()
			and _phase == Phase.INTEREST_SENT
		)
		# Lock/unlock results carry only the lock-table checksum, so the world
		# checksum is unknown until the next view refresh.
		if not seeds_reused_checksum and not (
			_place_ui and _ui_checksum_stale and _phase == Phase.UI_SNAPSHOT_SENT
		):
			_fail("interest_checksum_changed")
			return false
	if not _is_pair_close(message.get("interest_center", null), center, 0.001):
		_fail("interest_center")
		return false
	var echoed_radius := float(message.get("interest_radius_m", -1.0))
	if absf(echoed_radius - radius_m) > 0.001:
		_fail("interest_radius_%.3f" % echoed_radius)
		return false
	return true

func _on_interest_view(message: Dictionary) -> void:
	if (
		_phase != Phase.INTEREST_VIEW_WAIT
		and _phase != Phase.ZERO_VIEW_WAIT
		and _phase != Phase.UI_VIEW_WAIT
		and _phase != Phase.MOVE_VIEW_WAIT
		and _phase != Phase.TIME_VOTE_VIEW_WAIT
		and _phase != Phase.RECIPE_VIEW_WAIT
		and _phase != Phase.ROAD_WIDTH_VIEW_WAIT
		and _phase != Phase.MOVE_UI_VIEW_WAIT
	):
		_fail("interest_view_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	var center_raw: Variant = message.get("center", null)
	var radius_m := float(message.get("radius_m", -1.0))
	if tick != _last_tick:
		_fail("interest_view_tick_%d" % tick)
		return
	if typeof(center_raw) != TYPE_ARRAY or center_raw.size() != 2:
		_fail("interest_view_center")
		return
	var center := Vector2(float(center_raw[0]), float(center_raw[1]))
	var is_zero := _phase == Phase.ZERO_VIEW_WAIT
	var expected_center := (
		ZERO_CENTER
		if is_zero
		else (_ui_center if _phase == Phase.UI_VIEW_WAIT else _center)
	)
	var expected_radius := ZERO_RADIUS_M if is_zero else _radius_m
	if not center.is_equal_approx(expected_center):
		_fail("interest_view_center_value")
		return
	if absf(radius_m - expected_radius) > 0.001:
		_fail("interest_view_radius_%.3f" % radius_m)
		return

	var roads_raw: Variant = message.get("roads", null)
	if typeof(roads_raw) != TYPE_ARRAY:
		_fail("interest_view_roads")
		return
	if _road_width_ui:
		for entry in roads_raw:
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var width_info := _decode_strict_road_width(
				entry.get("width_m", null), entry.has("width_m"), "road_width_view"
			)
			if not bool(width_info.get("ok", false)):
				_fail(str(width_info.get("error", ROAD_WIDTH_VIEW_WIDTH_TYPE)))
				return
	var roads: Array = InterestRender.parse_roads(roads_raw)
	if roads.size() != roads_raw.size():
		_fail("interest_view_road_parse_%d" % roads.size())
		return
	if _road_width_ui:
		for road in roads:
			road["width_m"] = int(round(float(road.get("width_m", 0.0))))
	var truncated := bool(message.get("truncated", false))

	var buildings_raw: Variant = message.get("buildings", null)
	if buildings_raw != null and typeof(buildings_raw) != TYPE_ARRAY:
		_fail("interest_view_buildings")
		return
	var building_info := _parse_buildings(buildings_raw)
	if building_info.has("error"):
		_fail(str(building_info["error"]))
		return
	var buildings: Array = building_info.get("buildings", [])
	var buildings_truncated := bool(
		message.get("buildings_truncated", false)
	) or bool(building_info.get("truncated", false))

	if not _build_scene(tick, center, radius_m, roads, truncated, buildings, buildings_truncated):
		return
	_request_placement_deltas()

	if _phase == Phase.TIME_VOTE_VIEW_WAIT:
		_time_vote_finish()
		return

	if _phase == Phase.RECIPE_VIEW_WAIT:
		if not _assert_recipe_refresh():
			return
		_phase = Phase.RECIPE_ACTIVE
		_arm_deadline(_timeout_ms)
		_recipe_advance()
		return

	if _phase == Phase.ROAD_WIDTH_VIEW_WAIT:
		if not _assert_road_width_refresh():
			return
		_phase = Phase.ROAD_WIDTH_ACTIVE
		_arm_deadline(_timeout_ms)
		_road_width_advance()
		return

	if _phase == Phase.MOVE_UI_VIEW_WAIT:
		if not _assert_move_ui_refresh():
			return
		_phase = Phase.MOVE_UI_ACTIVE
		_arm_deadline(_timeout_ms)
		_move_ui_advance()
		return

	if _phase == Phase.UI_VIEW_WAIT:
		if not _assert_ui_view():
			return
		if not _assert_ui_move_view():
			return
		_set_status("Placement refresh rendered; placement mode active.")
		_phase = Phase.UI_ACTIVE
		_ui_next_action()
		return

	if _phase == Phase.MOVE_VIEW_WAIT:
		if not _assert_move_view():
			return
		if not _render_placement():
			return
		if not _assert_moved_placement():
			return
		_move_marker = _move_marker_text()
		print(_move_marker)
		_set_status("Authoritative move rendered; disconnecting.")
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.DISCONNECT_SENT
		_arm_deadline(_timeout_ms)
		return

	if _phase == Phase.INTEREST_VIEW_WAIT:
		if _recipe_ui:
			if not _assert_recipe_main_view():
				return
		elif _road_width_ui:
			if not _assert_road_width_main_view():
				return
		elif _move_ui:
			if not _assert_move_ui_main_view():
				return
		elif _fixture_world:
			if not _assert_fixture_main_view():
				return
		elif not _assert_main_view():
			return
		_main_marker = _marker_text("MP_WORLD_CLIENT", false)
		print(_main_marker)
		if _resource_packs != null and not _resource_marker_printed:
			_resource_marker_printed = true
			print(_resource_marker_text())
		if _tls_smoke and not _print_tls_marker():
			return
		if _recipe_ui:
			_recipe_begin()
			return
		if _road_width_ui:
			_road_width_begin()
			return
		if _move_ui:
			_move_ui_begin()
			return
		if _settlement_ui:
			_settlement_begin()
			return
		if _place_ui:
			_ui_begin()
			return
		if _chat_enabled:
			if _chat_reconnect:
				_chat_reconnect_begin()
			else:
				_chat_begin()
			return
		if _time_vote_enabled:
			_time_vote_begin()
			return
		if _smoke:
			if not _run_interest_revision_checks():
				return
			if not _run_placement_delta_checks():
				return
			if not _run_pause_checks():
				return
			if not _run_a11y_checks():
				return
			_set_status("Main view rendered; probing the zero-viewport case.")
			if not _send({
				"type": "set_interest",
				"center_x": ZERO_CENTER.x,
				"center_z": ZERO_CENTER.y,
				"radius_m": ZERO_RADIUS_M,
			}):
				return
			_phase = Phase.ZERO_INTEREST_SENT
			_arm_deadline(_timeout_ms)
			return
		_set_status("View rendered; disconnecting.")
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.DISCONNECT_SENT
		_arm_deadline(_timeout_ms)
		return

	if not _assert_zero_view():
		return
	_zero_marker = _marker_text("MP_WORLD_CLIENT_ZERO", true)
	print(_zero_marker)
	if not _place_hash.is_empty():
		_set_status("Zero viewport rendered; placing the authoritative blueprint.")
		if not _send({
			"type": "place_blueprint",
			"blueprint_hash": _place_hash,
			"x": _place_x,
			"z": _place_z,
			"rotation": _place_rotation,
		}):
			return
		_phase = Phase.PLACE_SENT
		_arm_deadline(_timeout_ms)
		return
	if _move_enabled:
		_send_move()
		return
	_set_status("Zero viewport rendered; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

## Accept the authoritative D-032 result, render its box, and close the session.
## Rejects are handled by `_on_reject` with the server code in the failure
## marker. This is the only place the client consumes `place_blueprint`.
func _on_place_blueprint_result(message: Dictionary) -> void:
	if _place_ui:
		_on_ui_place_result(message)
		return
	if _phase != Phase.PLACE_SENT:
		_fail("place_result_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	if tick != _last_tick + 1:
		_fail("place_tick_%d_after_%d" % [tick, _last_tick])
		return
	var placement_id := int(message.get("placement_id", 0))
	if placement_id < 1:
		_fail("place_id_%d" % placement_id)
		return
	if str(message.get("blueprint_hash", "")) != _place_hash:
		_fail("place_hash_mismatch")
		return
	var placement_checksum := str(message.get("placement_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(placement_checksum) or not _is_hex16(world_checksum):
		_fail("place_checksums")
		return
	var view_raw: Variant = message.get("placement", null)
	if typeof(view_raw) != TYPE_DICTIONARY:
		_fail("place_view")
		return
	var view: Dictionary = view_raw
	if int(view.get("id", 0)) != placement_id:
		_fail("place_view_id")
		return
	if str(view.get("blueprint_hash", "")) != _place_hash:
		_fail("place_view_hash")
		return
	var center := _finite_array(view.get("center", null), 3)
	var footprint := _finite_array(view.get("footprint_m", null), 2)
	var bounds := _finite_array(view.get("bounds_m", null), 3)
	if center.is_empty() or footprint.is_empty() or bounds.is_empty():
		_fail("place_view_geometry")
		return
	if float(footprint[0]) <= 0.0 or float(footprint[1]) <= 0.0 or float(bounds[1]) <= 0.0:
		_fail("place_view_geometry_size")
		return

	_placement_id = placement_id
	_placement_hash = _place_hash
	_placement_checksum = placement_checksum
	_placement_world_checksum = world_checksum
	_placement_center = Vector2(float(center[0]), float(center[2]))
	_placement_footprint = Vector2(float(footprint[0]), float(footprint[1]))
	_placement_bounds = Vector3(float(bounds[0]), float(bounds[1]), float(bounds[2]))
	_has_placement = true
	# The result carries the new authoritative tick and world checksum, but not
	# a population/balance snapshot; keep the last zero-view values for the HUD.
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_refresh_hud()
	if not _render_placement():
		return
	if not _assert_placement():
		return
	_placement_marker = _placement_marker_text()
	print(_placement_marker)
	if _move_enabled:
		_send_move()
		return
	_set_status("Authoritative placement rendered; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

## Send the opt-in additive `move_building` command for `--move-id`.
func _send_move() -> void:
	_move_marker = ""
	_set_status("Sending authoritative move for placement %d." % _move_id)
	if not _send({
		"type": "move_building",
		"placement_id": _move_id,
		"x": _move_x,
		"z": _move_z,
		"rotation": _move_rotation,
	}):
		return
	_phase = Phase.MOVE_SENT
	_arm_deadline(_timeout_ms)

## Accept the authoritative move result, record the server placement, and
## refresh the interest view before printing the deterministic move marker.
## The client never predicts the move or mutates local state before this.
func _on_move_building_result(message: Dictionary) -> void:
	if _move_ui:
		_on_move_ui_result(message)
		return
	if _place_ui:
		_on_ui_move_result(message)
		return
	if _phase != Phase.MOVE_SENT:
		_fail("move_result_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	if tick != _last_tick and tick != _last_tick + 1:
		_fail("move_tick_%d_after_%d" % [tick, _last_tick])
		return
	var placement_id := int(message.get("placement_id", 0))
	if placement_id != _move_id:
		_fail("move_id_%d" % placement_id)
		return
	var blueprint_hash := str(message.get("blueprint_hash", ""))
	if _canonical_place_hash(blueprint_hash) != blueprint_hash:
		_fail("move_hash")
		return
	if _has_placement and _placement_id == placement_id and blueprint_hash != _placement_hash:
		_fail("move_hash_mismatch")
		return
	var placement_checksum := str(message.get("placement_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(placement_checksum) or not _is_hex16(world_checksum):
		_fail("move_checksums")
		return
	var charge_raw: Variant = message.get("charge", null)
	if typeof(charge_raw) != TYPE_INT and typeof(charge_raw) != TYPE_FLOAT:
		_fail("move_charge")
		return
	var charge := float(charge_raw)
	if not is_finite(charge) or absf(charge) > 0.0001:
		_fail("move_charge")
		return
	var view_raw: Variant = message.get("placement", null)
	if typeof(view_raw) != TYPE_DICTIONARY:
		_fail("move_view")
		return
	var view: Dictionary = view_raw
	if int(view.get("id", 0)) != placement_id:
		_fail("move_view_id")
		return
	if str(view.get("blueprint_hash", "")) != blueprint_hash:
		_fail("move_view_hash")
		return
	var center := _finite_array(view.get("center", null), 3)
	var footprint := _finite_array(view.get("footprint_m", null), 2)
	var bounds := _finite_array(view.get("bounds_m", null), 3)
	if center.is_empty() or footprint.is_empty() or bounds.is_empty():
		_fail("move_view_geometry")
		return
	if float(footprint[0]) <= 0.0 or float(footprint[1]) <= 0.0 or float(bounds[1]) <= 0.0:
		_fail("move_view_geometry_size")
		return
	var rotation_raw: Variant = view.get("rotation_deg", null)
	if typeof(rotation_raw) != TYPE_INT and typeof(rotation_raw) != TYPE_FLOAT:
		_fail("move_view_rotation")
		return
	var rotation_value := float(rotation_raw)
	if not is_finite(rotation_value) or rotation_value != floorf(rotation_value):
		_fail("move_view_rotation")
		return
	var rotation_deg := int(rotation_value)
	if rotation_deg < 0 or rotation_deg > 270 or rotation_deg % 90 != 0:
		_fail("move_view_rotation")
		return
	var moved_center := Vector2(float(center[0]), float(center[2]))
	if not moved_center.is_equal_approx(Vector2(_move_x, _move_z)):
		_fail("move_view_center")
		return
	var expected_rotation := ((_move_rotation % 360) + 360) % 360
	if rotation_deg != expected_rotation:
		_fail("move_view_rotation_echo")
		return

	_placement_id = placement_id
	_placement_hash = blueprint_hash
	_placement_checksum = placement_checksum
	_placement_world_checksum = world_checksum
	_placement_center = moved_center
	_placement_footprint = Vector2(float(footprint[0]), float(footprint[1]))
	_placement_bounds = Vector3(float(bounds[0]), float(bounds[1]), float(bounds[2]))
	_has_placement = true
	_move_result_rotation = rotation_deg
	# The result carries the new tick/checksums but no population/balance
	# snapshot; keep the last authoritative values for the HUD.
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_refresh_hud()
	_set_status("Move accepted; refreshing the authoritative interest view.")
	if not _send({
		"type": "set_interest",
		"center_x": _center.x,
		"center_z": _center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.MOVE_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

func _on_reject(message: Dictionary) -> void:
	if _phase == Phase.CONTENT_DEFINITION_WAIT:
		_on_content_definition_reject(message)
		return
	if (
		str(message.get("code", "")) == BLUEPRINT_EDIT_UNAVAILABLE
		and _last_delta_request > 0
	):
		# The delta request is advisory on a transport-only server; the view and
		# every other marker stay valid.
		return
	if _phase == Phase.TIME_VOTE_REPLY_WAIT:
		_on_time_vote_reject(message)
		return
	if _recipe_ui and _phase == Phase.RECIPE_WAIT:
		_on_recipe_reject(message)
		return
	if _road_width_ui and _phase == Phase.ROAD_WIDTH_WAIT:
		_on_road_width_reject(message)
		return
	if _move_ui and _phase == Phase.MOVE_UI_WAIT:
		_on_move_ui_reject(message)
		return
	if _phase == Phase.SETTLEMENT_UPDATE_WAIT:
		var code := str(message.get("code", "missing"))
		_settlement_rejected += 1
		if _settlement_last_action == "transfer":
			print("MP_SETTLEMENT_TRANSFER ok=0 from=%d to=0 settlement=%d revision=0 code=%s" % [
				_settlement_transfer_from, _settlement_target_id, code
			])
		print("MP_SETTLEMENT_ACTION action=%s ok=0 code=%s revision=0" % [
			_settlement_last_action, code
		])
		_settlement_action_done("Settlement action rejected: %s." % code, false)
		return
	if _place_ui and (
		_phase == Phase.UI_PLACE_WAIT
		or _phase == Phase.UI_MOVE_WAIT
		or _phase == Phase.UI_LOCK_WAIT
		or _phase == Phase.UI_UNLOCK_WAIT
	):
		_on_ui_reject(message)
		return
	if _phase == Phase.MOVE_SENT:
		var code := str(message.get("code", "missing"))
		_move_marker = _move_refused_marker_text(code)
		print(_move_marker)
		_set_status("Authoritative move refused: %s." % code)
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.DISCONNECT_SENT
		_arm_deadline(_timeout_ms)
		return
	_fail("reject_%s_code=%s" % [_phase_name(), str(message.get("code", "missing"))])

# --- Opt-in workshop recipe UI (`--recipe-ui`) -----------------------------

func _recipe_marker_text(value: String) -> String:
	return value.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()

func _recipe_refresh_panel() -> void:
	if _recipe_panel == null:
		return
	_recipe_panel.set_state(
		_recipe_selected_id,
		_recipe_selected_name,
		_recipe_current_id,
		_recipe_current_name,
		_recipe_pending_id,
	)
	_recipe_panel.set_status(
		str(_recipe_panel_status.get("kind", "idle")),
		str(_recipe_panel_status.get("recipe", "")),
		str(_recipe_panel_status.get("code", "")),
		str(_recipe_panel_status.get("message", "")),
	)

func _recipe_set_panel_status(
	kind: String, recipe_id: String = "", code: String = "", message: String = ""
) -> void:
	_recipe_panel_status = {
		"kind": kind,
		"recipe": recipe_id,
		"code": code,
		"message": message,
	}
	_recipe_refresh_panel()

func _recipe_find_building(placement_id: int) -> Dictionary:
	for building in _buildings:
		if int(building.get("id", 0)) == placement_id:
			return building
	return {}

func _recipe_default_building() -> Dictionary:
	if _buildings.is_empty():
		return {}
	for building in _buildings:
		if not str(building.get("recipe_id", "")).is_empty():
			return building
	return _buildings[0]

func _recipe_begin() -> void:
	_recipe_action_index = 0
	_recipe_actions_run = 0
	_recipe_actions_total = _recipe_actions.size()
	_recipe_commands_sent = 0
	_recipe_accepted = 0
	_recipe_refused = 0
	_recipe_last_code = ""
	_recipe_last_message = ""
	_recipe_pending_placement_id = 0
	_recipe_pending_recipe_id = ""
	_recipe_selected_id = 0
	_recipe_selected_name = ""
	_recipe_current_id = ""
	_recipe_current_name = ""
	_recipe_pending_id = ""
	var initial := _recipe_default_building()
	if initial.is_empty():
		_fail("recipe_ui_no_buildings")
		return
	_recipe_apply_selection(initial, false)
	if _recipe_panel != null:
		_recipe_panel.open()
	_phase = Phase.RECIPE_ACTIVE
	_arm_deadline(_timeout_ms)
	_recipe_set_panel_status("idle")
	_set_status("Recipe UI ready.")
	_refresh_hud()
	if _recipe_actions.is_empty():
		# Interactive mode waits for panel buttons; scripted smoke always has
		# at least one action and fails fast when empty.
		return
	_recipe_advance()

## Run one local/scripted recipe action. `apply` blocks in `RECIPE_WAIT` or
## `RECIPE_SNAPSHOT_SENT` until the server replies; `cancel` disconnects
## without sending a recipe command.
func _recipe_advance() -> void:
	if _finished or not _recipe_ui or _phase != Phase.RECIPE_ACTIVE:
		return
	if _recipe_action_index >= _recipe_actions.size():
		if _recipe_actions.is_empty():
			_arm_deadline(_timeout_ms)
			return
		_recipe_finish()
		return
	var action: Dictionary = _recipe_actions[_recipe_action_index]
	_recipe_action_index += 1
	_recipe_actions_run += 1
	match str(action.get("kind", "")):
		"select":
			_recipe_select_action(int(action.get("id", 0)))
		"recipe":
			_recipe_choose_action(str(action.get("recipe", "")), true)
		"next":
			_recipe_cycle_pending_action(1)
		"prev":
			_recipe_cycle_pending_action(-1)
		"apply":
			_recipe_apply()
		"cancel":
			_recipe_finish()
		_:
			_fail("recipe_ui_action_invalid")

func _recipe_apply_selection(building: Dictionary, emit_marker: bool) -> void:
	var placement_id := int(building.get("id", 0))
	var name := str(building.get("name", ""))
	var recipe_id := str(building.get("recipe_id", ""))
	_recipe_selected_id = placement_id
	_recipe_selected_name = name
	_recipe_current_id = recipe_id
	_recipe_current_name = ""
	_recipe_pending_id = recipe_id
	_recipe_set_panel_status("idle")
	if emit_marker:
		print("MP_RECIPE_UI_SELECT status=ok placement_id=%d name=%s recipe=%s" % [
			placement_id,
			_recipe_marker_text(name),
			recipe_id if not recipe_id.is_empty() else "-",
		])
	_refresh_hud()

func _recipe_select_action(placement_id: int) -> void:
	var building := _recipe_find_building(placement_id)
	if building.is_empty():
		_fail("recipe_ui_unknown_placement_%d" % placement_id)
		return
	_recipe_apply_selection(building, true)
	_set_status("Recipe UI: placement #%d selected." % placement_id)
	_recipe_advance()

func _recipe_choose_action(recipe_id: String, emit_marker: bool) -> void:
	if recipe_id.is_empty():
		_fail("recipe_ui_empty_recipe")
		return
	_recipe_pending_id = recipe_id
	_recipe_set_panel_status("pending", recipe_id)
	if emit_marker:
		print("MP_RECIPE_UI_PENDING status=ok placement_id=%d recipe=%s applied=0" % [
			_recipe_selected_id, recipe_id,
		])
	_set_status("Recipe selected: %s; not applied." % recipe_id)
	_recipe_advance()

func _recipe_cycle_pending_action(step: int) -> void:
	var index := RECIPE_UI_RECIPES.find(_recipe_pending_id)
	if index < 0:
		index = RECIPE_UI_RECIPES.find(_recipe_current_id)
	if index < 0:
		index = 0 if step >= 0 else RECIPE_UI_RECIPES.size() - 1
	else:
		index = posmod(index + step, RECIPE_UI_RECIPES.size())
	_recipe_choose_action(str(RECIPE_UI_RECIPES[index]), true)

func _recipe_apply() -> void:
	if _recipe_selected_id < 1:
		_fail("recipe_ui_no_selection")
		return
	if _recipe_pending_id.is_empty():
		_fail("recipe_ui_no_recipe")
		return
	_recipe_pending_placement_id = _recipe_selected_id
	_recipe_pending_recipe_id = _recipe_pending_id
	_set_status("Sending recipe %s for placement #%d." % [
		_recipe_pending_recipe_id, _recipe_pending_placement_id,
	])
	if not _send({
		"type": "set_workshop_recipe",
		"placement_id": _recipe_pending_placement_id,
		"recipe_id": _recipe_pending_recipe_id,
	}):
		return
	_recipe_commands_sent += 1
	_phase = Phase.RECIPE_WAIT
	_arm_deadline(_timeout_ms)

## Accept one authoritative `set_workshop_recipe_result`. The current recipe is
## updated only from this server payload; the client then refreshes with
## `set_interest` before continuing the script.
func _on_recipe_result(message: Dictionary) -> void:
	if not _recipe_ui or _phase != Phase.RECIPE_WAIT:
		_fail("recipe_result_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	if tick != _last_tick + 1:
		_fail("recipe_result_tick_%d_after_%d" % [tick, _last_tick])
		return
	var placement_id := int(message.get("placement_id", 0))
	if placement_id != _recipe_pending_placement_id:
		_fail("recipe_result_placement_%d" % placement_id)
		return
	var recipe_id := str(message.get("recipe_id", ""))
	if recipe_id != _recipe_pending_recipe_id:
		_fail("recipe_result_recipe_%s" % recipe_id)
		return
	var recipe_name := str(message.get("recipe_name", ""))
	if recipe_name.strip_edges().is_empty():
		_fail("recipe_result_name")
		return
	var site_count := int(message.get("site_count", -1))
	var workshop_sites := int(message.get("workshop_sites", -1))
	if site_count < 1 or workshop_sites < 1 or workshop_sites > site_count:
		_fail("recipe_result_site_counts")
		return
	var industry_checksum := str(message.get("industry_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(industry_checksum) or not _is_hex16(world_checksum):
		_fail("recipe_result_checksums")
		return
	_recipe_current_id = recipe_id
	_recipe_current_name = recipe_name
	_recipe_pending_id = recipe_id
	var building := _recipe_find_building(placement_id)
	if not building.is_empty():
		building["recipe_id"] = recipe_id
	_recipe_accepted += 1
	_recipe_pending_placement_id = 0
	_recipe_pending_recipe_id = ""
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_recipe_set_panel_status("accepted", recipe_id)
	_set_status("Recipe changed to %s." % recipe_id)
	_refresh_hud()
	print((
		"MP_RECIPE_UI_RESULT status=ok placement_id=%d recipe_id=%s"
		+ " recipe_name=%s site_count=%d workshop_sites=%d"
		+ " industry_checksum=%s world_checksum=%s tick=%d"
	) % [
		placement_id,
		recipe_id,
		_recipe_marker_text(recipe_name),
		site_count,
		workshop_sites,
		industry_checksum,
		world_checksum,
		tick,
	])
	if not _send({
		"type": "set_interest",
		"center_x": _center.x,
		"center_z": _center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.RECIPE_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

## Validate the refreshed interest view reports the accepted recipe on the
## selected placement. The refreshed view is authoritative for the name/recipe
## the panel displays; local accepted state was already set from the result.
func _assert_recipe_refresh() -> bool:
	var building := _recipe_find_building(_recipe_selected_id)
	if building.is_empty():
		_fail("recipe_refresh_missing_building")
		return false
	var view_recipe := str(building.get("recipe_id", ""))
	if view_recipe != _recipe_current_id:
		_fail("recipe_refresh_recipe_%s" % view_recipe)
		return false
	_recipe_selected_name = str(building.get("name", ""))
	_recipe_refresh_panel()
	return true

## Server refusal: record the stable code and message, keep the previous
## authoritative recipe/name/checksums, and continue the script.
func _on_recipe_reject(message: Dictionary) -> void:
	var code := str(message.get("code", "missing"))
	var detail := str(message.get("message", ""))
	_recipe_refused += 1
	_recipe_last_code = code
	_recipe_last_message = detail
	_recipe_pending_placement_id = 0
	_recipe_pending_recipe_id = ""
	_recipe_set_panel_status("refused", _recipe_pending_id, code, detail)
	_set_status("Recipe refused: %s" % code)
	_refresh_hud()
	print((
		"MP_RECIPE_UI_REJECT status=ok placement_id=%d recipe_id=%s code=%s"
		+ " message=%s active_recipe=%s tick=%d world_checksum=%s"
	) % [
		_recipe_selected_id,
		_recipe_pending_id,
		code,
		_recipe_marker_text(detail),
		_recipe_current_id if not _recipe_current_id.is_empty() else "-",
		_last_tick,
		_last_checksum if not _last_checksum.is_empty() else "-",
	])
	_phase = Phase.RECIPE_ACTIVE
	_arm_deadline(_timeout_ms)
	_recipe_advance()

func _recipe_summary_marker_text() -> String:
	return (
		"MP_RECIPE_UI status=ok placement_id=%d name=%s current=%s pending=%s"
		+ " actions=%d accepted=%d refused=%d commands=%d tick=%d"
		+ " world_checksum=%s"
	) % [
		_recipe_selected_id,
		_recipe_marker_text(_recipe_selected_name),
		_recipe_current_id if not _recipe_current_id.is_empty() else "-",
		_recipe_pending_id if not _recipe_pending_id.is_empty() else "-",
		_recipe_actions_run,
		_recipe_accepted,
		_recipe_refused,
		_recipe_commands_sent,
		_last_tick,
		_last_checksum if not _last_checksum.is_empty() else "-",
	]

func _recipe_panel_a11y_failure(snapshot: Dictionary) -> String:
	for key in RECIPE_UI_A11Y_KEYS:
		var entry: Dictionary = snapshot.get(key, {})
		var label := str(entry.get("name", ""))
		var description := str(entry.get("description", ""))
		if label.strip_edges().is_empty() or description.strip_edges().is_empty():
			return "%s_empty" % key
		if label.length() > RECIPE_UI_A11Y_LIMIT or description.length() > RECIPE_UI_A11Y_LIMIT:
			return "%s_length" % key
		if label.contains("!base.ui.") or description.contains("!base.ui."):
			return "%s_leak" % key
	return ""

func _recipe_panel_a11y_checks(snapshot: Dictionary) -> int:
	var failure := _recipe_panel_a11y_failure(snapshot)
	if not failure.is_empty():
		return -1
	return RECIPE_UI_A11Y_KEYS.size()

## Deterministic smoke coverage for the recipe panel's localized bounded
## accessibility, tooltips, focusability, and live-region states. Mutates only
## local panel presentation and restores it before returning.
func _run_recipe_ui_panel_checks() -> bool:
	if _recipe_panel == null:
		_fail("recipe_ui_panel_missing")
		return false
	var checks := 0
	var snap: Dictionary = _recipe_panel.accessibility_snapshot()
	var count := _recipe_panel_a11y_checks(snap)
	if count < 0:
		_fail("recipe_ui_a11y_en_%s" % _recipe_panel_a11y_failure(snap))
		return false
	checks += count
	for key in RECIPE_UI_BUTTON_KEYS:
		var entry: Dictionary = snap.get(key, {})
		if str(entry.get("focus_mode", "")) != "all" or not bool(entry.get("reachable", false)):
			_fail("recipe_ui_a11y_focus_%s" % key)
			return false
		if str(entry.get("tooltip", "")).strip_edges().is_empty():
			_fail("recipe_ui_a11y_tooltip_%s" % key)
			return false
		var button: Button = _recipe_panel.get_node("RecipeUIRows/RecipeUIButtons/RecipeUI" + str(key).capitalize())
		if button.focus_neighbor_left.is_empty() or button.focus_neighbor_right.is_empty():
			_fail("recipe_ui_a11y_focus_neighbors_%s" % key)
			return false
		checks += 1
	var focused = get_viewport().gui_get_focus_owner()
	if focused == null or not _recipe_panel.is_ancestor_of(focused):
		_fail("recipe_ui_a11y_focus_apply")
		return false
	checks += 1
	for key in RECIPE_UI_DATA_KEYS:
		var entry: Dictionary = snap.get(key, {})
		if not bool(entry.get("text_direction_ltr", false)):
			_fail("recipe_ui_a11y_data_ltr_%s" % key)
			return false
		checks += 1
	var en_title := str(snap["title"].get("text", ""))
	var en_prev := str(snap["prev"].get("text", ""))
	var saved_locale := str(_recipe_panel.snapshot().get("locale", "en"))
	_recipe_panel.set_locale("de")
	snap = _recipe_panel.accessibility_snapshot()
	count = _recipe_panel_a11y_checks(snap)
	if count < 0:
		_fail("recipe_ui_a11y_de_%s" % _recipe_panel_a11y_failure(snap))
		return false
	checks += count
	if (
		str(snap["title"].get("text", "")) == en_title
		or str(snap["prev"].get("text", "")) == en_prev
	):
		_fail("recipe_ui_a11y_de_diff")
		return false
	checks += 1
	_recipe_panel.set_state(
		1, "Long".repeat(60), "planks", "Planks", "clothing"
	)
	_recipe_panel.set_status(
		"refused", "clothing", "same_recipe", "Message ".repeat(40)
	)
	snap = _recipe_panel.accessibility_snapshot()
	count = _recipe_panel_a11y_checks(snap)
	if count < 0:
		_fail("recipe_ui_a11y_long_%s" % _recipe_panel_a11y_failure(snap))
		return false
	checks += count
	if str(snap["status"].get("live", "")) != "assertive":
		_fail("recipe_ui_a11y_refused_live")
		return false
	checks += 1
	_recipe_panel.set_status("accepted", "clothing")
	snap = _recipe_panel.accessibility_snapshot()
	if str(snap["status"].get("live", "")) != "polite":
		_fail("recipe_ui_a11y_accepted_live")
		return false
	checks += 1
	_recipe_panel.set_locale(saved_locale)
	_recipe_refresh_panel()
	print("MP_RECIPE_UI_A11Y status=ok checks=%d" % checks)
	return true

func _recipe_finish() -> void:
	if _finished:
		return
	if _smoke and not _run_recipe_ui_panel_checks():
		return
	_recipe_marker = _recipe_summary_marker_text()
	print(_recipe_marker)
	_set_status("Recipe UI complete; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

func _on_recipe_pending_changed(recipe_id: String) -> void:
	if not _recipe_ui or _phase != Phase.RECIPE_ACTIVE or not _recipe_actions.is_empty():
		return
	_recipe_pending_id = recipe_id
	_recipe_set_panel_status("pending", recipe_id)
	_set_status("Recipe selected: %s; not applied." % recipe_id)

func _on_recipe_apply_requested(recipe_id: String) -> void:
	if not _recipe_ui or _phase != Phase.RECIPE_ACTIVE or not _recipe_actions.is_empty():
		return
	_recipe_pending_id = recipe_id
	_recipe_apply()

func _on_recipe_cancel_requested() -> void:
	if not _recipe_ui or _phase != Phase.RECIPE_ACTIVE or not _recipe_actions.is_empty():
		return
	_recipe_finish()

# --- Opt-in road-width UI (`--road-width-ui`) -------------------------------

## Decode a wire `u8` road width strictly to the `2..=24` m range. Godot's JSON
## parser returns every number as a float, so an integral finite float in range
## is accepted; a missing value, non-integral/non-finite/non-number, or an
## out-of-range value fails with a stable prefix code instead of being coerced.
func _decode_strict_road_width(value: Variant, present: bool, prefix: String) -> Dictionary:
	if not present:
		return {"ok": false, "value": 0, "error": prefix + "_width_missing"}
	if typeof(value) == TYPE_INT:
		var int_value := int(value)
		if (
			int_value < ROAD_WIDTH_UI_MIN_WIDTH_M
			or int_value > ROAD_WIDTH_UI_MAX_WIDTH_M
		):
			return {"ok": false, "value": 0, "error": prefix + "_width_range"}
		return {"ok": true, "value": int_value, "error": ""}
	if typeof(value) == TYPE_FLOAT:
		var float_value := float(value)
		if not is_finite(float_value) or float_value != floorf(float_value):
			return {"ok": false, "value": 0, "error": prefix + "_width_type"}
		if (
			float_value < float(ROAD_WIDTH_UI_MIN_WIDTH_M)
			or float_value > float(ROAD_WIDTH_UI_MAX_WIDTH_M)
		):
			return {"ok": false, "value": 0, "error": prefix + "_width_range"}
		return {"ok": true, "value": int(float_value), "error": ""}
	return {"ok": false, "value": 0, "error": prefix + "_width_type"}

func _road_width_marker_text(value: String) -> String:
	return value.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()

func _road_width_pair_text(point: Vector2) -> String:
	return "%d,%d" % [int(round(point.x)), int(round(point.y))]

func _road_width_endpoint_text(point: Vector2) -> String:
	return "(%d, %d)" % [int(round(point.x)), int(round(point.y))]

func _road_width_find(road_id: int) -> Dictionary:
	for road in _roads:
		if int(road.get("id", 0)) == road_id:
			return road
	return {}

func _road_width_selected_index() -> int:
	for index in range(_roads.size()):
		if int(_roads[index].get("id", 0)) == _road_width_selected_id:
			return index
	return -1

func _road_width_refresh_panel() -> void:
	if _road_width_panel == null:
		return
	_road_width_panel.set_state(
		_road_width_selected_id,
		_road_width_endpoint_text(_road_width_selected_start),
		_road_width_endpoint_text(_road_width_selected_end),
		_road_width_current_width,
		_road_width_pending_width,
	)
	_road_width_panel.set_status(
		str(_road_width_panel_status.get("kind", "idle")),
		int(_road_width_panel_status.get("width", 0)),
		str(_road_width_panel_status.get("code", "")),
		str(_road_width_panel_status.get("message", "")),
	)

func _road_width_set_panel_status(
	kind: String, width_m: int = 0, code: String = "", message: String = ""
) -> void:
	_road_width_panel_status = {
		"kind": kind,
		"width": width_m,
		"code": code,
		"message": message,
	}
	_road_width_refresh_panel()

func _road_width_begin() -> void:
	_road_width_action_index = 0
	_road_width_actions_run = 0
	_road_width_actions_total = _road_width_actions.size()
	_road_width_commands_sent = 0
	_road_width_accepted = 0
	_road_width_changed = 0
	_road_width_unchanged = 0
	_road_width_refused = 0
	_road_width_last_code = ""
	_road_width_last_message = ""
	_road_width_inflight_id = 0
	_road_width_inflight_width = 0
	_road_width_selected_id = 0
	_road_width_selected_start = Vector2.ZERO
	_road_width_selected_end = Vector2.ZERO
	_road_width_current_width = 0
	_road_width_pending_width = 0
	if _roads.is_empty():
		_fail("road_width_ui_no_roads")
		return
	_road_width_apply_selection(_roads[0], false)
	if _road_width_panel != null:
		_road_width_panel.open()
	_phase = Phase.ROAD_WIDTH_ACTIVE
	_arm_deadline(_timeout_ms)
	_road_width_set_panel_status("idle")
	_set_status("Road width UI ready.")
	_refresh_hud()
	if _road_width_actions.is_empty():
		return
	_road_width_advance()

## Run one local/scripted road-width action. `apply` blocks in `ROAD_WIDTH_WAIT`
## or `ROAD_WIDTH_SNAPSHOT_SENT` until the server replies; `cancel` disconnects
## without sending a road-width command.
func _road_width_advance() -> void:
	if _finished or not _road_width_ui or _phase != Phase.ROAD_WIDTH_ACTIVE:
		return
	if _road_width_action_index >= _road_width_actions.size():
		if _road_width_actions.is_empty():
			_arm_deadline(_timeout_ms)
			return
		_road_width_finish()
		return
	var action: Dictionary = _road_width_actions[_road_width_action_index]
	_road_width_action_index += 1
	_road_width_actions_run += 1
	match str(action.get("kind", "")):
		"select":
			_road_width_select_action(int(action.get("id", 0)))
		"prev":
			_road_width_step_action(-1)
		"next":
			_road_width_step_action(1)
		"increase":
			_road_width_adjust_action(ROAD_WIDTH_UI_STEP_M)
		"decrease":
			_road_width_adjust_action(-ROAD_WIDTH_UI_STEP_M)
		"apply":
			_road_width_apply()
		"cancel":
			_road_width_finish()
		_:
			_fail("road_width_ui_action_invalid")

func _road_width_apply_selection(road: Dictionary, emit_marker: bool) -> void:
	var road_id := int(road.get("id", 0))
	var start: Vector2 = road.get("start", Vector2.ZERO)
	var end: Vector2 = road.get("end", Vector2.ZERO)
	var width_m := int(road.get("width_m", 0))
	_road_width_selected_id = road_id
	_road_width_selected_start = start
	_road_width_selected_end = end
	_road_width_current_width = width_m
	_road_width_pending_width = width_m
	_road_width_set_panel_status("idle")
	if emit_marker:
		print("MP_ROAD_WIDTH_UI_SELECT status=ok road_id=%d start=%s end=%s width=%d" % [
			road_id,
			_road_width_pair_text(start),
			_road_width_pair_text(end),
			width_m,
		])
	_refresh_hud()

func _road_width_select_action(road_id: int) -> void:
	var road := _road_width_find(road_id)
	if road.is_empty():
		_fail("road_width_ui_unknown_road_%d" % road_id)
		return
	_road_width_apply_selection(road, true)
	_set_status("Road width UI: road #%d selected." % road_id)
	_road_width_advance()

func _road_width_step_action(step: int) -> void:
	if _roads.is_empty():
		_fail("road_width_ui_no_roads")
		return
	var index := _road_width_selected_index()
	if index < 0:
		index = 0 if step >= 0 else _roads.size() - 1
	else:
		index = posmod(index + step, _roads.size())
	_road_width_apply_selection(_roads[index], true)
	_set_status("Road width UI: road #%d selected." % _road_width_selected_id)
	_road_width_advance()

func _road_width_adjust_action(delta: int) -> void:
	if _road_width_selected_id < 1:
		_fail("road_width_ui_no_selection")
		return
	var next_m := clampi(
		_road_width_pending_width + delta,
		ROAD_WIDTH_UI_MIN_WIDTH_M,
		ROAD_WIDTH_UI_MAX_WIDTH_M,
	)
	_road_width_pending_width = next_m
	_road_width_set_panel_status("pending", next_m)
	_set_status("Road width pending: %d m; not applied." % next_m)
	print("MP_ROAD_WIDTH_UI_PENDING status=ok road_id=%d width=%d applied=0" % [
		_road_width_selected_id, next_m,
	])
	_refresh_hud()
	_road_width_advance()

func _road_width_apply() -> void:
	if _road_width_selected_id < 1:
		_fail("road_width_ui_no_selection")
		return
	if (
		_road_width_pending_width < ROAD_WIDTH_UI_MIN_WIDTH_M
		or _road_width_pending_width > ROAD_WIDTH_UI_MAX_WIDTH_M
	):
		_fail("road_width_ui_invalid_width")
		return
	_road_width_inflight_id = _road_width_selected_id
	_road_width_inflight_width = _road_width_pending_width
	_set_status("Sending road width %d m for road #%d." % [
		_road_width_inflight_width, _road_width_inflight_id,
	])
	if not _send({
		"type": "set_road_width",
		"road_id": _road_width_inflight_id,
		"width_m": _road_width_inflight_width,
	}):
		return
	_road_width_commands_sent += 1
	_phase = Phase.ROAD_WIDTH_WAIT
	_arm_deadline(_timeout_ms)

## Accept one authoritative `set_road_width_result`. The current width is
## updated only from this server payload; the client then refreshes with
## `set_interest` before continuing the script.
func _on_road_width_result(message: Dictionary) -> void:
	if not _road_width_ui or _phase != Phase.ROAD_WIDTH_WAIT:
		_fail("road_width_result_in_%s" % _phase_name())
		return
	if not message.has("changed") or typeof(message["changed"]) != TYPE_BOOL:
		_fail("road_width_result_changed_type")
		return
	var changed := bool(message["changed"])
	var tick := int(message.get("tick", -1))
	var expected_tick := _last_tick + (1 if changed else 0)
	if tick != expected_tick:
		_fail("road_width_result_tick_%d_after_%d" % [tick, _last_tick])
		return
	var road_id := int(message.get("road_id", 0))
	if road_id != _road_width_inflight_id:
		_fail("road_width_result_id_%d" % road_id)
		return
	var width_info := _decode_strict_road_width(
		message.get("width_m", null), message.has("width_m"), "road_width_result"
	)
	if not bool(width_info.get("ok", false)):
		_fail(str(width_info.get("error", ROAD_WIDTH_RESULT_WIDTH_TYPE)))
		return
	var width_m := int(width_info.get("value", 0))
	if width_m != _road_width_inflight_width:
		_fail("road_width_result_width_%d" % width_m)
		return
	var road_checksum := str(message.get("road_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(road_checksum) or not _is_hex16(world_checksum):
		_fail("road_width_result_checksums")
		return
	if changed:
		if width_m == _road_width_current_width:
			_fail("road_width_result_changed_flag")
			return
	else:
		if width_m != _road_width_current_width:
			_fail("road_width_result_changed_flag")
			return
	var road_raw: Variant = message.get("road", null)
	if typeof(road_raw) != TYPE_DICTIONARY:
		_fail("road_width_result_road")
		return
	var road: Dictionary = road_raw
	if int(road.get("id", -1)) != road_id:
		_fail("road_width_result_road_id")
		return
	var returned_width := _decode_strict_road_width(
		road.get("width_m", null), road.has("width_m"), "road_width_result"
	)
	if not bool(returned_width.get("ok", false)):
		_fail(str(returned_width.get("error", ROAD_WIDTH_RESULT_WIDTH_TYPE)))
		return
	if int(returned_width.get("value", 0)) != width_m:
		_fail("road_width_result_road_width")
		return
	var start_raw: Variant = road.get("start", null)
	var end_raw: Variant = road.get("end", null)
	if not InterestRender.is_world_pair(start_raw) or not InterestRender.is_world_pair(end_raw):
		_fail("road_width_result_road_endpoints")
		return
	var start := Vector2(float(start_raw[0]), float(start_raw[1]))
	var end := Vector2(float(end_raw[0]), float(end_raw[1]))
	if (
		not start.is_equal_approx(_road_width_selected_start)
		or not end.is_equal_approx(_road_width_selected_end)
	):
		_fail("road_width_result_road_endpoints")
		return
	_road_width_current_width = width_m
	_road_width_pending_width = width_m
	_road_width_inflight_id = 0
	_road_width_inflight_width = 0
	_road_width_accepted += 1
	if changed:
		_road_width_changed += 1
	else:
		_road_width_unchanged += 1
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_road_width_set_panel_status("accepted" if changed else "unchanged", width_m)
	_set_status(
		"Road width set to %d m." % width_m if changed
		else "Road width already %d m; no change." % width_m
	)
	_refresh_hud()
	print((
		"MP_ROAD_WIDTH_UI_RESULT status=ok road_id=%d width_m=%d changed=%s"
		+ " road_checksum=%s world_checksum=%s tick=%d"
	) % [
		road_id,
		width_m,
		"true" if changed else "false",
		road_checksum,
		world_checksum,
		tick,
	])
	if not _send({
		"type": "set_interest",
		"center_x": _center.x,
		"center_z": _center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.ROAD_WIDTH_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

## Validate the refreshed interest view reports the accepted width on the
## selected road with the same endpoints. The refreshed view is authoritative
## for the record the panel displays; accepted state already came from payload.
func _assert_road_width_refresh() -> bool:
	var road := _road_width_find(_road_width_selected_id)
	if road.is_empty():
		_fail("road_width_refresh_missing_road")
		return false
	var view_width := int(road.get("width_m", -1))
	if view_width != _road_width_current_width:
		_fail("road_width_refresh_width_%d" % view_width)
		return false
	var start: Vector2 = road.get("start", Vector2.ZERO)
	var end: Vector2 = road.get("end", Vector2.ZERO)
	if (
		not start.is_equal_approx(_road_width_selected_start)
		or not end.is_equal_approx(_road_width_selected_end)
	):
		_fail("road_width_refresh_endpoints")
		return false
	_road_width_refresh_panel()
	return true

## Server refusal: record the stable code and message, keep the previous
## authoritative width/checksums, and continue the script.
func _on_road_width_reject(message: Dictionary) -> void:
	var code := str(message.get("code", "missing"))
	var detail := str(message.get("message", ""))
	_road_width_refused += 1
	_road_width_last_code = code
	_road_width_last_message = detail
	_road_width_inflight_id = 0
	_road_width_inflight_width = 0
	_road_width_set_panel_status("refused", _road_width_pending_width, code, detail)
	_set_status("Road width refused: %s" % code)
	_refresh_hud()
	print((
		"MP_ROAD_WIDTH_UI_REJECT status=ok road_id=%d width_m=%d code=%s"
		+ " message=%s current_width=%d tick=%d world_checksum=%s"
	) % [
		_road_width_selected_id,
		_road_width_pending_width,
		code,
		_road_width_marker_text(detail),
		_road_width_current_width,
		_last_tick,
		_last_checksum if not _last_checksum.is_empty() else "-",
	])
	_phase = Phase.ROAD_WIDTH_ACTIVE
	_arm_deadline(_timeout_ms)
	_road_width_advance()

func _road_width_summary_marker_text() -> String:
	return (
		"MP_ROAD_WIDTH_UI status=ok road_id=%d start=%s end=%s current=%d pending=%d"
		+ " actions=%d accepted=%d changed=%d unchanged=%d refused=%d"
		+ " commands=%d tick=%d world_checksum=%s"
	) % [
		_road_width_selected_id,
		_road_width_pair_text(_road_width_selected_start),
		_road_width_pair_text(_road_width_selected_end),
		_road_width_current_width,
		_road_width_pending_width,
		_road_width_actions_run,
		_road_width_accepted,
		_road_width_changed,
		_road_width_unchanged,
		_road_width_refused,
		_road_width_commands_sent,
		_last_tick,
		_last_checksum if not _last_checksum.is_empty() else "-",
	]

func _road_width_panel_a11y_failure(snapshot: Dictionary) -> String:
	for key in ROAD_WIDTH_UI_A11Y_KEYS:
		var entry: Dictionary = snapshot.get(key, {})
		var label := str(entry.get("name", ""))
		var description := str(entry.get("description", ""))
		if label.strip_edges().is_empty() or description.strip_edges().is_empty():
			return "%s_empty" % key
		if label.length() > ROAD_WIDTH_UI_A11Y_LIMIT or description.length() > ROAD_WIDTH_UI_A11Y_LIMIT:
			return "%s_length" % key
		if label.contains("!base.ui.") or description.contains("!base.ui."):
			return "%s_leak" % key
	return ""

func _road_width_panel_a11y_checks(snapshot: Dictionary) -> int:
	var failure := _road_width_panel_a11y_failure(snapshot)
	if not failure.is_empty():
		return -1
	return ROAD_WIDTH_UI_A11Y_KEYS.size()

## Deterministic smoke coverage for the road-width panel's localized bounded
## accessibility, tooltips, focusability, live-region states, width clamping,
## strict width decoding, and RTL root mirroring. Mutates only local panel
## presentation and restores it before returning.
func _run_road_width_ui_panel_checks() -> bool:
	if _road_width_panel == null:
		_fail("road_width_ui_panel_missing")
		return false
	var checks := 0
	var snap: Dictionary = _road_width_panel.accessibility_snapshot()
	var count := _road_width_panel_a11y_checks(snap)
	if count < 0:
		_fail("road_width_ui_a11y_en_%s" % _road_width_panel_a11y_failure(snap))
		return false
	checks += count
	var button_paths := {
		"prev_road": "RoadWidthUIRows/RoadWidthUIRoadRow/RoadWidthUIPrev",
		"next_road": "RoadWidthUIRows/RoadWidthUIRoadRow/RoadWidthUINext",
		"decrease": "RoadWidthUIRows/RoadWidthUIWidthRow/RoadWidthUIDecrement",
		"increase": "RoadWidthUIRows/RoadWidthUIWidthRow/RoadWidthUIIncrease",
		"apply": "RoadWidthUIRows/RoadWidthUIActionRow/RoadWidthUIApply",
		"cancel": "RoadWidthUIRows/RoadWidthUIActionRow/RoadWidthUICancel",
	}
	for key in ROAD_WIDTH_UI_BUTTON_KEYS:
		var entry: Dictionary = snap.get(key, {})
		if str(entry.get("focus_mode", "")) != "all" or not bool(entry.get("reachable", false)):
			_fail("road_width_ui_a11y_focus_%s" % key)
			return false
		if str(entry.get("tooltip", "")).strip_edges().is_empty():
			_fail("road_width_ui_a11y_tooltip_%s" % key)
			return false
		var button: Button = _road_width_panel.get_node(str(button_paths[key]))
		if button.focus_neighbor_left.is_empty() or button.focus_neighbor_right.is_empty():
			_fail("road_width_ui_a11y_focus_neighbors_%s" % key)
			return false
		checks += 1
	var focused = get_viewport().gui_get_focus_owner()
	if focused == null or not _road_width_panel.is_ancestor_of(focused):
		_fail("road_width_ui_a11y_focus_apply")
		return false
	checks += 1
	for key in ROAD_WIDTH_UI_DATA_KEYS:
		var entry: Dictionary = snap.get(key, {})
		if not bool(entry.get("text_direction_ltr", false)):
			_fail("road_width_ui_a11y_data_ltr_%s" % key)
			return false
		checks += 1
	var en_title := str(snap["title"].get("text", ""))
	var en_prev := str(snap["prev_road"].get("text", ""))
	var saved_locale := str(_road_width_panel.snapshot().get("locale", "en"))
	_road_width_panel.set_locale("de")
	snap = _road_width_panel.accessibility_snapshot()
	count = _road_width_panel_a11y_checks(snap)
	if count < 0:
		_fail("road_width_ui_a11y_de_%s" % _road_width_panel_a11y_failure(snap))
		return false
	checks += count
	if (
		str(snap["title"].get("text", "")) == en_title
		or str(snap["prev_road"].get("text", "")) == en_prev
	):
		_fail("road_width_ui_a11y_de_diff")
		return false
	checks += 1
	_road_width_panel.set_state(
		1, "(Long ".repeat(60), "End ".repeat(60), 6, 12
	)
	_road_width_panel.set_status(
		"refused", 12, "role.forbidden", "Message ".repeat(40)
	)
	snap = _road_width_panel.accessibility_snapshot()
	count = _road_width_panel_a11y_checks(snap)
	if count < 0:
		_fail("road_width_ui_a11y_long_%s" % _road_width_panel_a11y_failure(snap))
		return false
	checks += count
	if str(snap["status"].get("live", "")) != "assertive":
		_fail("road_width_ui_a11y_refused_live")
		return false
	checks += 1
	_road_width_panel.set_status("accepted", 12)
	snap = _road_width_panel.accessibility_snapshot()
	if str(snap["status"].get("live", "")) != "polite":
		_fail("road_width_ui_a11y_accepted_live")
		return false
	checks += 1
	_road_width_panel.set_locale(saved_locale)
	# Width controls clamp to 2..=24 m and do not emit at the bounds.
	_road_width_panel.set_state(1, "(0, 0)", "(1, 0)", 2, 2)
	if (
		_road_width_panel.press_decrement()
		or int(_road_width_panel.snapshot().get("pending_width", -1)) != 2
	):
		_fail("road_width_ui_clamp_min")
		return false
	checks += 1
	_road_width_panel.set_state(1, "(0, 0)", "(1, 0)", 24, 24)
	if (
		_road_width_panel.press_increment()
		or int(_road_width_panel.snapshot().get("pending_width", -1)) != 24
	):
		_fail("road_width_ui_clamp_max")
		return false
	checks += 1
	_road_width_panel.set_state(1, "(0, 0)", "(1, 0)", 12, 12)
	if (
		not _road_width_panel.press_decrement()
		or int(_road_width_panel.snapshot().get("pending_width", -1)) != 11
	):
		_fail("road_width_ui_clamp_step_down")
		return false
	checks += 1
	if (
		not _road_width_panel.press_increment()
		or int(_road_width_panel.snapshot().get("pending_width", -1)) != 12
	):
		_fail("road_width_ui_clamp_step_up")
		return false
	checks += 1
	var decode_cases := [
		[null, false, false, ROAD_WIDTH_VIEW_WIDTH_MISSING, 0],
		["8", true, false, ROAD_WIDTH_VIEW_WIDTH_TYPE, 0],
		[8.5, true, false, ROAD_WIDTH_VIEW_WIDTH_TYPE, 0],
		[1, true, false, ROAD_WIDTH_VIEW_WIDTH_RANGE, 0],
		[25, true, false, ROAD_WIDTH_VIEW_WIDTH_RANGE, 0],
		[2, true, true, "", 2],
		[24.0, true, true, "", 24],
		[8, true, true, "", 8],
	]
	for case_index in range(decode_cases.size()):
		var sample: Array = decode_cases[case_index]
		var decoded := _decode_strict_road_width(
			sample[0], bool(sample[1]), "road_width_view"
		)
		if (
			bool(decoded.get("ok", false)) != bool(sample[2])
			or str(decoded.get("error", "")) != str(sample[3])
			or int(decoded.get("value", -1)) != int(sample[4])
		):
			_fail("road_width_ui_decode_%d" % case_index)
			return false
		checks += 1
	_road_width_panel.apply_direction("rtl")
	if int(_road_width_panel.layout_direction) != Control.LAYOUT_DIRECTION_RTL:
		_fail("road_width_ui_rtl_direction")
		return false
	checks += 1
	_road_width_panel.apply_direction("ltr")
	_road_width_refresh_panel()
	print("MP_ROAD_WIDTH_UI_A11Y status=ok checks=%d" % checks)
	return true

func _road_width_finish() -> void:
	if _finished:
		return
	if _smoke and not _run_road_width_ui_panel_checks():
		return
	_road_width_marker = _road_width_summary_marker_text()
	print(_road_width_marker)
	_set_status("Road width UI complete; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

func _on_road_width_road_step_requested(step: int) -> void:
	if not _road_width_ui or _phase != Phase.ROAD_WIDTH_ACTIVE or not _road_width_actions.is_empty():
		return
	if _roads.is_empty():
		return
	var index := _road_width_selected_index()
	if index < 0:
		index = 0 if step >= 0 else _roads.size() - 1
	else:
		index = posmod(index + step, _roads.size())
	_road_width_apply_selection(_roads[index], false)
	_set_status("Road width UI: road #%d selected." % _road_width_selected_id)

func _on_road_width_pending_changed(width_m: int) -> void:
	if not _road_width_ui or _phase != Phase.ROAD_WIDTH_ACTIVE or not _road_width_actions.is_empty():
		return
	_road_width_pending_width = clampi(
		width_m, ROAD_WIDTH_UI_MIN_WIDTH_M, ROAD_WIDTH_UI_MAX_WIDTH_M
	)
	_road_width_set_panel_status("pending", _road_width_pending_width)
	_set_status("Road width pending: %d m; not applied." % _road_width_pending_width)

func _on_road_width_apply_requested(width_m: int) -> void:
	if not _road_width_ui or _phase != Phase.ROAD_WIDTH_ACTIVE or not _road_width_actions.is_empty():
		return
	if _road_width_selected_id < 1:
		return
	_road_width_pending_width = clampi(
		width_m, ROAD_WIDTH_UI_MIN_WIDTH_M, ROAD_WIDTH_UI_MAX_WIDTH_M
	)
	_road_width_apply()

func _on_road_width_cancel_requested() -> void:
	if not _road_width_ui or _phase != Phase.ROAD_WIDTH_ACTIVE or not _road_width_actions.is_empty():
		return
	_road_width_finish()

# --- Opt-in building-move UI (`--move-ui`) ---------------------------------

func _move_ui_marker_text(value: String) -> String:
	return value.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()

func _move_ui_find_building(placement_id: int) -> Dictionary:
	for building in _buildings:
		if int(building.get("id", 0)) == placement_id:
			return building
	return {}

func _move_ui_selected_index() -> int:
	for index in range(_buildings.size()):
		if int(_buildings[index].get("id", 0)) == _move_ui_selected_id:
			return index
	return -1

func _move_ui_current_center(placement_id: int) -> Vector2:
	if _move_ui_tracked.has(placement_id):
		var tracked: Dictionary = _move_ui_tracked[placement_id]
		return tracked.get("center", Vector2.ZERO)
	var building := _move_ui_find_building(placement_id)
	if not building.is_empty():
		return building.get("center", Vector2.ZERO)
	return Vector2.ZERO

func _move_ui_current_rotation(placement_id: int) -> Dictionary:
	if _move_ui_tracked.has(placement_id):
		var tracked: Dictionary = _move_ui_tracked[placement_id]
		return {"known": true, "rotation": int(tracked.get("rotation", 0))}
	return {"known": false, "rotation": 0}

func _move_ui_recipe(placement_id: int) -> String:
	var building := _move_ui_find_building(placement_id)
	if building.is_empty():
		return ""
	return str(building.get("recipe_id", ""))

func _move_ui_refresh_panel() -> void:
	if _move_ui_panel == null:
		return
	var center := Vector2.ZERO
	if _move_ui_selected_id > 0:
		center = _move_ui_current_center(_move_ui_selected_id)
	var rotation_info := _move_ui_current_rotation(_move_ui_selected_id)
	_move_ui_panel.set_state(
		_move_ui_selected_id,
		_move_ui_selected_name,
		center,
		int(rotation_info.get("rotation", 0)),
		bool(rotation_info.get("known", false)),
		_move_ui_recipe(_move_ui_selected_id),
		_move_ui_pending_x,
		_move_ui_pending_z,
		_move_ui_pending_rotation,
		_move_ui_selected_index(),
		_buildings.size(),
	)
	_move_ui_panel.set_status(
		str(_move_ui_panel_status.get("kind", "idle")),
		int(_move_ui_panel_status.get("id", 0)),
		float(_move_ui_panel_status.get("x", 0.0)),
		float(_move_ui_panel_status.get("z", 0.0)),
		int(_move_ui_panel_status.get("rotation", 0)),
		str(_move_ui_panel_status.get("code", "")),
		str(_move_ui_panel_status.get("message", "")),
	)

func _move_ui_set_panel_status(
	kind: String,
	placement_id: int = 0,
	x: float = 0.0,
	z: float = 0.0,
	rotation_deg: int = 0,
	code: String = "",
	message: String = "",
) -> void:
	_move_ui_panel_status = {
		"kind": kind,
		"id": placement_id,
		"x": x,
		"z": z,
		"rotation": rotation_deg,
		"code": code,
		"message": message,
	}
	_move_ui_refresh_panel()

func _move_ui_begin() -> void:
	_move_ui_action_index = 0
	_move_ui_actions_run = 0
	_move_ui_commands_sent = 0
	_move_ui_accepted = 0
	_move_ui_changed = 0
	_move_ui_unchanged = 0
	_move_ui_refused = 0
	_move_ui_select_refused = 0
	_move_ui_last_code = ""
	_move_ui_last_message = ""
	_move_ui_selected_id = 0
	_move_ui_selected_name = ""
	_move_ui_pending_x = 0.0
	_move_ui_pending_z = 0.0
	_move_ui_pending_rotation = 0
	_move_ui_inflight_id = 0
	_move_ui_inflight_x = 0.0
	_move_ui_inflight_z = 0.0
	_move_ui_inflight_rotation = 0
	_move_ui_tracked = {}
	_move_ui_expected_view_id = 0
	_move_ui_expected_view_center = Vector2.ZERO
	if _buildings.is_empty():
		_fail("move_ui_no_buildings")
		return
	_move_ui_apply_selection(_buildings[0], false)
	if _move_ui_panel != null:
		_move_ui_panel.open()
	_phase = Phase.MOVE_UI_ACTIVE
	_arm_deadline(_timeout_ms)
	_move_ui_set_panel_status("idle")
	_set_status("Move UI ready.")
	_refresh_hud()
	if _move_ui_actions.is_empty():
		return
	_move_ui_advance()

## Run one local/scripted move-UI action. `apply` blocks in MOVE_UI_WAIT or
## MOVE_UI_SNAPSHOT_SENT until the server result/reject and refresh finish;
## `cancel` disconnects without sending a move command.
func _move_ui_advance() -> void:
	if _finished or not _move_ui or _phase != Phase.MOVE_UI_ACTIVE:
		return
	if _move_ui_action_index >= _move_ui_actions.size():
		if _move_ui_actions.is_empty():
			_arm_deadline(_timeout_ms)
			return
		_move_ui_finish()
		return
	var action: Dictionary = _move_ui_actions[_move_ui_action_index]
	_move_ui_action_index += 1
	_move_ui_actions_run += 1
	match str(action.get("kind", "")):
		"select":
			_move_ui_select_action(int(action.get("id", 0)))
		"prev":
			_move_ui_step_action(-1)
		"next":
			_move_ui_step_action(1)
		"move":
			_move_ui_move_action(
				float(action.get("x", 0.0)), float(action.get("z", 0.0))
			)
		"nudge":
			_move_ui_nudge_action(int(action.get("dx", 0)), int(action.get("dz", 0)))
		"rotate":
			_move_ui_rotate_action(int(action.get("rotation", 0)))
		"apply":
			_move_ui_apply()
		"cancel":
			_move_ui_finish()
		_:
			_fail("move_ui_action_invalid")

func _move_ui_apply_selection(building: Dictionary, emit_marker: bool) -> void:
	var placement_id := int(building.get("id", 0))
	var name := str(building.get("name", ""))
	var center := _move_ui_current_center(placement_id)
	var rotation_info := _move_ui_current_rotation(placement_id)
	var recipe_id := str(building.get("recipe_id", ""))
	_move_ui_selected_id = placement_id
	_move_ui_selected_name = name
	_move_ui_pending_x = clampf(
		roundf(center.x / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	_move_ui_pending_z = clampf(
		roundf(center.y / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	_move_ui_pending_rotation = (
		int(rotation_info.get("rotation", 0))
		if bool(rotation_info.get("known", false))
		else 0
	)
	_move_ui_set_panel_status("idle")
	if emit_marker:
		var rotation_text := (
			str(_move_ui_pending_rotation)
			if bool(rotation_info.get("known", false))
			else "-"
		)
		print((
			"MP_MOVE_UI_SELECT status=ok id=%d name=%s center=%.1f,%.1f"
			+ " rotation=%s recipe=%s count=%d index=%d"
		) % [
			placement_id,
			_move_ui_marker_text(name),
			center.x,
			center.y,
			rotation_text,
			recipe_id if not recipe_id.is_empty() else "-",
			_buildings.size(),
			_move_ui_selected_index(),
		])
	_refresh_hud()

func _move_ui_select_action(placement_id: int) -> void:
	var building := _move_ui_find_building(placement_id)
	if building.is_empty():
		_move_ui_refuse_selection(placement_id)
		_move_ui_advance()
		return
	_move_ui_apply_selection(building, true)
	_set_status("Move UI: building #%d selected." % placement_id)
	_move_ui_advance()

func _move_ui_refuse_selection(placement_id: int) -> void:
	_move_ui_select_refused += 1
	_move_ui_last_code = "MOVE_UNKNOWN_PLACEMENT"
	_move_ui_last_message = ""
	_move_ui_set_panel_status(
		"select_refused", placement_id, 0.0, 0.0, 0, "MOVE_UNKNOWN_PLACEMENT", ""
	)
	_set_status("Move UI: selection refused for #%d." % placement_id)
	_refresh_hud()
	print(
		"MP_MOVE_UI_SELECT_REFUSED status=ok id=%d code=MOVE_UNKNOWN_PLACEMENT"
		% placement_id
	)

func _move_ui_step_action(step: int) -> void:
	if _buildings.is_empty():
		_fail("move_ui_no_buildings")
		return
	var index := _move_ui_selected_index()
	if index < 0:
		index = 0 if step >= 0 else _buildings.size() - 1
	else:
		index = posmod(index + step, _buildings.size())
	_move_ui_apply_selection(_buildings[index], true)
	_set_status("Move UI: building #%d selected." % _move_ui_selected_id)
	_move_ui_advance()

func _move_ui_apply_pending(
	x: float, z: float, rotation_deg: int, emit_marker: bool
) -> void:
	if _move_ui_selected_id < 1:
		_fail("move_ui_no_selection")
		return
	if not is_finite(x) or not is_finite(z):
		_fail("move_ui_target_invalid")
		return
	var rotation := PlacementUI.canonical_rotation(rotation_deg)
	if rotation < 0:
		_fail("move_ui_rotation_invalid")
		return
	_move_ui_pending_x = clampf(
		roundf(x / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	_move_ui_pending_z = clampf(
		roundf(z / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	_move_ui_pending_rotation = rotation
	_move_ui_set_panel_status(
		"pending",
		_move_ui_selected_id,
		_move_ui_pending_x,
		_move_ui_pending_z,
		_move_ui_pending_rotation,
	)
	_set_status("Move UI: pending target not sent.")
	_refresh_hud()
	if emit_marker:
		print((
			"MP_MOVE_UI_PENDING status=ok id=%d x=%.1f z=%.1f rotation=%d"
			+ " applied=0"
		) % [
			_move_ui_selected_id,
			_move_ui_pending_x,
			_move_ui_pending_z,
			_move_ui_pending_rotation,
		])

func _move_ui_move_action(x: float, z: float) -> void:
	_move_ui_apply_pending(x, z, _move_ui_pending_rotation, true)
	_move_ui_advance()

func _move_ui_nudge_action(dx: int, dz: int) -> void:
	_move_ui_apply_pending(
		_move_ui_pending_x + float(dx) * MOVE_UI_GRID_M,
		_move_ui_pending_z + float(dz) * MOVE_UI_GRID_M,
		_move_ui_pending_rotation,
		true,
	)
	_move_ui_advance()

func _move_ui_rotate_action(rotation_deg: int) -> void:
	_move_ui_apply_pending(
		_move_ui_pending_x, _move_ui_pending_z, rotation_deg, true
	)
	_move_ui_advance()

func _move_ui_apply() -> void:
	if _move_ui_selected_id < 1:
		_fail("move_ui_no_selection")
		return
	if (
		not is_finite(_move_ui_pending_x)
		or not is_finite(_move_ui_pending_z)
		or absf(_move_ui_pending_x) > MOVE_UI_MAX_COORD
		or absf(_move_ui_pending_z) > MOVE_UI_MAX_COORD
	):
		_fail("move_ui_target_invalid")
		return
	_move_ui_inflight_id = _move_ui_selected_id
	_move_ui_inflight_x = _move_ui_pending_x
	_move_ui_inflight_z = _move_ui_pending_z
	_move_ui_inflight_rotation = _move_ui_pending_rotation
	_set_status("Sending move for building #%d." % _move_ui_inflight_id)
	if not _send({
		"type": "move_building",
		"placement_id": _move_ui_inflight_id,
		"x": float(_move_ui_inflight_x),
		"z": float(_move_ui_inflight_z),
		"rotation": _move_ui_inflight_rotation,
	}):
		return
	_move_ui_commands_sent += 1
	_phase = Phase.MOVE_UI_WAIT
	_arm_deadline(_timeout_ms)

## Accept one authoritative `move_building_result`. Every protocol field is
## validated before any local state changes; an exact idempotent repeat must
## keep the same tick, placement, and checksums. Tracked state is updated only
## from this validated payload, then the client refreshes `set_interest`.
func _on_move_ui_result(message: Dictionary) -> void:
	if not _move_ui or _phase != Phase.MOVE_UI_WAIT:
		_fail("move_ui_result_in_%s" % _phase_name())
		return
	var placement_id := _move_ui_inflight_id
	var expected_x := _move_ui_inflight_x
	var expected_z := _move_ui_inflight_z
	var expected_rotation := _move_ui_inflight_rotation
	var tick := int(message.get("tick", -1))
	if tick != _last_tick and tick != _last_tick + 1:
		_fail("move_ui_tick_%d_after_%d" % [tick, _last_tick])
		return
	var echoed_id := int(message.get("placement_id", 0))
	if echoed_id != placement_id:
		_fail("move_ui_id_%d" % echoed_id)
		return
	var blueprint_hash := str(message.get("blueprint_hash", ""))
	if _canonical_place_hash(blueprint_hash) != blueprint_hash:
		_fail("move_ui_hash")
		return
	var tracked_prior: Dictionary = _move_ui_tracked.get(placement_id, {})
	if (
		not tracked_prior.is_empty()
		and str(tracked_prior.get("hash", "")) != blueprint_hash
	):
		_fail("move_ui_hash_mismatch")
		return
	var placement_checksum := str(message.get("placement_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(placement_checksum) or not _is_hex16(world_checksum):
		_fail("move_ui_checksums")
		return
	var charge_raw: Variant = message.get("charge", null)
	if typeof(charge_raw) != TYPE_INT and typeof(charge_raw) != TYPE_FLOAT:
		_fail("move_ui_charge")
		return
	var charge := float(charge_raw)
	if not is_finite(charge) or absf(charge) > 0.0001:
		_fail("move_ui_charge")
		return
	var view_raw: Variant = message.get("placement", null)
	if typeof(view_raw) != TYPE_DICTIONARY:
		_fail("move_ui_view")
		return
	var view: Dictionary = view_raw
	if int(view.get("id", 0)) != placement_id:
		_fail("move_ui_view_id")
		return
	if str(view.get("blueprint_hash", "")) != blueprint_hash:
		_fail("move_ui_view_hash")
		return
	var center := _finite_array(view.get("center", null), 3)
	var footprint := _finite_array(view.get("footprint_m", null), 2)
	var bounds := _finite_array(view.get("bounds_m", null), 3)
	if center.is_empty() or footprint.is_empty() or bounds.is_empty():
		_fail("move_ui_view_geometry")
		return
	if float(footprint[0]) <= 0.0 or float(footprint[1]) <= 0.0 or float(bounds[1]) <= 0.0:
		_fail("move_ui_view_geometry_size")
		return
	var rotation_raw: Variant = view.get("rotation_deg", null)
	if typeof(rotation_raw) != TYPE_INT and typeof(rotation_raw) != TYPE_FLOAT:
		_fail("move_ui_view_rotation")
		return
	var rotation_value := float(rotation_raw)
	if not is_finite(rotation_value) or rotation_value != floorf(rotation_value):
		_fail("move_ui_view_rotation")
		return
	var rotation_deg := int(rotation_value)
	if rotation_deg < 0 or rotation_deg > 270 or rotation_deg % 90 != 0:
		_fail("move_ui_view_rotation")
		return
	var moved_center := Vector2(float(center[0]), float(center[2]))
	if not moved_center.is_equal_approx(Vector2(expected_x, expected_z)):
		_fail("move_ui_view_center")
		return
	var expected_canonical := PlacementUI.canonical_rotation(expected_rotation)
	if rotation_deg != expected_canonical:
		_fail("move_ui_view_rotation_echo")
		return
	var changed := tick != _last_tick
	if not changed:
		if tracked_prior.is_empty():
			_fail("move_ui_tick_%d_after_%d" % [tick, _last_tick])
			return
		var prior_center: Vector2 = tracked_prior.get("center", Vector2.ZERO)
		if (
			not prior_center.is_equal_approx(moved_center)
			or int(tracked_prior.get("rotation", -1)) != rotation_deg
		):
			_fail("move_ui_noop_mismatch")
			return
		if (
			str(tracked_prior.get("placement_checksum", "")) != placement_checksum
			or _last_checksum != world_checksum
		):
			_fail("move_ui_noop_checksums")
			return

	_move_ui_tracked[placement_id] = {
		"center": moved_center,
		"rotation": rotation_deg,
		"hash": blueprint_hash,
		"placement_checksum": placement_checksum,
		"world_checksum": world_checksum,
		"tick": tick,
	}
	var building := _move_ui_find_building(placement_id)
	if not building.is_empty():
		_move_ui_selected_name = str(building.get("name", ""))
	_move_ui_inflight_id = 0
	_move_ui_inflight_x = 0.0
	_move_ui_inflight_z = 0.0
	_move_ui_inflight_rotation = 0
	_move_ui_expected_view_id = placement_id
	_move_ui_expected_view_center = moved_center
	_move_ui_accepted += 1
	if changed:
		_move_ui_changed += 1
	else:
		_move_ui_unchanged += 1
	_move_ui_last_code = ""
	_move_ui_last_message = ""
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_move_ui_set_panel_status(
		"accepted" if changed else "unchanged",
		placement_id,
		moved_center.x,
		moved_center.y,
		rotation_deg,
	)
	_set_status(
		"Move accepted; refreshing the authoritative view."
		if changed
		else "Move unchanged; refreshing the authoritative view."
	)
	_refresh_hud()
	print((
		"MP_MOVE_UI_RESULT status=ok id=%d x=%.1f z=%.1f rotation=%d"
		+ " changed=%s charge=0 blueprint_hash=%s placement_checksum=%s"
		+ " world_checksum=%s tick=%d"
	) % [
		placement_id,
		moved_center.x,
		moved_center.y,
		rotation_deg,
		"true" if changed else "false",
		blueprint_hash,
		placement_checksum,
		world_checksum,
		tick,
	])
	if not _send({
		"type": "set_interest",
		"center_x": _center.x,
		"center_z": _center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.MOVE_UI_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

## Validate the refreshed interest view reports the moved building at the
## accepted centre when it falls inside the viewport. The view is authoritative
## for the building list/name/recipe; rotation stays from the validated result.
func _assert_move_ui_refresh() -> bool:
	var placement_id := _move_ui_expected_view_id
	if placement_id == 0:
		return true
	var expected_center := _move_ui_expected_view_center
	_move_ui_expected_view_id = 0
	var building := _move_ui_find_building(placement_id)
	var in_range := expected_center.distance_to(_view_center) <= _radius_m + 0.0001
	if building.is_empty():
		if in_range:
			_fail("move_ui_refresh_missing_building")
			return false
	else:
		var view_center: Vector2 = building.get("center", Vector2.ZERO)
		if not view_center.is_equal_approx(expected_center):
			_fail("move_ui_refresh_center")
			return false
	if not building.is_empty() and placement_id == _move_ui_selected_id:
		_move_ui_selected_name = str(building.get("name", ""))
	_move_ui_refresh_panel()
	return true

## Server refusal: record the stable code and message, keep the previous
## authoritative centre/rotation/checksums and pending target unchanged, and
## continue the script.
func _on_move_ui_reject(message: Dictionary) -> void:
	var code := str(message.get("code", "missing"))
	var detail := str(message.get("message", ""))
	var placement_id := _move_ui_inflight_id
	var x := _move_ui_inflight_x
	var z := _move_ui_inflight_z
	var rotation_deg := _move_ui_inflight_rotation
	_move_ui_inflight_id = 0
	_move_ui_inflight_x = 0.0
	_move_ui_inflight_z = 0.0
	_move_ui_inflight_rotation = 0
	_move_ui_refused += 1
	_move_ui_last_code = code
	_move_ui_last_message = detail
	var tracked: Dictionary = _move_ui_tracked.get(placement_id, {})
	var current_center := _move_ui_current_center(placement_id)
	var current_rotation := _move_ui_current_rotation(placement_id)
	var current_rotation_text := (
		str(int(current_rotation.get("rotation", 0)))
		if bool(current_rotation.get("known", false))
		else "-"
	)
	var current_checksum := (
		str(tracked.get("placement_checksum", "-"))
		if not tracked.is_empty()
		else "-"
	)
	_move_ui_set_panel_status("refused", placement_id, x, z, rotation_deg, code, detail)
	_set_status("Move refused: %s" % code)
	_refresh_hud()
	print((
		"MP_MOVE_UI_REJECT status=ok id=%d x=%.1f z=%.1f rotation=%d code=%s"
		+ " message=%s current_x=%.1f current_z=%.1f current_rotation=%s"
		+ " tick=%d placement_checksum=%s world_checksum=%s"
	) % [
		placement_id,
		x,
		z,
		rotation_deg,
		code,
		_move_ui_marker_text(detail),
		current_center.x,
		current_center.y,
		current_rotation_text,
		_last_tick,
		current_checksum,
		_last_checksum if not _last_checksum.is_empty() else "-",
	])
	_phase = Phase.MOVE_UI_ACTIVE
	_arm_deadline(_timeout_ms)
	_move_ui_advance()

func _move_ui_summary_marker_text() -> String:
	var center := Vector2.ZERO
	var rotation_text := "-"
	if _move_ui_selected_id > 0:
		center = _move_ui_current_center(_move_ui_selected_id)
		var rotation_info := _move_ui_current_rotation(_move_ui_selected_id)
		if bool(rotation_info.get("known", false)):
			rotation_text = str(int(rotation_info.get("rotation", 0)))
	return (
		"MP_MOVE_UI status=ok id=%d name=%s center=%.1f,%.1f rotation=%s"
		+ " pending_x=%.1f pending_z=%.1f pending_rotation=%d actions=%d"
		+ " accepted=%d changed=%d unchanged=%d refused=%d select_refused=%d"
		+ " commands=%d tick=%d world_checksum=%s"
	) % [
		_move_ui_selected_id,
		_move_ui_marker_text(_move_ui_selected_name),
		center.x,
		center.y,
		rotation_text,
		_move_ui_pending_x,
		_move_ui_pending_z,
		_move_ui_pending_rotation,
		_move_ui_actions_run,
		_move_ui_accepted,
		_move_ui_changed,
		_move_ui_unchanged,
		_move_ui_refused,
		_move_ui_select_refused,
		_move_ui_commands_sent,
		_last_tick,
		_last_checksum if not _last_checksum.is_empty() else "-",
	]

func _move_ui_panel_a11y_failure(snapshot: Dictionary) -> String:
	for key in MOVE_UI_A11Y_KEYS:
		var entry: Dictionary = snapshot.get(key, {})
		var label := str(entry.get("name", ""))
		var description := str(entry.get("description", ""))
		if label.strip_edges().is_empty() or description.strip_edges().is_empty():
			return "%s_empty" % key
		if label.length() > MOVE_UI_A11Y_LIMIT or description.length() > MOVE_UI_A11Y_LIMIT:
			return "%s_length" % key
		if label.contains("!base.ui.") or description.contains("!base.ui."):
			return "%s_leak" % key
	return ""

func _move_ui_panel_a11y_checks(snapshot: Dictionary) -> int:
	var failure := _move_ui_panel_a11y_failure(snapshot)
	if not failure.is_empty():
		return -1
	return MOVE_UI_A11Y_KEYS.size()

## Deterministic smoke coverage for the move panel's localized bounded
## accessibility, tooltips, focusability, live-region states, grid snapping,
## clamping, rotation wrap, and RTL root mirroring. Mutates only local panel
## presentation and restores it before returning.
func _run_move_ui_panel_checks() -> bool:
	if _move_ui_panel == null:
		_fail("move_ui_panel_missing")
		return false
	var checks := 0
	var snap: Dictionary = _move_ui_panel.accessibility_snapshot()
	var count := _move_ui_panel_a11y_checks(snap)
	if count < 0:
		_fail("move_ui_a11y_en_%s" % _move_ui_panel_a11y_failure(snap))
		return false
	checks += count
	for key in MOVE_UI_BUTTON_KEYS:
		var entry: Dictionary = snap.get(key, {})
		if str(entry.get("focus_mode", "")) != "all" or not bool(entry.get("reachable", false)):
			_fail("move_ui_a11y_focus_%s" % key)
			return false
		if str(entry.get("tooltip", "")).strip_edges().is_empty():
			_fail("move_ui_a11y_tooltip_%s" % key)
			return false
		var button: Button = _move_ui_panel.get_node(str(MOVE_UI_BUTTON_PATHS[key]))
		if button.focus_neighbor_left.is_empty() or button.focus_neighbor_right.is_empty():
			_fail("move_ui_a11y_focus_neighbors_%s" % key)
			return false
		checks += 1
	var focused = get_viewport().gui_get_focus_owner()
	if focused == null or not _move_ui_panel.is_ancestor_of(focused):
		_fail("move_ui_a11y_focus_apply")
		return false
	checks += 1
	for key in MOVE_UI_DATA_KEYS:
		var entry: Dictionary = snap.get(key, {})
		if not bool(entry.get("text_direction_ltr", false)):
			_fail("move_ui_a11y_data_ltr_%s" % key)
			return false
		checks += 1
	var en_title := str(snap["title"].get("text", ""))
	var en_prev := str(snap["prev_building"].get("text", ""))
	var saved_locale := str(_move_ui_panel.snapshot().get("locale", "en"))
	_move_ui_panel.set_locale("de")
	snap = _move_ui_panel.accessibility_snapshot()
	count = _move_ui_panel_a11y_checks(snap)
	if count < 0:
		_fail("move_ui_a11y_de_%s" % _move_ui_panel_a11y_failure(snap))
		return false
	checks += count
	if (
		str(snap["title"].get("text", "")) == en_title
		or str(snap["prev_building"].get("text", "")) == en_prev
	):
		_fail("move_ui_a11y_de_diff")
		return false
	checks += 1
	_move_ui_panel.set_state(
		1, "Long".repeat(60), Vector2(16.0, -32.0), 90, false, "",
		16.0, -32.0, 270, 0, 4
	)
	_move_ui_panel.set_status(
		"refused", 1, 16.0, -32.0, 270, "PLACEMENT_OVERLAP", "Message ".repeat(40)
	)
	snap = _move_ui_panel.accessibility_snapshot()
	count = _move_ui_panel_a11y_checks(snap)
	if count < 0:
		_fail("move_ui_a11y_long_%s" % _move_ui_panel_a11y_failure(snap))
		return false
	checks += count
	if str(snap["status"].get("live", "")) != "assertive":
		_fail("move_ui_a11y_refused_live")
		return false
	checks += 1
	_move_ui_panel.set_status("accepted", 1, 64.0, 32.0, 90)
	snap = _move_ui_panel.accessibility_snapshot()
	if str(snap["status"].get("live", "")) != "polite":
		_fail("move_ui_a11y_accepted_live")
		return false
	checks += 1
	_move_ui_panel.set_state(
		1, "House", Vector2(16.0, 16.0), 0, false, "", 64.4, 31.6, 0, 0, 4
	)
	var snapped: Dictionary = _move_ui_panel.snapshot()
	if (
		not is_equal_approx(float(snapped.get("pending_x", 0.0)), 64.0)
		or not is_equal_approx(float(snapped.get("pending_z", 0.0)), 32.0)
	):
		_fail("move_ui_grid_snap")
		return false
	checks += 1
	if (
		not _move_ui_panel.press_x_plus()
		or not is_equal_approx(float(_move_ui_panel.snapshot().get("pending_x", 0.0)), 65.0)
	):
		_fail("move_ui_nudge_x")
		return false
	checks += 1
	if (
		not _move_ui_panel.press_z_minus()
		or not is_equal_approx(float(_move_ui_panel.snapshot().get("pending_z", 0.0)), 31.0)
	):
		_fail("move_ui_nudge_z")
		return false
	checks += 1
	if (
		not _move_ui_panel.press_rotate()
		or int(_move_ui_panel.snapshot().get("pending_rotation", -1)) != 90
	):
		_fail("move_ui_rotate")
		return false
	checks += 1
	_move_ui_panel.set_state(
		1, "House", Vector2(1000000.0, 1000000.0), 0, true, "",
		1000000.0, 1000000.0, 0, 0, 4
	)
	if (
		_move_ui_panel.press_x_plus()
		or not is_equal_approx(float(_move_ui_panel.snapshot().get("pending_x", 0.0)), 1000000.0)
	):
		_fail("move_ui_clamp_max")
		return false
	checks += 1
	_move_ui_panel.set_state(
		1, "House", Vector2(16.0, 16.0), 0, true, "", 16.0, 16.0, 270, 0, 4
	)
	if (
		not _move_ui_panel.press_rotate()
		or int(_move_ui_panel.snapshot().get("pending_rotation", -1)) != 0
	):
		_fail("move_ui_rotate_wrap")
		return false
	checks += 1
	_move_ui_panel.apply_direction("rtl")
	if int(_move_ui_panel.layout_direction) != Control.LAYOUT_DIRECTION_RTL:
		_fail("move_ui_rtl_direction")
		return false
	checks += 1
	_move_ui_panel.apply_direction("ltr")
	_move_ui_panel.set_locale(saved_locale)
	_move_ui_refresh_panel()
	print("MP_MOVE_UI_A11Y status=ok checks=%d" % checks)
	return true

func _move_ui_finish() -> void:
	if _finished:
		return
	if _smoke and not _run_move_ui_panel_checks():
		return
	_move_ui_marker = _move_ui_summary_marker_text()
	print(_move_ui_marker)
	_set_status("Move UI complete; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

func _on_move_ui_building_step_requested(step: int) -> void:
	if not _move_ui or _phase != Phase.MOVE_UI_ACTIVE or not _move_ui_actions.is_empty():
		return
	if _buildings.is_empty():
		return
	var index := _move_ui_selected_index()
	if index < 0:
		index = 0 if step >= 0 else _buildings.size() - 1
	else:
		index = posmod(index + step, _buildings.size())
	_move_ui_apply_selection(_buildings[index], false)
	_set_status("Move UI: building #%d selected." % _move_ui_selected_id)

func _on_move_ui_pending_changed(x: float, z: float, rotation_deg: int) -> void:
	if not _move_ui or _phase != Phase.MOVE_UI_ACTIVE or not _move_ui_actions.is_empty():
		return
	_move_ui_pending_x = clampf(
		roundf(x / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	_move_ui_pending_z = clampf(
		roundf(z / MOVE_UI_GRID_M) * MOVE_UI_GRID_M,
		-MOVE_UI_MAX_COORD,
		MOVE_UI_MAX_COORD,
	)
	var rotation := PlacementUI.canonical_rotation(rotation_deg)
	_move_ui_pending_rotation = rotation if rotation >= 0 else 0
	_move_ui_set_panel_status(
		"pending",
		_move_ui_selected_id,
		_move_ui_pending_x,
		_move_ui_pending_z,
		_move_ui_pending_rotation,
	)
	_set_status("Move UI: pending target not sent.")

func _on_move_ui_apply_requested(x: float, z: float, rotation_deg: int) -> void:
	if not _move_ui or _phase != Phase.MOVE_UI_ACTIVE or not _move_ui_actions.is_empty():
		return
	if _move_ui_selected_id < 1:
		return
	_move_ui_pending_x = x
	_move_ui_pending_z = z
	var rotation := PlacementUI.canonical_rotation(rotation_deg)
	_move_ui_pending_rotation = rotation if rotation >= 0 else 0
	_move_ui_apply()

func _on_move_ui_cancel_requested() -> void:
	if not _move_ui or _phase != Phase.MOVE_UI_ACTIVE or not _move_ui_actions.is_empty():
		return
	_move_ui_finish()

func _on_goodbye() -> void:
	if _phase == Phase.CHAT_RECONNECT_WAIT_DISCONNECT:
		_start_chat_resume()
		return
	if _phase != Phase.DISCONNECT_SENT:
		_fail("goodbye_in_%s" % _phase_name())
		return
	if _chat_enabled and not _chat_listen:
		# The scripted active flow reads every line it consumes, so the owner
		# and the panel badge must both still be at 0 when it disconnects.
		var active_snapshot: Dictionary = _chat_panel.snapshot()
		if (
			_chat_unread != 0
			or int(active_snapshot.get("unread", -1)) != 0
			or str(_chat_panel.badge_text()) != ""
			or bool(_chat_panel.badge_visible())
		):
			_fail("chat_unread_in_active")
			return
		if _chat_reconnect:
			if (
				int(active_snapshot.get("line_count", 0)) != 1
				or int(active_snapshot.get("last_seq", 0))
				!= _chat_reconnect_first_seq
				or not _chat_reconnect_token_reused
			):
				_fail("chat_reconnect_incomplete")
				return
			_chat_marker = _chat_reconnect_marker_text()
		else:
			_chat_marker = _chat_marker_text()
		print(_chat_marker)
	_finish_ok()

# --- Opt-in chat (`--chat`) -------------------------------------------------

## Update the unread badge. Only shown while there is at least one line, so a
## quiet session keeps the HUD clean. `total` counts pushed lines this session
## ever, not the current badge value.
func _chat_unread_text() -> String:
	return "MP_CHAT_UNREAD unread=%d total=%d" % [_chat_unread, _chat_pushes]

func _set_chat_unread(value: int) -> void:
	var clamped := clampi(value, 0, CHAT_UNREAD_MAX)
	var changed := clamped != _chat_unread
	_chat_unread = clamped
	# Push every owner decision into the panel (push, reset, send, poll),
	# including 0; the panel never clears itself and owns only display state.
	# The mirror is re-checked after every push, so a stuck badge fails at the
	# decision that broke it instead of at disconnect.
	if _chat_panel != null:
		_chat_panel.set_unread(_chat_unread)
		_assert_chat_badge()
	if not changed:
		return
	_refresh_chat_unread_hud()
	# Change-only marker: the sender's own response never moves the counter, so
	# it prints nothing; a passive listener prints 1 and then 0 on catch-up.
	if _chat_enabled:
		print(_chat_unread_text())

func _refresh_chat_unread_hud() -> void:
	if _chat_unread_label == null:
		return
	_chat_unread_label.text = "Chat: %d new" % _chat_unread
	_chat_unread_label.visible = _chat_unread > 0
	_chat_unread_label.accessibility_name = "Chat unread"
	var catchup_suffix := ""
	if _chat_catchup_merged > 0:
		catchup_suffix = (
			" Reconnect catch-up merged %d messages." % _chat_catchup_merged
		)
	_chat_unread_label.accessibility_description = (
		(
			"%d unread chat messages." % _chat_unread
			if _chat_unread > 0
			else "No unread chat messages."
		)
		+ catchup_suffix
	)
	_chat_unread_label.accessibility_live = A11Y_LIVE_POLITE

## Prove the panel mirror kept up with the owner after every push and print one
## deterministic line per update. `hidden` is true only while the badge is
## invisible, i.e. the owner count is 0. The standalone panel smoke owns the
## 0/N/99+ rendering rules; this only checks the pushed count and visibility.
func _assert_chat_badge() -> void:
	if not _chat_enabled or _chat_panel == null:
		return
	var panel_snapshot: Dictionary = _chat_panel.snapshot()
	var panel_unread := int(panel_snapshot.get("unread", -1))
	var text := str(_chat_panel.badge_text())
	var hidden := not bool(_chat_panel.badge_visible())
	var expected := ""
	if _chat_unread > 0:
		expected = "99+" if _chat_unread > 99 else str(_chat_unread)
	var ok := (
		panel_unread == _chat_unread
		and text == expected
		and hidden == (_chat_unread == 0)
	)
	print("MP_CHAT_BADGE unread=%d panel=%d hidden=%s" % [
		_chat_unread,
		panel_unread,
		"true" if hidden else "false",
	])
	if not ok:
		_fail("chat_badge_mismatch")

## True when the mounted panel (or a child) owns keyboard focus, i.e. the player
## is reading/typing and a pushed line should not be counted. The smoke model is
## tree-less, so it is never focused.
func _chat_panel_focused() -> bool:
	if _chat_panel == null or not _chat_panel.is_inside_tree():
		return false
	var focused: Control = _chat_panel.get_viewport().gui_get_focus_owner()
	if focused == null:
		return false
	return _chat_panel == focused or _chat_panel.is_ancestor_of(focused)

## A pushed line counts only for a live chat session whose transcript is not on
## screen. `added` already deduplicates against `chat_log`/`chat_since`, and the
## sender's own scripted response is handled before this is reached.
func _chat_should_count_push(message: Dictionary) -> bool:
	if not _chat_enabled:
		return false
	if _phase == Phase.CHAT_ACTIVE and _chat_panel_focused():
		return false
	var entry_raw: Variant = message.get("entry", null)
	if typeof(entry_raw) == TYPE_DICTIONARY:
		# The server never pushes a line back to its sender, but an interactive
		# send can race the scripted exchange; never count our own name.
		if str(entry_raw.get("player", "")) == _player_name:
			return false
	return true

## Start the transcript exchange: ask for every retained line, then run the
## scripted actions. Chat never advances the authoritative tick or checksum.
func _chat_begin() -> void:
	if not _send({"type": "chat_since", "after": 0}):
		return
	_chat_awaiting = "log"
	_phase = Phase.CHAT_ACTIVE
	_chat_panel.set_status("")
	_set_chat_unread(0)
	_arm_deadline(_timeout_ms)
	_set_status("Chat connected; polling the transcript.")

## First connection of `--chat-reconnect`: send the one line that must survive
## the disconnect, then wait for its authoritative `chat_sent`.
func _chat_reconnect_begin() -> void:
	if not _send({"type": "chat", "text": _chat_reconnect_text}):
		return
	_chat_awaiting = "sent"
	_phase = Phase.CHAT_RECONNECT_WAIT_SENT
	_set_chat_unread(0)
	_arm_deadline(_timeout_ms)
	_set_status("Chat reconnect: sending the pre-resume line.")

## Open the resume socket after the first session closed cleanly. The local
## transcript is dropped on purpose: a resumed client cannot assume it still
## has the lines it missed, so `chat_since` must refill them from the server.
func _start_chat_resume() -> void:
	if (
		_session_token.is_empty()
		or _last_tick < 0
		or _chat_reconnect_first_seq < 1
	):
		_fail("chat_reconnect_state")
		return
	_chat_panel.set_log([])
	# The transcript is dropped, so the catch-up watermark restarts at 0: the
	# next `chat_since` reply is the only source and every line is new. The
	# presentation counters reset with it so the marker cannot print twice.
	_chat_catchup_floor = 0
	_chat_catchup_merged = 0
	_chat_catchup_reported = false
	_set_chat_unread(0)
	if _peer != null:
		_close_peer()
	_rx = PackedByteArray()
	var error := _open_peer()
	if error != OK:
		_fail("chat_reconnect_start_%s" % error_string(error))
		return
	_phase = Phase.CHAT_RECONNECT_CONNECTING
	_arm_deadline(CONNECT_TIMEOUT_MS)
	_set_status("Reconnecting to resume session %s." % _session_id)

## The resumed welcome must carry the same session and token, so the marker's
## `token_reused=true` is checked against the token recorded before disconnect.
func _on_chat_resume_welcome(message: Dictionary) -> void:
	if not bool(message.get("resumed", false)):
		_fail("chat_resume_not_resumed")
		return
	var protocol_version := int(message.get("protocol_version", -1))
	if protocol_version != PROTOCOL_VERSION:
		_fail("chat_resume_protocol_version_%d" % protocol_version)
		return
	if str(message.get("session_id", "")) != _session_id:
		_fail("chat_resume_session_id")
		return
	if str(message.get("session_token", "")) != _session_token:
		_fail("chat_resume_session_token")
		return
	var tick := int(message.get("tick", -1))
	if tick < _last_tick:
		_fail("chat_resume_welcome_tick_%d" % tick)
		return
	_chat_reconnect_token_reused = true
	_phase = Phase.CHAT_RESUME_SNAPSHOT_WAIT
	_set_status("Session resumed at tick %d; awaiting the snapshot." % tick)
	_arm_deadline(_timeout_ms)

## The resumed session asks for the whole retained log (`after: 0`). On a fresh
## server the log holds exactly the one pre-resume line, so both the count and
## the seq are asserted here; a missing or repeated line fails before the marker.
## The merge goes through the panel's catch-up path above the client's watermark,
## so a replayed entry is skipped instead of appearing twice.
func _on_chat_reconnect_log(message: Dictionary) -> void:
	if _chat_awaiting != "log":
		_fail("chat_log_in_%s" % _phase_name())
		return
	var entries_raw: Variant = message.get("entries", null)
	if typeof(entries_raw) != TYPE_ARRAY:
		_fail("chat_log_entries")
		return
	var entries: Array = entries_raw
	if entries.is_empty():
		_fail("chat_reconnect_entries_0")
		return
	var entry: Dictionary = {}
	for raw in entries:
		if (
			typeof(raw) == TYPE_DICTIONARY
			and int(raw.get("seq", 0)) == _chat_reconnect_first_seq
		):
			entry = raw
			break
	if entry.is_empty():
		_fail("chat_reconnect_seq_missing")
		return
	if (
		str(entry.get("player", "")) != _player_name
		or str(entry.get("text", "")) != _chat_reconnect_text
	):
		_fail("chat_reconnect_entry_fields")
		return
	var merged: Dictionary = _chat_panel.apply_chat_catchup(entries, _chat_catchup_floor)
	if (
		not bool(merged.get("ok", false))
		or int(merged.get("skipped", 0)) != 0
		or str(_chat_panel.snapshot().get("error_code", "")) != ""
	):
		_fail("chat_reconnect_log_invalid")
		return
	var added := int(merged.get("added", 0))
	if added != 1:
		_fail("chat_reconnect_entries_%d" % added)
		return
	var catchup_snapshot: Dictionary = _chat_panel.snapshot()
	if (
		int(catchup_snapshot.get("line_count", 0)) != 1
		or int(catchup_snapshot.get("last_seq", 0)) != _chat_reconnect_first_seq
	):
		_fail("chat_reconnect_merge_count")
		return
	_chat_catchup_floor = int(merged.get("last_seq", _chat_catchup_floor))
	_chat_catchup_merged = added
	_chat_awaiting = ""
	# One badge push and one description refresh for the whole merge: the
	# catch-up is presented once, then the transcript is at the server head.
	_set_chat_unread(0)
	_refresh_chat_unread_hud()
	_refresh_hud()
	_print_chat_catchup(added, _chat_unread)
	# `catchup=<n>` appears in the status line for this one update; the next
	# status (the disconnect acknowledgement) replaces it.
	_set_status("Chat catch-up merged; disconnecting. catchup=%d" % added)
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

## One line per reconnect, after the merge: retained lines applied and the badge
## afterwards. Guarded so a re-entered handler cannot print it twice.
func _print_chat_catchup(lines: int, unread: int) -> void:
	if _chat_catchup_reported:
		return
	_chat_catchup_reported = true
	print("MP_CHAT_CATCHUP status=ok lines=%d unread=%d" % [lines, unread])

## Deterministic 16-hex digest over the caught-up transcript, same line format
## as `MP_CHAT`. `token_reused` is only true after the resumed welcome matched
## both the recorded session id and token.
func _chat_reconnect_marker_text() -> String:
	var snapshot: Dictionary = _chat_panel.snapshot()
	var lines: Array = snapshot.get("lines", [])
	var digest := "\n".join(lines).sha256_text().substr(0, 16)
	return "MP_CHAT_RECONNECT status=ok entries=%d last_seq=%d token_reused=%s checksum=%s" % [
		int(snapshot.get("line_count", 0)),
		int(snapshot.get("last_seq", 0)),
		"true" if _chat_reconnect_token_reused else "false",
		digest,
	]

## Run the next scripted action, or disconnect once the script is exhausted.
func _chat_advance() -> void:
	if _chat_action_index >= _chat_actions.size():
		_chat_awaiting = ""
		_set_status("Chat exchange complete; disconnecting.")
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.DISCONNECT_SENT
		_arm_deadline(_timeout_ms)
		return
	var action: Dictionary = _chat_actions[_chat_action_index]
	_chat_action_index += 1
	if str(action.get("type", "")) == "say":
		var text := str(action.get("text", ""))
		if not _send({"type": "chat", "text": text}):
			return
		_chat_panel.set_status("")
		_chat_awaiting = "sent"
		_set_chat_unread(0)
		_set_status("Chat: sent \"%s\"." % text)
	else:
		if not _send(_chat_panel.poll_command()):
			return
		_chat_awaiting = "log"
		_set_status("Chat: polling after #%d." % int(_chat_panel.last_seq))
	_arm_deadline(_timeout_ms)

func _on_chat_sent(message: Dictionary) -> void:
	if not _chat_enabled:
		_fail("unexpected_message_chat_sent")
		return
	if _chat_reconnect and _phase == Phase.CHAT_RECONNECT_WAIT_SENT:
		if _chat_awaiting != "sent":
			_fail("chat_sent_in_%s" % _phase_name())
			return
		if not _chat_panel.apply_chat_sent(message):
			_fail("chat_reconnect_sent")
			return
		var first_entry: Dictionary = message.get("entry", {})
		var first_seq := int(first_entry.get("seq", 0))
		if first_seq < 1:
			_fail("chat_reconnect_sent_seq_%d" % first_seq)
			return
		_chat_reconnect_first_seq = first_seq
		_chat_awaiting = ""
		_refresh_hud()
		_set_status("Pre-resume line #%d stored; disconnecting." % first_seq)
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.CHAT_RECONNECT_WAIT_DISCONNECT
		_arm_deadline(_timeout_ms)
		return
	var scripted := _phase == Phase.CHAT_ACTIVE and _chat_awaiting == "sent"
	var added: bool = _chat_panel.apply_chat_sent(message)
	if scripted:
		if not added:
			var error_code := str(_chat_panel.snapshot().get("error_code", ""))
			_fail("chat_sent_%s" % (error_code if error_code != "" else "duplicate"))
			return
		_chat_awaiting = ""
		_refresh_hud()
		_chat_advance()
		return
	# A line pushed from another session (or a duplicate) outside the scripted
	# exchange is transcript-only: never advance the script or fail on it.
	# `chat_log` remains the catch-up path after a reconnect.
	if not added:
		return
	if _chat_should_count_push(message):
		_chat_pushes += 1
		_set_chat_unread(_chat_unread + 1)
	_refresh_hud()
	if _phase == Phase.CHAT_LISTEN:
		_chat_push_match(message)

## Complete the passive listener once its expected pushed line arrives. The
## digest is SHA-256 over `seq|player|text`, first 16 hex, with no paths or
## clock values.
func _chat_push_match(message: Dictionary) -> void:
	var entry_raw: Variant = message.get("entry", null)
	if typeof(entry_raw) != TYPE_DICTIONARY:
		return
	var entry: Dictionary = entry_raw
	var seq := int(entry.get("seq", 0))
	var player := str(entry.get("player", ""))
	var text := str(entry.get("text", ""))
	if text != _chat_expect:
		return
	if seq < 1 or player.is_empty():
		_fail("chat_push_fields")
		return
	var digest := ("%d|%s|%s" % [seq, player, text]).sha256_text().substr(0, 16)
	print("MP_CHAT_PUSH status=ok player=%s seq=%d text=%s checksum=%s" % [
		player,
		seq,
		text,
		digest,
	])
	# Catch up through the normal poll path so the unread badge clears the same
	# way it would for a real client, and print the reset marker.
	if not _send(_chat_panel.poll_command()):
		return
	_chat_awaiting = "log"
	_arm_deadline(_timeout_ms)
	_set_status("Pushed line received; polling to clear unread.")

func _on_chat_log(message: Dictionary) -> void:
	if not _chat_enabled:
		_fail("unexpected_message_chat_log")
		return
	if _chat_reconnect and _phase == Phase.CHAT_RECONNECT_CATCHUP_WAIT:
		_on_chat_reconnect_log(message)
		return
	var listening := _chat_listen and _phase == Phase.CHAT_LISTEN and _chat_awaiting == "log"
	if not listening and (_phase != Phase.CHAT_ACTIVE or _chat_awaiting != "log"):
		_fail("chat_log_in_%s" % _phase_name())
		return
	if typeof(message.get("entries", null)) != TYPE_ARRAY:
		_fail("chat_log_entries")
		return
	_chat_panel.apply_chat_log(message)
	if str(_chat_panel.snapshot().get("error_code", "")) != "":
		_fail("chat_log_invalid")
		return
	_chat_awaiting = ""
	# A successful poll means the transcript is caught up: nothing is unread.
	_set_chat_unread(0)
	_refresh_hud()
	if listening:
		_set_status("Pushed line caught up; disconnecting.")
		if not _send({"type": "disconnect"}):
			return
		_phase = Phase.DISCONNECT_SENT
		_arm_deadline(_timeout_ms)
		return
	_chat_advance()

## Forward a panel-issued command while the chat exchange is live. Script and
## interactive sends share the same socket path.
func _on_chat_command(command: Dictionary) -> void:
	if not _chat_enabled:
		return
	if _phase != Phase.CHAT_ACTIVE:
		_chat_reject_local("chat.not_ready", "Chat is not connected yet.")
		return
	if not _send(command):
		return
	if _chat_panel != null:
		# A successful send clears the local rejection status; the server error
		# path still owns `set_error`.
		_chat_panel.set_status("")
	if str(command.get("type", "")) == "chat":
		_set_chat_unread(0)


## A command the client drops locally never reaches the server, so the player
## gets an explicit panel error and HUD status instead of a vanished line.
func _chat_reject_local(code: String, message: String) -> void:
	print("MP_CHAT_COMMAND ok=0 code=%s phase=%s" % [code, _phase_name()])
	if _chat_panel != null:
		_chat_panel.set_error(code, message)
		_chat_panel.set_status_key("base.ui.chat.status.not_sent")
	_set_status("Chat message not sent: %s" % message)


## GD-05 smoke guard: a command submitted before CHAT_ACTIVE must leave the
## `chat.not_ready` error line and never reach the wire.
func _assert_chat_reject_feedback() -> void:
	if _chat_panel == null or _phase == Phase.CHAT_ACTIVE:
		return
	_chat_panel.clear_error()
	_on_chat_command({"type": "chat", "text": "smoke"})
	var snapshot: Dictionary = _chat_panel.snapshot()
	var code := str(snapshot.get("error_code", ""))
	var ok := code == "chat.not_ready"
	print("MP_CHAT_REJECT code=%s status=%s" % [code, "ok" if ok else "failed"])
	# Leave the panel clean: the assertion must not preload a stale error line
	# into the scripted transcript exchange.
	_chat_panel.clear_error()
	_chat_panel.set_status("")
	if not ok:
		_fail("chat_reject_feedback")

## Deterministic 16-hex digest over the panel's ascending transcript lines
## (`#seq player: text`), which encode exactly seq/player/text.
func _chat_marker_text() -> String:
	var snapshot: Dictionary = _chat_panel.snapshot()
	var lines: Array = snapshot.get("lines", [])
	var digest := "\n".join(lines).sha256_text().substr(0, 16)
	return "MP_CHAT status=ok entries=%d checksum=%s" % [
		int(snapshot.get("line_count", 0)),
		digest,
	]

## Release the tree-less smoke model; a mounted panel is owned by the scene.
func _free_chat_model() -> void:
	if _chat_panel != null and not _chat_panel.is_inside_tree():
		_chat_panel.free()
		_chat_panel = null

## Load the local catalog through the bridge and enter placement mode.
func _ui_begin() -> void:
	if not ClassDB.class_exists("TownsmithCore"):
		_fail("place_ui_bridge_missing")
		return
	_ui_core = ClassDB.instantiate("TownsmithCore")
	var catalog := PlacementUI.load_catalog(_ui_core, _library_root)
	if not bool(catalog.get("ok", false)):
		_fail("place_ui_catalog_%s" % str(catalog.get("error", "failed")))
		return
	_ui_entries = catalog.get("entries", [])
	if _ui_entries.is_empty():
		_fail("place_ui_empty")
		return
	_ui_catalog_checksum = str(catalog.get("checksum", ""))
	_ui_selected = 0
	_ui_rotation = PlacementUI.canonical_rotation(_place_rotation)
	if _ui_rotation < 0:
		_ui_rotation = 0
	_ui_render_ghost()
	var entry: Dictionary = _ui_entries[_ui_selected]
	var bounds: Array = entry.get("bounds_m", [0.0, 0.0, 0.0])
	var footprint: Array = entry.get("footprint_m", [0.0, 0.0])
	print((
		"MP_PLACE_UI status=ok mode=ui entries=%d selected=%d id=%s hash=%s"
		+ " bounds=%.1f,%.1f,%.1f footprint=%.1f,%.1f library_checksum=%s"
	) % [
			_ui_entries.size(),
			_ui_selected,
			str(entry.get("id", "")),
			str(entry.get("hash", "")),
			float(bounds[0]),
			float(bounds[1]),
			float(bounds[2]),
			float(footprint[0]),
			float(footprint[1]),
			_ui_catalog_checksum,
		])
	_phase = Phase.UI_ACTIVE
	_arm_deadline(_timeout_ms)
	_ui_next_action()

## Run the next scripted action, or finish. Interactive mode stays active.
func _ui_next_action() -> void:
	if _phase != Phase.UI_ACTIVE:
		return
	if _ui_action_index >= _ui_actions.size():
		if _ui_actions.is_empty() and _place_ui_script.is_empty() and not _smoke:
			_arm_deadline(_timeout_ms)
			return
		_ui_finish()
		return
	var action: Dictionary = _ui_actions[_ui_action_index]
	_ui_action_index += 1
	_ui_actions_run += 1
	match str(action.get("kind", "")):
		"select":
			_ui_select(int(action.get("index", 0)))
		"move":
			_ui_move(int(action.get("dx", 0)), int(action.get("dz", 0)))
		"rotate":
			_ui_rotate(int(action.get("rotation", 0)))
		"place":
			_ui_place()
		"select_building":
			_ui_select_building(int(action.get("id", 0)))
		"move_building":
			_ui_move_building(
				int(action.get("x", 0)),
				int(action.get("z", 0)),
				int(action.get("rotation", 0))
			)
		"lock":
			_ui_lock_action(action)
		"unlock":
			_ui_unlock_action(action)
		"locks":
			_ui_locks_action()
		"cancel":
			_ui_finish()
		_:
			_fail("place_ui_action")

func _ui_select(index: int) -> void:
	if _ui_entries.is_empty():
		_fail("place_ui_empty")
		return
	var count := _ui_entries.size()
	_ui_selected = ((index % count) + count) % count
	_ui_render_ghost()
	_ui_next_action()

func _ui_move(dx: int, dz: int) -> void:
	_ui_center = Vector2(
		roundf(_ui_center.x + float(dx)),
		roundf(_ui_center.y + float(dz)),
	)
	_ui_center.x = clampf(_ui_center.x, -1000000.0, 1000000.0)
	_ui_center.y = clampf(_ui_center.y, -1000000.0, 1000000.0)
	_ui_render_ghost()
	_ui_next_action()

func _ui_rotate(rotation_deg: int) -> void:
	var rotation := PlacementUI.canonical_rotation(rotation_deg)
	if rotation < 0:
		_fail("place_ui_rotation")
		return
	_ui_rotation = rotation
	_ui_render_ghost()
	_ui_next_action()

func _ui_place() -> void:
	if _ui_entries.is_empty():
		_fail("place_ui_empty")
		return
	var entry: Dictionary = _ui_entries[_ui_selected]
	_ui_pending_hash = str(entry.get("hash", ""))
	_ui_pending_center = _ui_center
	_ui_pending_rotation = _ui_rotation
	_set_status("Placing %s at %.1f, %.1f." % [str(entry.get("id", "")), _ui_center.x, _ui_center.y])
	if not _send({
		"type": "place_blueprint",
		"blueprint_hash": _ui_pending_hash,
		"x": _ui_center.x,
		"z": _ui_center.y,
		"rotation": _ui_rotation,
	}):
		return
	_phase = Phase.UI_PLACE_WAIT
	_arm_deadline(_timeout_ms)

## Accept an authoritative placement, render its box, and refresh the view.
func _on_ui_place_result(message: Dictionary) -> void:
	if _phase != Phase.UI_PLACE_WAIT:
		_fail("place_result_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	# An exact repeat of an already-accepted placement is idempotent on the
	# server (same tick, no charge), so a fixture-backed scripted place can
	# track an existing completed placement at the current tick. A new
	# placement still advances the tick by one.
	if tick != _last_tick and tick != _last_tick + 1:
		_fail("place_ui_tick_%d_after_%d" % [tick, _last_tick])
		return
	var placement_id := int(message.get("placement_id", 0))
	if placement_id < 1:
		_fail("place_ui_id_%d" % placement_id)
		return
	if str(message.get("blueprint_hash", "")) != _ui_pending_hash:
		_fail("place_ui_hash_mismatch")
		return
	var placement_checksum := str(message.get("placement_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(placement_checksum) or not _is_hex16(world_checksum):
		_fail("place_ui_checksums")
		return
	var view_raw: Variant = message.get("placement", null)
	if typeof(view_raw) != TYPE_DICTIONARY:
		_fail("place_ui_view")
		return
	var view: Dictionary = view_raw
	var center := _finite_array(view.get("center", null), 3)
	var footprint := _finite_array(view.get("footprint_m", null), 2)
	var bounds := _finite_array(view.get("bounds_m", null), 3)
	if center.is_empty() or footprint.is_empty() or bounds.is_empty():
		_fail("place_ui_geometry")
		return
	var placed_center := Vector2(float(center[0]), float(center[2]))
	if not placed_center.is_equal_approx(_ui_pending_center):
		_fail("place_ui_center")
		return
	if int(view.get("rotation_deg", _ui_pending_rotation)) != _ui_pending_rotation:
		_fail("place_ui_rotation_echo")
		return
	if float(footprint[0]) <= 0.0 or float(footprint[1]) <= 0.0 or float(bounds[1]) <= 0.0:
		_fail("place_ui_geometry_size")
		return
	_ui_placements.append({
		"id": placement_id,
		"hash": _ui_pending_hash,
		"center": placed_center,
		"rotation": _ui_pending_rotation,
		"footprint": Vector2(float(footprint[0]), float(footprint[1])),
		"bounds": Vector3(float(bounds[0]), float(bounds[1]), float(bounds[2])),
		"checksum": placement_checksum,
		"world_checksum": world_checksum,
		"tick": tick,
	})
	_ui_accepted += 1
	_ui_last_error = ""
	print((
		"MP_PLACE_UI_PLACE status=ok index=%d id=%d hash=%s center=%.1f,%.1f"
		+ " rotation=%d footprint=%.1f,%.1f placement_checksum=%s"
		+ " world_checksum=%s tick=%d"
	) % [
			_ui_selected,
			placement_id,
			_ui_pending_hash,
			placed_center.x,
			placed_center.y,
			_ui_pending_rotation,
			float(footprint[0]),
			float(footprint[1]),
			placement_checksum,
			world_checksum,
			tick,
		])
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_ui_checksum_stale = false
	_ui_render_authoritative()
	_set_status("Placement accepted; refreshing the authoritative view.")
	if not _send({
		"type": "set_interest",
		"center_x": _ui_center.x,
		"center_z": _ui_center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.UI_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

## Find a tracked authoritative placement by id, or -1.
func _ui_placement_index(placement_id: int) -> int:
	for index in range(_ui_placements.size()):
		var placement: Dictionary = _ui_placements[index]
		if int(placement.get("id", 0)) == placement_id:
			return index
	return -1

## Whether the current interest view reports an id. A record the client has not
## accepted through an authoritative result is not a completed placement for
## this tool, so it cannot be selected for moving.
func _ui_saw_building(placement_id: int) -> bool:
	for building in _buildings:
		if int(building.get("id", 0)) == placement_id:
			return true
	return false

func _ui_placement_checksum_for(placement_id: int) -> String:
	var index := _ui_placement_index(placement_id)
	if index < 0:
		return "-"
	return str(_ui_placements[index].get("checksum", "-"))

## Select one completed authoritative building by id. Non-completed or unknown
## records refuse locally without touching the wire or tracked placements.
func _ui_select_building(building_id: int) -> void:
	_ui_move_tokens_run += 1
	_ui_selected_building = 0
	if building_id < 1 or building_id > PlacementUI.MAX_BUILDING_ID:
		_ui_select_refused(building_id, "MOVE_UNKNOWN_PLACEMENT")
		return
	var index := _ui_placement_index(building_id)
	if index < 0:
		var code := (
			"MOVE_NOT_COMPLETED"
			if _ui_saw_building(building_id)
			else "MOVE_UNKNOWN_PLACEMENT"
		)
		_ui_select_refused(building_id, code)
		return
	var placement: Dictionary = _ui_placements[index]
	_ui_selected_building = building_id
	var center: Vector2 = placement.get("center", Vector2.ZERO)
	print("MP_PLACE_UI_SELECT status=ok id=%d center=%.1f,%.1f rotation=%d" % [
		building_id, center.x, center.y, int(placement.get("rotation", 0))
	])
	_set_status("Selected building #%d for move." % building_id)
	_refresh_hud()
	_ui_next_action()

func _ui_select_refused(building_id: int, code: String) -> void:
	_ui_selected_building = 0
	_ui_moves_refused += 1
	_ui_rejected += 1
	_ui_last_error = code
	print("MP_PLACE_UI_SELECT_REFUSED status=ok id=%d code=%s" % [building_id, code])
	_set_status("Move selection refused: %s" % code)
	_refresh_hud()
	_ui_next_action()

## Send the authoritative `move_building` command for the selected completed
## placement. Nothing local moves before `move_building_result`; a refusal
## leaves the tracked placement byte-for-byte unchanged and clears selection.
func _ui_move_building(x: int, z: int, rotation_deg: int) -> void:
	_ui_move_tokens_run += 1
	var rotation := PlacementUI.canonical_rotation(rotation_deg)
	if rotation < 0:
		_fail("place_ui_move_rotation")
		return
	if _ui_selected_building < 1:
		_ui_move_local_reject(0, x, z, rotation, "MOVE_NO_SELECTION")
		return
	var placement_id := _ui_selected_building
	var index := _ui_placement_index(placement_id)
	if index < 0:
		_ui_selected_building = 0
		_ui_move_local_reject(placement_id, x, z, rotation, "MOVE_UNKNOWN_PLACEMENT")
		return
	_ui_move_pending_id = placement_id
	_ui_move_pending_x = x
	_ui_move_pending_z = z
	_ui_move_pending_rotation = rotation
	_set_status("Moving building #%d to %d, %d." % [placement_id, x, z])
	if not _send({
		"type": "move_building",
		"placement_id": placement_id,
		"x": float(x),
		"z": float(z),
		"rotation": rotation,
	}):
		return
	_phase = Phase.UI_MOVE_WAIT
	_arm_deadline(_timeout_ms)

func _ui_move_local_reject(
	placement_id: int, x: int, z: int, rotation: int, code: String
) -> void:
	_ui_selected_building = 0
	_ui_move_pending_id = 0
	_ui_moves_refused += 1
	_ui_rejected += 1
	_ui_last_error = code
	print(_ui_move_reject_marker_text(placement_id, x, z, rotation, code))
	_set_status("Move rejected: %s" % code)
	_refresh_hud()
	_ui_next_action()

func _ui_move_reject_marker_text(
	placement_id: int, x: int, z: int, rotation: int, code: String
) -> String:
	var world_checksum := _last_checksum if not _last_checksum.is_empty() else "-"
	return (
		"MP_PLACE_UI_MOVE_REJECT status=ok id=%d x=%.1f z=%.1f rotation=%d"
		+ " moved=0 readonly=1 prediction=0 code=%s tick=%d"
		+ " placement_checksum=%s world_checksum=%s"
	) % [
		placement_id,
		float(x),
		float(z),
		rotation,
		code,
		_last_tick,
		_ui_placement_checksum_for(placement_id),
		world_checksum,
	]

## Apply one authoritative `move_building_result` and refresh with set_interest.
## Selection is cleared before the refresh so a failure or success never leaves
## a stale arm state behind.
func _on_ui_move_result(message: Dictionary) -> void:
	if _phase != Phase.UI_MOVE_WAIT:
		_fail("move_result_in_%s" % _phase_name())
		return
	var placement_id := _ui_move_pending_id
	var tick := int(message.get("tick", -1))
	if tick != _last_tick and tick != _last_tick + 1:
		_fail("place_ui_move_tick_%d_after_%d" % [tick, _last_tick])
		return
	var echoed_id := int(message.get("placement_id", 0))
	if echoed_id != placement_id:
		_fail("place_ui_move_id_%d" % echoed_id)
		return
	var blueprint_hash := str(message.get("blueprint_hash", ""))
	if PlacementUI.canonical_hash(blueprint_hash) != blueprint_hash:
		_fail("place_ui_move_hash")
		return
	var index := _ui_placement_index(placement_id)
	if index < 0:
		_fail("place_ui_move_unknown")
		return
	var placement: Dictionary = _ui_placements[index]
	if str(placement.get("hash", "")) != blueprint_hash:
		_fail("place_ui_move_hash_mismatch")
		return
	var placement_checksum := str(message.get("placement_checksum", ""))
	var world_checksum := str(message.get("world_checksum", ""))
	if not _is_hex16(placement_checksum) or not _is_hex16(world_checksum):
		_fail("place_ui_move_checksums")
		return
	var charge_raw: Variant = message.get("charge", null)
	if typeof(charge_raw) != TYPE_INT and typeof(charge_raw) != TYPE_FLOAT:
		_fail("place_ui_move_charge")
		return
	var charge := float(charge_raw)
	if not is_finite(charge) or absf(charge) > 0.0001:
		_fail("place_ui_move_charge")
		return
	var view_raw: Variant = message.get("placement", null)
	if typeof(view_raw) != TYPE_DICTIONARY:
		_fail("place_ui_move_view")
		return
	var view: Dictionary = view_raw
	if int(view.get("id", 0)) != placement_id:
		_fail("place_ui_move_view_id")
		return
	if str(view.get("blueprint_hash", "")) != blueprint_hash:
		_fail("place_ui_move_view_hash")
		return
	var center := _finite_array(view.get("center", null), 3)
	var footprint := _finite_array(view.get("footprint_m", null), 2)
	var bounds := _finite_array(view.get("bounds_m", null), 3)
	if center.is_empty() or footprint.is_empty() or bounds.is_empty():
		_fail("place_ui_move_geometry")
		return
	if float(footprint[0]) <= 0.0 or float(footprint[1]) <= 0.0 or float(bounds[1]) <= 0.0:
		_fail("place_ui_move_geometry_size")
		return
	var rotation_raw: Variant = view.get("rotation_deg", null)
	if typeof(rotation_raw) != TYPE_INT and typeof(rotation_raw) != TYPE_FLOAT:
		_fail("place_ui_move_rotation")
		return
	var rotation_value := float(rotation_raw)
	if not is_finite(rotation_value) or rotation_value != floorf(rotation_value):
		_fail("place_ui_move_rotation")
		return
	var rotation_deg := int(rotation_value)
	if rotation_deg < 0 or rotation_deg > 270 or rotation_deg % 90 != 0:
		_fail("place_ui_move_rotation")
		return
	var moved_center := Vector2(float(center[0]), float(center[2]))
	if not moved_center.is_equal_approx(Vector2(_ui_move_pending_x, _ui_move_pending_z)):
		_fail("place_ui_move_center")
		return
	if rotation_deg != _ui_move_pending_rotation:
		_fail("place_ui_move_rotation_echo")
		return
	placement["center"] = moved_center
	placement["rotation"] = rotation_deg
	placement["footprint"] = Vector2(float(footprint[0]), float(footprint[1]))
	placement["bounds"] = Vector3(float(bounds[0]), float(bounds[1]), float(bounds[2]))
	placement["checksum"] = placement_checksum
	placement["world_checksum"] = world_checksum
	placement["tick"] = tick
	_ui_placements[index] = placement
	_ui_moves_accepted += 1
	_ui_last_error = ""
	_ui_selected_building = 0
	_ui_move_view_id = placement_id
	_ui_move_view_center = moved_center
	_ui_move_view_rotation = rotation_deg
	_ui_move_pending_id = 0
	_store_snapshot(tick, _last_population, _last_balance, world_checksum)
	_ui_checksum_stale = false
	_ui_render_authoritative()
	print((
		"MP_PLACE_UI_MOVE status=ok id=%d x=%.1f z=%.1f rotation=%d"
		+ " moved=1 readonly=0 prediction=0 charge=0 code=none"
		+ " placement_checksum=%s world_checksum=%s tick=%d placements=%d"
	) % [
		placement_id,
		moved_center.x,
		moved_center.y,
		rotation_deg,
		placement_checksum,
		world_checksum,
		tick,
		_ui_placements.size(),
	])
	_set_status("Move accepted; refreshing the authoritative view.")
	if not _send({
		"type": "set_interest",
		"center_x": _ui_center.x,
		"center_z": _ui_center.y,
		"radius_m": _radius_m,
	}):
		return
	_phase = Phase.UI_SNAPSHOT_SENT
	_arm_deadline(_timeout_ms)

## Verify the post-move interest refresh reports the moved placement at the
## authoritative centre when it falls inside the viewport. Cleared on every
## refresh, so non-move flows keep their previous assertions unchanged.
func _assert_ui_move_view() -> bool:
	if _ui_move_view_id == 0:
		return true
	var placement_id := _ui_move_view_id
	var expected_center := _ui_move_view_center
	var expected_rotation := _ui_move_view_rotation
	_ui_move_view_id = 0
	var index := _ui_placement_index(placement_id)
	if index < 0:
		_fail("assert_ui_move_tracked")
		return false
	var placement: Dictionary = _ui_placements[index]
	var tracked_center: Vector2 = placement.get("center", Vector2.ZERO)
	if not tracked_center.is_equal_approx(expected_center):
		_fail("assert_ui_move_tracked_center")
		return false
	if int(placement.get("rotation", 0)) != expected_rotation:
		_fail("assert_ui_move_tracked_rotation")
		return false
	if expected_center.distance_to(_ui_center) > _radius_m + 0.0001:
		return true
	var found := false
	for building in _buildings:
		if int(building.get("id", -1)) != placement_id:
			continue
		var center: Vector2 = building.get("center", Vector2.ZERO)
		if center.is_equal_approx(expected_center):
			found = true
	if not found:
		_fail("assert_ui_move_view")
		return false
	return true

## Send `blueprint_locks` once after a successful welcome. The reply may arrive
## in any phase: it is read-only, never advances the tick, and does not change
## the road/interest/placement state machine.
func _ui_request_locks() -> bool:
	return _send({"type": "blueprint_locks"})

## Send the welcome-time lock table request exactly once. A fresh hello with the
## same display name reuses the stable player id, so the reply may list locks
## this player held before reconnecting; the pending flag lets the list handler
## report that retained state without touching the scripted refresh path.
func _ui_request_welcome_locks() -> bool:
	if _ui_locks_sent:
		return true
	_ui_locks_welcome_pending = true
	if not _ui_request_locks():
		_ui_locks_welcome_pending = false
		return false
	_ui_locks_sent = true
	return true

## Ask for the authoritative lock table and hold the script until the list
## arrives. Used after each lock/unlock result and by the scripted `locks`
## action; `_on_blueprint_lock_list` resumes `UI_ACTIVE`.
func _ui_refresh_locks() -> bool:
	if not _ui_request_locks():
		return false
	_phase = Phase.UI_LOCKS_WAIT
	_arm_deadline(_timeout_ms)
	return true

## Parse one wire lock view. Returns `{}` on a malformed record or a hash that
## is not already canonical, so neither the list nor a result can inject an
## unvalidated hash into the map.
func _ui_parse_lock(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var entry: Dictionary = raw
	var hash := PlacementUI.canonical_hash(str(entry.get("hash", "")))
	if hash.is_empty() or hash != str(entry.get("hash", "")):
		return {}
	var player_id := int(entry.get("player_id", 0))
	if player_id < 1:
		return {}
	var player := str(entry.get("player", ""))
	if player.is_empty() or player.length() > 128:
		return {}
	var tick := int(entry.get("tick", -1))
	if tick < 0:
		return {}
	# Older servers omit the lease; 0 means "unknown", never "expired now".
	var expires_tick := int(entry.get("expires_tick", 0))
	if expires_tick < 0:
		expires_tick = 0
	return {
		"hash": hash,
		"player_id": player_id,
		"player": player,
		"tick": tick,
		"expires_tick": expires_tick,
	}

## Read-only lock table response. Allowed in any place-UI phase because the
## request is sent immediately after `welcome`, before the road plan.
func _on_blueprint_lock_list(message: Dictionary) -> void:
	if not _place_ui:
		_fail("unexpected_message_blueprint_lock_list")
		return
	var tick := int(message.get("tick", -1))
	var count := int(message.get("count", -1))
	var checksum := str(message.get("checksum", ""))
	var raw: Variant = message.get("locks", null)
	if tick < 0 or count < 0 or not _is_hex16(checksum) or typeof(raw) != TYPE_ARRAY:
		_fail("blueprint_lock_list_fields")
		return
	var locks_raw: Array = raw
	if count != locks_raw.size():
		_fail("blueprint_lock_list_count")
		return
	var locks := {}
	for entry in locks_raw:
		var lock := _ui_parse_lock(entry)
		if lock.is_empty():
			_fail("blueprint_lock_list_entry")
			return
		var hash := str(lock.get("hash", ""))
		if locks.has(hash):
			_fail("blueprint_lock_list_duplicate")
			return
		locks[hash] = lock
	_ui_locks = locks
	_ui_lock_checksum = checksum
	print(_ui_locks_marker_text(locks.size(), checksum, tick))
	if _ui_locks_welcome_pending:
		_ui_locks_welcome_pending = false
		if not locks.is_empty():
			print(_ui_locks_retained_marker_text())
	_refresh_hud()
	# A scripted `locks`/post-result refresh waits here so the HUD reflects the
	# authoritative table before the next action can mutate it again.
	if _phase == Phase.UI_LOCKS_WAIT:
		_phase = Phase.UI_ACTIVE
		_arm_deadline(_timeout_ms)
		_ui_next_action()

## Accepted `blueprint_lock` result: update the map, mark the hash as this
## session's, and continue the script or return to interactive placement.
func _on_blueprint_lock_result(message: Dictionary) -> void:
	if not _place_ui or _phase != Phase.UI_LOCK_WAIT:
		_fail("lock_result_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	if tick != _last_tick + 1:
		_fail("lock_tick_%d_after_%d" % [tick, _last_tick])
		return
	var lock := _ui_parse_lock(message.get("lock", null))
	if lock.is_empty():
		_fail("blueprint_lock_result_view")
		return
	var hash := str(lock.get("hash", ""))
	if hash != _ui_lock_pending_hash:
		_fail("blueprint_lock_result_hash")
		return
	if int(lock.get("tick", -1)) != tick:
		_fail("blueprint_lock_result_tick")
		return
	var locks_count := int(message.get("locks_count", -1))
	var checksum := str(message.get("checksum", ""))
	if locks_count < 1 or not _is_hex16(checksum):
		_fail("blueprint_lock_result_fields")
		return
	_ui_locks[hash] = lock
	_ui_own_locks[hash] = true
	_ui_lock_checksum = checksum
	_ui_locks_taken += 1
	_ui_lock_pending_hash = ""
	_ui_lock_error = ""
	_last_tick = tick
	_ui_checksum_stale = true
	print((
		"MP_PLACE_UI_LOCK status=ok selected=%d hash=%s player_id=%d"
		+ " count=%d checksum=%s tick=%d lock=%s lease=%s"
	) % [
			_ui_selected,
			hash,
			int(lock.get("player_id", 0)),
			locks_count,
			checksum,
			tick,
			_ui_lock_marker_state(hash),
			_ui_lock_lease_marker(hash),
		])
	_set_status("Blueprint lock held by this session.")
	_refresh_hud()
	_ui_refresh_locks()

## Accepted `blueprint_unlock` result: drop the map entry and continue.
func _on_blueprint_unlock_result(message: Dictionary) -> void:
	if not _place_ui or _phase != Phase.UI_UNLOCK_WAIT:
		_fail("unlock_result_in_%s" % _phase_name())
		return
	var tick := int(message.get("tick", -1))
	if tick != _last_tick + 1:
		_fail("unlock_tick_%d_after_%d" % [tick, _last_tick])
		return
	var hash := str(message.get("hash", ""))
	if hash != _ui_lock_pending_hash:
		_fail("blueprint_unlock_result_hash")
		return
	var locks_count := int(message.get("locks_count", -1))
	var checksum := str(message.get("checksum", ""))
	if locks_count < 0 or not _is_hex16(checksum):
		_fail("blueprint_unlock_result_fields")
		return
	_ui_locks.erase(hash)
	_ui_own_locks.erase(hash)
	_ui_lock_checksum = checksum
	_ui_locks_released += 1
	_ui_lock_pending_hash = ""
	_ui_lock_error = ""
	_last_tick = tick
	_ui_checksum_stale = true
	print((
		"MP_PLACE_UI_UNLOCK status=ok selected=%d hash=%s count=%d"
		+ " checksum=%s tick=%d lock=%s"
	) % [
			_ui_selected,
			hash,
			locks_count,
			checksum,
			tick,
			_ui_lock_marker_state(hash),
		])
	_set_status("Blueprint unlocked.")
	_refresh_hud()
	_ui_refresh_locks()

## Remaining lease ticks for a lock view, or -1 when the payload carries no
## usable `expires_tick` (0 means an older server omitted the field) or no world
## tick has been observed yet. Callers render `expires=<tick>` instead.
func _ui_lock_remaining(lock: Dictionary) -> int:
	var expires_tick := int(lock.get("expires_tick", 0))
	if expires_tick <= 0 or _last_tick < 0:
		return -1
	return maxi(0, expires_tick - _last_tick)

## HUD suffix for the selected hash: empty when unlocked, `LOCKED you` for a
## lock this session took, otherwise `LOCKED #<player_id>`. The server lease is
## appended as remaining ticks, or as the raw `expires=<tick>` when the
## remaining count cannot be computed; a foreign holder never becomes "you".
func _ui_lock_suffix(hash: String) -> String:
	var lock: Dictionary = _ui_locks.get(hash, {})
	if lock.is_empty():
		return ""
	var suffix := (
		"LOCKED you" if _ui_own_locks.has(hash)
		else "LOCKED #%d" % int(lock.get("player_id", 0))
	)
	var remaining := _ui_lock_remaining(lock)
	if remaining < 0:
		return "%s · expires=%d" % [suffix, int(lock.get("expires_tick", 0))]
	return "%s · %dt" % [suffix, remaining]

## Path-free lease form for markers: remaining ticks (`299t`, `0t` at/after
## expiry) or the raw `expires=<tick>` when it cannot be computed.
func _ui_lock_lease_marker(hash: String) -> String:
	var lock: Dictionary = _ui_locks.get(hash, {})
	if lock.is_empty():
		return "unlocked"
	var remaining := _ui_lock_remaining(lock)
	if remaining < 0:
		return "expires=%d" % int(lock.get("expires_tick", 0))
	return "%dt" % remaining

## Path-free marker form of the same state (`LOCKED_you`, `LOCKED_<id>`,
## `unlocked`); the HUD keeps the spaced human text.
func _ui_lock_marker_state(hash: String) -> String:
	var lock: Dictionary = _ui_locks.get(hash, {})
	if lock.is_empty():
		return "unlocked"
	if _ui_own_locks.has(hash):
		return "LOCKED_you"
	return "LOCKED_%d" % int(lock.get("player_id", 0))

## Compact all-package lock table for the HUD: `Locks: N`, then at most
## `UI_LOCK_ROWS_MAX` rows sorted by canonical hash, then `+N more`. Empty when
## the table is empty, so the whole block is hidden at zero. Each row shows the
## stable holder id (`#<id>`, also the fallback for an unavailable display
## name) and `max(0, expires_tick - _last_tick)` remaining ticks.
func _ui_locks_hud_lines() -> PackedStringArray:
	var lines := PackedStringArray()
	if _ui_locks.is_empty():
		return lines
	var hashes: Array = _ui_locks.keys()
	hashes.sort()
	lines.append("Locks: %d" % hashes.size())
	var rows := mini(hashes.size(), UI_LOCK_ROWS_MAX)
	for index in range(rows):
		var hash := str(hashes[index])
		var lock: Dictionary = _ui_locks[hash]
		var remaining := maxi(0, int(lock.get("expires_tick", 0)) - maxi(_last_tick, 0))
		lines.append("%s #%d %dt" % [
			hash.substr(BLUEPRINT_HASH_PREFIX.length(), 8),
			int(lock.get("player_id", 0)),
			remaining,
		])
	if hashes.size() > rows:
		lines.append("+%d more" % (hashes.size() - rows))
	return lines

## One deterministic line per list. `text` joins the compact HUD block with
## `;`; at zero it still carries `Locks: 0` while `visible=false`, proving the
## count without claiming the block was mounted.
func _ui_locks_marker_text(count: int, checksum: String, tick: int) -> String:
	var lines := _ui_locks_hud_lines()
	var visible := not lines.is_empty()
	var text := ";".join(lines) if visible else "Locks: %d" % count
	return (
		"MP_PLACE_UI_LOCKS status=ok count=%d checksum=%s tick=%d"
		+ " visible=%s text=%s"
	) % [count, checksum, tick, "true" if visible else "false", text]

## Locks whose holder label is this client's display name. Welcome carries no
## stable id, and the server maps one name to one id across a fresh hello, so
## this is exactly the set a same-name reconnect should have retained.
func _ui_held_lock_count() -> int:
	var held := 0
	for lock in _ui_locks.values():
		if str(lock.get("player", "")) == _player_name:
			held += 1
	return held

## Little-endian bytes for a non-negative lock field, used by the retained
## checksum so id/expiry byte order does not depend on the host.
func _ui_u64_bytes(value: int) -> Array:
	var bytes: Array = []
	for shift in range(0, 64, 8):
		bytes.append((value >> shift) & 0xff)
	return bytes

## 16-hex FNV-1a 64 over sorted hashes plus each holder id and lease expiry.
## Deliberately independent of the server wire checksum (which also folds in the
## lock tick and map iteration order): this checksum is stable for a retained
## table across a fresh hello, and changes exactly when hash/id/expires changes.
func _ui_locks_retained_checksum() -> String:
	var hashes: Array = _ui_locks.keys()
	hashes.sort()
	var value := -3750763034362895579 # 0xcbf29ce484222325 as signed i64
	for hash_key in hashes:
		var lock: Dictionary = _ui_locks[hash_key]
		for byte in str(hash_key).to_utf8_buffer():
			value = (value ^ int(byte)) * 1099511628211
		for byte in _ui_u64_bytes(int(lock.get("player_id", 0))):
			value = (value ^ byte) * 1099511628211
		for byte in _ui_u64_bytes(int(lock.get("expires_tick", 0))):
			value = (value ^ byte) * 1099511628211
	# Mask the sign bit so `%x` always renders 16 lowercase hex digits.
	return "%016x" % (value & 0x7fffffffffffffff)

## Additive marker for the welcome-time list. `locks` is the whole table;
## `held` is this display name's retained rows. Never printed at zero or for a
## scripted refresh, so fresh runs keep their existing marker stream.
func _ui_locks_retained_marker_text() -> String:
	return "MP_PLACE_UI_LOCKS_RETAINED status=ok locks=%d held=%d checksum=%s" % [
		_ui_locks.size(),
		_ui_held_lock_count(),
		_ui_locks_retained_checksum(),
	]

func _ui_selected_hash() -> String:
	if _ui_entries.is_empty():
		return ""
	return str(_ui_entries[_ui_selected].get("hash", ""))

## Resolve a scripted lock/unlock target: the explicit `lock:<hash>`/
## `unlock:<hash>` argument when present (selected for the HUD), otherwise the
## current selection. An explicit hash outside the catalog fails without a wire
## command, keeping the smoke deterministic and path-free.
func _ui_action_hash(action: Dictionary) -> String:
	var requested := str(action.get("hash", ""))
	if requested.is_empty():
		var selected := _ui_selected_hash()
		if selected.is_empty():
			_fail("place_ui_empty")
		return selected
	for index in range(_ui_entries.size()):
		if str(_ui_entries[index].get("hash", "")) == requested:
			_ui_selected = index
			_ui_render_ghost()
			return requested
	_fail("place_ui_hash")
	return ""

## Scripted `lock`: always ask the server to lock (a re-lock refreshes), unless
## another holder is already visible, in which case it fails locally and the
## script continues without a wire command.
func _ui_lock_action(action: Dictionary) -> void:
	var hash := _ui_action_hash(action)
	if hash.is_empty():
		return
	var lock: Dictionary = _ui_locks.get(hash, {})
	if not lock.is_empty() and not _ui_own_locks.has(hash):
		_ui_local_locked(hash, lock)
		_ui_next_action()
		return
	_ui_send_lock(hash)

## Scripted `locks`: force one read-only refresh of the whole table, even though
## no lock changed. The reply resumes the script from `UI_LOCKS_WAIT`.
func _ui_locks_action() -> void:
	_set_status("Refreshing blueprint locks.")
	_ui_refresh_locks()

## Scripted `unlock`: always send `blueprint_unlock`; an unknown/foreign lock
## comes back as a rejection, which is recorded and does not abort the script.
func _ui_unlock_action(action: Dictionary) -> void:
	var hash := _ui_action_hash(action)
	if hash.is_empty():
		return
	_ui_send_unlock(hash)

## Key `L`: lock an unlocked hash, unlock a hash this session holds, and only
## report `blueprint.locked` locally when another holder owns it. The ghost is
## never blocked: the server stays authoritative on placement.
func _ui_toggle_lock() -> void:
	var hash := _ui_selected_hash()
	if hash.is_empty():
		return
	var lock: Dictionary = _ui_locks.get(hash, {})
	if lock.is_empty():
		_ui_send_lock(hash)
	elif _ui_own_locks.has(hash):
		_ui_send_unlock(hash)
	else:
		_ui_local_locked(hash, lock)

func _ui_local_locked(hash: String, lock: Dictionary) -> void:
	_ui_last_error = "blueprint.locked"
	_ui_lock_error = "blueprint.locked"
	_set_status("Blueprint locked by player #%d." % int(lock.get("player_id", 0)))
	print((
		"MP_PLACE_UI_LOCK_LOCAL status=ok selected=%d hash=%s player_id=%d"
		+ " code=blueprint.locked"
	) % [_ui_selected, hash, int(lock.get("player_id", 0))])
	_refresh_hud()

func _ui_send_lock(hash: String) -> bool:
	_ui_lock_pending_hash = hash
	_ui_lock_error = ""
	_set_status("Requesting blueprint lock...")
	if not _send({"type": "blueprint_lock", "hash": hash}):
		return false
	_phase = Phase.UI_LOCK_WAIT
	_arm_deadline(_timeout_ms)
	return true

func _ui_send_unlock(hash: String) -> bool:
	_ui_lock_pending_hash = hash
	_ui_lock_error = ""
	_set_status("Requesting blueprint unlock...")
	if not _send({"type": "blueprint_unlock", "hash": hash}):
		return false
	_phase = Phase.UI_UNLOCK_WAIT
	_arm_deadline(_timeout_ms)
	return true

func _on_ui_reject(message: Dictionary) -> void:
	var code := str(message.get("code", "missing"))
	if _phase == Phase.UI_MOVE_WAIT:
		var placement_id := _ui_move_pending_id
		var x := _ui_move_pending_x
		var z := _ui_move_pending_z
		var rotation := _ui_move_pending_rotation
		_ui_move_pending_id = 0
		_ui_selected_building = 0
		_ui_moves_refused += 1
		_ui_rejected += 1
		_ui_last_error = code
		print(_ui_move_reject_marker_text(placement_id, x, z, rotation, code))
		_set_status("Move rejected: %s" % code)
		_refresh_hud()
		_phase = Phase.UI_ACTIVE
		_arm_deadline(_timeout_ms)
		_ui_next_action()
		return
	var lock_pending := not _ui_lock_pending_hash.is_empty()
	_ui_rejected += 1
	_ui_last_error = code
	if lock_pending:
		_ui_lock_error = code
		_ui_lock_pending_hash = ""
	print("MP_PLACE_UI_REJECT status=ok index=%d code=%s" % [_ui_selected, code])
	_set_status("Rejected: %s" % code)
	_phase = Phase.UI_ACTIVE
	_arm_deadline(_timeout_ms)
	_ui_next_action()

## Print the terminal marker, then leave the session cleanly.
func _ui_finish() -> void:
	if _finished:
		return
	if _smoke and not _run_lock_a11y_checks():
		return
	if _ui_move_tokens_run > 0:
		var move_world_checksum := _last_checksum if not _last_checksum.is_empty() else "-"
		print((
			"MP_PLACE_UI_MOVE_DONE status=ok tokens=%d moved=%d refused=%d"
			+ " selected=%d tick=%d world_checksum=%s"
		) % [
			_ui_move_tokens_run,
			_ui_moves_accepted,
			_ui_moves_refused,
			_ui_selected_building,
			_last_tick,
			move_world_checksum,
		])
	print((
		"MP_PLACE_UI_DONE status=ok mode=ui actions=%d accepted=%d rejected=%d"
		+ " placements=%d selected=%d error=%s locks=%d unlocks=%d"
		+ " lock_checksum=%s"
	) % [
			_ui_actions_run,
			_ui_accepted,
			_ui_rejected,
			_ui_placements.size(),
			_ui_selected,
			_ui_last_error if not _ui_last_error.is_empty() else "-",
			_ui_locks_taken,
			_ui_locks_released,
			_ui_lock_checksum if not _ui_lock_checksum.is_empty() else "-",
		])
	_set_status("Placement UI complete; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

func _assert_ui_view() -> bool:
	if not _view_center.is_equal_approx(_ui_center):
		_fail("assert_ui_center")
		return false
	if absf(_view_radius_m - _radius_m) > 0.001:
		_fail("assert_ui_radius")
		return false
	if _visible_roads <= 0 or _roads.is_empty():
		_fail("assert_ui_roads")
		return false
	return true

func _ui_render_ghost() -> void:
	if _ui_root == null or _ui_entries.is_empty():
		return
	var entry: Dictionary = _ui_entries[_ui_selected]
	if _ui_ghost == null:
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color = COLOR_UI_GHOST
		box.material = material
		_ui_ghost = MeshInstance3D.new()
		_ui_ghost.name = "WorldClientPlacementGhost"
		_ui_ghost.mesh = box
		_ui_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ui_root.add_child(_ui_ghost)
	_ui_ghost_transform = PlacementUI.ghost_transform(
		entry, _ui_center.x, _ui_center.y, _ui_rotation
	)
	_ui_ghost.transform = _ui_ghost_transform
	_ui_ghost.visible = true

## Render one box per accepted placement. These live under `_ui_root`, which is
## never cleared by `_build_scene`, so a view refresh keeps them.
func _ui_render_authoritative() -> void:
	if _ui_root == null:
		return
	for node in _ui_placement_transforms:
		if is_instance_valid(node):
			node.free()
	_ui_placement_transforms.clear()
	for placement in _ui_placements:
		var footprint: Vector2 = placement.get("footprint", Vector2.ONE)
		var bounds: Vector3 = placement.get("bounds", Vector3.ONE)
		var center: Vector2 = placement.get("center", Vector2.ZERO)
		var size := Vector3(footprint.x, bounds.y, footprint.y)
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		var material := StandardMaterial3D.new()
		material.albedo_color = COLOR_UI_PLACEMENT
		material.roughness = 0.65
		box.material = material
		var node := MeshInstance3D.new()
		node.name = "WorldClientPlacementUI_%d" % int(placement.get("id", 0))
		node.mesh = box
		node.transform = Transform3D(
			Basis.from_scale(size),
			Vector3(center.x, size.y * 0.5, center.y),
		)
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_ui_root.add_child(node)
		_ui_placement_transforms.append(node)

## Interactive controls. Scripted runs stay deterministic and ignore input.
func _unhandled_input(event: InputEvent) -> void:
	if not _place_ui or _phase != Phase.UI_ACTIVE or not _place_ui_script.is_empty():
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_TAB:
				_ui_select(_ui_selected + (-1 if event.shift_pressed else 1))
			KEY_LEFT:
				_ui_move(-1, 0)
			KEY_RIGHT:
				_ui_move(1, 0)
			KEY_UP:
				_ui_move(0, -1)
			KEY_DOWN:
				_ui_move(0, 1)
			KEY_R:
				_ui_rotate(_ui_rotation + 90)
			KEY_L:
				_ui_toggle_lock()
			KEY_ENTER, KEY_KP_ENTER:
				_ui_place()
			KEY_ESCAPE:
				_ui_finish()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_ui_select(_ui_selected - 1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_ui_select(_ui_selected + 1)

func _settlement_begin() -> void:
	_settlement_action_index = 0
	_settlement_actions_total = _settlement_actions.size()
	_settlement_accepted = 0
	_settlement_rejected = 0
	_settlement_target_id = 0
	_settlement_last_action = ""
	_set_status("Settlement readout ready; running the script.")
	_settlement_advance()

## Send the next scripted settlement command, or disconnect after the last one.
## Every response advances exactly one action; pushes never skip a step.
func _settlement_advance() -> void:
	if _settlement_action_index >= _settlement_actions.size():
		_settlement_finish()
		return
	var action: Dictionary = _settlement_actions[_settlement_action_index]
	var kind := str(action.get("type", ""))
	if kind == "found":
		var name := str(action.get("name", ""))
		if not _send({
			"type": "found_settlement",
			"name": name,
			"x": int(action.get("x", 0)),
			"z": int(action.get("z", 0)),
			"radius_m": SETTLEMENT_FOUND_RADIUS_M,
		}):
			return
		_phase = Phase.SETTLEMENT_FOUND_WAIT
		_set_status("Founding settlement %s." % name)
	elif kind == "list":
		var list_command: Dictionary = {"type": "settlement_list"}
		_settlement_list_limited = action.has("limit")
		_settlement_list_after = int(action.get("after", 0))
		_settlement_list_limit = int(action.get("limit", 0))
		if _settlement_list_limited:
			list_command["after_id"] = _settlement_list_after
			list_command["limit"] = _settlement_list_limit
		if not _send(list_command):
			return
		_phase = Phase.SETTLEMENT_LIST_WAIT
		_set_status("Requesting the settlement list.")
	elif kind == "at":
		_settlement_at_x = int(action.get("x", 0))
		_settlement_at_z = int(action.get("z", 0))
		_settlement_at_set = false
		if not _send({
			"type": "settlement_at",
			"x": _settlement_at_x,
			"z": _settlement_at_z,
		}):
			return
		_phase = Phase.SETTLEMENT_AT_WAIT
		_set_status("Requesting the settlement at (%d, %d)." % [
			_settlement_at_x, _settlement_at_z
		])
	elif kind in [
		"rename", "set_tax", "release", "invite", "set_role", "remove", "claim",
		"transfer"
	]:
		if _settlement_target_id < 1:
			_settlement_reject_local("settlement_target_missing")
			return
		var target: Dictionary = _settlement_records.get(_settlement_target_id, {})
		if target.is_empty():
			_settlement_reject_local("settlement_target_missing")
			return
		var revision := int(target.get("revision", -1))
		var command_type := "settlement_" + kind
		if kind == "remove":
			command_type = "settlement_remove_member"
		var command: Dictionary = {
			"type": command_type,
			"settlement_id": _settlement_target_id,
		}
		if kind == "rename":
			command["name"] = str(action.get("name", ""))
			command["expected_revision"] = revision
		elif kind == "set_tax":
			command["rate"] = int(action.get("rate", 0))
		elif kind == "release" or kind == "claim":
			command["expected_revision"] = revision
		elif kind == "invite":
			command["player_id"] = int(action.get("player", 0))
			command["role"] = str(action.get("role", "member"))
			command["expected_revision"] = revision
		elif kind == "set_role":
			command["player_id"] = int(action.get("player", 0))
			command["role"] = str(action.get("role", ""))
			command["expected_revision"] = revision
		elif kind == "remove":
			command["player_id"] = int(action.get("player", 0))
			command["expected_revision"] = revision
		elif kind == "transfer":
			command["player_id"] = int(action.get("player", 0))
			command["expected_revision"] = revision
			_settlement_transfer_from = int(target.get("owner_id", 0))
		if revision < 0:
			_settlement_reject_local("settlement_target_missing")
			return
		if not _send(command):
			return
		_settlement_last_action = kind
		_phase = Phase.SETTLEMENT_UPDATE_WAIT
		_set_status("Settlement action: %s." % kind)
	else:
		_fail("settlement_script_invalid")
		return
	_arm_deadline(_timeout_ms)

func _on_settlement_found(message: Dictionary) -> void:
	if _phase != Phase.SETTLEMENT_FOUND_WAIT:
		_fail("settlement_found_in_%s" % _phase_name())
		return
	if not _is_hex16(str(message.get("settlement_checksum", ""))):
		_fail("settlement_found_checksum")
		return
	if not _is_hex16(str(message.get("world_checksum", ""))):
		_fail("settlement_found_world_checksum")
		return
	var record := _parse_settlement_record(message.get("settlement", null))
	if record.is_empty():
		_fail("settlement_found_record")
		return
	_settlement_records[int(record.get("id", 0))] = record
	_settlement_target_id = int(record.get("id", 0))
	if _settlement_preseed:
		print("MP_SETTLEMENT_PRESEED player=%d settlement=%d" % [
			int(record.get("owner_id", 0)),
			int(record.get("id", 0)),
		])
	_settlement_action_done("Founded settlement #%d." % int(record.get("id", 0)))

func _on_settlement_list(message: Dictionary) -> void:
	if _phase != Phase.SETTLEMENT_LIST_WAIT:
		_fail("settlement_list_in_%s" % _phase_name())
		return
	var settlements_raw: Variant = message.get("settlements", null)
	if typeof(settlements_raw) != TYPE_ARRAY:
		_fail("settlement_list_records")
		return
	var settlements: Array = settlements_raw
	if int(message.get("count", -1)) != settlements.size():
		_fail("settlement_list_count_%d" % settlements.size())
		return
	if not _is_hex16(str(message.get("checksum", ""))):
		_fail("settlement_list_checksum")
		return
	var records: Dictionary = {}
	for raw in settlements:
		var record := _parse_settlement_record(raw)
		if record.is_empty():
			_fail("settlement_list_record")
			return
		var id := int(record.get("id", 0))
		if records.has(id):
			_fail("settlement_list_duplicate_%d" % id)
			return
		records[id] = record
	_settlement_page_seen = message.has("matched") or message.has("next_after") or message.has("has_more")
	if _settlement_page_seen:
		var matched := int(message.get("matched", -1))
		var next_after := int(message.get("next_after", -1))
		var has_more := bool(message.get("has_more", false))
		if matched < settlements.size() or next_after < 0:
			_fail("settlement_list_page_fields")
			return
		if has_more and next_after < 1:
			_fail("settlement_list_page_cursor")
			return
		if not has_more and next_after < 0:
			_fail("settlement_list_page_cursor")
			return
		_settlement_page_after = _settlement_list_after
		_settlement_page_next = next_after
		_settlement_page_matched = matched
		_settlement_page_count = settlements.size()
		_settlement_page_more = has_more
		_settlement_page_limited = _settlement_list_limited
		_settlement_page_index += 1
		print("MP_SETTLEMENT_PAGE after=%d limit=%d count=%d matched=%d next=%d more=%d" % [
			_settlement_page_after,
			_settlement_list_limit,
			_settlement_page_count,
			matched,
			next_after,
			1 if has_more else 0,
		])
	_settlement_records = records
	if not records.is_empty():
		var ids: Array = records.keys()
		ids.sort()
		_settlement_target_id = int(ids[ids.size() - 1])
	_settlement_action_done("Settlement list received: %d record(s)." % records.size())

func _on_settlement_at(message: Dictionary) -> void:
	if _phase != Phase.SETTLEMENT_AT_WAIT:
		_fail("settlement_at_in_%s" % _phase_name())
		return
	var found := bool(message.get("found", false))
	_settlement_at_set = true
	if found:
		var record := _parse_settlement_record(message.get("settlement", null))
		if record.is_empty():
			_fail("settlement_at_record")
			return
		_settlement_at_found = true
		_settlement_at_id = int(record.get("id", 0))
		_settlement_at_name = str(record.get("name", ""))
		_settlement_target_id = _settlement_at_id
		_settlement_action_done("At point is settlement #%d." % _settlement_at_id)
		return
	if message.get("settlement", null) != null:
		_fail("settlement_at_unexpected_record")
		return
	_settlement_at_found = false
	_settlement_at_id = 0
	_settlement_at_name = ""
	_settlement_action_done("No settlement at the requested point.")

## Normalize one `SettlementView` from the wire. Only read-only display fields
## are kept; member ids are sorted so the marker checksum is order-stable.
func _parse_settlement_record(raw: Variant) -> Dictionary:
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var record: Dictionary = raw
	var id := int(record.get("id", 0))
	if id < 1:
		return {}
	var name := str(record.get("name", ""))
	if not _settlement_name_valid(name):
		return {}
	var center := _finite_array(record.get("center", null), 2)
	if center.is_empty():
		return {}
	var radius_raw: Variant = record.get("radius_m", null)
	if typeof(radius_raw) != TYPE_INT and typeof(radius_raw) != TYPE_FLOAT:
		return {}
	var radius_m := int(radius_raw)
	if radius_m < 0:
		return {}
	var revision := int(record.get("membership_revision", -1))
	if revision < 0:
		return {}
	var tax := int(record.get("tax_rate", -1))
	if tax < 0 or tax > 100:
		return {}
	var members_raw: Variant = record.get("members", null)
	if typeof(members_raw) != TYPE_ARRAY:
		return {}
	var members: Array = []
	var member_roles: Dictionary = {}
	var seen: Dictionary = {}
	for member_raw in members_raw:
		if typeof(member_raw) != TYPE_DICTIONARY:
			return {}
		var member: Dictionary = member_raw
		var player_raw: Variant = member.get("player", null)
		if typeof(player_raw) != TYPE_INT and typeof(player_raw) != TYPE_FLOAT:
			return {}
		var player := int(player_raw)
		if player < 1 or seen.has(player):
			return {}
		seen[player] = true
		members.append(player)
		member_roles[player] = str(member.get("role", ""))
	members.sort()
	var owner_id := 0
	var owner_raw: Variant = record.get("owner_id", null)
	if owner_raw != null:
		if typeof(owner_raw) != TYPE_INT and typeof(owner_raw) != TYPE_FLOAT:
			return {}
		owner_id = int(owner_raw)
		if owner_id < 1:
			return {}
	var owned := bool(record.get("owned", owner_id > 0))
	if owned and owner_id < 1:
		return {}
	return {
		"id": id,
		"name": name,
		"owner": str(record.get("owner", "")),
		"owner_id": owner_id,
		"owned": owned,
		"center": Vector2i(int(center[0]), int(center[1])),
		"radius_m": radius_m,
		"members": members,
		"member_roles": member_roles,
		"revision": revision,
		"tax": tax,
	}

func _settlement_action_done(status: String, accepted: bool = true) -> void:
	if accepted:
		_settlement_accepted += 1
	_settlement_action_index += 1
	_refresh_settlement_panel()
	_set_status(status)
	_settlement_advance()

func _settlement_reject_local(code: String) -> void:
	_settlement_rejected += 1
	print("MP_SETTLEMENT_ACTION action=%s ok=0 code=%s revision=0" % [
		_settlement_action_name(), code
	])
	_settlement_action_done("Settlement action rejected: %s." % code, false)

func _settlement_action_name() -> String:
	if _settlement_action_index < _settlement_actions.size():
		return str((_settlement_actions[_settlement_action_index] as Dictionary).get("type", "?"))
	return "?"

func _on_settlement_updated(message: Dictionary) -> void:
	if _phase != Phase.SETTLEMENT_UPDATE_WAIT:
		_fail("settlement_updated_in_%s" % _phase_name())
		return
	if not _is_hex16(str(message.get("settlement_checksum", ""))):
		_fail("settlement_updated_checksum")
		return
	if not _is_hex16(str(message.get("world_checksum", ""))):
		_fail("settlement_updated_world_checksum")
		return
	var record := _parse_settlement_record(message.get("settlement", null))
	if record.is_empty():
		_fail("settlement_updated_record")
		return
	_settlement_records[int(record.get("id", 0))] = record
	_settlement_target_id = int(record.get("id", 0))
	if _settlement_last_action == "transfer":
		print("MP_SETTLEMENT_TRANSFER ok=1 from=%d to=%d settlement=%d revision=%d" % [
			_settlement_transfer_from,
			int(record.get("owner_id", 0)),
			int(record.get("id", 0)),
			int(record.get("revision", 0)),
		])
	print("MP_SETTLEMENT_ACTION action=%s ok=1 code=none revision=%d" % [
		_settlement_last_action, int(record.get("revision", 0))
	])
	_settlement_action_done("Settlement action applied: %s." % _settlement_last_action)

## Print the additive marker, then run the normal disconnect/goodbye path so
## `MP_WORLD_CLIENT_DONE` keeps its existing shape.
func _settlement_finish() -> void:
	_settlement_marker = _settlement_marker_text()
	print(_settlement_marker)
	_set_status("Settlement readout complete; disconnecting.")
	if not _send({"type": "disconnect"}):
		return
	_phase = Phase.DISCONNECT_SENT
	_arm_deadline(_timeout_ms)

## SHA-256 over ascending `id|name|owner_id|revision|tax|member_ids` lines,
## first 16 hex. Unowned records use owner id 0 and an empty member list.
func _settlement_marker_text() -> String:
	var ids: Array = _settlement_records.keys()
	ids.sort()
	var lines := PackedStringArray()
	var members := 0
	for raw_id in ids:
		var record: Dictionary = _settlement_records[raw_id]
		var member_ids: Array = record.get("members", [])
		member_ids.sort()
		members += member_ids.size()
		var member_text := PackedStringArray()
		for member in member_ids:
			member_text.append(str(member))
		lines.append("%d|%s|%d|%d|%d|%s" % [
			int(record.get("id", 0)),
			str(record.get("name", "")),
			int(record.get("owner_id", 0)),
			int(record.get("revision", 0)),
			int(record.get("tax", 0)),
			",".join(member_text),
		])
	var digest := "\n".join(lines).sha256_text().substr(0, 16)
	return "MP_SETTLEMENT_UI status=ok settlements=%d members=%d at=%s actions=%d accepted=%d rejected=%d checksum=%s" % [
		ids.size(),
		members,
		str(_settlement_at_id) if _settlement_at_set and _settlement_at_found else "none",
		_settlement_actions_total,
		_settlement_accepted,
		_settlement_rejected,
		digest,
	]

## Right-side read-only panel. It is hidden until at least one settlement
## record is known; `at` alone never creates a row list.
func _build_settlement_panel() -> void:
	var layer := CanvasLayer.new()
	layer.name = "WorldClientSettlement"
	layer.layer = SETTLEMENT_LAYER
	add_child(layer)

	_settlement_panel = PanelContainer.new()
	_settlement_panel.name = "WorldClientSettlementPanel"
	_settlement_panel.anchor_left = 1.0
	_settlement_panel.anchor_right = 1.0
	_settlement_panel.anchor_top = 0.0
	_settlement_panel.anchor_bottom = 0.0
	_settlement_panel.offset_left = -SETTLEMENT_PANEL_WIDTH - SETTLEMENT_MARGIN
	_settlement_panel.offset_right = -SETTLEMENT_MARGIN
	_settlement_panel.offset_top = SETTLEMENT_MARGIN
	_settlement_panel.offset_bottom = SETTLEMENT_MARGIN
	_settlement_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_settlement_panel.grow_vertical = Control.GROW_DIRECTION_END
	_settlement_panel.visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.04, 0.78)
	style.border_color = Color(0.25, 0.32, 0.40)
	style.set_border_width_all(1)
	style.set_content_margin_all(10.0)
	_settlement_panel.add_theme_stylebox_override("panel", style)
	layer.add_child(_settlement_panel)

	var vbox := VBoxContainer.new()
	vbox.name = "SettlementRows"
	_settlement_panel.add_child(vbox)

	_settlement_title = Label.new()
	_settlement_title.name = "SettlementTitle"
	_settlement_title.text = "Settlements: 0"
	_settlement_title.add_theme_color_override("font_color", Color(0.86, 0.90, 0.95))
	_settlement_title.add_theme_font_size_override("font_size", 14)
	vbox.add_child(_settlement_title)

	_settlement_body = RichTextLabel.new()
	_settlement_body.name = "SettlementBody"
	_settlement_body.bbcode_enabled = false
	_settlement_body.fit_content = true
	_settlement_body.scroll_active = false
	_settlement_body.autowrap_mode = TextServer.AUTOWRAP_OFF
	_settlement_body.custom_minimum_size = Vector2(SETTLEMENT_PANEL_WIDTH, 0.0)
	_settlement_body.add_theme_color_override("default_color", Color(0.72, 0.82, 0.92))
	_settlement_body.add_theme_font_size_override("normal_font_size", 13)
	vbox.add_child(_settlement_body)

	_settlement_at_label = Label.new()
	_settlement_at_label.name = "SettlementAt"
	_settlement_at_label.visible = false
	_settlement_at_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	_settlement_at_label.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_settlement_at_label)

	_settlement_page_label = Label.new()
	_settlement_page_label.name = "SettlementPage"
	_settlement_page_label.visible = false
	_settlement_page_label.add_theme_color_override("font_color", Color(0.70, 0.80, 0.90))
	_settlement_page_label.add_theme_font_size_override("font_size", 12)
	vbox.add_child(_settlement_page_label)

func _refresh_settlement_panel() -> void:
	if _settlement_panel == null:
		return
	var ids: Array = _settlement_records.keys()
	ids.sort()
	if ids.is_empty():
		_settlement_panel.visible = false
		return
	_settlement_panel.visible = true
	if _settlement_page_seen:
		_settlement_title.text = "Settlements: %d shown / %d matched" % [
			ids.size(), _settlement_page_matched
		]
		_settlement_page_label.visible = true
		_settlement_page_label.text = "Page %d · after %d · next %d · more %s" % [
			_settlement_page_index,
			_settlement_page_after,
			_settlement_page_next,
			"yes" if _settlement_page_more else "no",
		]
	else:
		_settlement_title.text = "Settlements: %d" % ids.size()
		_settlement_page_label.visible = false
	var lines := PackedStringArray()
	var rows := mini(ids.size(), SETTLEMENT_PANEL_ROWS)
	for index in range(rows):
		var record: Dictionary = _settlement_records[ids[index]]
		var owner_id := int(record.get("owner_id", 0))
		var owner_text: String = "#%d" % owner_id if owner_id > 0 else "none"
		var member_ids: Array = record.get("members", [])
		lines.append("#%d %s · owner %s · rev %d · tax %d%% · members %d" % [
			int(record.get("id", 0)),
			str(record.get("name", "")),
			owner_text,
			int(record.get("revision", 0)),
			int(record.get("tax", 0)),
			member_ids.size(),
		])
	_settlement_body.text = "\n".join(lines)
	_settlement_at_label.visible = _settlement_at_set
	if _settlement_at_set:
		if _settlement_at_found:
			_settlement_at_label.text = "At (%d,%d): #%d %s" % [
				_settlement_at_x, _settlement_at_z, _settlement_at_id, _settlement_at_name
			]
		else:
			_settlement_at_label.text = "At (%d,%d): none" % [
				_settlement_at_x, _settlement_at_z
			]

func _finish_ok() -> void:
	if _finished:
		return
	_finished = true
	set_process(false)
	_set_status("3D world client exchange complete.")
	_refresh_hud()
	if _peer != null:
		_close_peer()
	print(
		"MP_WORLD_CLIENT_DONE status=ok session=%s tick=%d frames_sent=%d frames_received=%d"
		% [_session_id, _last_tick, _frames_sent, _frames_received]
	)
	_free_chat_model()
	if _smoke:
		get_tree().quit(0)

func _send(message: Dictionary) -> bool:
	var stream := _stream_peer()
	if stream == null or not _peer_connected():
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

func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	_failed = true
	set_process(false)
	_set_status("3D world client failed: " + reason)
	if _peer != null:
		_close_peer()
	print(
		"MP_WORLD_CLIENT status=fail error=%s session=%s frames_sent=%d frames_received=%d"
		% [reason, _session_id, _frames_sent, _frames_received]
	)
	_free_chat_model()
	if _smoke:
		get_tree().quit(1)

func _store_snapshot(
	tick: int,
	population: int,
	balance: int,
	checksum: String,
	paused_value: Variant = null,
) -> void:
	_last_tick = tick
	_last_population = population
	_last_balance = balance
	_last_checksum = checksum
	if paused_value != null:
		_last_paused = bool(paused_value)
		_sync_time_vote_paused()

## Read the additive `paused` envelope field. A missing field is the protocol's
## legacy `false`; only a present non-bool value is an error, reported with the
## stable `SNAPSHOT_PAUSED_TYPE` code so the smoke can pin it.
func _read_paused(message: Dictionary) -> Dictionary:
	if not message.has("paused"):
		return {"ok": true, "value": false}
	var value: Variant = message["paused"]
	if typeof(value) != TYPE_BOOL:
		return {"ok": false, "value": false, "error": SNAPSHOT_PAUSED_TYPE}
	return {"ok": true, "value": value}

## Keep an attached developer time-vote panel on the same authoritative value.
## No vote command is composed or emitted here. The host mirrors its direction
## into the panel without changing the panel's own locale/strings.
func attach_time_vote_panel(panel) -> void:
	_time_vote_panel = panel
	if panel != null and _i18n != null and panel.has_method("set_locale"):
		panel.set_locale(str(_i18n.locale()))
	if panel != null and panel.has_method("apply_direction"):
		panel.apply_direction(ui_direction())
	_sync_time_vote_paused()

func _sync_time_vote_paused() -> void:
	if _time_vote_panel == null:
		return
	_time_vote_panel.set_paused(_last_paused)

func _pause_text() -> String:
	return "PAUSED" if _last_paused else "RUNNING"

## Deterministic smoke coverage for the additive building revision field. Reads
## only local values and never sends a command or mutates `_buildings`, so the
## frame counts, markers, and checksums stay pinned.
## Ask for the newest retained page of voxel edits for the placement-backed
## building with the highest revision. Synthetic records are always revision 0
## and never trigger a request, so a legacy view sends nothing. One request per
## received view, and never for a revision already requested.
func _request_placement_deltas() -> void:
	var target: Dictionary = {}
	var target_revision := 0
	for building in _buildings:
		var revision := int(building.get("placement_revision", 0))
		if revision <= 0:
			continue
		if revision > target_revision:
			target = building
			target_revision = revision
	if target.is_empty() or target_revision <= _last_delta_request:
		return
	var placement_id := int(target.get("id", 0))
	_last_delta_request = target_revision
	_send({
		"type": "placement_edits",
		"placement_id": placement_id,
		"after_revision": int(_placement_edit_revision.get(placement_id, 0)),
	})

## Validate one `placement_edits` reply without mutating client state. Returns
## `{ok: true, placement_id, revision, edits}` or `{ok: false, error}`.
func _validate_placement_edits(message: Dictionary) -> Dictionary:
	var placement_id := int(message.get("placement_id", -1))
	if placement_id < 0:
		return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
	var revision := _read_placement_revision({"placement_revision": message.get("revision", null)})
	if not bool(revision.get("ok", false)):
		return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
	var edits_raw: Variant = message.get("edits", null)
	if typeof(edits_raw) != TYPE_ARRAY:
		return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
	var edits: Array = []
	for raw in edits_raw:
		if typeof(raw) != TYPE_DICTIONARY:
			return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
		var edit_revision := _read_placement_revision(
			{"placement_revision": raw.get("revision", null)}
		)
		if not bool(edit_revision.get("ok", false)):
			return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
		var pos_raw: Variant = raw.get("pos", null)
		var material := int(raw.get("material", -1))
		if typeof(pos_raw) != TYPE_ARRAY or pos_raw.size() != 3 or material < 0 or material > 65535:
			return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
		var pos: Array = []
		for value in pos_raw:
			if typeof(value) != TYPE_INT and typeof(value) != TYPE_FLOAT:
				return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
			var number := float(value)
			if number < 0.0 or number > 65535.0 or number != floorf(number):
				return {"ok": false, "error": PLACEMENT_DELTA_TYPE}
			pos.append(int(number))
		edits.append({
			"revision": int(edit_revision.get("value", 0)),
			"pos": pos,
			"material": material,
		})
	return {
		"ok": true,
		"placement_id": placement_id,
		"revision": int(revision.get("value", 0)),
		"edits": edits,
	}

## Apply one validated reply. Older revisions are a stable failure; the same
## revision is idempotent and returns 0; a newer revision updates the record,
## the CPU colour of its MultiMesh instance, and the applied-revision table.
func _apply_placement_delta(placement_id: int, revision: int, edits: Array) -> int:
	var previous := int(_placement_edit_revision.get(placement_id, 0))
	if revision < previous:
		return -1
	if revision == previous:
		return 0
	_placement_edit_revision[placement_id] = revision
	_placement_edit_revision_max = maxi(_placement_edit_revision_max, revision)
	for index in _buildings.size():
		var building: Dictionary = _buildings[index]
		if int(building.get("id", -1)) != placement_id:
			continue
		building["placement_revision"] = revision
		if _building_multimesh != null and index < _building_multimesh.instance_count:
			_building_multimesh.set_instance_color(index, _building_color(building))
		break
	return edits.size()

func _on_placement_edits(message: Dictionary) -> void:
	var parsed := _validate_placement_edits(message)
	if not bool(parsed.get("ok", false)):
		_fail(str(parsed.get("error", PLACEMENT_DELTA_TYPE)))
		return
	var applied := _apply_placement_delta(
		int(parsed.get("placement_id", 0)),
		int(parsed.get("revision", 0)),
		parsed.get("edits", []),
	)
	if applied < 0:
		_fail(PLACEMENT_DELTA_REVISION)
		return
	_placement_delta_total += applied
	_refresh_hud()

func _run_placement_delta_checks() -> bool:
	var checks := 0
	if _placement_delta_total != 0 or _placement_edit_revision_max != 0:
		_fail("delta_check_live_counts")
		return false
	if not _hud_label.text.contains("deltas=0 edit_rev=0"):
		_fail("delta_check_live_hud")
		return false
	checks += 1

	if _buildings.is_empty():
		_fail("delta_check_no_building")
		return false
	var building: Dictionary = _buildings[0]
	var placement_id := int(building.get("id", 0))
	var previous_revision := int(building.get("placement_revision", 0))
	building["placement_revision"] = 1
	var applied := _apply_placement_delta(placement_id, 2, [{"revision": 2, "pos": [1, 2, 3], "material": 1}])
	if applied != 1 or int(building.get("placement_revision", 0)) != 2:
		_fail("delta_check_apply")
		return false
	checks += 1

	var malformed := _validate_placement_edits({
		"placement_id": placement_id,
		"revision": 3,
		"edits": [{"revision": 3, "pos": [1, 2], "material": 1}],
	})
	if bool(malformed.get("ok", true)) or str(malformed.get("error", "")) != PLACEMENT_DELTA_TYPE:
		_fail("delta_check_malformed")
		return false
	checks += 1

	if _apply_placement_delta(placement_id, 2, []) != 0:
		_fail("delta_check_duplicate")
		return false
	checks += 1

	# Restore the live view: the accepted probe must not move the zero-delta
	# baseline, the rendered checksum, or the pause/a11y checks.
	building["placement_revision"] = previous_revision
	_placement_edit_revision.erase(placement_id)
	_placement_edit_revision_max = 0
	_placement_delta_total = 0
	_last_delta_request = 0
	if _building_multimesh != null:
		var index := _buildings.find(building)
		if index >= 0 and index < _building_multimesh.instance_count:
			_building_multimesh.set_instance_color(index, _building_color(building))
	_refresh_hud()

	if checks != PLACEMENT_DELTA_CHECKS:
		_fail("delta_check_count_%d" % checks)
		return false
	print(
		"MP_PLACEMENT_DELTAS status=ok deltas=%d revision=%d"
		% [_placement_delta_total, _placement_edit_revision_max]
	)
	return true

func _run_interest_revision_checks() -> bool:
	var checks := 0

	if _buildings.size() != 4 or _buildings_edited != 0:
		_fail("revision_check_live_counts")
		return false
	if not _hud_label.text.contains("edited=%d" % _buildings_edited):
		_fail("revision_check_live_hud")
		return false
	checks += 1

	var accepted := [
		[{}, 0],
		[{"placement_revision": 0}, 0],
		[{"placement_revision": 7}, 7],
		[{"placement_revision": 4294967295.0}, MAX_PLACEMENT_REVISION],
	]
	for case in accepted:
		var result := _read_placement_revision(case[0])
		if not bool(result.get("ok", false)) or int(result.get("value", -1)) != int(case[1]):
			_fail("revision_check_accept_%s" % str(case[1]))
			return false
		checks += 1

	var rejected := [
		{"placement_revision": -1},
		{"placement_revision": 4294967296.0},
		{"placement_revision": 2.5},
		{"placement_revision": "7"},
		{"placement_revision": true},
	]
	for case in rejected:
		var result := _read_placement_revision(case)
		if bool(result.get("ok", true)):
			_fail("revision_check_reject_ok_%s" % str(case["placement_revision"]))
			return false
		if str(result.get("error", "")) != INTEREST_REVISION_TYPE:
			_fail("revision_check_reject_error_%s" % str(case["placement_revision"]))
			return false
		checks += 1

	# Parse accept: the revision reaches the parsed record and the building
	# checksum, which deliberately ignores it, still matches the live view.
	var raw: Array = []
	for building in _buildings:
		var center: Vector2 = building.get("center", Vector2.ZERO)
		raw.append(
			{
				"id": int(building.get("id", 0)),
				"center": [center.x, center.y],
				"radius_m": float(building.get("radius_m", DEFAULT_BUILDING_RADIUS_M)),
				"placement_revision": 3.0,
			}
		)
	var parsed := _parse_buildings(raw)
	var parsed_buildings: Array = parsed.get("buildings", [])
	if parsed.has("error") or parsed_buildings.size() != _buildings.size():
		_fail("revision_check_parse_count")
		return false
	for building in parsed_buildings:
		if int(building.get("placement_revision", 0)) != 3:
			_fail("revision_check_parse_revision")
			return false
	if _checksum_buildings(parsed_buildings) != _building_checksum:
		_fail("revision_check_parse_checksum")
		return false
	checks += 1

	# Parse propagate: an invalid revision on an otherwise valid entry fails the
	# whole view instead of being skipped or coerced.
	var propagated := _parse_buildings(
		[
			{
				"id": 1,
				"center": [0.0, 0.0],
				"radius_m": DEFAULT_BUILDING_RADIUS_M,
				"placement_revision": -1.0,
			},
		]
	)
	if str(propagated.get("error", "")) != INTEREST_REVISION_TYPE:
		_fail("revision_check_parse_error")
		return false
	var propagated_buildings: Array = propagated.get("buildings", [null])
	if not propagated_buildings.is_empty():
		_fail("revision_check_parse_error_buildings")
		return false
	checks += 1

	if checks != INTEREST_REVISION_CHECKS:
		_fail("revision_check_count_%d" % checks)
		return false
	print(
		"MP_INTEREST_REVISION status=ok buildings=%d edited=%d"
		% [_buildings.size(), _buildings_edited]
	)
	return true

## Deterministic smoke coverage for the authoritative pause field. The live HUD
## must agree with the last snapshot, the parser must accept `true`/`false` and
## a legacy field-free payload, reject a non-bool with the stable code, and an
## attached developer panel must mirror the same value in both directions.
func _run_pause_checks() -> bool:
	var live := _last_paused
	var checks := 0
	if not _hud_label.text.contains("state=%s" % _pause_text()):
		_fail("pause_check_live")
		return false
	checks += 1

	var true_result := _read_paused({"paused": true})
	if not bool(true_result.get("ok", false)) or not bool(true_result.get("value", false)):
		_fail("pause_check_true_parse")
		return false
	_last_paused = true
	_refresh_hud()
	if not _hud_label.text.contains("state=PAUSED"):
		_fail("pause_check_true_hud")
		return false
	checks += 1

	var false_result := _read_paused({"paused": false})
	if not bool(false_result.get("ok", false)) or bool(false_result.get("value", true)):
		_fail("pause_check_false_parse")
		return false
	_last_paused = false
	_refresh_hud()
	if not _hud_label.text.contains("state=RUNNING"):
		_fail("pause_check_false_hud")
		return false
	checks += 1

	var legacy := _read_paused({"tick": 0})
	if not bool(legacy.get("ok", false)) or bool(legacy.get("value", true)):
		_fail("pause_check_legacy")
		return false
	checks += 1

	var invalid := _read_paused({"paused": "true"})
	if bool(invalid.get("ok", true)) or str(invalid.get("error", "")) != SNAPSHOT_PAUSED_TYPE:
		_fail("pause_check_invalid")
		return false
	checks += 1

	var panel = load("res://time_vote_panel.tscn").instantiate()
	panel.visible = false
	_hud_layer.add_child(panel)
	panel.set_status({"state": "idle", "paused": false})
	attach_time_vote_panel(panel)
	_last_paused = true
	_sync_time_vote_paused()
	if not bool(panel.snapshot().get("paused", false)):
		_fail("pause_check_panel_true")
		return false
	_last_paused = false
	_sync_time_vote_paused()
	if bool(panel.snapshot().get("paused", true)):
		_fail("pause_check_panel_false")
		return false
	checks += 1
	attach_time_vote_panel(null)
	_hud_layer.remove_child(panel)
	panel.free()

	_last_paused = live
	_refresh_hud()
	if checks != PAUSE_CHECKS:
		_fail("pause_check_count_%d" % checks)
		return false
	if not _hud_label.text.contains("state=%s" % _pause_text()):
		_fail("pause_check_restore")
		return false
	print("MP_WORLD_PAUSE status=ok checks=%d paused=%s" % [
		checks,
		"true" if live else "false",
	])
	return true

## Deterministic smoke coverage for the HUD's screen-reader semantics. Mutates
## only local display state, restores it, and never sends a command, so the
## frame counts, markers, and checksums are unchanged. Covers the complete
## running, paused, legacy missing-`paused`, restored, unread, and error states.
func _run_a11y_checks() -> bool:
	var live_paused := _last_paused
	var live_status := _status_text
	var live_failed := _failed
	var live_unread := _chat_unread
	var checks := 0

	var snapshot := accessibility_snapshot()
	if not _a11y_entries_valid(snapshot):
		_fail("a11y_fields")
		return false
	checks += 1

	_last_paused = false
	_refresh_hud()
	snapshot = accessibility_snapshot()
	if str(snapshot["state"]["description"]) != _expected_state_description():
		_fail("a11y_running")
		return false
	if str(snapshot["state"]["live"]) != "polite":
		_fail("a11y_running_live")
		return false
	checks += 1

	_last_paused = true
	_refresh_hud()
	snapshot = accessibility_snapshot()
	if str(snapshot["state"]["description"]) != "Simulation paused; the server clock is frozen.":
		_fail("a11y_paused")
		return false
	if str(snapshot["state"]["live"]) != "polite":
		_fail("a11y_paused_live")
		return false
	checks += 1

	var legacy := _read_paused({"tick": 0})
	if not bool(legacy.get("ok", false)) or bool(legacy.get("value", true)):
		_fail("a11y_legacy_parse")
		return false
	_last_paused = bool(legacy.get("value", true))
	_refresh_hud()
	snapshot = accessibility_snapshot()
	if str(snapshot["state"]["description"]) != _expected_state_description():
		_fail("a11y_legacy")
		return false
	checks += 1

	_failed = true
	_set_status("3D world client failed: a11y_probe")
	snapshot = accessibility_snapshot()
	if str(snapshot["status"]["live"]) != "assertive":
		_fail("a11y_error_live")
		return false
	if str(snapshot["error"]["live"]) != "assertive":
		_fail("a11y_error_alias")
		return false
	if not str(snapshot["status"]["description"]).contains("a11y_probe"):
		_fail("a11y_error_description")
		return false
	checks += 1

	_failed = live_failed
	_status_text = live_status
	_last_paused = live_paused
	_refresh_hud()
	snapshot = accessibility_snapshot()
	var expected_live := "assertive" if live_failed else "polite"
	if str(snapshot["status"]["live"]) != expected_live:
		_fail("a11y_status_restore")
		return false
	if str(snapshot["state"]["description"]) != _expected_state_description():
		_fail("a11y_state_restore")
		return false
	checks += 1

	_chat_unread = 3
	_refresh_chat_unread_hud()
	snapshot = accessibility_snapshot()
	if str(snapshot["chat_unread"]["description"]) != "3 unread chat messages.":
		_fail("a11y_chat_unread")
		return false
	if (
		str(snapshot["chat_unread"]["live"]) != "polite"
		or not bool(snapshot["chat_unread"]["visible"])
	):
		_fail("a11y_chat_unread_live")
		return false
	checks += 1

	_chat_unread = 0
	_refresh_chat_unread_hud()
	snapshot = accessibility_snapshot()
	if str(snapshot["chat_unread"]["description"]) != "No unread chat messages.":
		_fail("a11y_chat_unread_clear")
		return false
	if bool(snapshot["chat_unread"]["visible"]):
		_fail("a11y_chat_unread_hidden")
		return false
	_chat_unread = live_unread
	_refresh_chat_unread_hud()
	checks += 1

	snapshot = accessibility_snapshot()
	if not str(snapshot["tick"]["description"]).contains("Tick %d" % _last_tick):
		_fail("a11y_tick")
		return false
	if not str(snapshot["checksum"]["description"]).contains(_last_checksum):
		_fail("a11y_checksum")
		return false
	checks += 1

	if checks != A11Y_CHECKS:
		_fail("a11y_check_count_%d" % checks)
		return false
	print("MP_WORLD_A11Y status=ok checks=%d" % checks)
	return true

## Deterministic smoke coverage for the placement-UI lock block only. Proves the
## badge, compact list, and error semantics against the authoritative table,
## probes one assertive error locally, restores it, and sends nothing. Gated to
## `--place-ui` smoke runs; the marker is printed from `_ui_finish`.
func _run_lock_a11y_checks() -> bool:
	if not _place_ui:
		return true
	var live_error := _ui_lock_error
	var checks := 0

	var snapshot := placement_lock_accessibility_snapshot()
	if not _lock_a11y_entries_valid(snapshot):
		_fail("lock_a11y_fields")
		return false
	checks += 1

	var hash := _ui_selected_hash()
	var short := hash.substr(BLUEPRINT_HASH_PREFIX.length(), 8)
	var badge := str(snapshot["badge"]["description"])
	if _ui_locks.has(hash):
		var holder := (
			"you" if _ui_own_locks.has(hash)
			else "player %d" % int(_ui_locks[hash].get("player_id", 0))
		)
		if not badge.begins_with("Blueprint %s locked by %s;" % [short, holder]):
			_fail("lock_a11y_badge_holder")
			return false
		if not badge.contains("ticks remaining") and not badge.contains("lease expires at tick"):
			_fail("lock_a11y_badge_lease")
			return false
	else:
		if badge != "Blueprint %s is free to lock." % short:
			_fail("lock_a11y_badge_free")
			return false
	if str(snapshot["badge"]["live"]) != "polite":
		_fail("lock_a11y_badge_live")
		return false
	checks += 1

	var list_text := str(snapshot["list"]["description"])
	var list_entry: Dictionary = snapshot["list"]
	if _ui_locks.is_empty():
		if list_text != "No blueprint locks." or bool(list_entry["visible"]):
			_fail("lock_a11y_list_empty")
			return false
	else:
		var hashes: Array = _ui_locks.keys()
		hashes.sort()
		var first_hash := str(hashes[0])
		var first_lock: Dictionary = _ui_locks[first_hash]
		var expected_row := "%s held by %s, %d ticks remaining." % [
			first_hash.substr(BLUEPRINT_HASH_PREFIX.length(), 8),
			"you" if _ui_own_locks.has(first_hash)
			else "player %d" % int(first_lock.get("player_id", 0)),
			maxi(0, int(first_lock.get("expires_tick", 0)) - maxi(_last_tick, 0)),
		]
		if not list_text.begins_with("%d blueprint lock" % hashes.size()) or not list_text.contains(expected_row):
			_fail("lock_a11y_list_rows")
			return false
		if not bool(list_entry["visible"]):
			_fail("lock_a11y_list_hidden")
			return false
	if str(list_entry["live"]) != "polite":
		_fail("lock_a11y_list_live")
		return false
	checks += 1

	if live_error.is_empty():
		if str(snapshot["error"]["description"]) != "No blueprint lock error.":
			_fail("lock_a11y_error_quiet")
			return false
	elif not str(snapshot["error"]["description"]).contains(live_error):
		_fail("lock_a11y_error_state")
		return false
	if str(snapshot["error"]["live"]) != "assertive":
		_fail("lock_a11y_error_live")
		return false
	checks += 1

	_ui_lock_error = "blueprint.locked"
	_refresh_hud()
	snapshot = placement_lock_accessibility_snapshot()
	if not str(snapshot["error"]["description"]).contains("blueprint.locked"):
		_fail("lock_a11y_error_probe")
		return false
	if str(snapshot["error"]["live"]) != "assertive":
		_fail("lock_a11y_error_probe_live")
		return false
	checks += 1

	_ui_lock_error = live_error
	_refresh_hud()
	snapshot = placement_lock_accessibility_snapshot()
	if str(snapshot["error"]["description"]) != _lock_error_a11y_text():
		_fail("lock_a11y_error_restore")
		return false
	checks += 1

	if checks != LOCK_A11Y_CHECKS:
		_fail("lock_a11y_check_count_%d" % checks)
		return false
	print("MP_PLACEMENT_LOCK_A11Y status=ok checks=%d" % checks)
	return true

## Every lock-block entry must carry a non-empty name and a bounded sentence.
func _lock_a11y_entries_valid(snapshot: Dictionary) -> bool:
	for key in A11Y_LOCK_KEYS:
		var entry: Dictionary = snapshot.get(key, {})
		if str(entry.get("name", "")).strip_edges().is_empty():
			return false
		var description := str(entry.get("description", "")).strip_edges()
		if description.is_empty() or description.length() > A11Y_MAX_DESCRIPTION:
			return false
	return true

## Read-only screen-reader contract: every persistent HUD field's name,
## description, live mode, role, and structural reachability. `pause` aliases the
## authoritative state line and `error` aliases the status/error line.
func accessibility_snapshot() -> Dictionary:
	return {
		"hud": _a11y_entry(_hud_label, "group"),
		"status": _a11y_entry(_a11y_status, "status"),
		"session": _a11y_entry(_a11y_session, "status"),
		"tick": _a11y_entry(_a11y_tick, "status"),
		"state": _a11y_entry(_a11y_state, "status"),
		"pause": _a11y_entry(_a11y_state, "status"),
		"interest": _a11y_entry(_a11y_interest, "status"),
		"counts": _a11y_entry(_a11y_counts, "status"),
		"rendered": _a11y_entry(_a11y_rendered, "status"),
		"checksum": _a11y_entry(_a11y_checksum, "status"),
		"render_checksums": _a11y_entry(_a11y_render_checksums, "status"),
		"placement": _a11y_entry(_a11y_placement, "status"),
		"lock_badge": _a11y_entry(_a11y_lock_badge, "status"),
		"lock_list": _a11y_entry(_a11y_lock_list, "status"),
		"lock_error": _a11y_entry(_a11y_lock_error, "status"),
		"chat_unread": _a11y_entry(_chat_unread_label, "status"),
		"error": _a11y_entry(_a11y_status, "status"),
	}

## Placement-UI lock block contract (`--place-ui` only): badge, compact list,
## and error entries. Same shape as `accessibility_snapshot()` entries.
func placement_lock_accessibility_snapshot() -> Dictionary:
	return {
		"badge": _a11y_entry(_a11y_lock_badge, "status"),
		"list": _a11y_entry(_a11y_lock_list, "status"),
		"error": _a11y_entry(_a11y_lock_error, "status"),
	}

## English screen-reader copy for every persistent field. The visible block stays
## one Label, so these proxies are the only per-field semantics; none of them is
## focusable or draws anything. The pause line is polite; a failure makes the
## status/error line assertive so the stable error code interrupts.
func _refresh_accessibility() -> void:
	if _hud_label != null:
		_hud_label.accessibility_name = "World client HUD"
		_hud_label.accessibility_description = (
			"Debug 3D multiplayer world client status panel."
		)
	if _a11y_status != null:
		_a11y_status.accessibility_name = "Connection status"
		_a11y_status.accessibility_description = _bounded_description(_status_text)
		_a11y_status.accessibility_live = (
			A11Y_LIVE_ASSERTIVE if _failed else A11Y_LIVE_POLITE
		)
	if _a11y_session != null:
		_a11y_session.accessibility_name = "Session"
		_a11y_session.accessibility_description = (
			"Session %s." % _session_id
			if not _session_id.is_empty()
			else "No session established yet."
		)
	if _a11y_tick != null:
		_a11y_tick.accessibility_name = "Tick and population"
		_a11y_tick.accessibility_description = (
			"Tick %d, population %d, balance %d."
			% [_last_tick, _last_population, _last_balance]
			if _last_tick >= 0
			else "No snapshot received yet."
		)
	if _a11y_state != null:
		_a11y_state.accessibility_name = "Simulation state"
		_a11y_state.accessibility_description = _expected_state_description()
		_a11y_state.accessibility_live = A11Y_LIVE_POLITE
	if _a11y_interest != null:
		_a11y_interest.accessibility_name = "Interest viewport"
		_a11y_interest.accessibility_description = (
			"Interest viewport centred at %.1f, %.1f with radius %.1f metres."
			% [_view_center.x, _view_center.y, _view_radius_m]
			if _has_view
			else "No interest view received yet."
		)
	if _a11y_counts != null:
		_a11y_counts.accessibility_name = "Interest counts"
		_a11y_counts.accessibility_description = (
			"%d roads, %d buildings, %d edited, %d deltas; truncated %s, buildings truncated %s."
			% [
				_roads.size(),
				_buildings.size(),
				_buildings_edited,
				_placement_delta_total,
				"true" if _truncated else "false",
				"true" if _buildings_truncated else "false",
			]
			if _has_view
			else "No view counts received yet."
		)
	if _a11y_rendered != null:
		_a11y_rendered.accessibility_name = "Rendered instances"
		_a11y_rendered.accessibility_description = (
			"Rendered %d road instances and %d building instances; %d grid lines; camera %s."
			% [
				_road_count(),
				_building_count(),
				_grid_lines,
				"ready" if _camera != null else "not ready",
			]
		)
	if _a11y_checksum != null:
		_a11y_checksum.accessibility_name = "World checksum"
		_a11y_checksum.accessibility_description = (
			"World checksum %s." % _last_checksum
			if not _last_checksum.is_empty()
			else "No world checksum yet."
		)
	if _a11y_render_checksums != null:
		_a11y_render_checksums.accessibility_name = "Render checksums"
		_a11y_render_checksums.accessibility_description = (
			"Road checksum %s, building checksum %s."
			% [
				_road_checksum if not _road_checksum.is_empty() else "-",
				_building_checksum if not _building_checksum.is_empty() else "-",
			]
		)
	if _a11y_placement != null:
		_a11y_placement.accessibility_name = "Placement details"
		_a11y_placement.accessibility_description = _placement_a11y_text()
	if _a11y_lock_badge != null:
		_a11y_lock_badge.accessibility_name = "Blueprint lock"
		_a11y_lock_badge.accessibility_description = _lock_badge_a11y_text()
		_a11y_lock_badge.accessibility_live = A11Y_LIVE_POLITE
		_a11y_lock_badge.visible = _place_ui
	if _a11y_lock_list != null:
		_a11y_lock_list.accessibility_name = "Blueprint locks"
		_a11y_lock_list.accessibility_description = _lock_list_a11y_text()
		_a11y_lock_list.accessibility_live = A11Y_LIVE_POLITE
		_a11y_lock_list.visible = _place_ui and not _ui_locks.is_empty()
	if _a11y_lock_error != null:
		_a11y_lock_error.accessibility_name = "Blueprint lock status"
		_a11y_lock_error.accessibility_description = _lock_error_a11y_text()
		_a11y_lock_error.accessibility_live = A11Y_LIVE_ASSERTIVE
		_a11y_lock_error.visible = _place_ui

func _expected_state_description() -> String:
	if _last_tick < 0:
		return "Simulation state unknown until the first snapshot."
	if _last_paused:
		return "Simulation paused; the server clock is frozen."
	return "Simulation running."

## Placement details only exist on the opt-in paths; keep one bounded line so the
## snapshot contract never depends on a long lock list.
func _placement_a11y_text() -> String:
	if _has_placement:
		return (
			"Placement %d with hash %s; centre %.1f, %.1f; world checksum %s."
			% [
				_placement_id,
				_placement_hash,
				_placement_center.x,
				_placement_center.y,
				_placement_world_checksum,
			]
		)
	if _place_ui:
		return (
			"Placement UI ready; %d catalogue entries, %d accepted, %d rejected."
			% [_ui_entries.size(), _ui_accepted, _ui_rejected]
		)
	return "No placement details."

## Badge copy for the selected blueprint: free, held by this session, or held by
## another player, always with the lease. Kept to one bounded sentence.
func _lock_badge_a11y_text() -> String:
	if not _place_ui:
		return "No blueprint lock state."
	var hash := _ui_selected_hash()
	if hash.is_empty():
		return "No blueprint selected."
	var short := hash.substr(BLUEPRINT_HASH_PREFIX.length(), 8)
	var lock: Dictionary = _ui_locks.get(hash, {})
	if lock.is_empty():
		return "Blueprint %s is free to lock." % short
	var holder := (
		"you" if _ui_own_locks.has(hash)
		else "player %d" % int(lock.get("player_id", 0))
	)
	var remaining := _ui_lock_remaining(lock)
	if remaining < 0:
		return _bounded_description(
			"Blueprint %s locked by %s; lease expires at tick %d."
			% [short, holder, int(lock.get("expires_tick", 0))]
		)
	return _bounded_description(
		"Blueprint %s locked by %s; %d ticks remaining." % [short, holder, remaining]
	)

## Compact lock-list copy: count, then the same hash/`#<holder>`/expiry rows the
## HUD shows, bounded to `A11Y_MAX_DESCRIPTION` so the announcement stays short.
func _lock_list_a11y_text() -> String:
	if not _place_ui or _ui_locks.is_empty():
		return "No blueprint locks."
	var hashes: Array = _ui_locks.keys()
	hashes.sort()
	var parts := PackedStringArray()
	parts.append(
		"%d blueprint lock%s." % [hashes.size(), "" if hashes.size() == 1 else "s"]
	)
	var rows := mini(hashes.size(), UI_LOCK_ROWS_MAX)
	parts.append(
		"%s held by %s, %d ticks remaining."
		% [
			str(hashes[0]).substr(BLUEPRINT_HASH_PREFIX.length(), 8),
			"you" if _ui_own_locks.has(hashes[0])
			else "player %d" % int(_ui_locks[hashes[0]].get("player_id", 0)),
			maxi(0, int(_ui_locks[hashes[0]].get("expires_tick", 0)) - maxi(_last_tick, 0)),
		]
	)
	if rows > 1:
		parts.append("%d further locks." % (rows - 1))
	if hashes.size() > rows:
		parts.append("%d more not listed." % (hashes.size() - rows))
	return _bounded_description(" ".join(parts))

## Lock/unlock error copy only; placement rejects keep their own HUD error line.
func _lock_error_a11y_text() -> String:
	if _ui_lock_error.is_empty():
		return "No blueprint lock error."
	return _bounded_description("Blueprint lock error: %s." % _ui_lock_error)

func _bounded_description(text: String) -> String:
	var trimmed := text.strip_edges()
	if trimmed.is_empty():
		return "No status yet."
	if trimmed.length() <= A11Y_MAX_DESCRIPTION:
		return trimmed
	return trimmed.substr(0, A11Y_MAX_DESCRIPTION - 3) + "..."

## Every A11Y_KEYS entry must have a non-empty name, a non-empty sentence, and
## stay within the bounded length. Named separately so a regression reports a
## stable failure code instead of a marker diff.
func _a11y_entries_valid(snapshot: Dictionary) -> bool:
	for key in A11Y_KEYS:
		var entry: Dictionary = snapshot.get(key, {})
		if str(entry.get("name", "")).strip_edges().is_empty():
			return false
		var description := str(entry.get("description", "")).strip_edges()
		if description.is_empty() or description.length() > A11Y_MAX_DESCRIPTION:
			return false
	return true

func _a11y_entry(control: Control, role: String) -> Dictionary:
	if control == null:
		return {
			"name": "",
			"description": "",
			"role": role,
			"class": "",
			"live": "off",
			"visible": false,
			"focus_mode": "none",
			"reachable": false,
		}
	var live := "off"
	if control.accessibility_live == A11Y_LIVE_POLITE:
		live = "polite"
	elif control.accessibility_live == A11Y_LIVE_ASSERTIVE:
		live = "assertive"
	var focus_mode := "none"
	if control.focus_mode == Control.FOCUS_ALL:
		focus_mode = "all"
	elif control.focus_mode == Control.FOCUS_CLICK:
		focus_mode = "click"
	return {
		"name": control.accessibility_name,
		"description": control.accessibility_description,
		"role": role,
		"class": control.get_class(),
		"live": live,
		"visible": control.visible,
		"focus_mode": focus_mode,
		"reachable": control.is_inside_tree() and control.visible,
	}

## Validate and build the scene from one interest view. Returns false after
## calling `_fail` on an invalid viewport or render setup.
func _build_scene(
	tick: int,
	center: Vector2,
	radius_m: float,
	roads: Array,
	truncated: bool,
	buildings: Array,
	buildings_truncated: bool
) -> bool:
	if not _is_valid_view(center, radius_m):
		_fail("render_invalid_view")
		return false
	_clear_scene()
	_view_tick = tick
	_view_center = center
	_view_radius_m = radius_m
	_roads = roads
	_buildings = buildings
	_truncated = truncated
	_buildings_truncated = buildings_truncated
	_road_checksum = InterestRender.checksum(_roads)
	_building_checksum = _checksum_buildings(_buildings)
	_classify_roads()
	_classify_buildings()

	_add_environment()
	_add_ground()
	_add_grid()
	_add_interest_ring()
	_add_center_marker()
	_add_roads()
	_add_buildings()
	_add_camera()
	_has_view = true
	_refresh_hud()
	return true

func _clear_scene() -> void:
	if _container == null:
		return
	_resource_applied = 0
	_resource_missing = 0
	_resource_applied_keys.clear()
	for child in _container.get_children():
		_container.remove_child(child)
		child.free()
	_road_multimesh = null
	_building_multimesh = null
	_camera = null
	_roads.clear()
	_buildings.clear()
	_road_transforms.clear()
	_building_transforms.clear()
	_inside = 0
	_outside = 0
	_buildings_inside = 0
	_buildings_outside = 0
	_buildings_edited = 0
	_road_checksum = ""
	_building_checksum = ""
	_grid_lines = 0
	_has_view = false

func _classify_roads() -> void:
	_inside = 0
	_outside = 0
	for road in _roads:
		var midpoint := _road_midpoint(road)
		if midpoint.distance_to(_view_center) <= _view_radius_m + 0.0001:
			_inside += 1
		else:
			_outside += 1

func _classify_buildings() -> void:
	_buildings_inside = 0
	_buildings_outside = 0
	_buildings_edited = 0
	for building in _buildings:
		if int(building.get("placement_revision", 0)) > 0:
			_buildings_edited += 1
		var center: Vector2 = building.get("center", Vector2.ZERO)
		if center.distance_to(_view_center) <= _view_radius_m + 0.0001:
			_buildings_inside += 1
		else:
			_buildings_outside += 1

func _road_midpoint(road: Dictionary) -> Vector2:
	var start: Vector2 = road.get("start", Vector2.ZERO)
	var end: Vector2 = road.get("end", Vector2.ZERO)
	return (start + end) * 0.5

## One flat box per road, sized from its width and centreline length. The
## per-instance colour marks a road the server should already have filtered.
func _road_transform(road: Dictionary) -> Transform3D:
	var start: Vector2 = road.get("start", Vector2.ZERO)
	var end: Vector2 = road.get("end", Vector2.ZERO)
	var width := clampf(float(road.get("width_m", 6.0)), MIN_WIDTH_M, MAX_WIDTH_M)
	var delta := end - start
	var length := maxf(delta.length(), MIN_ROAD_LENGTH_M)
	var yaw := atan2(delta.x, delta.y)
	var midpoint := (start + end) * 0.5
	var basis := Basis(Vector3.UP, yaw) * Basis.from_scale(
		Vector3(width, ROAD_HEIGHT_M, length)
	)
	return Transform3D(basis, Vector3(midpoint.x, ROAD_Y_M, midpoint.y))

## One box per building record at its centre. `radius_m` is a render hint, so
## the footprint is shown as a diameter with a height derived from it.
func _building_transform(building: Dictionary) -> Transform3D:
	var center: Vector2 = building.get("center", Vector2.ZERO)
	var radius_m := float(building.get("radius_m", DEFAULT_BUILDING_RADIUS_M))
	var footprint := radius_m * 2.0
	var height := clampf(
		radius_m * BUILDING_HEIGHT_RATIO, MIN_BUILDING_HEIGHT_M, MAX_BUILDING_HEIGHT_M
	)
	var basis := Basis.from_scale(Vector3(footprint, height, footprint))
	return Transform3D(basis, Vector3(center.x, height * 0.5, center.y))

## Revision > 0 means the placement has accepted voxel edits, so it leaves the
## teal/violet inside/outside palette. The edited colour wins over the position
## hint: an edited building is not just an out-of-view box.
func _building_color(building: Dictionary) -> Color:
	if int(building.get("placement_revision", 0)) > 0:
		return COLOR_BUILDING_EDITED
	var center: Vector2 = building.get("center", Vector2.ZERO)
	if center.distance_to(_view_center) > _view_radius_m + 0.0001:
		return COLOR_BUILDING_OUTSIDE
	return COLOR_BUILDING_INSIDE

func _add_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.035, 0.045, 0.060)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.62, 0.72)
	env.ambient_light_energy = 0.85
	var world_env := WorldEnvironment.new()
	world_env.name = "WorldClientEnvironment"
	world_env.environment = env
	_container.add_child(world_env)

	var light := DirectionalLight3D.new()
	light.name = "WorldClientLight"
	light.rotation_degrees = Vector3(-55.0, -40.0, 0.0)
	light.light_energy = 1.15
	light.shadow_enabled = false
	_container.add_child(light)

func _add_ground() -> void:
	var plane := PlaneMesh.new()
	var extent := maxf(_view_radius_m * GROUND_MARGIN, GRID_MIN_EXTENT_M)
	plane.size = Vector2(extent * 2.0, extent * 2.0)
	var material := StandardMaterial3D.new()
	material.albedo_color = COLOR_GROUND
	material.roughness = 1.0
	plane.material = material

	var ground := MeshInstance3D.new()
	ground.name = "WorldClientGround"
	ground.mesh = plane
	ground.position = Vector3(_view_center.x, -0.06, _view_center.y)
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(ground)

## World-aligned 16 m grid plus X/Z/Y axis lines through the world origin when
## they intersect the framed extent.
func _add_grid() -> void:
	var extent := maxf(_view_radius_m * GROUND_MARGIN, GRID_MIN_EXTENT_M)
	var min_ix := floori((_view_center.x - extent) / GRID_STEP_M)
	var max_ix := ceili((_view_center.x + extent) / GRID_STEP_M)
	var min_iz := floori((_view_center.y - extent) / GRID_STEP_M)
	var max_iz := ceili((_view_center.y + extent) / GRID_STEP_M)
	var min_x := float(min_ix) * GRID_STEP_M
	var max_x := float(max_ix) * GRID_STEP_M
	var min_z := float(min_iz) * GRID_STEP_M
	var max_z := float(max_iz) * GRID_STEP_M
	var vertices: Array = []
	var colors: Array = []

	for ix in range(min_ix, max_ix + 1):
		var x := float(ix) * GRID_STEP_M
		_append_line(
			vertices,
			colors,
			Vector3(x, 0.02, min_z),
			Vector3(x, 0.02, max_z),
			COLOR_GRID
		)
	for iz in range(min_iz, max_iz + 1):
		var z := float(iz) * GRID_STEP_M
		_append_line(
			vertices,
			colors,
			Vector3(min_x, 0.02, z),
			Vector3(max_x, 0.02, z),
			COLOR_GRID
		)
	if min_z <= 0.0 and max_z >= 0.0:
		_append_line(
			vertices, colors, Vector3(0.0, 0.05, min_z), Vector3(0.0, 0.05, max_z), COLOR_AXIS_Z
		)
	if min_x <= 0.0 and max_x >= 0.0:
		_append_line(
			vertices, colors, Vector3(min_x, 0.05, 0.0), Vector3(max_x, 0.05, 0.0), COLOR_AXIS_X
		)
	if min_x <= 0.0 and max_x >= 0.0 and min_z <= 0.0 and max_z >= 0.0:
		_append_line(
			vertices, colors, Vector3(0.0, 0.0, 0.0), Vector3(0.0, 12.0, 0.0), COLOR_AXIS_Y
		)

	_grid_lines = vertices.size() / 2
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array(vertices)
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray(colors)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	mesh.surface_set_material(0, material)

	var grid := MeshInstance3D.new()
	grid.name = "WorldClientGrid"
	grid.mesh = mesh
	grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(grid)

func _append_line(
	vertices: Array, colors: Array, from: Vector3, to: Vector3, color: Color
) -> void:
	vertices.append(from)
	vertices.append(to)
	colors.append(color)
	colors.append(color)

func _add_interest_ring() -> void:
	if _view_radius_m <= 0.0:
		return
	var torus := TorusMesh.new()
	var tube := clampf(_view_radius_m * 0.012, 0.25, 1.0)
	torus.inner_radius = maxf(_view_radius_m - tube, 0.01)
	torus.outer_radius = _view_radius_m + tube
	torus.rings = RING_SEGMENTS
	torus.ring_segments = 8
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = COLOR_RING
	torus.material = material

	var ring := MeshInstance3D.new()
	ring.name = "WorldClientInterestRing"
	ring.mesh = torus
	ring.position = Vector3(_view_center.x, 0.04, _view_center.y)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(ring)

func _add_center_marker() -> void:
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = COLOR_CENTER
	box.material = material

	var marker := MeshInstance3D.new()
	marker.name = "WorldClientCenter"
	marker.mesh = box
	marker.position = Vector3(_view_center.x, 0.6, _view_center.y)
	marker.scale = Vector3(1.2, 1.2, 1.2)
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(marker)

func _add_roads() -> void:
	if _roads.is_empty():
		return
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	_apply_resource_texture(material, RESOURCE_ROAD_KEY)
	box.material = material

	_road_multimesh = MultiMesh.new()
	_road_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_road_multimesh.use_colors = true
	_road_multimesh.mesh = box
	_road_multimesh.instance_count = _roads.size()
	_road_transforms.clear()

	for index in range(_roads.size()):
		var road: Dictionary = _roads[index]
		var transform := _road_transform(road)
		_road_transforms.append(transform)
		_road_multimesh.set_instance_transform(index, transform)
		var color := (
			COLOR_OUTSIDE
			if _road_midpoint(road).distance_to(_view_center) > _view_radius_m + 0.0001
			else COLOR_INSIDE
		)
		_road_multimesh.set_instance_color(index, color)

	var node := MultiMeshInstance3D.new()
	node.name = "WorldClientRoads"
	node.multimesh = _road_multimesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(node)

func _add_buildings() -> void:
	if _buildings.is_empty():
		return
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.85
	_apply_resource_texture(material, RESOURCE_BUILDING_KEY)
	box.material = material

	_building_multimesh = MultiMesh.new()
	_building_multimesh.transform_format = MultiMesh.TRANSFORM_3D
	_building_multimesh.use_colors = true
	_building_multimesh.mesh = box
	_building_multimesh.instance_count = _buildings.size()
	_building_transforms.clear()

	for index in range(_buildings.size()):
		var building: Dictionary = _buildings[index]
		var transform := _building_transform(building)
		_building_transforms.append(transform)
		_building_multimesh.set_instance_transform(index, transform)
		_building_multimesh.set_instance_color(index, _building_color(building))

	var node := MultiMeshInstance3D.new()
	node.name = "WorldClientBuildings"
	node.multimesh = _building_multimesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(node)

## One authoritative placement box on the client ground. The server's placement
## Y (40 m placeholder ground) is not used; the box sits with its bottom at y=0.
## `_placement_transform` is the CPU-side mirror the smoke asserts.
func _render_placement() -> bool:
	if _container == null:
		_fail("placement_container_missing")
		return false
	_placement_size = Vector3(
		_placement_footprint.x, _placement_bounds.y, _placement_footprint.y
	)
	_placement_transform = Transform3D(
		Basis.from_scale(_placement_size),
		Vector3(_placement_center.x, _placement_size.y * 0.5, _placement_center.y)
	)

	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var material := StandardMaterial3D.new()
	material.albedo_color = COLOR_PLACEMENT
	material.roughness = 0.65
	box.material = material

	var node := MeshInstance3D.new()
	node.name = "WorldClientPlacement"
	node.mesh = box
	node.transform = _placement_transform
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_container.add_child(node)
	return true

func _add_camera() -> void:
	var framed_radius := maxf(_view_radius_m, 8.0)
	_camera = Camera3D.new()
	_camera.name = "WorldClientCamera"
	_camera.fov = CAMERA_FOV
	_camera.near = 0.1
	_camera.far = maxf(framed_radius * 12.0, 256.0)
	_camera.position = (
		Vector3(_view_center.x, 0.0, _view_center.y)
		+ Vector3(framed_radius * 0.85, framed_radius * 1.15, framed_radius * 0.85)
	)
	_camera.current = true
	_container.add_child(_camera)
	_camera.look_at(Vector3(_view_center.x, 0.0, _view_center.y), Vector3.UP)

func _road_count() -> int:
	return _road_multimesh.instance_count if _road_multimesh != null else 0

func _building_count() -> int:
	return _building_multimesh.instance_count if _building_multimesh != null else 0

## Decode the additive `interest_view.buildings[].placement_revision`. A missing
## key is the legacy "no accepted edits" 0. Godot's JSON parser decodes every
## number as a float, so an integral float in `0..=u32::MAX` is the wire form of
## that integer and is accepted; a negative, out-of-range, non-integral,
## non-finite, or non-numeric value is rejected with the stable code instead of
## being coerced. The float range check runs before `int()`, which would
## otherwise saturate.
func _read_placement_revision(entry: Dictionary) -> Dictionary:
	if not entry.has("placement_revision"):
		return {"ok": true, "value": 0}
	var value: Variant = entry["placement_revision"]
	if typeof(value) == TYPE_INT:
		if value < 0 or value > MAX_PLACEMENT_REVISION:
			return {"ok": false, "value": 0, "error": INTEREST_REVISION_TYPE}
		return {"ok": true, "value": int(value)}
	if typeof(value) == TYPE_FLOAT:
		var candidate := float(value)
		if (
			not is_finite(candidate)
			or candidate != floorf(candidate)
			or candidate < 0.0
			or candidate > float(MAX_PLACEMENT_REVISION)
		):
			return {"ok": false, "value": 0, "error": INTEREST_REVISION_TYPE}
		return {"ok": true, "value": int(candidate)}
	return {"ok": false, "value": 0, "error": INTEREST_REVISION_TYPE}

## Parse and bound the optional `interest_view.buildings` payload. Entries are
## `{id, center: Vector2, radius_m, placement_revision}` sorted by ascending id,
## capped at [`MAX_BUILDINGS`]; malformed entries are skipped, but a present
## revision on an otherwise valid entry must decode or the whole view fails.
func _parse_buildings(raw: Variant) -> Dictionary:
	var buildings: Array = []
	var raw_count := 0
	if typeof(raw) == TYPE_ARRAY:
		raw_count = raw.size()
		for entry in raw:
			if buildings.size() >= MAX_BUILDINGS:
				break
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			var center_raw: Variant = entry.get("center", null)
			if not InterestRender.is_world_pair(center_raw):
				continue
			var radius_m := DEFAULT_BUILDING_RADIUS_M
			var radius_raw: Variant = entry.get("radius_m", DEFAULT_BUILDING_RADIUS_M)
			if typeof(radius_raw) == TYPE_INT or typeof(radius_raw) == TYPE_FLOAT:
				var candidate := float(radius_raw)
				if is_finite(candidate) and candidate > 0.0:
					radius_m = clampf(candidate, MIN_BUILDING_RADIUS_M, MAX_BUILDING_RADIUS_M)
			var revision_info := _read_placement_revision(entry)
			if not bool(revision_info.get("ok", false)):
				return {
					"buildings": [],
					"truncated": false,
					"error": INTEREST_REVISION_TYPE,
				}
			var building_name := ""
			if entry.has("name"):
				var raw_name: Variant = entry["name"]
				if typeof(raw_name) != TYPE_STRING:
					return {
						"buildings": [],
						"truncated": false,
						"error": INTEREST_BUILDING_NAME_TYPE,
					}
				building_name = str(raw_name)
			var building_recipe := ""
			if entry.has("recipe_id"):
				var raw_recipe: Variant = entry["recipe_id"]
				if typeof(raw_recipe) != TYPE_STRING:
					return {
						"buildings": [],
						"truncated": false,
						"error": INTEREST_BUILDING_RECIPE_TYPE,
					}
				building_recipe = str(raw_recipe)
				if building_recipe.length() > RECIPE_UI_MAX_RECIPE_CHARS:
					return {
						"buildings": [],
						"truncated": false,
						"error": INTEREST_BUILDING_RECIPE_TYPE,
					}
			buildings.append(
				{
					"id": int(entry.get("id", 0)),
					"center": Vector2(float(center_raw[0]), float(center_raw[1])),
					"radius_m": radius_m,
					"placement_revision": int(revision_info.get("value", 0)),
					"name": building_name,
					"recipe_id": building_recipe,
				}
			)
	buildings.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			var a_id := int(a.get("id", 0))
			var b_id := int(b.get("id", 0))
			if a_id != b_id:
				return a_id < b_id
			var a_center: Vector2 = a.get("center", Vector2.ZERO)
			var b_center: Vector2 = b.get("center", Vector2.ZERO)
			if a_center.x != b_center.x:
				return a_center.x < b_center.x
			if a_center.y != b_center.y:
				return a_center.y < b_center.y
			return float(a.get("radius_m", 0.0)) < float(b.get("radius_m", 0.0))
	)
	return {
		"buildings": buildings,
		"truncated": raw_count > MAX_BUILDINGS,
	}

## Deterministic 16-hex checksum over the bounded building ids, centres, and
## millimetre-quantized radii. Same two-lane FNV-1a shape as the road checksum.
func _checksum_buildings(buildings: Array) -> String:
	var low := InterestRender.FNV_OFFSET_BASIS
	var high := InterestRender.FNV_OFFSET_BASIS ^ InterestRender.FNV_PRIME
	low = _mix_low(low, buildings.size())
	high = _mix_high(high, buildings.size())
	for building in buildings:
		var id := int(building.get("id", 0))
		var center: Vector2 = building.get("center", Vector2.ZERO)
		var radius_mm := int(round(float(building.get("radius_m", 0.0)) * 1000.0))
		for field in [
			(id >> 32) & 0xFFFFFFFF,
			id & 0xFFFFFFFF,
			int(center.x) & 0xFFFFFFFF,
			int(center.y) & 0xFFFFFFFF,
			radius_mm & 0xFFFFFFFF,
		]:
			low = _mix_low(low, int(field))
			high = _mix_high(high, int(field))
	return "%08x%08x" % [low & 0xFFFFFFFF, high & 0xFFFFFFFF]

func _mix_low(state: int, value: int) -> int:
	return ((state ^ (value & 0xFFFFFFFF)) * InterestRender.FNV_PRIME) & 0xFFFFFFFF

func _mix_high(state: int, value: int) -> int:
	return ((state + (value & 0xFFFFFFFF) + 1) * InterestRender.FNV_PRIME) & 0xFFFFFFFF

## Road-width mode runs on a live server's default interest-view roads; the
## width is the server's authoritative value (not a fixed render pin), so this
## checks the shared counts/render nodes without hard-coding a default width.
func _assert_road_width_main_view() -> bool:
	if _roads.size() != ROAD_PLAN.size() or _truncated:
		_fail("assert_road_width_main_roads_%d" % _roads.size())
		return false
	if _road_count() != ROAD_PLAN.size():
		_fail("assert_road_width_main_road_render_%d" % _road_count())
		return false
	if _buildings.is_empty() or _buildings_truncated:
		_fail("assert_road_width_main_buildings_%d" % _buildings.size())
		return false
	if _building_count() != _buildings.size():
		_fail("assert_road_width_main_building_render_%d" % _building_count())
		return false
	if _camera == null or _grid_lines <= 0:
		_fail("assert_road_width_main_scene_nodes")
		return false
	return _assert_hud_fields()

## Recipe mode runs against a placement-backed fixture world, so the view has
## the authoritative placement building count instead of the synthetic four.
func _assert_recipe_main_view() -> bool:
	if _roads.size() != ROAD_PLAN.size() or _truncated:
		_fail("assert_recipe_main_roads_%d" % _roads.size())
		return false
	if _road_count() != ROAD_PLAN.size():
		_fail("assert_recipe_main_road_render_%d" % _road_count())
		return false
	if _buildings.is_empty() or _buildings_truncated:
		_fail("assert_recipe_main_buildings_%d" % _buildings.size())
		return false
	if _building_count() != _buildings.size():
		_fail("assert_recipe_main_building_render_%d" % _building_count())
		return false
	if _camera == null or _grid_lines <= 0:
		_fail("assert_recipe_main_scene_nodes")
		return false
	return _assert_hud_fields()

## Move UI mode runs against a placement-backed fixture world, so the view has
## the authoritative placement building count instead of the synthetic four.
func _assert_move_ui_main_view() -> bool:
	if _roads.size() != ROAD_PLAN.size() or _truncated:
		_fail("assert_move_ui_main_roads_%d" % _roads.size())
		return false
	if _road_count() != ROAD_PLAN.size():
		_fail("assert_move_ui_main_road_render_%d" % _road_count())
		return false
	if _buildings.is_empty() or _buildings_truncated:
		_fail("assert_move_ui_main_buildings_%d" % _buildings.size())
		return false
	if _building_count() != _buildings.size():
		_fail("assert_move_ui_main_building_render_%d" % _building_count())
		return false
	if _camera == null or _grid_lines <= 0:
		_fail("assert_move_ui_main_scene_nodes")
		return false
	return _assert_hud_fields()

## Fixture-world mode runs against an authoritative placement save (for example
## `townsmith-server --move-fixture`), so the view carries placement-backed
## buildings instead of the synthetic four.
func _assert_fixture_main_view() -> bool:
	if _roads.size() != ROAD_PLAN.size() or _truncated:
		_fail("assert_fixture_main_roads_%d" % _roads.size())
		return false
	if _road_count() != ROAD_PLAN.size():
		_fail("assert_fixture_main_road_render_%d" % _road_count())
		return false
	if _buildings.is_empty() or _buildings_truncated:
		_fail("assert_fixture_main_buildings_%d" % _buildings.size())
		return false
	if _building_count() != _buildings.size():
		_fail("assert_fixture_main_building_render_%d" % _building_count())
		return false
	if _camera == null or _grid_lines <= 0:
		_fail("assert_fixture_main_scene_nodes")
		return false
	return _assert_hud_fields()

## Deterministic smoke assertions on the CPU-side data, never on GPU-side
## `MultiMesh` transforms (headless Godot returns identity there).
func _assert_main_view() -> bool:
	if _roads.size() != ROAD_PLAN.size():
		_fail("assert_main_roads_%d" % _roads.size())
		return false
	if _truncated:
		_fail("assert_main_truncated")
		return false
	if _inside != ROAD_PLAN.size() or _outside != 0:
		_fail("assert_main_road_classify_%d_%d" % [_inside, _outside])
		return false
	if _road_count() != ROAD_PLAN.size() or _road_transforms.size() != ROAD_PLAN.size():
		_fail("assert_main_road_render_%d" % _road_count())
		return false
	if int(_roads[0].get("id", -1)) != 1:
		_fail("assert_main_road_order")
		return false
	var first_road: Transform3D = _road_transforms[0]
	if not first_road.origin.is_equal_approx(Vector3(0.0, ROAD_Y_M, 0.0)):
		_fail("assert_main_road_origin")
		return false
	if not first_road.basis.get_scale().is_equal_approx(Vector3(6.0, ROAD_HEIGHT_M, 128.0)):
		_fail("assert_main_road_scale")
		return false

	if _buildings.size() != 4:
		_fail("assert_main_buildings_%d" % _buildings.size())
		return false
	if _buildings_truncated:
		_fail("assert_main_buildings_truncated")
		return false
	if _buildings_inside != 4 or _buildings_outside != 0:
		_fail("assert_main_building_classify_%d_%d" % [_buildings_inside, _buildings_outside])
		return false
	if _building_count() != 4 or _building_transforms.size() != 4:
		_fail("assert_main_building_render_%d" % _building_count())
		return false
	if int(_buildings[0].get("id", -1)) != 1 or int(_buildings[-1].get("id", -1)) != 18:
		_fail("assert_main_building_ids")
		return false
	var first_building: Transform3D = _building_transforms[0]
	if not first_building.origin.is_equal_approx(Vector3(0.0, 2.0, 0.0)):
		_fail("assert_main_building_origin")
		return false
	if not first_building.basis.get_scale().is_equal_approx(Vector3(16.0, 4.0, 16.0)):
		_fail("assert_main_building_scale")
		return false

	if _camera == null or _grid_lines <= 0:
		_fail("assert_main_scene_nodes")
		return false
	if not _assert_hud_fields():
		return false
	return true

func _assert_zero_view() -> bool:
	if not _roads.is_empty() or not _buildings.is_empty():
		_fail("assert_zero_records_%d_%d" % [_roads.size(), _buildings.size()])
		return false
	if _truncated or _buildings_truncated:
		_fail("assert_zero_truncated")
		return false
	if _road_count() != 0 or _building_count() != 0:
		_fail("assert_zero_instances_%d_%d" % [_road_count(), _building_count()])
		return false
	if _road_multimesh != null or _building_multimesh != null:
		_fail("assert_zero_multimesh")
		return false
	if not _road_transforms.is_empty() or not _building_transforms.is_empty():
		_fail("assert_zero_transforms")
		return false
	if _camera == null or _grid_lines <= 0:
		_fail("assert_zero_scene_nodes")
		return false
	if not _hud_label.text.contains("roads=0") or not _hud_label.text.contains("buildings=0"):
		_fail("assert_zero_hud")
		return false
	return true

## Smoke assertions for the authoritative placement. Every check reads the
## CPU-side mirror; the `MeshInstance3D` node is verified by identity and mirror,
## never by a GPU readback.
func _assert_moved_placement() -> bool:
	if not _has_placement:
		_fail("assert_move_placement_missing")
		return false
	if _placement_id != _move_id:
		_fail("assert_move_id")
		return false
	if not _placement_center.is_equal_approx(Vector2(_move_x, _move_z)):
		_fail("assert_move_center")
		return false
	if not _is_hex16(_placement_checksum) or not _is_hex16(_placement_world_checksum):
		_fail("assert_move_checksums")
		return false
	if not (_placement_footprint.x > 0.0 and _placement_footprint.y > 0.0):
		_fail("assert_move_footprint")
		return false
	if not (_placement_bounds.x > 0.0 and _placement_bounds.y > 0.0 and _placement_bounds.z > 0.0):
		_fail("assert_move_bounds")
		return false
	var expected_size := Vector3(
		_placement_footprint.x, _placement_bounds.y, _placement_footprint.y
	)
	if not _placement_size.is_equal_approx(expected_size):
		_fail("assert_move_size")
		return false
	var expected_origin := Vector3(
		_placement_center.x, expected_size.y * 0.5, _placement_center.y
	)
	if not _placement_transform.origin.is_equal_approx(expected_origin):
		_fail("assert_move_origin")
		return false
	if not _placement_transform.basis.get_scale().is_equal_approx(expected_size):
		_fail("assert_move_scale")
		return false
	var node := _container.get_node_or_null("WorldClientPlacement") as MeshInstance3D
	if node == null:
		_fail("assert_move_node")
		return false
	if not node.transform.is_equal_approx(_placement_transform):
		_fail("assert_move_node_transform")
		return false
	if not _assert_placement_hud():
		return false
	return true

## Verify the post-move interest view came from the server with the moved
## placement record at the result centre and the unchanged road plan.
func _assert_move_view() -> bool:
	if not _view_center.is_equal_approx(_center):
		_fail("assert_move_view_center")
		return false
	if absf(_view_radius_m - _radius_m) > 0.001:
		_fail("assert_move_view_radius")
		return false
	if _roads.size() != ROAD_PLAN.size():
		_fail("assert_move_view_roads_%d" % _roads.size())
		return false
	if _building_count() != _buildings.size():
		_fail("assert_move_view_render_%d" % _building_count())
		return false
	var found := false
	for building in _buildings:
		if int(building.get("id", -1)) != _placement_id:
			continue
		var center: Vector2 = building.get("center", Vector2.ZERO)
		if not center.is_equal_approx(_placement_center):
			_fail("assert_move_view_building_center")
			return false
		found = true
	if not found and _placement_center.distance_to(_view_center) <= _view_radius_m + 0.0001:
		_fail("assert_move_view_building_missing")
		return false
	if not _assert_hud_fields():
		return false
	return true

func _assert_placement() -> bool:
	if not _has_placement:
		_fail("assert_placement_missing")
		return false
	if _placement_id < 1:
		_fail("assert_placement_id")
		return false
	if _placement_hash != _place_hash:
		_fail("assert_placement_hash")
		return false
	if not _is_hex16(_placement_checksum) or not _is_hex16(_placement_world_checksum):
		_fail("assert_placement_checksums")
		return false
	if not _placement_center.is_equal_approx(Vector2(_place_x, _place_z)):
		_fail("assert_placement_center")
		return false
	if not (_placement_footprint.x > 0.0 and _placement_footprint.y > 0.0):
		_fail("assert_placement_footprint")
		return false
	if not (_placement_bounds.x > 0.0 and _placement_bounds.y > 0.0 and _placement_bounds.z > 0.0):
		_fail("assert_placement_bounds")
		return false
	var expected_size := Vector3(
		_placement_footprint.x, _placement_bounds.y, _placement_footprint.y
	)
	if not _placement_size.is_equal_approx(expected_size):
		_fail("assert_placement_size")
		return false
	var expected_origin := Vector3(
		_placement_center.x, expected_size.y * 0.5, _placement_center.y
	)
	if not _placement_transform.origin.is_equal_approx(expected_origin):
		_fail("assert_placement_origin")
		return false
	if not _placement_transform.basis.get_scale().is_equal_approx(expected_size):
		_fail("assert_placement_scale")
		return false
	var node := _container.get_node_or_null("WorldClientPlacement") as MeshInstance3D
	if node == null:
		_fail("assert_placement_node")
		return false
	if not node.transform.is_equal_approx(_placement_transform):
		_fail("assert_placement_node_transform")
		return false
	if not _assert_placement_hud():
		return false
	return true

func _assert_placement_hud() -> bool:
	if _hud_label == null:
		_fail("assert_placement_hud_missing")
		return false
	for field in [
		"placement_id=%d" % _placement_id,
		"placement_checksum=%s" % _placement_checksum,
		"world_checksum=%s" % _placement_world_checksum,
	]:
		if not _hud_label.text.contains(field):
			_fail("assert_placement_hud_%s" % field)
			return false
	return true

func _assert_hud_fields() -> bool:
	if _hud_label == null:
		_fail("assert_hud_missing")
		return false
	var text := _hud_label.text
	for field in [
		"tick=%d" % _last_tick,
		"population=%d" % _last_population,
		"balance=%d" % _last_balance,
		"state=%s" % _pause_text(),
		"roads=%d" % _roads.size(),
		"buildings=%d" % _buildings.size(),
		"truncated=%s" % str(_truncated),
		"buildings_truncated=%s" % str(_buildings_truncated),
		"checksum=%s" % _last_checksum,
	]:
		if not text.contains(field):
			_fail("assert_hud_field_%s" % field)
			return false
	return true

func _marker_text(prefix: String, zero: bool) -> String:
	var rendered_roads := _road_count()
	var rendered_buildings := _building_count()
	if zero:
		return (
			"%s status=ok tick=%d population=%d balance=%d roads=%d buildings=%d"
			+ " truncated=%s buildings_truncated=%s checksum=%s"
			+ " rendered_roads=%d rendered_buildings=%d"
			+ " center=%.1f,%.1f radius=%.1f"
		) % [
			prefix,
			_last_tick,
			_last_population,
			_last_balance,
			_roads.size(),
			_buildings.size(),
			str(_truncated),
			str(_buildings_truncated),
			_last_checksum,
			rendered_roads,
			rendered_buildings,
			_view_center.x,
			_view_center.y,
			_view_radius_m,
		]
	return (
		"%s status=ok tick=%d population=%d balance=%d roads=%d buildings=%d"
		+ " truncated=%s buildings_truncated=%s checksum=%s"
		+ " road_checksum=%s building_checksum=%s"
		+ " rendered_roads=%d rendered_buildings=%d center=%.1f,%.1f radius=%.1f"
		+ " session=%s"
	) % [
		prefix,
		_last_tick,
		_last_population,
		_last_balance,
		_roads.size(),
		_buildings.size(),
		str(_truncated),
		str(_buildings_truncated),
		_last_checksum,
		_road_checksum,
		_building_checksum,
		rendered_roads,
		rendered_buildings,
		_view_center.x,
		_view_center.y,
		_view_radius_m,
		_session_id,
	]

## One TLS transport line, printed once after the main view. It pins the
## completed pinned-CA handshake and the same bounded counts the plain path
## already asserts; the plain path never prints it.
func _print_tls_marker() -> bool:
	if _tls == null or not _tls_ready or _tls.get_status() != StreamPeerTLS.STATUS_CONNECTED:
		_fail("tls_not_ready")
		return false
	print(
		(
			"MP_WORLD_TLS status=ok handshake=ok roads=%d buildings=%d"
			+ " truncated=%s server_name=%s"
		)
		% [_roads.size(), _buildings.size(), "true" if _truncated else "false", _server_name]
	)
	return true

func _placement_marker_text() -> String:
	return (
		"MP_PLACEMENT status=ok id=%d hash=%s placement_checksum=%s"
		+ " world_checksum=%s center=%.1f,%.1f footprint=%.1f,%.1f tick=%d"
	) % [
		_placement_id,
		_placement_hash,
		_placement_checksum,
		_placement_world_checksum,
		_placement_center.x,
		_placement_center.y,
		_placement_footprint.x,
		_placement_footprint.y,
		_last_tick,
	]

func _move_marker_text() -> String:
	return (
		"MP_WORLD_MOVE status=ok id=%d x=%.1f z=%.1f rotation=%d"
		+ " moved=1 readonly=0 prediction=0 charge=0 code=none"
		+ " placement_checksum=%s world_checksum=%s tick=%d buildings=%d rendered=%d"
	) % [
		_placement_id,
		_placement_center.x,
		_placement_center.y,
		_move_result_rotation,
		_placement_checksum,
		_placement_world_checksum,
		_last_tick,
		_buildings.size(),
		_building_count(),
	]

func _move_refused_marker_text(code: String) -> String:
	return (
		"MP_WORLD_MOVE status=refused id=%d x=%.1f z=%.1f rotation=%d"
		+ " moved=0 readonly=1 prediction=0 code=%s tick=%d"
	) % [
		_move_id,
		_move_x,
		_move_z,
		_move_rotation,
		code,
		_last_tick,
	]

## Active layout direction ("ltr"/"rtl") for the placement HUD presentation.
func ui_direction() -> String:
	if _i18n == null:
		return UiDirection.LTR
	return UiDirection.normalize(_i18n.direction())


## Switch the direction/locale context. Developer strings stay English; loaded
## packs supply direction (docs/16 §11c), and an attached time-vote panel follows
## the same locale code without touching the wire protocol or world state.
func set_locale(code: String) -> String:
	if _i18n == null:
		_i18n = WorldI18n.new("en")
	var resolved: String = _i18n.set_locale(code)
	if _time_vote_panel != null and is_instance_valid(_time_vote_panel) \
			and _time_vote_panel.has_method("set_locale"):
		_time_vote_panel.set_locale(resolved)
	if _recipe_panel != null and is_instance_valid(_recipe_panel) \
			and _recipe_panel.has_method("set_locale"):
		_recipe_panel.set_locale(resolved)
	if _road_width_panel != null and is_instance_valid(_road_width_panel) \
			and _road_width_panel.has_method("set_locale"):
		_road_width_panel.set_locale(resolved)
	if _move_ui_panel != null and is_instance_valid(_move_ui_panel) \
			and _move_ui_panel.has_method("set_locale"):
		_move_ui_panel.set_locale(resolved)
	_apply_ui_direction()
	return resolved


## Mirror/unmirror the placement HUD root/panel for `direction`. The panel moves
## top-left -> top-right, the chat badge mirrors to the opposite corner, and all
## coordinates/hashes/player ids stay verbatim in LTR-readable text.
func apply_direction(direction: String) -> void:
	var normalized := UiDirection.normalize(direction)
	UiDirection.apply_root(_hud_root, normalized)
	UiDirection.apply_root(_hud_panel, normalized)
	if _hud_label != null:
		UiDirection.apply_ltr_value(_hud_label)
	var rtl := UiDirection.is_rtl(normalized)
	if _chat_unread_label != null:
		UiDirection.apply_ltr_value(_chat_unread_label)
		UiDirection.set_anchors_mirrored(_chat_unread_label, rtl)
	if _time_vote_panel != null and is_instance_valid(_time_vote_panel) \
			and _time_vote_panel.has_method("apply_direction"):
		_time_vote_panel.apply_direction(normalized)
	if _recipe_panel != null and is_instance_valid(_recipe_panel) \
			and _recipe_panel.has_method("apply_direction"):
		_recipe_panel.apply_direction(normalized)
	if _road_width_panel != null and is_instance_valid(_road_width_panel) \
			and _road_width_panel.has_method("apply_direction"):
		_road_width_panel.apply_direction(normalized)
	if _move_ui_panel != null and is_instance_valid(_move_ui_panel) \
			and _move_ui_panel.has_method("apply_direction"):
		_move_ui_panel.apply_direction(normalized)


func _apply_ui_direction() -> void:
	apply_direction(ui_direction())


func _on_locale_changed(_resolved: String) -> void:
	_apply_ui_direction()


func _build_hud() -> void:
	_hud_layer = CanvasLayer.new()
	_hud_layer.name = "WorldClientHud"
	add_child(_hud_layer)
	_hud_root = Control.new()
	_hud_root.name = "WorldClientHudRoot"
	_hud_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_hud_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud_root.focus_mode = Control.FOCUS_NONE
	_hud_layer.add_child(_hud_root)

	var panel := PanelContainer.new()
	_hud_panel = panel
	panel.position = Vector2(12.0, 12.0)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.04, 0.78)
	style.border_color = Color(0.25, 0.32, 0.40)
	style.set_border_width_all(1)
	style.set_content_margin_all(10.0)
	panel.add_theme_stylebox_override("panel", style)
	_hud_root.add_child(panel)

	_hud_label = Label.new()
	_hud_label.add_theme_color_override("font_color", Color(0.86, 0.90, 0.95))
	_hud_label.add_theme_font_size_override("font_size", 14)
	panel.add_child(_hud_label)

	# Unread chat badge. Separate from the status block above (and from the
	# placement/interest lines) so the markers and HUD text stay comparable.
	# Hidden at zero; this client is debug-only, so the label is English.
	_chat_unread_label = Label.new()
	_chat_unread_label.name = "WorldClientChatUnread"
	_chat_unread_label.visible = false
	_chat_unread_label.anchor_left = 1.0
	_chat_unread_label.anchor_right = 1.0
	_chat_unread_label.offset_left = -212.0
	_chat_unread_label.offset_right = -12.0
	_chat_unread_label.offset_top = 12.0
	_chat_unread_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_chat_unread_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.45))
	_chat_unread_label.add_theme_font_size_override("font_size", 16)
	_hud_root.add_child(_chat_unread_label)

	_build_a11y_proxies()
	_refresh_chat_unread_hud()
	_refresh_hud()

## Transparent, non-focusable Labels that carry the screen-reader semantics for
## each persistent HUD field. They are direct CanvasLayer children (so they do
## not participate in the panel's layout), fully transparent, and never receive
## input: the visible block above keeps its exact text and size.
func _build_a11y_proxies() -> void:
	_a11y_status = _make_a11y_proxy("WorldClientA11yStatus")
	_a11y_session = _make_a11y_proxy("WorldClientA11ySession")
	_a11y_tick = _make_a11y_proxy("WorldClientA11yTick")
	_a11y_state = _make_a11y_proxy("WorldClientA11yState")
	_a11y_interest = _make_a11y_proxy("WorldClientA11yInterest")
	_a11y_counts = _make_a11y_proxy("WorldClientA11yCounts")
	_a11y_rendered = _make_a11y_proxy("WorldClientA11yRendered")
	_a11y_checksum = _make_a11y_proxy("WorldClientA11yChecksum")
	_a11y_render_checksums = _make_a11y_proxy("WorldClientA11yRenderChecksums")
	_a11y_placement = _make_a11y_proxy("WorldClientA11yPlacement")
	_a11y_lock_badge = _make_a11y_proxy("WorldClientA11yLockBadge")
	_a11y_lock_list = _make_a11y_proxy("WorldClientA11yLockList")
	_a11y_lock_error = _make_a11y_proxy("WorldClientA11yLockError")

func _make_a11y_proxy(node_name: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.visible = true
	label.modulate = Color(1.0, 1.0, 1.0, 0.0)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.focus_mode = Control.FOCUS_NONE
	label.position = Vector2.ZERO
	label.size = Vector2(1.0, 1.0)
	_hud_root.add_child(label)
	return label

func _refresh_hud() -> void:
	if _hud_label == null:
		return
	var tick_text := str(_last_tick) if _last_tick >= 0 else "-"
	var population_text := str(_last_population) if _last_population >= 0 else "-"
	var balance_text := str(_last_balance) if _last_tick >= 0 else "-"
	var state_text := _pause_text() if _last_tick >= 0 else "-"
	var roads_text := str(_roads.size()) if _has_view else "-"
	var buildings_text := str(_buildings.size()) if _has_view else "-"
	var edited_text := str(_buildings_edited) if _has_view else "-"
	var deltas_text := str(_placement_delta_total) if _has_view else "-"
	var edit_rev_text := str(_placement_edit_revision_max) if _has_view else "-"
	var truncated_text := str(_truncated) if _has_view else "-"
	var buildings_truncated_text := str(_buildings_truncated) if _has_view else "-"
	var checksum_text := _last_checksum if not _last_checksum.is_empty() else "-"
	var text := (
		"3D multiplayer world client (debug)\n"
		+ "status: %s\n"
		+ "session: %s\n"
		+ "tick=%s population=%s balance=%s state=%s\n"
		+ "interest: center=(%.1f, %.1f) radius=%.1f m\n"
		+ "roads=%s buildings=%s edited=%s deltas=%s edit_rev=%s truncated=%s buildings_truncated=%s\n"
		+ "rendered: roads=%d buildings=%d grid_lines=%d camera=%s\n"
		+ "checksum=%s\n"
		+ "road_checksum=%s building_checksum=%s"
	) % [
		_status_text,
		_session_id if not _session_id.is_empty() else "-",
		tick_text,
		population_text,
		balance_text,
		state_text,
		_view_center.x,
		_view_center.y,
		_view_radius_m,
		roads_text,
		buildings_text,
		edited_text,
		deltas_text,
		edit_rev_text,
		truncated_text,
		buildings_truncated_text,
		_road_count(),
		_building_count(),
		_grid_lines,
		"ok" if _camera != null else "-",
		checksum_text,
		_road_checksum if not _road_checksum.is_empty() else "-",
		_building_checksum if not _building_checksum.is_empty() else "-",
	]
	if _has_placement:
		text += (
			"\nplacement_id=%d hash=%s placement_checksum=%s world_checksum=%s"
			% [
				_placement_id,
				_placement_hash,
				_placement_checksum,
				_placement_world_checksum,
			]
		)
	if _place_ui:
		text += (
			(
				"\nplacement_ui: entries=%d selected=%d center=(%.1f, %.1f)"
				+ " rotation=%d accepted=%d rejected=%d error=%s"
			)
			% [
				_ui_entries.size(),
				_ui_selected,
				_ui_center.x,
				_ui_center.y,
				_ui_rotation,
				_ui_accepted,
				_ui_rejected,
				_ui_last_error if not _ui_last_error.is_empty() else "-",
			]
		)
		var lock_suffix := _ui_lock_suffix(_ui_selected_hash())
		if not lock_suffix.is_empty():
			text += " lock=%s" % lock_suffix
		for lock_line in _ui_locks_hud_lines():
			text += "\n" + lock_line
	_hud_label.text = text
	_refresh_accessibility()

func _set_status(text: String) -> void:
	_status_text = text
	_refresh_hud()

func _is_valid_view(center: Vector2, radius_m: float) -> bool:
	if not is_finite(center.x) or not is_finite(center.y):
		return false
	return is_finite(radius_m) and radius_m >= 0.0 and radius_m <= MAX_RADIUS_M

func _is_pair_close(value: Variant, expected: Vector2, epsilon: float) -> bool:
	if typeof(value) != TYPE_ARRAY or value.size() != 2:
		return false
	if typeof(value[0]) != TYPE_INT and typeof(value[0]) != TYPE_FLOAT:
		return false
	if typeof(value[1]) != TYPE_INT and typeof(value[1]) != TYPE_FLOAT:
		return false
	return (
		absf(float(value[0]) - expected.x) <= epsilon
		and absf(float(value[1]) - expected.y) <= epsilon
	)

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

## Return a finite numeric array of exactly `size` entries, or `[]` when the
## payload is missing, the wrong length, or carries a non-numeric/non-finite
## entry. Placement geometry is validated before it reaches the renderer.
func _finite_array(value: Variant, size: int) -> Array:
	if typeof(value) != TYPE_ARRAY or value.size() != size:
		return []
	for item in value:
		if typeof(item) != TYPE_INT and typeof(item) != TYPE_FLOAT:
			return []
		if not is_finite(float(item)):
			return []
	return value

## Canonicalize `--place-hash`: accept `blake3:` + 64 lowercase hex or bare 64
## lowercase hex. Anything else returns an empty string.
func _canonical_place_hash(value: String) -> String:
	if value.is_empty():
		return ""
	var hex := value
	if hex.begins_with(BLUEPRINT_HASH_PREFIX):
		hex = hex.substr(BLUEPRINT_HASH_PREFIX.length())
	if hex.length() != 64:
		return ""
	for index in range(hex.length()):
		var character := hex[index]
		if not (
			(character >= "0" and character <= "9")
			or (character >= "a" and character <= "f")
		):
			return ""
	return BLUEPRINT_HASH_PREFIX + hex

func _phase_name() -> String:
	match _phase:
		Phase.CONNECTING:
			return "connecting"
		Phase.HELLO_SENT:
			return "hello_sent"
		Phase.CONTENT_DEFINITION_WAIT:
			return "content_definition_wait"
		Phase.ROAD_SENT:
			return "road_sent"
		Phase.INTEREST_SENT:
			return "interest_sent"
		Phase.INTEREST_VIEW_WAIT:
			return "interest_view_wait"
		Phase.ZERO_INTEREST_SENT:
			return "zero_interest_sent"
		Phase.ZERO_VIEW_WAIT:
			return "zero_view_wait"
		Phase.UI_SNAPSHOT_SENT:
			return "ui_snapshot_sent"
		Phase.UI_VIEW_WAIT:
			return "ui_view_wait"
		Phase.UI_PLACE_WAIT:
			return "ui_place_wait"
		Phase.UI_MOVE_WAIT:
			return "ui_move_wait"
		Phase.UI_LOCK_WAIT:
			return "ui_lock_wait"
		Phase.UI_UNLOCK_WAIT:
			return "ui_unlock_wait"
		Phase.UI_LOCKS_WAIT:
			return "ui_locks_wait"
		Phase.UI_ACTIVE:
			return "ui_active"
		Phase.RECIPE_ACTIVE:
			return "recipe_active"
		Phase.RECIPE_WAIT:
			return "recipe_wait"
		Phase.RECIPE_SNAPSHOT_SENT:
			return "recipe_snapshot_sent"
		Phase.RECIPE_VIEW_WAIT:
			return "recipe_view_wait"
		Phase.ROAD_WIDTH_ACTIVE:
			return "road_width_active"
		Phase.ROAD_WIDTH_WAIT:
			return "road_width_wait"
		Phase.ROAD_WIDTH_SNAPSHOT_SENT:
			return "road_width_snapshot_sent"
		Phase.ROAD_WIDTH_VIEW_WAIT:
			return "road_width_view_wait"
		Phase.MOVE_UI_ACTIVE:
			return "move_ui_active"
		Phase.MOVE_UI_WAIT:
			return "move_ui_wait"
		Phase.MOVE_UI_SNAPSHOT_SENT:
			return "move_ui_snapshot_sent"
		Phase.MOVE_UI_VIEW_WAIT:
			return "move_ui_view_wait"
		Phase.PLACE_SENT:
			return "place_sent"
		Phase.MOVE_SENT:
			return "move_sent"
		Phase.MOVE_SNAPSHOT_SENT:
			return "move_snapshot_sent"
		Phase.MOVE_VIEW_WAIT:
			return "move_view_wait"
		Phase.CHAT_ACTIVE:
			return "chat_active"
		Phase.CHAT_LISTEN:
			return "chat_listen"
		Phase.CHAT_RECONNECT_WAIT_SENT:
			return "chat_reconnect_wait_sent"
		Phase.CHAT_RECONNECT_WAIT_DISCONNECT:
			return "chat_reconnect_wait_disconnect"
		Phase.CHAT_RECONNECT_CONNECTING:
			return "chat_reconnect_connecting"
		Phase.CHAT_RESUME_WELCOME_WAIT:
			return "chat_resume_welcome_wait"
		Phase.CHAT_RESUME_SNAPSHOT_WAIT:
			return "chat_resume_snapshot_wait"
		Phase.CHAT_RECONNECT_CATCHUP_WAIT:
			return "chat_reconnect_catchup_wait"
		Phase.SETTLEMENT_FOUND_WAIT:
			return "settlement_found_wait"
		Phase.SETTLEMENT_LIST_WAIT:
			return "settlement_list_wait"
		Phase.SETTLEMENT_AT_WAIT:
			return "settlement_at_wait"
		Phase.SETTLEMENT_UPDATE_WAIT:
			return "settlement_update_wait"
		Phase.TIME_VOTE_WAIT_FILE:
			return "time_vote_wait_file"
		Phase.TIME_VOTE_REPLY_WAIT:
			return "time_vote_reply_wait"
		Phase.TIME_VOTE_SNAPSHOT_SENT:
			return "time_vote_snapshot_sent"
		Phase.TIME_VOTE_VIEW_WAIT:
			return "time_vote_view_wait"
		Phase.DISCONNECT_SENT:
			return "disconnect_sent"
		_:
			return "unknown"

func _arm_deadline(duration_ms: int) -> void:
	_deadline_ms = Time.get_ticks_msec() + duration_ms

func _arg(args: PackedStringArray, name: String, fallback: String) -> String:
	var index := args.find(name)
	if index >= 0 and index + 1 < args.size():
		return args[index + 1]
	return fallback

func _float_arg(args: PackedStringArray, name: String, fallback: float) -> float:
	var text := _arg(args, name, "")
	if text.is_empty() or not text.is_valid_float():
		return fallback
	var value := text.to_float()
	return value if is_finite(value) else fallback

func _int_arg(args: PackedStringArray, name: String, fallback: int) -> int:
	var text := _arg(args, name, "")
	if text.is_empty() or not text.is_valid_int():
		return fallback
	return text.to_int()

func _positive_int(value: String, fallback: int) -> int:
	if not value.is_valid_int():
		return fallback
	var number := value.to_int()
	return number if number > 0 else fallback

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
