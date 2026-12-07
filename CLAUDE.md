# Rust Volleyball

Online 2-player volleyball game in the style of Blobby Volley. A **Rust server is authoritative**: it runs the 2D physics, scoring and matchmaking. A **Godot 4.5 client** sends key presses and renders the state it receives in 3D. Clients never simulate gameplay themselves.

## Working agreements

- Keep changes focused. Godot already creates noisy diffs, so don't touch `.tscn`/`.import`/`project.godot` unless the task needs it.

## Repository layout

```
rust_volleyball/              repo root
├── CLAUDE.md
├── .gitattributes            Git LFS rules (binary assets)
├── monitoring/               Prometheus config + Grafana dashboard JSON; see monitoring/README.md
├── rust_volleyball/          Rust crate: game server + debug tools
│   └── src/
│       ├── lib.rs            GameState: rapier2d world, rules, scoring, input handling
│       ├── server_logic.rs   Logic thread: lobby/matchmaking, boards, game-state fan-out
│       ├── udp_server.rs     UDP receive loop, UDP sender, packet parsing/serialization (+ unit test)
│       ├── tcp_server.rs     Tokio TCP: player IDs, pings/timeouts, 100 Hz logic tick
│       ├── ws_server.rs      Tokio WebSocket: TCP+UDP replacement for web (browser) clients
│       └── bin/
│           ├── starter.rs       Server entry point (TODO list at the top of the file)
│           ├── debug_render.rs  Local game without networking, macroquad renderer
│           └── debug_client.rs  macroquad network client, for testing the server without Godot
└── game/volleyball/          Godot 4.5 project (open project.godot here)
    ├── volleyball_scene.tscn + volleyball_scene.gd   MAIN scene + current network client
    ├── volleyball_scene_debug.tscn                   Debug copy of the main scene
    ├── main_scene.tscn + main_scene.gd               OLD UDP-only client (legacy, hardcoded IP)
    ├── character_scene.tscn, character.gd, character.glb   Player character (random eye-blink animation)
    ├── bird_scene.tscn, bird.glb, path_follow_3d.gd  Decorative bird flying along a Path3D
    ├── characters.gd        Shared character pool (character5..11.glb) + helpers (hide "debug*" parts, find arms)
    ├── player_spawner.gd    Creates both player nodes in code + a random character each (blink.gd, eye_blink.gd, arm_rig.gd physics arms built in code)
    ├── fan_spawner.gd + fan.gd   Spectators on fan_spawn* markers: blink, random jumps, Mexican wave after points
    ├── wind.gd              Tree sway (tree_*)
    ├── screen_transition.gd Iris (closing black circle) on the local player; hides the snap when a game restarts after the countdown
    ├── touch_controls.gd + ui/touch/*.png             On-screen touch buttons (placeholder images), added from volleyball_scene.gd
    ├── arm_rig.gd           Physics arms (Generic6DOF joints) following a player; rig built by player_spawner.gd
    ├── joint_root_1.gd, arm_1.gd, arm_2.gd, parent_character_1.gd    OLD player-1 arm scripts, no longer used by the main scene
    └── *.hdr / *.exr         Sky HDRIs
```

## Commands

Run from `rust_volleyball/` (the crate dir, not the repo root):

```bash
cargo run --bin starter         # game server, logs at debug level by default (RUST_LOG to override)
cargo run --bin debug_render    # offline game: P1 arrows (Up = jump), P2 A/D/W; Space = debug push on the ball; R resets; Esc quits
cargo run --bin debug_client    # network test client against 127.0.0.1
cargo test                      # only test: udp_server::test::test_parse_packet
cargo build --release
```

- Toolchain: edition 2024. The code uses let-chains (`if let … && …`), so it needs a recent stable Rust (it builds on 1.92).
- `Cargo.lock` is committed (the crate ships a binary, so builds stay reproducible).
- The build currently gives ~20 warnings (unused variables/imports). These aren't regressions.

Godot: open `game/volleyball/project.godot` in Godot 4.5 and press F5 (main scene = `volleyball_scene.tscn`). Start the server first. Export presets: Windows and macOS, with output **outside the repo** in `../../../../rust_volleyball_exe/`.

## Architecture (server)

`starter.rs` spawns 5 threads, which communicate over `std::sync::mpsc` channels:

1. **UDP receiver** (`udp_server::start`) parses 32-byte packets and forwards `LogicMessage::PlayerMsg` to the logic thread.
2. **UDP sender** (`udp_server::start_sender`) keeps `player_id → ReplyTo` and sends board assignments and state packets. `ReplyTo` is either a UDP `SocketAddr` or a WebSocket connection's outgoing channel.
3. **TCP server** (`tcp_server`, Tokio current-thread runtime) gives each connection a random `u64` player ID and tracks pings (disconnect after 30 s without one). It also emits `LogicMessage::CalculateBoard` at **100 Hz**.
4. **WebSocket server** (`ws_server`, own Tokio runtime) does the TCP and UDP jobs over one connection for web clients.
5. **Logic** (`server_logic::start`) holds the single-slot lobby and `boards: HashMap<board_id, (p1, p2, GameState)>`. The board is created when the first player joins (p2 = 0 until the opponent arrives). The second player's join calls `GameState::restart_game()`, which replaces the state with `GameState::new()` after `RESTART_AFTER` frames. On each tick it steps every board and sends the state to its players (skipping id 0).

`GameState::step()` runs a fixed **60 Hz** physics step (`TIME_STEP`), with as many steps as wall-clock time allows. It returns `true` if it stepped, and the state is broadcast only then.

### Game rules (`lib.rs`)
- 2D world: court from x=0 to x=8, net at x=4 (height 2), ground at y=0. Player 1 starts at x=6, player 2 at x=2.
- Players are balls (r=0.5) and the ball has r=0.25. An invisible middle wall in collision `GROUP_2` blocks players but not the ball (`GROUP_1`).
- The ball has no gravity until a player touches it or `GRAVITY_AFTER` (180 frames) passes.
- Any ground contact ends the point: the player on whose side the ball lands loses it (no bounce allowed, regardless of who touched last; `ball_touch` is tracked but no longer used for scoring). The first player to `POINT_LIMIT` = 10 wins. The point resets after `POINT_RESET` = 180 frames.
- Movement: left/right inputs are held flags (`player_input`) turned into forces in `control_player`, capped at `MAX_SPEED`. Jump is an impulse, only applied when touching the ground.

## Network protocol

The protocol is custom binary and **little-endian**. The client and server must match byte for byte, so whenever you change one side, change the other too (`udp_server.rs` ↔ `volleyball_scene.gd`, and `debug_client.rs`).

Ports: **TCP 12541**, **UDP 12542** and **WebSocket 12543**, server binds `0.0.0.0`. Client host is `TCP_HOST`/`UDP_HOST`/`WS_URL` at the top of `volleyball_scene.gd`. They currently point at the Azure server (see Deployment), with the `127.0.0.1` variants commented out for local testing.

**WebSocket transport** (web clients; browsers have no raw TCP/UDP): every packet below is sent unchanged as one binary WebSocket message, in both directions, over a single connection. The client uses it automatically in the Web export (`OS.has_feature("web")`), or on desktop with `godot --path game/volleyball -- --websocket`. A page served over HTTPS can only use `wss://`. The server itself only speaks plain `ws://`; in production, Caddy provides TLS in front of it (see Deployment).

**Client → server** (32 bytes, over TCP or UDP): `magic ":):P:D" [58,41,58,80,58,68]` (6) + opcode (2) + player_id u64 (8) + board_id u64 (8) + padding (8)

The player ID request also carries the **client OS** in byte 24 (the first padding byte), only for the server's `volleyball_connections_total{transport, os}` metric: 0 = not reported (older clients), 1 = Windows, 2 = macOS, 3 = Linux/BSD, 4 = Android, 5 = iOS, 6 = other, 7 = web. Unknown codes map to `other` on the server. The web build always reports 7, not the OS its browser runs on. Keep `ClientOs` (`udp_server.rs`), `_client_os_code()` (`volleyball_scene.gd`) and `debug_client.rs` in sync.

| Opcode | Meaning | Channel |
|---|---|---|
| `13,22` | Player ID request | TCP |
| `96,22` | Ping (client sends every 20 s) | TCP |
| `11,13` | Game request (join lobby) | UDP |
| `17,23` / `25,99` | Left pressed / released | UDP |
| `37,31` / `67,58` | Right pressed / released | UDP |
| `97,33` | Jump | UDP |

**Server → client:**
- TCP, 8 bytes: player ID u64 (response to the ID request). Later, another 8 bytes: opponent ID, sent when a match starts.
- UDP, 32 bytes, board assignment: `[12,64,13,56]` + player_id u64 + board_id u64.
- UDP, 64 bytes, game state: ball_radius f32, ball x/y f32, player_radius f32, p1 x/y f32, p2 x/y f32, score1 u32, score2 u32, game_over u8 (byte 40), time_to_start u32 (bytes 41..45). `time_to_start` is `PRE_GAME_MAGIC_NUMBER` = 1013 while waiting for an opponent, then the seconds left in the pre-game countdown (`RESTART_AFTER` frames), then 0 during play. The client shows it on the score board instead of the score.

Flow: TCP connect → ID request → receive ID → UDP game request → board assignment (immediately; the first player gets a board on their own and receives state with `time_to_start` = 1013 while waiting) → 2nd player joins: countdown, then a fresh game → send inputs and receive state over UDP. Keep pinging over TCP.

## Godot client notes

- The client maps server 2D to Godot 3D like this: **server x → Godot z**, server y → Godot y (`_update_node_positions`).
- Left/right are **deliberately swapped** in `_handle_input` (`ui_left` sends RIGHT opcodes) to make up for the camera orientation. Don't "fix" this without also changing the camera or mapping.
- Touch controls (`touch_controls.gd`) are `TouchScreenButton`s that press the same `ui_left`/`ui_right`/`ui_up` actions as the keyboard, so `_handle_input` (and its left/right swap) handles both. They show only on touchscreen devices; test on desktop with `godot --path game/volleyball -- --touch` (forces them visible, mouse acts as a finger).
- `volleyball_scene.gd` exports `ball` (assigned in the scene). The player nodes `parent_character_1`/`parent_character_2` are created in `_ready` by `player_spawner.gd` (start positions there, not in the `.blend`); the characters, arms and joints are their children and follow them.
- The Godot editor rewrites `.tscn`, `.import` and `project.godot` on ordinary UI clicks. Expect noise in `git status`.

## Assets & Git LFS

- LFS tracks `*.blend *.glb *.gltf *.fbx *.hdr *.exr *.png *.jpg *.jpeg *.wav *.ogg *.mp3` (root `.gitattributes`). Run `git lfs install` once per clone.
- `*.blend[0-9]*` (Blender auto-backups) are gitignored.
- **Agreed direction:** Godot uses **only `.glb`** files. `.blend` sources stay in git (LFS) for backup but move to `assets_src/` at the repo root, outside the Godot project, so Godot never imports them.
- **Open TODO:** `volleyball_scene.tscn` and `volleyball_scene_debug.tscn` still instance `res://volleyball_scene.blend` directly (Godot's Blender importer). To finish the migration: export `volleyball_scene.glb` from Blender, update both scenes to use it (new UID; check that node paths still match), then move the `.blend` to `assets_src/`.
- Old full-size binary versions are still in git history from before LFS. Rewriting history with `git lfs migrate` was deliberately left for later.

## Deployment (Azure VM)

Server: VM `new-rust-volleyball-vm` (Ubuntu 24.04, region Poland Central), public IP `20.157.206.105`, DNS name `rustvolleyball.polandcentral.cloudapp.azure.com`. The DNS name is a free Azure "DNS name label", set on the VM's Public IP resource → Configuration, and it follows the IP if that ever changes. Web client: GitHub Pages (`https://jakubbraz.github.io/rust_volleyball/`).

**Firewall:** the VM's network security group `new-rust-volleyball-vm-nsg` must allow inbound:

| Port | Protocol | Used by |
|---|---|---|
| 22 | TCP | SSH |
| 12541 | TCP | desktop client (player ID, pings) |
| 12542 | UDP | desktop client (inputs, game state) |
| 80, 443 | TCP | Caddy: `wss://` for the web client, and Let's Encrypt validation |
| 12543 | TCP | optional: direct `ws://` without TLS, for testing only |

**Running the game server:** it is not a service, so start it by hand after every reboot or update. Run it from the crate dir:
```bash
git pull && cargo build --release && ./target/release/starter
```

**Caddy (TLS for `wss://`):** browsers block plain `ws://` from an HTTPS page (mixed content), and the game server has no TLS. Caddy (`apt install caddy`) runs as a systemd service, starts on boot and terminates TLS on port 443. It gets and renews a Let's Encrypt certificate for the DNS name automatically, then forwards the WebSocket to the game server. `/etc/caddy/Caddyfile` (edit with `sudo`):
```
{
    acme_ca https://acme-v02.api.letsencrypt.org/directory
}

rustvolleyball.polandcentral.cloudapp.azure.com {
    reverse_proxy 127.0.0.1:12543
}
```
- The global `acme_ca` block is optional. It stops Caddy 2.6 (Ubuntu's package) from falling back to ZeroSSL, which no longer works with that version.
- Apply changes: `caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile && sudo systemctl reload caddy`. Logs: `journalctl -u caddy -f`.
- The client connects to `wss://rustvolleyball.polandcentral.cloudapp.azure.com` (default port 443, no path), set in `WS_URL` in `volleyball_scene.gd`.
- Troubleshooting:
  - `502 Bad Gateway` from that URL means Caddy is fine but the game server isn't running. A plain browser visit also gets a 502 even when the server is running, because the server only accepts WebSocket requests.
  - `Timeout during connect (likely firewall problem)` in Caddy's log means ports 80/443 are closed in the NSG, so the certificate can't be obtained or renewed.

## Known issues / TODOs

See the comment block at the top of `src/bin/starter.rs`. Highlights:
- Finished games are never cleaned up after game over. Boards are only dropped when both players disconnect.
- The board assignment UDP packet is sent only once, with no retry.
- Clients send `board_id` and IDs in packets even though the server could look them up itself.
- Player skins are chosen on the client (`player_spawner.gd`, hardcoded character8 / character9 for now), so the server isn't the source of truth. Needs a protocol change (server sends skin IDs); planned to tie into purchasable skins.
