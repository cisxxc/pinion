//! What Pinion can't do by itself for people without a paid developer account: ask Apple for a certificate the way
//! Xcode does, and install through the services that a Mac uses. See `include/pinion_core.h`.

mod account;
mod data;
mod device;
mod loopback;
mod problem;

use std::{
    collections::HashMap,
    ffi::{CStr, CString, c_char, c_void},
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{LazyLock, Mutex, Once},
};

use problem::Problem;
use serde::{Serialize, de::DeserializeOwned};
use tokio::{runtime::Runtime, sync::watch};

pub type Tell = extern "C" fn(*mut c_void, *const c_char);
pub type Ask = extern "C" fn(*mut c_void, *const c_char) -> *mut c_char;

unsafe extern "C" {
    fn free(pointer: *mut c_void);
}

pub(crate) static RUNTIME: LazyLock<Runtime> = LazyLock::new(|| {
    tokio::runtime::Builder::new_multi_thread().worker_threads(2).thread_stack_size(4 << 20).enable_all().build().expect("no runtime")
});

/// Calls that are running and can be stopped, by the name Swift gave them.
static RUNNING: LazyLock<Mutex<HashMap<String, watch::Sender<bool>>>> = LazyLock::new(Default::default);

/// Swift's side of a callback. It promises that it can be used from any thread for as long as the call runs.
#[derive(Clone, Copy)]
pub struct Context(*mut c_void);
unsafe impl Send for Context {}
unsafe impl Sync for Context {}

#[derive(Clone, Copy)]
pub struct Teller(Option<Tell>, Context);

impl Teller {
    pub const NONE: Teller = Teller(None, Context(std::ptr::null_mut()));

    pub fn tell(&self, event: serde_json::Value) {
        if let (Some(tell), Ok(text)) = (self.0, CString::new(event.to_string())) {
            tell(self.1.0, text.as_ptr());
        }
    }
}

#[derive(Clone, Copy)]
pub struct Asker(Ask, Context);

impl Asker {
    /// Waits for an answer, which can take as long as someone needs to find their phone.
    pub fn ask(&self, question: serde_json::Value) -> Option<String> {
        let text = CString::new(question.to_string()).ok()?;
        let answer = (self.0)(self.1.0, text.as_ptr());
        if answer.is_null() {
            return None;
        }
        // Swift made it with strdup, so it isn't Rust's to drop.
        let said = unsafe { CStr::from_ptr(answer) }.to_string_lossy().into_owned();
        unsafe { free(answer.cast()) };
        Some(said)
    }
}

/// Runs one call from beginning to end. Nothing gets out of here but JSON, not even a panic.
fn call<Q: DeserializeOwned, A: Serialize>(
    request: *const c_char,
    work: impl AsyncFnOnce(Q) -> Result<A, Problem> + Send,
) -> *mut c_char {
    static READY: Once = Once::new();
    #[allow(deprecated)]
    READY.call_once(|| {
        let _ = rustls::crypto::ring::default_provider().install_default();
        let _ = isideload::init();
    });
    if request.is_null() {
        return std::ptr::null_mut();
    }
    let text = unsafe { CStr::from_ptr(request) }.to_string_lossy().into_owned();
    let run = AssertUnwindSafe(|| {
        // What's in it can be a password, so it mustn't end up in the message.
        let request = serde_json::from_str(&text).map_err(|e| Problem::new("internal", format!("Bad request at {}:{}", e.line(), e.column())))?;
        RUNTIME.block_on(work(request))
    });
    // The threads that Swift calls from have half a megabyte of stack, and an install alone can need most of that before it has
    // even begun. Running out of it closes the app without a word, so all of this happens on a thread with plenty.
    let answer = std::thread::scope(|scope| {
        let thread = std::thread::Builder::new().name("pinion-core".into()).stack_size(8 << 20).spawn_scoped(scope, || {
            let result = catch_unwind(run).unwrap_or_else(|_| Err(Problem::new("internal", "Something went wrong inside the core")));
            match result {
                Ok(answer) => serde_json::json!({ "ok": answer }),
                Err(problem) => serde_json::json!({ "error": problem }),
            }
        });
        thread.ok().and_then(|t| t.join().ok())
    })
    .unwrap_or_else(|| serde_json::json!({ "error": Problem::new("internal", "No thread to work on") }));
    CString::new(answer.to_string()).unwrap_or_default().into_raw()
}

/// Does some work until it's done or `pinion_cancel` is called with its name.
pub(crate) async fn stoppable<T>(id: &str, work: impl Future<Output = Result<T, Problem>>) -> Result<T, Problem> {
    let (send, mut receive) = watch::channel(false);
    RUNNING.lock().unwrap_or_else(|e| e.into_inner()).insert(id.to_string(), send);
    let result = tokio::select! {
        result = work => result,
        _ = receive.wait_for(|is_stopped| *is_stopped) => Err(Problem::new("cancelled", "Stopped")),
    };
    RUNNING.lock().unwrap_or_else(|e| e.into_inner()).remove(id);
    result
}

/// # Safety
/// `request` has to be text, and `context` whatever `ask` expects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_sign_in(request: *const c_char, ask: Ask, context: *mut c_void) -> *mut c_char {
    let asker = Asker(ask, Context(context));
    call(request, async |request| account::sign_in(request, asker).await)
}

/// # Safety
/// `request` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_prepare(request: *const c_char) -> *mut c_char {
    call(request, account::prepare)
}

/// # Safety
/// `request` has to be text, and `context` whatever `tell` expects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_pair(request: *const c_char, tell: Option<Tell>, context: *mut c_void) -> *mut c_char {
    let teller = Teller(tell, Context(context));
    call(request, async |request| device::pair(request, teller).await)
}

/// # Safety
/// `request` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_device(request: *const c_char) -> *mut c_char {
    call(request, device::look)
}

/// # Safety
/// `request` has to be text, and `context` whatever `tell` expects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_install(request: *const c_char, tell: Option<Tell>, context: *mut c_void) -> *mut c_char {
    let teller = Teller(tell, Context(context));
    call(request, async |request| device::install(request, teller).await)
}

/// # Safety
/// `request` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_remove(request: *const c_char) -> *mut c_char {
    call(request, device::remove)
}

/// # Safety
/// `request` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_renew(request: *const c_char) -> *mut c_char {
    call(request, device::renew)
}

/// # Safety
/// `request` has to be text, and `context` whatever `tell` expects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_save(request: *const c_char, tell: Option<Tell>, context: *mut c_void) -> *mut c_char {
    let teller = Teller(tell, Context(context));
    call(request, async |request| data::save(request, teller).await)
}

/// # Safety
/// `request` has to be text, and `context` whatever `tell` expects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_put_back(request: *const c_char, tell: Option<Tell>, context: *mut c_void) -> *mut c_char {
    let teller = Teller(tell, Context(context));
    call(request, async |request| data::put_back(request, teller).await)
}

/// # Safety
/// `request` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_app_ids(request: *const c_char) -> *mut c_char {
    call(request, account::app_ids)
}

/// # Safety
/// `request` has to be text, and `context` whatever `tell` expects.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_send(request: *const c_char, tell: Option<Tell>, context: *mut c_void) -> *mut c_char {
    let teller = Teller(tell, Context(context));
    call(request, async |request| data::send(request, teller).await)
}

/// # Safety
/// `request` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_loopback(request: *const c_char) -> *mut c_char {
    call(request, loopback::handle)
}

/// # Safety
/// `id` has to be text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_cancel(id: *const c_char) {
    if id.is_null() {
        return;
    }
    let id = unsafe { CStr::from_ptr(id) }.to_string_lossy();
    if let Some(stop) = RUNNING.lock().unwrap_or_else(|e| e.into_inner()).get(id.as_ref()) {
        let _ = stop.send(true);
    }
}

/// # Safety
/// `answer` has to come from one of the calls here, and can't be used afterwards.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn pinion_free(answer: *mut c_char) {
    if !answer.is_null() {
        drop(unsafe { CString::from_raw(answer) });
    }
}
