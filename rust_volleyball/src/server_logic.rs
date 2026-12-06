use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::mpsc::{Receiver, Sender};
use std::time::{Duration, Instant};
use log::{debug, error};
use metrics::{counter, gauge, histogram};
use rand::Rng;
use tokio::sync::mpsc::UnboundedSender;
use crate::GameState;
use crate::tcp_server::TcpMessage;
use crate::udp_server::Key::Jump;
use crate::udp_server::{Key, MsgIn, ReplyTo, SenderMsg};

pub enum LogicMessage {
    CalculateBoard,
    PlayerMsg(ReplyTo, MsgIn),
    SetChannel(u64, UnboundedSender<TcpMessage>),
    Disconnect(u64, Option<u64>),
}

#[derive(Copy, Clone)]
pub struct GameStateSerialized {
    pub ball_pos: (f32, f32),
    pub ball_radius: f32,
    // pub ball_angle: f32,
    pub player_radius: f32,
    pub player1_pos: (f32, f32),
    pub player2_pos: (f32, f32),
    pub score1: u32,
    pub score2: u32,
    pub game_over: bool,
    pub time_to_start: u32,
}

pub fn start(logic_sender: Sender<LogicMessage>, logic_receiver: Receiver<LogicMessage>, udp_sender: Sender<SenderMsg>) {
    let mut player_in_lobby: Option<(u64, u64)> = None;
    let mut boards: HashMap<u64, (u64, u64, GameState)> = HashMap::new();
    let mut player_channels: HashMap<u64, UnboundedSender<TcpMessage>> = HashMap::new();
    let mut rng = rand::rng();

    loop {
        match logic_receiver.recv() {
            Ok(m) => match m {
                LogicMessage::CalculateBoard => {
                    let time_elapsed = Instant::now();
                    boards.retain(|_board_id, (player1, player2, board)| {
                        if !player_channels.contains_key(player1) && !player_channels.contains_key(player2) {
                            false
                        }
                        else {
                            if board.step() {
                                let (bx, by, br) = board.ball();
                                let (p1x, p1y, p1r, p2x, p2y, _p2r) = board.players();
                                let (score1, score2, game_over) = board.points();
                                let time_to_start = board.time_to_start();
                                let serialized = GameStateSerialized {
                                    ball_pos: (bx, by),
                                    ball_radius: br,
                                    player_radius: p1r,
                                    player1_pos: (p1x, p1y),
                                    player2_pos: (p2x, p2y),
                                    score1,
                                    score2,
                                    game_over,
                                    time_to_start,
                                };
                                // this is ugly, Option should be used
                                if *player1 > 0 {
                                    notify(&udp_sender, SenderMsg::GameLogicState(*player1, serialized));
                                }
                                if *player2 > 0 {
                                    notify(&udp_sender, SenderMsg::GameLogicState(*player2, serialized));
                                }
                            }
                            true
                        }
                    });
                    gauge!("volleyball_active_boards").set(boards.len() as u32);
                    histogram!("volleyball_server_tick_duration_seconds").record(time_elapsed.elapsed().as_secs_f64());
                }
                LogicMessage::SetChannel(player_id, channel) => {
                    player_channels.insert(player_id, channel);
                }
                LogicMessage::PlayerMsg(addr, msg) => match msg {
                    MsgIn::GameRequest(player_id) => {
                        let (new_player_id, board_id) = match player_in_lobby {
                            None => {
                                // todo rethink and rework, currently the waiting player is always on the left side of the screen, and it is hardcoded on client side too; better send that information via protocol
                                let game_id: u64 = rng.random();
                                player_in_lobby = Some((player_id, game_id));
                                boards.insert(game_id, (player_id, 0, GameState::new()));
                                (player_id, game_id)
                            }
                            Some((waiting_player_id, board_id)) => {
                                match boards.get_mut(&board_id) {
                                    None => log::error!("No board with id {}", board_id),
                                    Some((_waiting_player, current_player, game_state)) => {
                                        game_state.restart_game();
                                        *current_player = player_id;
                                        counter!("volleyball_match_started_total").increment(1);
                                    }
                                };
                                player_in_lobby = None;
                                send_tcp_message(&player_channels, player_id, TcpMessage::SetOpponent(waiting_player_id));
                                send_tcp_message(&player_channels, waiting_player_id, TcpMessage::SetOpponent(player_id));
                                (player_id, board_id)
                            }
                        };
                        notify(&udp_sender, SenderMsg::SetAddress(new_player_id, board_id, addr));
                    }
                    MsgIn::Input(player_id, board_id, key) => match boards.get_mut(&board_id) {
                        None => log::error!("Board id {board_id} not found"),
                        Some((player1, player2, board)) => {
                            if player_id != *player1 && player_id != *player2 {
                                log::error!("Player id {player_id} not found, {} {}", *player1, *player2);
                            } else {
                                let player = player_id == *player1;
                                match key {
                                    Key::Left(true) => board.add_force(false, player),
                                    Key::Left(false) => board.reset_force(false, player),
                                    Key::Right(true) => board.add_force(true, player),
                                    Key::Right(false) => board.reset_force(true, player),
                                    Jump => board.apply_impulse(false, player)
                                }
                            }
                        }
                    },
                }
                LogicMessage::Disconnect(player, opponent) => {
                    log::debug!("Player {player}, opponent {opponent:?} disconnects");
                    [Some(player), opponent].iter().flatten().for_each(|&player_id| {
                        send_tcp_message(&player_channels, player_id, TcpMessage::DisconnectPlayer);
                        player_channels.remove(&player_id);
                        notify(&udp_sender, SenderMsg::ForgetAddress(player_id));
                        if let Some((p_id, _b_id)) = player_in_lobby && player_id == p_id {
                            player_in_lobby = None;
                        }
                    });
                }
            }
            Err(e) => error!("Game logic receive error, {e}")
        }
    }
}

fn notify(sender: &Sender<SenderMsg>, msg: SenderMsg) {
    match sender.send(msg) {
        Ok(_) => {}
        Err(e) => log::warn!("Cannot send UPD game state, {e}")
    }
}

fn send_tcp_message(channels: &HashMap<u64, UnboundedSender<TcpMessage>>, player_id: u64, message: TcpMessage) {
    match channels.get(&player_id) {
        None => log::error!("Player {player_id} channel not found"),
        Some(channel) => if let Err(e) = channel.send(message) {
            log::warn!("Cannot send message {message:?}, {e}");
        }
    }
}
