//! Pairing with the iPhone that Pinion is running on, and installing apps on it the way a Mac does.

use std::{net::{SocketAddr, UdpSocket}, path::Path, time::Duration};

use base64::{Engine, prelude::BASE64_STANDARD};
use idevice::{
    RsdService,
    installation_proxy::InstallationProxyClient,
    misagent::MisagentClient,
    provider::RsdProvider,
    remote_pairing::{PairableHost, PairableHostInfo, RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native},
    rsd::RsdHandshake,
    tcp::{adapter::Adapter, handle::AdapterHandle},
};
use isideload::sideload::install::install_app_rsd;
use serde::{Deserialize, Serialize};
use serde_json::json;
use tokio::{net::{TcpListener, TcpStream}, time::timeout};

use crate::{Problem, Teller, stoppable};

/// The name that pairing goes by in Settings.
const NAME: &str = "Pinion";

// MARK: Pairing

#[derive(Deserialize)]
pub struct Pair {
    id: String,
    /// From the last time, so that pairing again replaces it.
    pairing: Option<String>,
    key: Option<String>,
}

#[derive(Serialize)]
pub struct Paired {
    pairing: String,
    /// How the iPhone recognises Pinion on the network.
    key: String,
    udid: String,
    name: String,
    model: String,
}

/// Whether an address is one of this iPhone's own. Only those can be used to send from, and trying doesn't send anything.
fn is_here(mut address: SocketAddr) -> bool {
    // An older address on a listener for both kinds looks like a newer one.
    if let Some(old) = match address { SocketAddr::V6(new) => new.ip().to_ipv4_mapped(), _ => None } {
        address = SocketAddr::new(old.into(), 0);
    }
    address.set_port(0);
    !address.ip().is_unspecified() && !address.ip().is_multicast() && UdpSocket::bind(address).is_ok()
}

/// From iOS 27, an iPhone can pair with a computer by itself. Pinion plays the computer. Swift makes it known on the network.
pub async fn pair(request: Pair, teller: Teller) -> Result<Paired, Problem> {
    let mut pairing = match request.pairing.and_then(|p| BASE64_STANDARD.decode(p).ok()).and_then(|p| RpPairingFile::from_bytes(&p).ok()) {
        Some(old) => old,
        None => RpPairingFile::generate(NAME),
    };
    let mut host = PairableHostInfo::generate(NAME, "Mac17,7");
    if let Some(key) = request.key.and_then(|k| BASE64_STANDARD.decode(k).ok()).and_then(|k| <[u8; 16]>::try_from(k).ok()) {
        host.alt_irk = key;
    }
    let failed = Problem::during("pairing");
    // Both kinds of address, as some networks only have the newer one.
    let listener = match TcpListener::bind("[::]:0").await {
        Ok(listener) => listener,
        Err(_) => TcpListener::bind("0.0.0.0:0").await.map_err(|e| Problem::new("pairing", e.to_string()))?,
    };
    let port = listener.local_addr().map_err(|e| Problem::new("pairing", e.to_string()))?.port();
    let announce = |pairing: &RpPairingFile, host: &PairableHostInfo| {
        let identifier = pairing.identifier().to_string();
        let records: serde_json::Map<_, _> = host.mdns_txt_records(&identifier).into_iter().map(|(k, v)| (k, v.into())).collect();
        teller.tell(json!({ "kind": "listening", "port": port, "identifier": identifier, "records": records }));
    };
    announce(&pairing, &host);

    stoppable(&request.id, async {
        loop {
            let (stream, from) = listener.accept().await.map_err(|e| Problem::new("pairing", e.to_string()))?;
            // It's this iPhone's own Settings that pairs, so nobody else on the network has any business here.
            if !is_here(from) {
                teller.tell(json!({ "kind": "stranger" }));
                continue;
            }
            teller.tell(json!({ "kind": "connected" }));
            let mut accepting = PairableHost::new(RpPairingSocket::new_device(stream), host.clone());
            let result = accepting.accept(&mut pairing, async |pin| teller.tell(json!({ "kind": "code", "code": pin }))).await;
            match result {
                Ok(device) => {
                    return Ok(Paired {
                        pairing: BASE64_STANDARD.encode(pairing.to_bytes()), key: BASE64_STANDARD.encode(host.alt_irk),
                        udid: device.remotepairing_udid, name: device.name, model: device.model,
                    });
                }
                // A wrong code, or the screen was closed. It can simply be tried again.
                Err(error) => {
                    let message = failed(error).message;
                    // The iPhone still knows Pinion from the last time, and only wants to check. It takes someone new to start over.
                    if message.contains("pair-verify") {
                        (pairing, host) = (RpPairingFile::generate(NAME), PairableHostInfo::generate(NAME, "Mac17,7"));
                        announce(&pairing, &host);
                    }
                    teller.tell(json!({ "kind": "again", "problem": message }));
                }
            }
        }
    })
    .await
}

// MARK: Connecting

#[derive(Deserialize)]
pub struct Connection {
    pairing: String,
    /// The address that leads back to this iPhone through the loopback.
    address: String,
}

/// iOS has it on the first one that's free, which is nearly always the first of all.
const PORTS: std::ops::Range<u16> = 49152..49184;
/// Where it was the last time.
static LAST: std::sync::atomic::AtomicU16 = std::sync::atomic::AtomicU16::new(0);

pub(crate) struct Connected {
    pub adapter: AdapterHandle,
    pub handshake: RsdHandshake,
}

/// Local connections are quick, so one that takes long isn't going to work.
async fn dial(address: SocketAddr) -> Result<TcpStream, Problem> {
    match timeout(Duration::from_secs(6), TcpStream::connect(address)).await {
        Ok(Ok(stream)) => Ok(stream),
        Ok(Err(error)) if error.kind() == std::io::ErrorKind::ConnectionRefused => Err(Problem::new("refused", error.to_string())),
        Ok(Err(error)) => Err(Problem::new("unreachable", error.to_string())),
        Err(_) => Err(Problem::new("unreachable", "No answer")),
    }
}

/// Finds what answers, as other things can have these ports as well.
async fn find(to: &Connection, ports: impl Iterator<Item = u16>) -> Result<(SocketAddr, RemotePairingClient<RpPairingSocket<TcpStream>>), Problem> {
    let mut problem = Problem::new("refused", "Nothing is listening");
    for port in ports {
        let address: SocketAddr = format!("{}:{port}", to.address).parse().map_err(|_| Problem::new("unreachable", "Bad address"))?;
        let stream = match dial(address).await {
            Ok(stream) => stream,
            Err(error) if error.kind == "refused" => continue,
            // If one can't be reached, none of them can.
            Err(error) => return Err(error),
        };
        let mut client = RemotePairingClient::new(RpPairingSocket::new(stream), NAME);
        match timeout(Duration::from_secs(5), client.attempt_pair_verify()).await {
            Ok(Ok(_)) => return Ok((address, client)),
            Ok(Err(error)) => problem = Problem::new("refused", error.to_string()),
            Err(_) => problem = Problem::new("refused", "Something else answered"),
        }
    }
    Err(problem)
}

pub(crate) async fn connect(to: &Connection, teller: Teller) -> Result<Connected, Problem> {
    let step = |name: &str| teller.tell(json!({ "kind": "step", "name": name }));
    let mut pairing = BASE64_STANDARD.decode(&to.pairing).ok().and_then(|p| RpPairingFile::from_bytes(&p).ok()).ok_or_else(|| Problem::new("notPaired", "The pairing can't be read"))?;
    let failed = Problem::during("connection");
    let last = LAST.load(std::sync::atomic::Ordering::Relaxed);
    let (mut address, mut client) = find(to, (last > 0).then_some(last).into_iter().chain(PORTS.filter(|p| *p != last))).await?;
    LAST.store(address.port(), std::sync::atomic::Ordering::Relaxed);
    step(&format!("Found the iPhone on port {}", address.port()));
    // The library would pair again by itself, but that takes someone who knows that it's coming.
    timeout(Duration::from_secs(15), client.validate_pairing(&mut pairing)).await.map_err(|_| Problem::new("connection", "No answer"))?.map_err(Problem::during("notPaired"))?;

    step("The pairing is accepted");
    address.set_port(client.create_tcp_listener().await.map_err(&failed)?);
    let tunnel = timeout(Duration::from_secs(20), connect_tls_psk_tunnel_native(dial(address).await?, client.encryption_key())).await.map_err(|_| Problem::new("connection", "No answer"))?.map_err(&failed)?;
    let parse = |text: &str| text.parse().map_err(|_| Problem::new("connection", "Bad tunnel address"));
    let (mine, theirs) = (parse(&tunnel.info.client_address)?, parse(&tunnel.info.server_address)?);
    let (mtu, port) = (tunnel.info.mtu as usize, tunnel.info.server_rsd_port);
    let mut adapter = Adapter::new(Box::new(tunnel.into_inner()), mine, theirs);
    adapter.set_mss(mtu.clamp(1280, 8192) - 60);
    let mut adapter = adapter.to_async_handle();
    let stream = adapter.connect(port).await.map_err(|e| Problem::new("connection", e.to_string()))?;
    let handshake = RsdHandshake::new(stream).await.map_err(&failed)?;
    step("Connected");
    Ok(Connected { adapter, handshake })
}

// MARK: What's there

#[derive(Serialize)]
pub struct Device {
    udid: Option<String>,
    version: Option<String>,
    apps: Vec<App>,
}

#[derive(Serialize)]
struct App {
    id: String,
    name: String,
    version: String,
    /// Where iOS keeps what it saves.
    container: Option<String>,
    /// Who it's signed by, such as `Apple Development: Robin (ABCDE12345)`.
    signer: Option<String>,
}

fn app(id: &str, info: &plist::Value) -> App {
    let text = |key: &str| info.as_dictionary().and_then(|i| i.get(key)).and_then(|v| v.as_string()).map(str::to_string);
    App { id: id.into(), name: text("CFBundleDisplayName").or(text("CFBundleName")).unwrap_or_else(|| id.into()), version: text("CFBundleShortVersionString").unwrap_or_default(), container: text("Container"), signer: text("SignerIdentity") }
}

pub async fn look(request: Connection) -> Result<Device, Problem> {
    let Connected { mut adapter, mut handshake } = connect(&request, Teller::NONE).await?;
    let failed = Problem::during("connection");
    let mut client = InstallationProxyClient::connect_rsd(&mut adapter, &mut handshake).await.map_err(&failed)?;
    let apps = client.get_apps(Some("User"), None).await.map_err(&failed)?;
    let text = |key: &str| handshake.properties.get(key).and_then(|v| v.as_string()).map(str::to_string);
    Ok(Device { udid: text("UniqueDeviceID"), version: text("OSVersion"), apps: apps.iter().map(|(id, info)| app(id, info)).collect() })
}

// MARK: Renewing

#[derive(Deserialize)]
pub struct Renew {
    #[serde(flatten)]
    connection: Connection,
    profiles: Vec<String>,
}

/// Gives the iPhone new profiles for apps that it has already. They open for longer after that, without being installed again.
pub async fn renew(request: Renew) -> Result<Installed, Problem> {
    let Connected { mut adapter, mut handshake } = connect(&request.connection, Teller::NONE).await?;
    hand_over(&mut adapter, &mut handshake, &request.profiles).await
}

async fn hand_over(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, profiles: &[String]) -> Result<Installed, Problem> {
    let failed = Problem::during("renew");
    let mut client = MisagentClient::connect_rsd(adapter, handshake).await.map_err(&failed)?;
    for profile in profiles {
        let profile = BASE64_STANDARD.decode(profile).map_err(|_| Problem::new("internal", "Bad profile"))?;
        client.install(profile).await.map_err(&failed)?;
    }
    Ok(Installed {})
}

// MARK: Removing

#[derive(Deserialize)]
pub struct Remove {
    #[serde(flatten)]
    connection: Connection,
    /// The bundle ID that it's installed as.
    app: String,
}

/// Takes an app off the iPhone, along with its data.
pub async fn remove(request: Remove) -> Result<Installed, Problem> {
    let Connected { mut adapter, mut handshake } = connect(&request.connection, Teller::NONE).await?;
    take_off(&mut adapter, &mut handshake, &request.app).await
}

async fn take_off(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, app: &str) -> Result<Installed, Problem> {
    let failed = Problem::during("remove");
    let mut client = InstallationProxyClient::connect_rsd(adapter, handshake).await.map_err(&failed)?;
    client.uninstall(app, None).await.map_err(&failed)?;
    Ok(Installed {})
}

// MARK: Installing

#[derive(Deserialize)]
pub struct Install {
    id: String,
    #[serde(flatten)]
    connection: Connection,
    /// The signed `.app` folder.
    path: String,
}

#[derive(Serialize)]
pub struct Installed {}

pub async fn install(request: Install, teller: Teller) -> Result<Installed, Problem> {
    stoppable(&request.id, async {
        let Connected { mut adapter, mut handshake } = connect(&request.connection, teller).await?;
        send(&mut adapter, &mut handshake, &request.path, teller).await
    })
    .await
}

async fn send(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, path: &str, teller: Teller) -> Result<Installed, Problem> {
        teller.tell(json!({ "kind": "progress", "percent": 0 }));
        let last = std::sync::atomic::AtomicU64::new(0);
        install_app_rsd(adapter, handshake, Path::new(path), |percent| {
            // It says so for every megabyte, whether anything has changed or not.
            let before = last.swap(percent, std::sync::atomic::Ordering::Relaxed);
            if before != percent {
                if before < 70 && percent >= 70 {
                    teller.tell(json!({ "kind": "step", "name": "Copied, so iOS is installing it" }));
                }
                teller.tell(json!({ "kind": "progress", "percent": percent }));
            }
        })
        .await
        .map_err(|report| Problem { kind: "install".into(), ..reason(report) })?;
        Ok(Installed {})
}

/// iOS says why it won't take an app, somewhere inside the report.
fn reason(report: rootcause::Report) -> Problem {
    for node in report.iter_reports() {
        if let Some(isideload::SideloadError::IdeviceError(error)) = node.downcast_current_context() {
            return Problem::new("install", error.to_string());
        }
    }
    report.into()
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use std::ffi::{CStr, c_char, c_void};
    use std::sync::Mutex;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    /// The code that was shown, typed in by the other side.
    static CODE: Mutex<Option<(u16, Option<String>)>> = Mutex::new(None);

    extern "C" fn hear(_: *mut c_void, text: *const c_char) {
        let event: serde_json::Value = serde_json::from_str(unsafe { CStr::from_ptr(text) }.to_str().unwrap()).unwrap();
        let mut code = CODE.lock().unwrap();
        match event["kind"].as_str().unwrap() {
            "listening" => {
                assert_eq!(event["records"]["name"], "Pinion");
                *code = Some((event["port"].as_u64().unwrap() as u16, None));
            }
            "code" => code.as_mut().unwrap().1 = event["code"].as_str().map(str::to_string),
            _ => {}
        }
    }

    #[test]
    fn knows_its_own_addresses() {
        let is = |text: &str| is_here(text.parse().unwrap());
        assert!(is("127.0.0.1:5000") && is("[::ffff:127.0.0.1]:5000"));
        assert!(!is("203.0.113.5:5000") && !is("[::ffff:203.0.113.5]:5000") && !is("[2001:db8::1]:5000"));
        assert!(!is("0.0.0.0:1") && !is("[::]:1") && !is("224.0.0.1:1"));
        // The one that it has on the network, if it's on one. Connecting this way only looks up the route.
        let socket = UdpSocket::bind("0.0.0.0:0").unwrap();
        if socket.connect("203.0.113.5:9").is_ok() { assert!(is_here(socket.local_addr().unwrap())); }
    }

    #[test]
    fn refuses_what_is_not_there() {
        crate::RUNTIME.block_on(async {
            let pairing = BASE64_STANDARD.encode(RpPairingFile::generate(NAME).to_bytes());
            let to = |pairing: &str| Connection { pairing: pairing.into(), address: "127.0.0.1".into() };
            assert_eq!(connect(&to("nonsense"), Teller::NONE).await.err().unwrap().kind, "notPaired");
            // One that nobody has, and one that hangs up on whoever calls.
            let rude = TcpListener::bind("127.0.0.1:0").await.unwrap();
            let port = rude.local_addr().unwrap().port();
            tokio::spawn(async move { while let Ok((stream, _)) = rude.accept().await { drop(stream) } });
            assert_eq!(find(&to(&pairing), [1, port].into_iter()).await.err().unwrap().kind, "refused");
        });
    }

    /// iOS gives the threads that Swift calls from half a megabyte, and running over that closes the app without a word.
    fn on_a_small_stack(work: impl FnOnce() -> *mut c_char + Send + 'static) -> serde_json::Value {
        struct Answer(*mut c_char);
        unsafe impl Send for Answer {}
        let answer = std::thread::Builder::new().stack_size(std::env::var("STACK").ok().and_then(|s| s.parse().ok()).unwrap_or(512) << 10).spawn(|| Answer(work())).unwrap().join().unwrap();
        let text = unsafe { CStr::from_ptr(answer.0) }.to_str().unwrap().to_string();
        unsafe { crate::pinion_free(answer.0) };
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn fits_on_a_small_stack() {
        let pairing = BASE64_STANDARD.encode(RpPairingFile::generate(NAME).to_bytes());
        let request = std::ffi::CString::new(json!({ "id": "small", "pairing": pairing, "address": "127.0.0.1", "path": "/nowhere.app" }).to_string()).unwrap();
        let same = request.clone();
        assert_eq!(on_a_small_stack(move || unsafe { crate::pinion_device(same.as_ptr()) })["error"]["kind"], "refused");
        println!("the connection fits");
        assert_eq!(on_a_small_stack(move || unsafe { crate::pinion_install(request.as_ptr(), None, std::ptr::null_mut()) })["error"]["kind"], "refused");
    }

    /// The part of an iPhone that takes apps, as far as this needs it.
    #[derive(Debug)]
    pub(crate) struct FakePhone {
        pub received: std::sync::Arc<Mutex<usize>>,
        pub ends_with: &'static str,
        /// What an app has saved, with nothing for folders.
        pub files: Files,
    }
    pub(crate) type Files = std::sync::Arc<Mutex<std::collections::BTreeMap<String, Option<Vec<u8>>>>>;

    async fn read_plist(stream: &mut tokio::io::DuplexStream) -> Option<plist::Dictionary> {
        let mut length = [0; 4];
        stream.read_exact(&mut length).await.ok()?;
        let mut data = vec![0; u32::from_be_bytes(length) as usize];
        stream.read_exact(&mut data).await.ok()?;
        plist::from_bytes(&data).ok()
    }

    async fn write_plist(stream: &mut tokio::io::DuplexStream, value: serde_json::Value) {
        let mut data = Vec::new();
        plist::to_writer_xml(&mut data, &value).unwrap();
        stream.write_all(&(data.len() as u32).to_be_bytes()).await.unwrap();
        stream.write_all(&data).await.unwrap();
    }

    impl RsdProvider for FakePhone {
        async fn connect_to_service_port(&mut self, port: u16) -> Result<Box<dyn idevice::ReadWrite>, idevice::IdeviceError> {
            let (mine, mut theirs) = tokio::io::duplex(1 << 16);
            let (received, ends_with, files) = (self.received.clone(), self.ends_with, self.files.clone());
            tokio::spawn(async move {
                read_plist(&mut theirs).await.unwrap();
                write_plist(&mut theirs, json!({ "Request": "RSDCheckin" })).await;
                write_plist(&mut theirs, json!({ "Request": "StartService" })).await;
                if port == 2 {
                    let asked = read_plist(&mut theirs).await.unwrap();
                    match asked["Command"].as_string() {
                        Some("Install") => assert_eq!(asked["PackagePath"].as_string(), Some("PublicStaging/Demo.app")),
                        Some("Uninstall") => assert_eq!(asked["ApplicationIdentifier"].as_string(), Some("com.demo")),
                        other => panic!("{other:?}"),
                    }
                    write_plist(&mut theirs, json!({ "Status": "CreatingStagingDirectory", "PercentComplete": 5 })).await;
                    write_plist(&mut theirs, if ends_with.is_empty() { json!({ "Status": "Complete" }) } else { json!({ "Error": "x", "ErrorDescription": ends_with }) }).await;
                    return;
                }
                if port == 4 {
                    while let Some(asked) = read_plist(&mut theirs).await {
                        assert_eq!(asked["Profile"].as_data(), Some(&b"profile"[..]));
                        write_plist(&mut theirs, json!({ "Status": if ends_with.is_empty() { 0 } else { 1 } })).await;
                    }
                    return;
                }
                if port == 3 {
                    let asked = read_plist(&mut theirs).await.unwrap();
                    assert!(asked["Command"].as_string() == Some("VendContainer") && asked["Identifier"].as_string() == Some("com.demo"));
                    write_plist(&mut theirs, json!({ "Status": "Complete" })).await;
                }
                let mut open: Vec<(String, usize)> = Vec::new();
                let mut header = [0; 40];
                while theirs.read_exact(&mut header).await.is_ok() {
                    let number = |i: usize| u64::from_le_bytes(header[i * 8..i * 8 + 8].try_into().unwrap());
                    let (whole, start) = (number(1), number(2));
                    let mut rest = vec![0; whole as usize - 40];
                    theirs.read_exact(&mut rest).await.unwrap();
                    *received.lock().unwrap() += (whole - start) as usize;
                    let head = (start - 40) as usize;
                    let value = |i: usize| u64::from_le_bytes(rest[i * 8..i * 8 + 8].try_into().unwrap());
                    let text = |from: usize| String::from_utf8(rest[from..head].to_vec()).unwrap();
                    // An operation, the number that goes with it, and data.
                    let (operation, code, data): (u64, Option<u64>, Vec<u8>) = {
                        let mut files = files.lock().unwrap();
                        match number(4) {
                            0x03 => {
                                let folder = format!("{}/", text(0));
                                let names: Vec<_> = files.keys().filter_map(|k| k.strip_prefix(&folder)).filter(|n| !n.contains('/')).collect();
                                (2, None, [".", ".."].iter().chain(&names).flat_map(|n| [n.as_bytes(), &[0]].concat()).collect())
                            }
                            0x0a => match files.get(&text(0)) {
                                Some(file) => {
                                    let kind = if text(0).ends_with("link") { "S_IFLNK" } else if file.is_some() { "S_IFREG" } else { "S_IFDIR" };
                                    (2, None, format!("st_size\0{}\0st_ifmt\0{kind}\0", file.as_ref().map_or(0, Vec::len)).into_bytes())
                                }
                                None => (1, Some(8), vec![]),
                            },
                            0x09 => { files.entry(text(0)).or_insert(None); (1, Some(0), vec![]) }
                            // Some files can't be read, whatever the reason.
                            0x0d if text(8).ends_with("secret") => (1, Some(10), vec![]),
                            0x0d => {
                                if value(0) == 3 { files.insert(text(8), Some(vec![])); }
                                open.push((text(8), 0));
                                (0x0e, Some(open.len() as u64 - 1), vec![])
                            }
                            0x0f => {
                                let (path, position) = &mut open[value(0) as usize];
                                let file = files[path].as_ref().unwrap();
                                let end = file.len().min(*position + value(1) as usize);
                                let part = file[*position..end].to_vec();
                                *position = end;
                                (2, None, part)
                            }
                            0x10 => {
                                let path = &open[value(0) as usize].0;
                                files.get_mut(path).unwrap().as_mut().unwrap().extend_from_slice(&rest[head..]);
                                (1, Some(0), vec![])
                            }
                            _ => (1, Some(0), vec![]),
                        }
                    };
                    let head = 40 + if code.is_some() { 8 } else { 0 };
                    for value in [number(0), head + data.len() as u64, head, number(3), operation].into_iter().chain(code) { theirs.write_all(&value.to_le_bytes()).await.unwrap(); }
                    theirs.write_all(&data).await.unwrap();
                }
            });
            Ok(Box::new(mine))
        }
    }

    pub(crate) fn fake_handshake() -> RsdHandshake {
        let service = |port| idevice::rsd::RsdService { entitlement: String::new(), port, uses_remote_xpc: false, features: None, service_version: None };
        RsdHandshake {
            services: [("com.apple.afc.shim.remote".to_string(), service(1)), ("com.apple.mobile.installation_proxy.shim.remote".to_string(), service(2)),
                ("com.apple.mobile.house_arrest.shim.remote".to_string(), service(3)), ("com.apple.misagent.shim.remote".to_string(), service(4))].into(),
            protocol_version: 1, properties: Default::default(), uuid: String::new(),
        }
    }

    #[test]
    fn removes_from_a_fake_phone() {
        let remove = |ends_with| crate::RUNTIME.block_on(async { take_off(&mut FakePhone { received: Default::default(), ends_with, files: Default::default() }, &mut fake_handshake(), "com.demo").await });
        assert!(remove("").is_ok());
        assert_eq!(remove("Not allowed").err().unwrap().kind, "remove");
    }

    #[test]
    fn renews_on_a_fake_phone() {
        let renew = |ends_with| crate::RUNTIME.block_on(async {
            let profiles = vec![BASE64_STANDARD.encode("profile"); 2];
            hand_over(&mut FakePhone { received: Default::default(), ends_with, files: Default::default() }, &mut fake_handshake(), &profiles).await
        });
        assert!(renew("").is_ok());
        assert_eq!(renew("no").err().unwrap().kind, "renew");
    }

    fn install_on_fake(name: &str, ends_with: &'static str) -> (Result<(), Problem>, usize) {
        let folder = std::env::temp_dir().join(format!("pinion-{name}/Demo.app"));
        std::fs::create_dir_all(folder.join("Frameworks/A.framework")).unwrap();
        std::fs::write(folder.join("Demo"), vec![1; 3_000_000]).unwrap();
        std::fs::write(folder.join("Frameworks/A.framework/A"), vec![2; 200_000]).unwrap();
        std::fs::write(folder.join("Empty"), []).unwrap();
        let received = std::sync::Arc::new(Mutex::new(0));
        let mut handshake = fake_handshake();
        let mut phone = FakePhone { received: received.clone(), ends_with, files: Default::default() };
        let size: usize = std::env::var("STACK").ok().and_then(|s| s.parse().ok()).unwrap_or(512);
        let result = std::thread::Builder::new().stack_size(size << 10).spawn(move || {
            let teller = Teller(None, crate::Context(std::ptr::null_mut()));
            crate::RUNTIME.block_on(async { stoppable("fake", async { send(&mut phone, &mut handshake, folder.to_str().unwrap(), teller).await }).await })
        }).unwrap().join().unwrap();
        let count = *received.lock().unwrap();
        (result.map(|_| ()), count)
    }

    #[test]
    fn installs_on_a_fake_phone() {
        let (result, received) = install_on_fake("good", "");
        result.unwrap();
        assert_eq!(received, 3_200_000);
        let problem = install_on_fake("bad", "This device has reached the maximum number of installed apps").0.unwrap_err();
        assert!(problem.kind == "install" && problem.message.contains("maximum number"), "{problem:?}");
    }

    #[test]
    fn waits_for_an_iphone_until_it_is_stopped() {
        let teller = Teller(Some(hear), crate::Context(std::ptr::null_mut()));
        crate::RUNTIME.block_on(async {
            let work = tokio::spawn(pair(Pair { id: "test".into(), pairing: None, key: None }, teller));
            while CODE.lock().unwrap().is_none() { tokio::time::sleep(Duration::from_millis(20)).await }
            let port = CODE.lock().unwrap().as_ref().unwrap().0;
            // Someone who has nothing to say doesn't end it.
            drop(TcpStream::connect(("127.0.0.1", port)).await.unwrap());
            tokio::time::sleep(Duration::from_millis(200)).await;
            assert!(!work.is_finished());
            let id = std::ffi::CString::new("test").unwrap();
            unsafe { crate::pinion_cancel(id.as_ptr()) };
            assert_eq!(work.await.unwrap().err().unwrap().kind, "cancelled");
        });
    }
}

