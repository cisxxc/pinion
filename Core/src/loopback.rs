//! iOS doesn't let an app connect to its own iPhone, unless the connection seems to come from somewhere else. A VPN on the
//! iPhone can make it seem so, by sending what it's given straight back with the addresses swapped.
//!
//! The WireGuard app can carry that, but it needs someone at the other end. That's this: a WireGuard peer inside Pinion,
//! which never sends anything on to anywhere else.

use std::{net::{Ipv4Addr, SocketAddr}, sync::Arc, time::Duration};

use base64::{Engine, prelude::BASE64_STANDARD};
use boringtun::{noise::{Tunn, TunnResult}, x25519::{PublicKey, StaticSecret}};
use serde::{Deserialize, Serialize};
use tokio::{net::UdpSocket, sync::Mutex, task::JoinHandle, time::Instant};

use crate::{Problem, RUNTIME};

/// This iPhone's own end, and the one that leads back to it.
const OWN: Ipv4Addr = Ipv4Addr::new(10, 7, 0, 10);
const BACK: Ipv4Addr = Ipv4Addr::new(10, 7, 0, 1);
const PORT: u16 = 51821;

static SERVER: Mutex<Option<Server>> = Mutex::const_new(None);

struct Server {
    task: JoinHandle<()>,
    seen: Arc<Mutex<Option<Instant>>>,
}

#[derive(Deserialize)]
#[serde(tag = "do", rename_all = "camelCase")]
pub enum Request {
    /// Makes new keys, and the file that WireGuard wants.
    Create,
    Start { keys: Keys },
    Stop,
    Status,
}

/// Two private keys, one for each end. They only ever protect a connection that doesn't leave the iPhone.
#[derive(Clone, Serialize, Deserialize)]
pub struct Keys {
    pinion: String,
    phone: String,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Status {
    #[serde(skip_serializing_if = "Option::is_none")]
    keys: Option<Keys>,
    #[serde(skip_serializing_if = "Option::is_none")]
    file: Option<String>,
    is_running: bool,
    /// WireGuard has been heard from in the last few minutes.
    is_connected: bool,
}

fn secret(text: &str) -> Option<StaticSecret> {
    <[u8; 32]>::try_from(BASE64_STANDARD.decode(text).ok()?).ok().map(StaticSecret::from)
}

fn public(secret: &StaticSecret) -> String {
    BASE64_STANDARD.encode(PublicKey::from(secret).as_bytes())
}

fn create() -> (Keys, String) {
    let make = || StaticSecret::from(rand::random::<[u8; 32]>());
    let (pinion, phone) = (make(), make());
    let keys = Keys { pinion: BASE64_STANDARD.encode(pinion.to_bytes()), phone: BASE64_STANDARD.encode(phone.to_bytes()) };
    // Only the one address goes through it, so everything else on the iPhone stays as it is.
    let file = format!(
        "[Interface]\nPrivateKey = {}\nAddress = {OWN}/32\n\n[Peer]\nPublicKey = {}\nAllowedIPs = {BACK}/32\nEndpoint = 127.0.0.1:{PORT}\nPersistentKeepalive = 25\n",
        keys.phone, public(&pinion)
    );
    (keys, file)
}

pub async fn handle(request: Request) -> Result<Status, Problem> {
    let mut server = SERVER.lock().await;
    match request {
        Request::Create => {
            let (keys, file) = create();
            return Ok(Status { keys: Some(keys), file: Some(file), ..Default::default() });
        }
        Request::Start { keys } => {
            if server.as_ref().is_none_or(|s| s.task.is_finished()) {
                *server = Some(start(&keys, PORT).await?);
            }
        }
        Request::Stop => {
            if let Some(server) = server.take() {
                server.task.abort();
            }
        }
        Request::Status => {}
    }
    let Some(server) = server.as_ref().filter(|s| !s.task.is_finished()) else { return Ok(Status::default()) };
    let is_connected = server.seen.lock().await.is_some_and(|t| t.elapsed() < Duration::from_secs(150));
    Ok(Status { is_running: true, is_connected, ..Default::default() })
}

async fn start(keys: &Keys, port: u16) -> Result<Server, Problem> {
    let (Some(own), Some(phone)) = (secret(&keys.pinion), secret(&keys.phone)) else { return Err(Problem::new("loopback", "Bad keys")) };
    // Only from this iPhone. Nobody else on the network has any business here.
    let socket = UdpSocket::bind((Ipv4Addr::LOCALHOST, port)).await.map_err(|e| Problem::new("loopback", e.to_string()))?;
    let tunnel = Tunn::new(own, PublicKey::from(&phone), None, None, 0, None);
    let seen = Arc::new(Mutex::new(None));
    let task = RUNTIME.spawn(serve(socket, tunnel, seen.clone()));
    Ok(Server { task, seen })
}

async fn serve(mut socket: UdpSocket, mut tunnel: Tunn, seen: Arc<Mutex<Option<Instant>>>) {
    let (mut received, mut made) = (vec![0; 1 << 16], vec![0; (1 << 16) + 64]);
    let mut peer: Option<SocketAddr> = None;
    let mut failures = 0;
    let mut clock = tokio::time::interval(Duration::from_millis(250));
    loop {
        tokio::select! {
            result = socket.recv_from(&mut received) => {
                let Ok((count, from)) = result else {
                    // It can be about something that was sent before, when nobody was listening yet. But iOS also takes sockets away
                    // from apps that it puts to sleep, and then only a new one helps. WireGuard doesn't notice, as the keys stay.
                    failures += 1;
                    if failures > 3 {
                        socket = again(socket).await;
                        failures = 0;
                    }
                    continue;
                };
                failures = 0;
                let mut input = &received[..count];
                loop {
                    match tunnel.decapsulate(Some(from.ip()), input, &mut made) {
                        // There can be more waiting, which is asked for with nothing.
                        TunnResult::WriteToNetwork(answer) => {
                            let _ = socket.send_to(answer, from).await;
                            input = &[];
                            continue;
                        }
                        TunnResult::WriteToTunnelV4(packet, _) => {
                            peer = Some(from);
                            *seen.lock().await = Some(Instant::now());
                            if swap(packet) {
                                let packet = packet.to_vec();
                                if let TunnResult::WriteToNetwork(answer) = tunnel.encapsulate(&packet, &mut made) {
                                    let _ = socket.send_to(answer, from).await;
                                }
                            }
                        }
                        // Keepalives and handshakes that worked end up here as well.
                        TunnResult::Done => {
                            peer = Some(from);
                            *seen.lock().await = Some(Instant::now());
                        }
                        _ => {}
                    }
                    break;
                }
            }
            _ = clock.tick() => {
                if let (TunnResult::WriteToNetwork(message), Some(peer)) = (tunnel.update_timers(&mut made), peer) {
                    let _ = socket.send_to(message, peer).await;
                }
            }
        }
    }
}

/// The same address, on a socket that works.
async fn again(old: UdpSocket) -> UdpSocket {
    let address = old.local_addr().unwrap_or_else(|_| (Ipv4Addr::LOCALHOST, PORT).into());
    drop(old);
    loop {
        if let Ok(new) = UdpSocket::bind(address).await {
            return new;
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
}

/// Sends a packet back to where it came from. The checksums stay right, as they don't mind the order of the addresses.
fn swap(packet: &mut [u8]) -> bool {
    if packet.len() < 20 || packet[0] >> 4 != 4 || packet[16..20] != BACK.octets() {
        return false;
    }
    let (from, to) = packet[12..20].split_at_mut(4);
    from.swap_with_slice(to);
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn packet(from: Ipv4Addr, to: Ipv4Addr, text: &[u8]) -> Vec<u8> {
        let mut packet = vec![0; 20];
        packet[0] = 0x45;
        packet[2..4].copy_from_slice(&(20 + text.len() as u16).to_be_bytes());
        packet[12..16].copy_from_slice(&from.octets());
        packet[16..20].copy_from_slice(&to.octets());
        packet.extend_from_slice(text);
        packet
    }

    #[test]
    fn only_turns_its_own_packets_around() {
        let mut one = packet(OWN, BACK, b"hello");
        assert!(swap(&mut one) && one == packet(BACK, OWN, b"hello"));
        assert!(!swap(&mut packet(OWN, Ipv4Addr::new(8, 8, 8, 8), b"hello")));
        assert!(!swap(&mut [0x45; 8]));
    }

    /// The WireGuard app, more or less.
    #[test]
    fn sends_everything_back_through_wireguard() {
        crate::RUNTIME.block_on(async {
            let (keys, file) = create();
            assert!(file.contains("AllowedIPs = 10.7.0.1/32") && file.contains(&keys.phone) && !file.contains(&keys.pinion));
            let server = start(&keys, 51999).await.unwrap();
            let phone = UdpSocket::bind("127.0.0.1:0").await.unwrap();
            phone.connect("127.0.0.1:51999").await.unwrap();
            let mut tunnel = Tunn::new(secret(&keys.phone).unwrap(), PublicKey::from(&secret(&keys.pinion).unwrap()), None, None, 1, None);
            let (mut out, mut read) = (vec![0; 70_000], vec![0; 70_000]);
            // The first one is held back until the handshake is done.
            for size in [5, 1300, 9000] {
                let text = vec![7; size];
                if let TunnResult::WriteToNetwork(message) = tunnel.encapsulate(&packet(OWN, BACK, &text), &mut out) { phone.send(message).await.unwrap(); }
                let back = tokio::time::timeout(Duration::from_secs(5), async {
                    loop {
                        let count = phone.recv(&mut read).await.unwrap();
                        let mut input = &read[..count];
                        loop {
                            match tunnel.decapsulate(None, input, &mut out) {
                                TunnResult::WriteToNetwork(message) => { phone.send(message).await.unwrap(); input = &[]; continue }
                                TunnResult::WriteToTunnelV4(packet, _) => return packet.to_vec(),
                                _ => break,
                            }
                        }
                    }
                }).await.expect("nothing came back");
                assert_eq!(back, packet(BACK, OWN, &text));
            }
            assert!(server.seen.lock().await.is_some());
            // A new socket has the address of the one before.
            let one = UdpSocket::bind("127.0.0.1:0").await.unwrap();
            let address = one.local_addr().unwrap();
            assert_eq!(again(one).await.local_addr().unwrap(), address);
            server.task.abort();
        });
    }
}
