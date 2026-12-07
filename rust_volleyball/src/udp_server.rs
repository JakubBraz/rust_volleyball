use std::collections::HashMap;
use std::net::{SocketAddr, UdpSocket};
use std::sync::mpsc::{Receiver, Sender};
use metrics::counter;
use crate::server_logic::{GameStateSerialized, LogicMessage};
use crate::server_logic::LogicMessage::PlayerMsg;

pub fn start(socket: UdpSocket, logic_sender: Sender<LogicMessage>) {
    let mut buf = [0; 32];
    loop {
        log::debug!("Waiting for data...");
        match socket.recv_from(&mut buf) {
            Ok((len, sender_addr)) => {
                log::debug!("{} bytes received from {}, received: {:?}", len, sender_addr, &buf[..len]);
                counter!("volleyball_packets_received_total", "transport" => "udp").increment(1);
                match parse_packet(&buf[..len]) {
                    Ok(PacketMsg::Input(p_id, b_id, key)) => if let Err(e) = logic_sender.send(PlayerMsg(ReplyTo::Udp(sender_addr), MsgIn::Input(p_id, b_id, key))) {
                        log::error!("Cannot send player message, {e}");
                    },
                    // todo make sure that client sends GameRequest multiple times, so this UDP packet is successfully delivered
                    Ok(PacketMsg::GameRequest(p_id)) => match logic_sender.send(PlayerMsg(ReplyTo::Udp(sender_addr), MsgIn::GameRequest(p_id))) {
                        Ok(()) => {}
                        Err(e) => log::error!("Cannot send player message, {e}")
                    },
                    Ok(m) => log::error!("Unexpected UDP message: {m:?}"),
                    Err(e) => log::warn!("parse error: {e:?}"),
                };
            }
            Err(e) => log::error!("Error receiving data, kind: {}, error: {e}", {e.kind()})
        }
    }
}

/// Where outgoing packets for a player go: a UDP address (desktop client) or the
/// outgoing channel of a WebSocket connection task (web client).
#[derive(Clone, Debug)]
pub enum ReplyTo {
    Udp(SocketAddr),
    WebSocket(tokio::sync::mpsc::UnboundedSender<Vec<u8>>),
}

impl ReplyTo {
    fn send(&self, socket: &UdpSocket, data: &[u8]) -> Result<(), String> {
        match self {
            ReplyTo::Udp(addr) => {
                let result = socket.send_to(data, addr).map(|_| ()).map_err(|e| e.to_string());
                if result.is_ok() {
                    counter!("volleyball_packets_sent_total", "transport" => "udp").increment(1);
                }
                result
            },
            ReplyTo::WebSocket(channel) => channel.send(data.to_vec()).map_err(|e| e.to_string()),
        }
    }
}

pub enum SenderMsg {
    SetAddress(u64, u64, ReplyTo),
    GameLogicState(u64, GameStateSerialized),
    ForgetAddress(u64),
}

pub fn start_sender(socket: UdpSocket, receiver: Receiver<SenderMsg>) {
    // todo maybe it is better to keep all the state in a single place, in server_logic thread?
    let mut addresses: HashMap<u64, ReplyTo> = HashMap::new();
    loop {
        match receiver.recv() {
            Ok(msg) => match msg {
                SenderMsg::SetAddress(player_id, board_id, addr) => {
                    match addr.send(&socket, &parse_ids_to_packet(player_id, board_id)) {
                        Ok(()) => log::debug!("Set address packet sent"),
                        Err(e) => log::error!("Cannot send UDP set address, {e}")
                    }
                    addresses.insert(player_id, addr);
                },
                SenderMsg::GameLogicState(id, state) => match addresses.get(&id) {
                    None => log::error!("Socket address not found for id {id}"),
                    Some(addr) => match addr.send(&socket, &parse_to_packet(&state)) {
                        Ok(()) => {},
                        Err(e) => log::error!("Cannot send bytes, {e}")
                    }
                }
                SenderMsg::ForgetAddress(player_id) => {
                    addresses.remove(&player_id);
                }
            }
            Err(e) => log::error!("Cannot receive udp message, {e}")
        }
    }
}

#[derive(Debug, PartialEq)]
pub enum Key {
    Left(bool),
    Right(bool),
    Jump
}

#[derive(Debug, PartialEq)]
pub enum MsgIn {
    GameRequest(u64),
    Input(u64, u64, Key),
}

/// The client's operating system, reported in byte 24 of the player ID request.
/// Used only for the per-OS connection metric. Must match `_client_os_code()` in volleyball_scene.gd.
#[derive(Debug, PartialEq, Clone, Copy)]
pub enum ClientOs {
    /// Code 0: not reported (clients older than this field send zeros).
    Unknown,
    Windows,
    MacOs,
    Linux,
    Android,
    Ios,
    /// Code 6, and any code this server doesn't know yet (e.g. a newer client on a new platform).
    Other,
    /// Code 7: the web (browser) build, whatever OS the browser runs on.
    Web,
}

impl ClientOs {
    pub const ALL: [ClientOs; 8] = [
        ClientOs::Unknown, ClientOs::Windows, ClientOs::MacOs, ClientOs::Linux,
        ClientOs::Android, ClientOs::Ios, ClientOs::Other, ClientOs::Web,
    ];

    pub fn from_code(code: u8) -> Self {
        match code {
            0 => ClientOs::Unknown,
            1 => ClientOs::Windows,
            2 => ClientOs::MacOs,
            3 => ClientOs::Linux,
            4 => ClientOs::Android,
            5 => ClientOs::Ios,
            7 => ClientOs::Web,
            _ => ClientOs::Other,
        }
    }

    /// Metric label value. A fixed set, so the number of time series stays small.
    pub fn label(self) -> &'static str {
        match self {
            ClientOs::Unknown => "unknown",
            ClientOs::Windows => "windows",
            ClientOs::MacOs => "macos",
            ClientOs::Linux => "linux",
            ClientOs::Android => "android",
            ClientOs::Ios => "ios",
            ClientOs::Other => "other",
            ClientOs::Web => "web",
        }
    }
}

#[derive(Debug, PartialEq)]
pub enum PacketMsg {
    PlayerIdRequest(ClientOs),
    GameRequest(u64),
    Input(u64, u64, Key),
    Ping(u64, u64),
}

#[derive(Debug, PartialEq)]
pub struct ParseError;

pub fn parse_packet(data: &[u8]) -> Result<PacketMsg, ParseError> {
    // byte protocol invented by me based on random opcodes
    if data.len() != 32 || data[..6] != [58, 41, 58, 80, 58, 68] {
        Err(ParseError)
    }
    else {
        // todo player doesn't need to send boardId, the mapping is in the sever already
        let player_id = u64::from_le_bytes(data[8..16].try_into().unwrap());
        let board_id = u64::from_le_bytes(data[16..24].try_into().unwrap());
        match data[6..8] {
            [11, 13] => Ok(PacketMsg::GameRequest(player_id)),
            [13, 22] => Ok(PacketMsg::PlayerIdRequest(ClientOs::from_code(data[24]))),
            [17, 23] => Ok(PacketMsg::Input(player_id, board_id, Key::Left(true))),
            [25, 99] => Ok(PacketMsg::Input(player_id, board_id, Key::Left(false))),
            [37, 31] => Ok(PacketMsg::Input(player_id, board_id, Key::Right(true))),
            [67, 58] => Ok(PacketMsg::Input(player_id, board_id, Key::Right(false))),
            [97, 33] => Ok(PacketMsg::Input(player_id, board_id, Key::Jump)),
            [96, 22] => Ok(PacketMsg::Ping(player_id, board_id)),
            _ => Err(ParseError)
        }
    }
}

fn parse_ids_to_packet(client_id: u64, board_id: u64) -> [u8; 32]{
    let mut result = [0; 32];
    result[..4].copy_from_slice(&[12, 64, 13, 56]);
    result[4..12].copy_from_slice(&client_id.to_le_bytes());
    result[12..20].copy_from_slice(&board_id.to_le_bytes());
    result
}

fn parse_to_packet(state: &GameStateSerialized) -> [u8; 64] {
    let mut packet = [0; 64];
    packet[..4].copy_from_slice(&state.ball_radius.to_le_bytes());
    packet[4..8].copy_from_slice(&state.ball_pos.0.to_le_bytes());
    packet[8..12].copy_from_slice(&state.ball_pos.1.to_le_bytes());
    packet[12..16].copy_from_slice(&state.player_radius.to_le_bytes());
    packet[16..20].copy_from_slice(&state.player1_pos.0.to_le_bytes());
    packet[20..24].copy_from_slice(&state.player1_pos.1.to_le_bytes());
    packet[24..28].copy_from_slice(&state.player2_pos.0.to_le_bytes());
    packet[28..32].copy_from_slice(&state.player2_pos.1.to_le_bytes());
    packet[32..36].copy_from_slice(&state.score1.to_le_bytes());
    packet[36..40].copy_from_slice(&state.score2.to_le_bytes());
    packet[40] = if state.game_over { 1 } else { 0 };
    packet[41 .. 45].copy_from_slice(&state.time_to_start.to_le_bytes());
    packet
}

mod test {
    use crate::udp_server::Key::{Jump, Left, Right};
    use crate::udp_server::{parse_packet, ClientOs, PacketMsg, ParseError};

    #[test]
    fn test_parse_packet() {
        let one = 1u64.to_le_bytes();
        assert_eq!(parse_packet(&[13, 14]), Err(ParseError));
        assert_eq!(parse_packet(&[13, 14, 31, 43, 53]), Err(ParseError));
        assert_eq!(parse_packet(&[]), Err(ParseError));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[11, 13]].concat()), Err(ParseError));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[11, 13], &[0; 8], &[0; 16]].concat()), Ok(PacketMsg::GameRequest(0)));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[13, 22], &[0; 8], &[0; 16]].concat()), Ok(PacketMsg::PlayerIdRequest(ClientOs::Unknown)));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[13, 22], &[0; 16], &[4], &[0; 7]].concat()), Ok(PacketMsg::PlayerIdRequest(ClientOs::Android)));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[13, 22], &[0; 16], &[7], &[0; 7]].concat()), Ok(PacketMsg::PlayerIdRequest(ClientOs::Web)));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[13, 22], &[0; 16], &[200], &[0; 7]].concat()), Ok(PacketMsg::PlayerIdRequest(ClientOs::Other)));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[17, 23], &one, &one, &[0; 8]].concat()), Ok(PacketMsg::Input(1, 1, Left(true))));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[25, 99], &99u64.to_le_bytes(), &one, &[0; 8]].concat()), Ok(PacketMsg::Input(99, 1, Left(false))));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[37, 31], &99u64.to_le_bytes(), &one, &[0; 8]].concat()), Ok(PacketMsg::Input(99, 1, Right(true))));
        assert_eq!(parse_packet(&[58, 41, 58, 80, 58, 68, 67, 58, 2, 1, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), Ok(PacketMsg::Input(258, 1, Right(false))));
        assert_eq!(parse_packet(&[58, 41, 58, 80, 58, 68, 97, 33, 7, 0, 1, 0, 0, 0, 0, 0, 163, 49, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]), Ok(PacketMsg::Input(65543, 78243, Jump)));
        assert_eq!(parse_packet(&[b":):P:D".as_slice(), &[96, 22], &[197], &[0; 7], &one, &[0; 8]].concat()), Ok(PacketMsg::Ping(197, 1)));
    }
}
