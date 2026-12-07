//! WebSocket transport for web (browser) clients, which cannot open raw TCP/UDP sockets.
//!
//! One WebSocket connection does the job of both the TCP connection (player ID, pings,
//! disconnect detection) and the UDP socket (game request, inputs, board assignment,
//! game state). Each WebSocket binary message carries exactly one packet of the existing
//! binary protocol, unchanged.

use std::net::SocketAddr;
use std::sync::mpsc::Sender;
use std::time::{Duration, Instant};
use futures_util::{SinkExt, StreamExt};
use metrics::counter;
use rand::Rng;
use tokio::net::TcpStream;
use tokio_tungstenite::tungstenite::Message;
use crate::server_logic::LogicMessage;
use crate::tcp_server::TcpMessage;
use crate::udp_server::{self, MsgIn, PacketMsg, ReplyTo};

pub const WS_ADDR: &str = "0.0.0.0:12543";

pub fn start(sender: Sender<LogicMessage>) {
    tokio::runtime::Builder::new_current_thread()
        .enable_io()
        .enable_time()
        .build()
        .unwrap()
        .block_on(async { run(sender).await });
    log::error!("WebSocket server stopped");
}

async fn run(sender: Sender<LogicMessage>) {
    let listener = tokio::net::TcpListener::bind(WS_ADDR).await.expect("Cannot bind WebSocket port");
    log::info!("WebSocket server listening on {WS_ADDR}");
    loop {
        match listener.accept().await {
            Ok((stream, addr)) => {
                let logic_sender = sender.clone();
                tokio::spawn(async move { handle_connection(stream, addr, logic_sender).await });
            }
            Err(e) => log::error!("Could not accept WebSocket connection: {e}"),
        }
    }
}

async fn handle_connection(stream: TcpStream, addr: SocketAddr, logic_sender: Sender<LogicMessage>) {
    // Disable Nagle's algorithm. Otherwise the OS holds back each small (64-byte) state packet until
    // the previous one is ACKed, and with the client's delayed ACKs (up to 200 ms on Windows) the
    // state arrives in stuttering bursts. Invisible on localhost, very visible over the internet.
    if let Err(e) = stream.set_nodelay(true) {
        log::warn!("Cannot set TCP_NODELAY on WebSocket connection, {addr}: {e}");
    }
    let ws = match tokio_tungstenite::accept_async(stream).await {
        Ok(ws) => ws,
        Err(e) => {
            log::warn!("WebSocket handshake failed, {addr}: {e}");
            return;
        }
    };
    let (mut ws_write, mut ws_read) = ws.split();

    let player_id: u64 = rand::rng().random();
    let mut opponent_id: Option<u64> = None;
    let mut last_ping = Instant::now();
    let mut ping_timer = tokio::time::interval(Duration::from_secs(10));

    // Control messages from the logic thread (same as for TCP clients).
    let (control_sender, mut control_receiver) = tokio::sync::mpsc::unbounded_channel();
    // Packets the UDP sender thread would otherwise send over UDP (board assignment, game state).
    let (packet_sender, mut packet_receiver) = tokio::sync::mpsc::unbounded_channel::<Vec<u8>>();
    let reply_to = ReplyTo::WebSocket(packet_sender);

    logic_sender.send(LogicMessage::SetChannel(player_id, control_sender)).unwrap();
    log::info!("WebSocket connection accepted: {addr:?}, player_id: {player_id}");

    let disconnect = |opponent_id: Option<u64>| {
        if let Err(_e) = logic_sender.send(LogicMessage::Disconnect(player_id, opponent_id)) {
            log::error!("Cannot send LogicMessage");
        }
    };

    loop {
        tokio::select! {
            _ = ping_timer.tick() => {
                if last_ping.elapsed() > Duration::from_secs(30) {
                    // The logic thread answers with DisconnectPlayer, which ends this loop.
                    log::debug!("No ping, disconnect, {player_id}");
                    disconnect(opponent_id);
                } else if let Err(e) = ws_write.send(Message::Ping(Default::default())).await {
                    // WebSocket-level keepalive. Browsers stop running the game loop (and so the
                    // client's own 20 s ping) in background tabs, but the browser itself still
                    // answers Ping frames with Pong, which counts as liveness below.
                    log::warn!("Cannot send WebSocket ping, {player_id}, error: {e}");
                    disconnect(opponent_id);
                    break;
                }
            }
            Some(control) = control_receiver.recv() => match control {
                TcpMessage::DisconnectPlayer => {
                    log::debug!("Disconnecting WebSocket player {player_id} after Server message");
                    break;
                }
                TcpMessage::SetOpponent(opponent) => opponent_id = Some(opponent),
            },
            Some(packet) = packet_receiver.recv() => {
                match ws_write.send(Message::binary(packet)).await {
                    Ok(_) => {
                        counter!("volleyball_packets_sent_total", "transport" => "ws").increment(1);
                    }
                    Err(e) => {
                        log::warn!("Cannot send WebSocket packet, {player_id}, error: {e}");
                        disconnect(opponent_id);
                        break;
                    }
                }
            }
            incoming = ws_read.next() => {
                // Any frame from the client (packet, Pong, ...) proves the connection is alive.
                if let Some(Ok(_)) = &incoming {
                    last_ping = Instant::now();
                }
                match incoming {
                    Some(Ok(Message::Binary(data))) => {
                        counter!("volleyball_packets_received_total", "transport" => "ws").increment(1);
                        match udp_server::parse_packet(&data) {
                            Ok(PacketMsg::PlayerIdRequest(os)) => {
                                counter!("volleyball_connections_total", "transport" => "ws", "os" => os.label()).increment(1);
                                match ws_write.send(Message::binary(player_id.to_le_bytes().to_vec())).await {
                                    Ok(_) => {
                                        counter!("volleyball_packets_sent_total", "transport" => "ws").increment(1);
                                    }
                                    Err(e) => {
                                        log::error!("Cannot send player ID over WebSocket, {player_id}, error: {e}");
                                        disconnect(opponent_id);
                                        break;
                                    }
                                }
                            }
                            Ok(PacketMsg::Ping(_player_id, _board_id)) => log::debug!("Ping from WebSocket player {player_id}"),
                            Ok(PacketMsg::GameRequest(p_id)) => {
                                if let Err(e) = logic_sender.send(LogicMessage::PlayerMsg(reply_to.clone(), MsgIn::GameRequest(p_id))) {
                                    log::error!("Cannot send player message, {e}");
                                }
                            }
                            Ok(PacketMsg::Input(p_id, b_id, key)) => {
                                if let Err(e) = logic_sender.send(LogicMessage::PlayerMsg(reply_to.clone(), MsgIn::Input(p_id, b_id, key))) {
                                    log::error!("Cannot send player message, {e}");
                                }
                            }
                            Err(e) => log::warn!("WebSocket parse error: {e:?}"),
                        }
                    },
                    // Ping/Pong frames are answered by tungstenite itself; text is not part of the protocol.
                    Some(Ok(Message::Close(_))) | None => {
                        log::debug!("WebSocket connection closed, {player_id}");
                        disconnect(opponent_id);
                        break;
                    }
                    Some(Ok(_)) => {}
                    Some(Err(e)) => {
                        log::warn!("Error reading from WebSocket, {player_id}, error: {e}");
                        disconnect(opponent_id);
                        break;
                    }
                }
            }
        }
    }
    log::info!("WebSocket task finished, {player_id}");
}
