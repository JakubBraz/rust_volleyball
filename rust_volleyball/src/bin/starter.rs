use metrics_exporter_prometheus::{Matcher, PrometheusBuilder};
use rust_volleyball::{server_logic, tcp_server, udp_server, ws_server};
use rust_volleyball::udp_server::ClientOs;
use std::net::UdpSocket;
use std::sync::mpsc::channel;
use std::thread::spawn;
/*
todo
- server sends player_id and board_id only in the first packet, should it send the same packet every time (containing the ids)?
- player in lobby never disconnects, lobby with a player is created forever. server should include udp pings for lobby too, or use tcp based sessions
- should there be a pre-game while waiting in the lobby? in that case server must send an indicator if the second player is available
- server cleans up and finishes games after the game over
- add statistics, how many players connected, how many active games (just print HashMap len) (it is handled a bit by counter in tcp_server, but it is bugged
  and doesnt include webSocket clients
- if player reconnects too fast (within the current 5 sec ping time), client crashed, message is shorter than 40 bytes
- player skins must be decided by the server (single source of truth): send each player's skin id to both clients
  (protocol change, e.g. in the board assignment or game state packet). Later tie it to skins the player owns
  (planned microtransactions). For now the Godot client hardcodes them (player_spawner.gd: character8 / character9)
 */

fn main() {
    env_logger::Builder::from_env(env_logger::Env::new().default_filter_or("debug"))
        .format_timestamp(Some(env_logger::TimestampPrecision::Millis))
        .init();
    log::info!("Main start");

    PrometheusBuilder::new()
        .with_http_listener(([127, 0, 0, 1], 9000))
        .set_buckets_for_metric(
            Matcher::Full("volleyball_server_tick_duration_seconds".into()),
            &[
                0.000005, 0.00001, 0.000025, 0.00005, // 5, 10, 25, 50 µs: normal ticks today
                0.0001, 0.00025, 0.0005, // 100, 250, 500 µs: spikes today
                0.001, 0.0025, 0.005,
                0.01, // 1–10 ms: as boards are added, 10 ms = budget as game loop ticks are set to 100 per second,
                // so if they below 10ms, they keep the pace and nothing is behind (and the messaging queue doesn't grow)
                0.025, // over budget
            ],
        )
        .expect("failed to setup metric buckets")
        .install()
        .expect("failed to start Prometheus exporter");

    // Register the per-OS connection counters at 0, so increase() also sees the first connection.
    for transport in ["tcp", "ws"] {
        for os in ClientOs::ALL {
            metrics::counter!("volleyball_connections_total", "transport" => transport, "os" => os.label()).absolute(0);
        }
    }

    let udp_socket = UdpSocket::bind("0.0.0.0:12542").unwrap();
    let socket_sender = udp_socket.try_clone().unwrap();

    let (logic_sender, logic_receiver) = channel();
    let udp_logic_sender = logic_sender.clone();

    let (udp_sender_ch, udp_receiver_ch) = channel();

    let udp_sender = spawn(move || udp_server::start_sender(socket_sender, udp_receiver_ch));
    let udp_server = spawn(move || udp_server::start(udp_socket, udp_logic_sender));
    let tcp_logic_sender = logic_sender.clone();
    let tcp_server = spawn(move || tcp_server::start(tcp_logic_sender));
    let ws_logic_sender = logic_sender.clone();
    let ws_server = spawn(move || ws_server::start(ws_logic_sender));
    let server_logic =
        spawn(move || server_logic::start(logic_sender, logic_receiver, udp_sender_ch));

    udp_server.join().unwrap();
    tcp_server.join().unwrap();
    ws_server.join().unwrap();
    udp_sender.join().unwrap();
    server_logic.join().unwrap();
}
