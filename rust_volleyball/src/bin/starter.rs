use std::net::UdpSocket;
use std::sync::mpsc::channel;
use std::thread::spawn;
use rust_volleyball::{server_logic, tcp_server, udp_server, ws_server};

/*
todo
- server sends player_id and board_id only in the first packet, should it send the same packet every time (containing the ids)?
- player in lobby never disconnects, lobby with a player is created forever. server should include udp pings for lobby too, or use tcp based sessions
- should there be a pre-game while waiting in the lobby? in that case server must send an indicator if the second player is available
- server cleans up and finishes games after the game over
- add statistics, how many players connected, how many active games (just print HashMap len) (it is handled a bit by counter in tcp_server, but it is bugged
  and doesnt include webSocket clients
- if player reconnects too fast (within the current 5 sec ping time), client crashed, message is shorter than 40 bytes
- wss (secure WebSocket) for the web client: a web build served over HTTPS (itch.io, GitHub Pages, ...) may only
  connect to wss://, plain ws:// (port 12543) is blocked as mixed content. Needs a TLS certificate for a domain
  name (Let's Encrypt doesn't issue certs for bare IPs), so the server needs a DNS name first. Options:
  a) reverse proxy (Caddy/nginx) terminating TLS and forwarding to ws://127.0.0.1:12543 (Caddy gets certs automatically)
  b) TLS directly in ws_server.rs (tokio-tungstenite + tokio-rustls, load cert/key files, handle renewal)
  Then switch WS_URL in volleyball_scene.gd to wss://<domain>[:port] and open that port in the firewall.
 */

fn main() {
    env_logger::Builder::from_env(env_logger::Env::new().default_filter_or("debug"))
        .format_timestamp(Some(env_logger::TimestampPrecision::Millis))
        .init();
    log::info!("Main start");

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
    let server_logic = spawn(move || server_logic::start(logic_sender, logic_receiver, udp_sender_ch));

    udp_server.join().unwrap();
    tcp_server.join().unwrap();
    ws_server.join().unwrap();
    udp_sender.join().unwrap();
    server_logic.join().unwrap();
}
