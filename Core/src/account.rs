//! Everything that's asked of Apple.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{SystemTime, UNIX_EPOCH},
};

use base64::{Engine, prelude::BASE64_STANDARD};
use isideload::{
    anisette::{AnisetteDataGenerator, remote_v3::RemoteV3AnisetteProvider},
    auth::{
        apple_account::{AppToken, AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse},
        grandslam::GrandSlam,
    },
    dev::{
        app_groups::AppGroupsApi,
        app_ids::{AppId, AppIdsApi},
        developer_session::DeveloperSession,
        devices::DevicesApi,
        teams::{DeveloperTeam, TeamsApi},
        v1::capabilities::CapabilitiesApi,
    },
    sideload::{builder::MaxCertsBehavior, cert_identity::CertificateIdentity},
    util::{callbacks::MaxCertsCallbackBox, storage::SideloadingStorage},
};
use rand::{Rng, distributions::Alphanumeric};
use rootcause::{Report, report};
use serde::{Deserialize, Serialize};
use serde_json::json;
use tokio::sync::RwLock;

use crate::{Asker, Problem};

/// What has to be kept from one call to the next: who Pinion pretends to be, and the private key. Swift has it in the keychain.
pub type State = HashMap<String, String>;

#[derive(Clone, Default)]
struct Store(Arc<Mutex<State>>);

impl Store {
    fn all(&self) -> State {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).clone()
    }
}

impl SideloadingStorage for Store {
    fn store(&self, key: &str, value: &str) -> Result<(), Report> {
        self.0.lock().unwrap_or_else(|e| e.into_inner()).insert(key.into(), value.into());
        Ok(())
    }

    fn retrieve(&self, key: &str) -> Result<Option<String>, Report> {
        Ok(self.0.lock().unwrap_or_else(|e| e.into_inner()).get(key).cloned())
    }

    fn delete(&self, key: &str) -> Result<bool, Report> {
        Ok(self.0.lock().unwrap_or_else(|e| e.into_inner()).remove(key).is_some())
    }
}

/// Lets Pinion ask for certificates without the password, until it runs out.
#[derive(Clone, Serialize, Deserialize)]
pub struct Session {
    token: String,
    duration: u64,
    expiry: u64,
    adsid: String,
}

#[derive(Serialize)]
struct Team {
    id: String,
    name: String,
    #[serde(rename = "isFree")]
    is_free: bool,
}

impl From<&DeveloperTeam> for Team {
    fn from(team: &DeveloperTeam) -> Self {
        Team {
            id: team.team_id.clone(),
            name: team.name.clone().unwrap_or_default(),
            // Apple calls the free ones "Xcode Free Provisioning Program" in some places, and has no type for it in others.
            is_free: !team.r#type.as_deref().is_some_and(|t| ["Company/Organization", "Individual", "In-House"].contains(&t)) || team.name.as_deref().is_some_and(|n| n.ends_with("(Personal Team)")),
        }
    }
}

fn provider(store: &Store, server: &Option<String>) -> Result<RemoteV3AnisetteProvider, Report> {
    let provider = RemoteV3AnisetteProvider::default_provider()?.set_storage(Box::new(store.clone()));
    Ok(match server {
        Some(server) => provider.set_url(server),
        None => provider,
    })
}

// MARK: Signing in

#[derive(Deserialize)]
pub struct SignIn {
    email: String,
    password: String,
    #[serde(default)]
    state: State,
    server: Option<String>,
}

#[derive(Serialize)]
pub struct SignedIn {
    session: Session,
    state: State,
    teams: Vec<Team>,
}

/// What Swift answers when it's asked for a code.
#[derive(Deserialize)]
struct Answer {
    code: Option<String>,
    sms: Option<u32>,
    #[serde(default)]
    devices: bool,
    #[serde(default)]
    again: bool,
}

fn answer(text: Option<String>) -> TwoFactorCallbackResponse {
    let Some(answer) = text.and_then(|t| serde_json::from_str::<Answer>(&t).ok()) else { return TwoFactorCallbackResponse::Abort };
    match answer {
        Answer { code: Some(code), .. } => TwoFactorCallbackResponse::SubmitCode(code),
        Answer { sms: Some(id), .. } => TwoFactorCallbackResponse::SendSms(id),
        Answer { devices: true, .. } => TwoFactorCallbackResponse::SendToDevices,
        Answer { again: true, .. } => TwoFactorCallbackResponse::ResendCode,
        _ => TwoFactorCallbackResponse::Abort,
    }
}

pub async fn sign_in(request: SignIn, asker: Asker) -> Result<SignedIn, Problem> {
    let store = Store(Arc::new(Mutex::new(request.state)));
    let ask = move |question: TwoFactorCallbackParams| async move {
        let question = json!({
            "problem": question.last_error, "isUnsure": question.unknown, "isSMS": question.sms, "chosen": question.selected_number_id,
            "numbers": question.numbers.iter().map(|n| json!({ "id": n.id, "number": n.number_with_dial_code })).collect::<Vec<_>>(),
        });
        let said = tokio::task::spawn_blocking(move || asker.ask(question)).await.map_err(|_| report!("The question went unanswered"))?;
        Ok::<_, Report>(answer(said))
    };
    // Apple writes addresses in small letters, and the private key is kept under it.
    let email = request.email.trim().to_lowercase();
    let mut account = AppleAccount::builder(&email).anisette_provider(provider(&store, &request.server)?).login(&request.password, ask).await?;
    let mut developer = DeveloperSession::from_account(&mut account).await?;
    let teams = developer.list_teams().await?;
    if teams.is_empty() {
        return Err(Problem::new("noTeam", "This Apple Account has no developer team yet"));
    }
    Ok(SignedIn {
        session: Session { token: developer.token.token.clone(), duration: developer.token.duration, expiry: developer.token.expiry, adsid: developer.adsid.clone() },
        state: store.all(),
        teams: teams.iter().map(Team::from).collect(),
    })
}

// MARK: Certificates and profiles

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Prepare {
    email: String,
    session: Session,
    #[serde(default)]
    state: State,
    server: Option<String>,
    team: String,
    udid: String,
    device_name: String,
    /// The app first, and then its extensions.
    bundles: Vec<Bundle>,
    /// Someone agreed to end another certificate, if there can't be one more.
    #[serde(default)]
    replaces_certificate: bool,
}

#[derive(Deserialize)]
struct Bundle {
    id: String,
    name: String,
    /// The permissions it asks for, without what it asks for in them.
    #[serde(default)]
    permissions: Vec<String>,
}

const GROUPS: &str = "com.apple.security.application-groups";
/// Everyone gets these, so there's no need to ask.
const USUAL: [&str; 5] = ["application-identifier", "com.apple.developer.team-identifier", "keychain-access-groups", "get-task-allow", GROUPS];

#[derive(Serialize)]
pub struct Prepared {
    p12: String,
    password: String,
    profiles: Vec<String>,
    #[serde(rename = "appIDs")]
    app_ids: AppIDs,
    /// Extensions that had to do without a profile of their own, because there are no app IDs left this week.
    without: Vec<String>,
    /// Permissions that couldn't be had. The app may still work without them.
    problems: Vec<String>,
    state: State,
}

#[derive(Serialize)]
pub struct AppIDs {
    /// How many more can be made this week. Missing for paid teams, which have no limit.
    left: Option<i64>,
    max: Option<u64>,
    known: Vec<KnownID>,
}

#[derive(Serialize)]
struct KnownID {
    id: String,
    name: String,
    /// In seconds since 1970. After that it can be made again, or another one in its place.
    #[serde(skip_serializing_if = "Option::is_none")]
    ends: Option<u64>,
}

impl From<&AppId> for KnownID {
    fn from(app_id: &AppId) -> Self {
        let ends = app_id.expiration_date.and_then(|d| SystemTime::from(d).duration_since(UNIX_EPOCH).ok()).map(|d| d.as_secs());
        KnownID { id: app_id.identifier.clone(), name: app_id.name.clone(), ends }
    }
}

#[derive(Deserialize)]
pub struct List {
    session: Session,
    #[serde(default)]
    state: State,
    server: Option<String>,
    team: String,
}

/// Every app ID that the account has at the moment.
pub async fn app_ids(request: List) -> Result<AppIDs, Problem> {
    let store = Store(Arc::new(Mutex::new(request.state)));
    let mut developer = developer(&store, &request.server, request.session).await?;
    let teams = developer.list_teams().await.map_err(signed_out)?;
    let team = teams.iter().find(|t| t.team_id == request.team).ok_or_else(|| Problem::new("noTeam", "This Apple Account has no developer team"))?;
    let all = developer.list_app_ids(team, None).await?;
    Ok(AppIDs { left: all.available_quantity, max: all.max_quantity, known: all.app_ids.iter().map(KnownID::from).collect() })
}

async fn developer(store: &Store, server: &Option<String>, session: Session) -> Result<DeveloperSession, Problem> {
    let anisette = AnisetteDataGenerator::new(Arc::new(RwLock::new(provider(store, server)?)));
    let client = GrandSlam::new(anisette.get_client_info().await?, false, None).await?;
    let token = AppToken { token: session.token, duration: session.duration, expiry: session.expiry };
    Ok(DeveloperSession::new(token, session.adsid, client.into(), anisette))
}

pub async fn prepare(request: Prepare) -> Result<Prepared, Problem> {
    let store = Store(Arc::new(Mutex::new(request.state)));
    let mut developer = developer(&store, &request.server, request.session).await?;

    let teams = developer.list_teams().await.map_err(signed_out)?;
    let team = teams.iter().find(|t| t.team_id == request.team).or(teams.first()).ok_or_else(|| Problem::new("noTeam", "This Apple Account has no developer team"))?;
    developer.ensure_device_registered(team, &request.device_name, &request.udid, None).await?;

    let behaviour: MaxCertsBehavior<MaxCertsCallbackBox> = if request.replaces_certificate { MaxCertsBehavior::Revoke } else { MaxCertsBehavior::Error };
    let identity = CertificateIdentity::retrieve("Pinion", &request.email.trim().to_lowercase(), &mut developer, team, &store, &behaviour).await.map_err(|report| {
        let problem = Problem::from(report);
        // Free accounts only get one or two at a time, and whatever has the others stops working once they're ended.
        if problem.code == Some(7460) { Problem { kind: "tooManyCertificates".into(), ..problem } } else { problem }
    })?;

    let known = developer.list_app_ids(team, None).await?;
    let find = |id: &str| known.app_ids.iter().find(|a| a.identifier.eq_ignore_ascii_case(id)).cloned();
    let (chosen, without) = choose(&request.bundles, |id| find(id).is_some(), known.available_quantity);
    let missing = chosen.iter().filter(|b| find(&b.id).is_none()).count() as i64;
    if chosen.is_empty() {
        return Err(Problem::new("tooManyAppIDs", "No app IDs left"));
    }

    let (mut profiles, mut problems) = (Vec::new(), Vec::new());
    let mut ids: Vec<KnownID> = known.app_ids.iter().map(KnownID::from).collect();
    // The app and its extensions share one, whatever theirs was called. It's the first thing in most that share anything at all.
    let group = match request.bundles.iter().any(|b| b.permissions.iter().any(|p| p == GROUPS)) {
        true => match developer.ensure_app_group(team, &request.bundles[0].name, &format!("group.{}", request.bundles[0].id), None).await {
            Ok(group) => Some(group),
            Err(report) => {
                problems.push(Problem::from(report).message);
                None
            }
        },
        false => None,
    };
    for bundle in chosen {
        let mut app_id: AppId = match find(&bundle.id) {
            Some(app_id) => app_id,
            None => {
                let new = developer.add_app_id(team, &bundle.name, &bundle.id, None).await?;
                ids.push(KnownID::from(&new));
                new
            }
        };
        if let Some(group) = group.as_ref().filter(|_| bundle.permissions.iter().any(|p| p == GROUPS)) {
            let result = async {
                app_id.ensure_group_feature(&mut developer, team).await?;
                developer.assign_app_group(team, group, &app_id, None).await
            };
            if let Err(report) = result.await {
                problems.push(Problem::from(report).message);
            }
        }
        let special: plist::Dictionary = bundle.permissions.iter().filter(|p| !USUAL.contains(&p.as_str())).map(|p| (p.clone(), plist::Value::Boolean(true))).collect();
        if !special.is_empty() {
            // It sets all of them at once, so the usual one for groups has to be in there.
            let mut all = special;
            if group.is_some() && bundle.permissions.iter().any(|p| p == GROUPS) {
                all.insert(GROUPS.into(), plist::Value::Boolean(true));
            }
            if let Err(report) = developer.v1_apply_capabilities_for_entitlements(team, &app_id, &all).await {
                problems.push(Problem::from(report).message);
            }
        }
        let profile = developer.download_team_provisioning_profile(team, &app_id, None).await?;
        profiles.push(BASE64_STANDARD.encode(AsRef::<[u8]>::as_ref(&profile.encoded_profile)));
    }

    let password: String = rand::thread_rng().sample_iter(&Alphanumeric).take(24).map(char::from).collect();
    Ok(Prepared {
        p12: BASE64_STANDARD.encode(identity.as_p12(&password).await?),
        password,
        profiles,
        app_ids: AppIDs { left: known.available_quantity.map(|left| left - missing), max: known.max_quantity, known: ids },
        without,
        problems,
        state: store.all(),
    })
}

/// The app comes first, and its extensions only get app IDs of their own while there are any left.
fn choose<'a>(bundles: &'a [Bundle], is_known: impl Fn(&str) -> bool, left: Option<i64>) -> (Vec<&'a Bundle>, Vec<String>) {
    let mut left = left.unwrap_or(i64::MAX);
    let (mut chosen, mut without) = (Vec::new(), Vec::new());
    for (index, bundle) in bundles.iter().enumerate() {
        if is_known(&bundle.id) {
            chosen.push(bundle);
        } else if left > 0 {
            left -= 1;
            chosen.push(bundle);
        } else if index == 0 {
            return (vec![], vec![]);
        } else {
            without.push(bundle.id.clone());
        }
    }
    (chosen, without)
}

/// Apple doesn't say in so many words that a session is over.
fn signed_out(report: Report) -> Problem {
    let problem = Problem::from(report);
    let is_over = matches!(problem.code, Some(1100 | -22406 | -20101 | -80000)) || problem.message.contains("401") || problem.message.to_lowercase().contains("session");
    if is_over { Problem { kind: "signedOut".into(), ..problem } } else { problem }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn understands_answers() {
        assert!(matches!(answer(Some(r#"{"code":"123456"}"#.into())), TwoFactorCallbackResponse::SubmitCode(code) if code == "123456"));
        assert!(matches!(answer(Some(r#"{"sms":2}"#.into())), TwoFactorCallbackResponse::SendSms(2)));
        assert!(matches!(answer(Some(r#"{"devices":true}"#.into())), TwoFactorCallbackResponse::SendToDevices));
        assert!(matches!(answer(Some(r#"{"again":true}"#.into())), TwoFactorCallbackResponse::ResendCode));
        assert!(matches!(answer(Some("{}".into())), TwoFactorCallbackResponse::Abort));
        assert!(matches!(answer(None), TwoFactorCallbackResponse::Abort));
    }

    #[test]
    fn keeps_what_it_is_given() {
        let store = Store::default();
        store.store_data("a/key", b"secret").unwrap();
        assert_eq!(store.retrieve_data("a/key").unwrap().unwrap(), b"secret");
        assert_eq!(store.all().len(), 1);
        assert!(store.delete("a/key").unwrap() && !store.delete("a/key").unwrap());
    }

    #[test]
    fn shares_out_app_ids() {
        let bundles = ["a", "a.b", "a.c"].map(|id| Bundle { id: id.into(), name: id.into(), permissions: vec![] });
        let count = |known: &'static [&str], left| {
            let (chosen, without) = choose(&bundles, |id| known.contains(&id), left);
            (chosen.len(), without)
        };
        assert_eq!(count(&[], None), (3, vec![]));
        assert_eq!(count(&[], Some(2)), (2, vec!["a.c".to_string()]));
        assert_eq!(count(&["a", "a.c"], Some(0)), (2, vec!["a.b".to_string()]));
        assert_eq!(count(&["a.b"], Some(0)), (0, vec![]));
    }

    extern "C" fn no_answer(_: *mut std::ffi::c_void, _: *const std::ffi::c_char) -> *mut std::ffi::c_char {
        std::ptr::null_mut()
    }

    /// Needs the internet. Goes all the way to Apple, which has never heard of this account.
    #[test]
    #[ignore]
    fn is_turned_away_by_apple() {
        let request = std::ffi::CString::new(r#"{"email":"nobody-at-all@pinion.invalid","password":"not a password"}"#).unwrap();
        let answer = unsafe { crate::pinion_sign_in(request.as_ptr(), no_answer, std::ptr::null_mut()) };
        let text = unsafe { std::ffi::CStr::from_ptr(answer) }.to_string_lossy().into_owned();
        unsafe { crate::pinion_free(answer) };
        println!("{text}");
        let answer: serde_json::Value = serde_json::from_str(&text).unwrap();
        assert_eq!(answer["error"]["kind"], "auth");
    }

    #[test]
    fn tells_free_teams_apart() {
        let team = |name: &str, kind: Option<&str>| Team::from(&DeveloperTeam { name: Some(name.into()), team_id: "T".into(), r#type: kind.map(Into::into), status: None }).is_free;
        assert!(team("Robin (Personal Team)", Some("Individual")) && team("Robin", None));
        assert!(!team("Robin Ltd", Some("Company/Organization")));
    }
}
