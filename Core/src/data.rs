//! What an app has saved, copied out of it before it's removed, and back into it once it's installed again. iOS only lets that
//! happen with apps that were signed for development, which everything from a free account is.

use std::{fs, io::{Read, Write}, path::{Path, PathBuf}};

use idevice::{IdeviceError, RsdService, afc::{AfcClient, opcode::AfcFopenMode}, house_arrest::HouseArrestClient, provider::RsdProvider, rsd::RsdHandshake};
use serde::{Deserialize, Serialize};
use serde_json::json;

use crate::{Problem, Teller, device::{Connected, Connection, connect}};

/// Everything else in an app's own folder is made by iOS.
const FOLDERS: [&str; 2] = ["Documents", "Library"];
/// These are made again when they're missing.
const USELESS: [&str; 3] = ["/Library/Caches", "/Library/SplashBoard", "/Library/Saved Application State"];
const PART: usize = 1 << 20;

#[derive(Deserialize)]
pub struct Copy {
    #[serde(flatten)]
    connection: Connection,
    /// The bundle ID that it's installed as.
    app: String,
    folder: PathBuf,
}

#[derive(Serialize, Default, Debug)]
pub struct Copied {
    files: u64,
    bytes: u64,
    /// The ones that couldn't be read or written.
    missing: Vec<String>,
}

impl Copied {
    fn add(&mut self, bytes: usize, teller: Teller) {
        let before = self.bytes / PART as u64;
        self.bytes += bytes as u64;
        if self.bytes / PART as u64 != before {
            teller.tell(json!({ "kind": "copied", "bytes": self.bytes }));
        }
    }
}

pub async fn save(request: Copy, teller: Teller) -> Result<Copied, Problem> {
    let Connected { mut adapter, mut handshake } = connect(&request.connection, teller).await?;
    copy_out(&mut adapter, &mut handshake, &request.app, &request.folder, teller).await
}

pub async fn put_back(request: Copy, teller: Teller) -> Result<Copied, Problem> {
    let Connected { mut adapter, mut handshake } = connect(&request.connection, teller).await?;
    copy_in(&mut adapter, &mut handshake, &request.app, &request.folder, teller).await
}

async fn open(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, app: &str) -> Result<AfcClient, Problem> {
    let failed = Problem::during("data");
    HouseArrestClient::connect_rsd(adapter, handshake).await.map_err(&failed)?.vend_container(app).await.map_err(&failed)
}

/// A single file that can't be had is one thing, and a lost connection another.
fn is_about_file(error: &IdeviceError) -> bool {
    matches!(error, IdeviceError::Afc(_))
}

fn local(error: std::io::Error) -> Problem {
    Problem::new("data", error.to_string())
}

async fn copy_out(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, app: &str, folder: &Path, teller: Teller) -> Result<Copied, Problem> {
    let failed = Problem::during("data");
    let mut client = open(adapter, handshake, app).await?;
    let mut copied = Copied::default();
    let mut left: Vec<String> = FOLDERS.iter().map(|f| format!("/{f}")).collect();
    while let Some(path) = left.pop() {
        let info = match client.get_file_info_raw(path.clone()).await {
            Ok(info) => info,
            Err(error) if is_about_file(&error) => {
                // An app doesn't have to have both of them.
                if !FOLDERS.contains(&&path[1..]) {
                    copied.missing.push(path);
                }
                continue;
            }
            Err(error) => return Err(failed(error)),
        };
        let place = folder.join(&path[1..]);
        match info.get("st_ifmt").map(String::as_str) {
            Some("S_IFDIR") => {
                fs::create_dir_all(&place).map_err(local)?;
                match client.list_dir(path.clone()).await {
                    Ok(names) => {
                        let inside = names.into_iter().filter(|n| n != "." && n != ".." && !n.contains('/')).map(|n| format!("{path}/{n}"));
                        left.extend(inside.filter(|p| !USELESS.contains(&p.as_str())));
                    }
                    Err(error) if is_about_file(&error) => copied.missing.push(path),
                    Err(error) => return Err(failed(error)),
                }
            }
            Some("S_IFREG") => {
                let mut file = match client.open(path.clone(), AfcFopenMode::RdOnly).await {
                    Ok(file) => file,
                    Err(error) if is_about_file(&error) => {
                        copied.missing.push(path);
                        continue;
                    }
                    Err(error) => return Err(failed(error)),
                };
                let mut output = fs::File::create(&place).map_err(local)?;
                let mut is_whole = true;
                loop {
                    match file.read_n(PART).await {
                        Ok(part) if part.is_empty() => break,
                        Ok(part) => {
                            output.write_all(&part).map_err(local)?;
                            copied.add(part.len(), teller);
                        }
                        Err(error) if is_about_file(&error) => {
                            is_whole = false;
                            break;
                        }
                        Err(error) => return Err(failed(error)),
                    }
                }
                file.close().await.map_err(&failed)?;
                if is_whole {
                    copied.files += 1;
                } else {
                    copied.missing.push(path);
                }
            }
            // Links lead to places that won't be the same afterwards.
            _ => {}
        }
    }
    Ok(copied)
}

#[derive(Deserialize)]
pub struct Send {
    #[serde(flatten)]
    connection: Connection,
    app: String,
    file: PathBuf,
}

/// Where a file goes in an app that's given one.
const INBOX: &str = "/Documents/Pinion";

/// Puts a file where an app can find it, and takes away the one from the last time.
pub async fn send(request: Send, teller: Teller) -> Result<Copied, Problem> {
    let Connected { mut adapter, mut handshake } = connect(&request.connection, teller).await?;
    drop_off(&mut adapter, &mut handshake, &request.app, &request.file, teller).await
}

async fn drop_off(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, app: &str, file: &Path, teller: Teller) -> Result<Copied, Problem> {
    let failed = Problem::during("data");
    let mut client = open(adapter, handshake, app).await?;
    match client.list_dir(INBOX).await {
        Ok(names) => {
            for name in names.iter().filter(|n| *n != "." && *n != "..") {
                let _ = client.remove(format!("{INBOX}/{name}")).await;
            }
        }
        Err(error) if is_about_file(&error) => {}
        Err(error) => return Err(failed(error)),
    }
    match client.mk_dir(INBOX).await {
        Err(error) if !is_about_file(&error) => return Err(failed(error)),
        _ => {}
    }
    let name = file.file_name().ok_or_else(|| Problem::new("internal", "No name"))?.to_string_lossy();
    let mut output = client.open(format!("{INBOX}/{name}"), AfcFopenMode::WrOnly).await.map_err(&failed)?;
    let (mut input, mut part, mut copied) = (fs::File::open(file).map_err(local)?, vec![0; PART], Copied::default());
    loop {
        let count = input.read(&mut part).map_err(local)?;
        if count == 0 {
            break;
        }
        output.write_entire(&part[..count]).await.map_err(&failed)?;
        copied.add(count, teller);
    }
    output.close().await.map_err(&failed)?;
    copied.files = 1;
    Ok(copied)
}

async fn copy_in(adapter: &mut impl RsdProvider, handshake: &mut RsdHandshake, app: &str, folder: &Path, teller: Teller) -> Result<Copied, Problem> {
    let failed = Problem::during("data");
    let mut client = open(adapter, handshake, app).await?;
    let mut copied = Copied::default();
    let mut left: Vec<String> = FOLDERS.iter().filter(|f| folder.join(f).is_dir()).map(|f| format!("/{f}")).collect();
    while let Some(path) = left.pop() {
        let place = folder.join(&path[1..]);
        if place.is_dir() {
            match client.mk_dir(path.clone()).await {
                // It says so if it's there already. If it isn't, nothing in it will work either.
                Err(error) if !is_about_file(&error) => return Err(failed(error)),
                _ => {}
            }
            for entry in fs::read_dir(&place).map_err(local)? {
                left.push(format!("{path}/{}", entry.map_err(local)?.file_name().to_string_lossy()));
            }
            continue;
        }
        let mut file = match client.open(path.clone(), AfcFopenMode::WrOnly).await {
            Ok(file) => file,
            Err(error) if is_about_file(&error) => {
                copied.missing.push(path);
                continue;
            }
            Err(error) => return Err(failed(error)),
        };
        let mut input = fs::File::open(&place).map_err(local)?;
        let mut part = vec![0; PART];
        let mut is_whole = true;
        loop {
            let count = input.read(&mut part).map_err(local)?;
            if count == 0 {
                break;
            }
            match file.write_entire(&part[..count]).await {
                Ok(()) => copied.add(count, teller),
                Err(error) if is_about_file(&error) => {
                    is_whole = false;
                    break;
                }
                Err(error) => return Err(failed(error)),
            }
        }
        file.close().await.map_err(&failed)?;
        if is_whole {
            copied.files += 1;
        } else {
            copied.missing.push(path);
        }
    }
    Ok(copied)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::device::tests::{FakePhone, Files, fake_handshake};

    #[test]
    fn copies_out_and_back() {
        let folder = std::env::temp_dir().join("pinion-data");
        let _ = fs::remove_dir_all(&folder);
        let big: Vec<u8> = (0..5_000_000u32).map(|i| i as u8).collect();
        let files: Files = Default::default();
        files.lock().unwrap().extend([
            ("/Documents", None), ("/Documents/empty", Some(vec![])), ("/Documents/a folder", None), ("/Documents/a folder/größe.bin", Some(big.clone())),
            ("/Documents/link", Some(vec![1])), ("/Documents/secret", Some(vec![2])), ("/Library", None), ("/Library/Preferences", None),
            ("/Library/Preferences/com.demo.plist", Some(b"settings".to_vec())), ("/Library/Caches", None), ("/Library/Caches/x", Some(vec![3])), ("/tmp", None),
        ].map(|(k, v): (&str, Option<Vec<u8>>)| (k.to_string(), v)));
        let phone = |files: &Files| FakePhone { received: Default::default(), ends_with: "", files: files.clone() };
        crate::RUNTIME.block_on(async {
            let copied = copy_out(&mut phone(&files), &mut fake_handshake(), "com.demo", &folder, Teller::NONE).await.unwrap();
            assert_eq!((copied.files, copied.bytes, copied.missing), (3, 5_000_008, vec!["/Documents/secret".to_string()]));
            assert!(!folder.join("Library/Caches").exists() && !folder.join("Documents/link").exists());

            let empty: Files = Default::default();
            empty.lock().unwrap().extend([("/Documents".to_string(), None), ("/Library".to_string(), None)]);
            let copied = copy_in(&mut phone(&empty), &mut fake_handshake(), "com.demo", &folder, Teller::NONE).await.unwrap();
            assert!(copied.files == 3 && copied.missing.is_empty());
            let back = empty.lock().unwrap();
            assert_eq!(back["/Documents/a folder/größe.bin"].as_ref().unwrap(), &big);
            assert_eq!(back["/Library/Preferences/com.demo.plist"].as_deref(), Some(&b"settings"[..]));
            assert_eq!(back["/Documents/empty"], Some(vec![]));
            drop(back);

            let file = std::env::temp_dir().join("Some App.ipa");
            fs::write(&file, &big).unwrap();
            for _ in 0..2 {
                drop_off(&mut phone(&empty), &mut fake_handshake(), "com.demo", &file, Teller::NONE).await.unwrap();
                assert_eq!(empty.lock().unwrap()["/Documents/Pinion/Some App.ipa"].as_ref().unwrap(), &big);
            }
        });
    }
}
