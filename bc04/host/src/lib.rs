//! nool-host: runs Nool's logos-core-nim modules inside a Basecamp 0.4.x backend.
//!
//! Basecamp 0.4.x has no logosd: a UI app's backend is a Qt core module on liblogos. Nool's
//! modules are logos-core-nim modules (`nool_module`, the hub, in Rust; `nool_backend`,
//! the view's session, in C++), which speak the module ABI of the SDKs: `_MODULE_init` with a
//! Runtime Control binding and a publish callback, `_MODULE_dispatch` with CBOR, and routes to
//! other modules. This crate is the Runtime for exactly those two, in one process:
//!
//! - the backend's route to `nool_module` is a direct call into the hub;
//! - the hub's route to `delivery_module` v1 is translated, here, onto Basecamp 0.4.x's
//!   `delivery_module` (createNode/start/subscribe/send and its messageReceived events), which
//!   the Qt shim calls for us through [`Hooks::delivery`];
//! - the backend's events go to the view through [`Hooks::view_event`].
//!
//! Routes never expire, are never revoked, and every module may call every method: both modules
//! ship in one package and nothing else can reach them.
//!
//! Threads: events are delivered on one pump thread, in publish order, never on the publisher's
//! thread (a module may not be re-entered from its own publish). Calls run on the caller's thread.

mod delivery;
#[allow(clippy::all)]
#[path = "delivery_types.rs"]
mod delivery_types;
mod ffi;
mod original;

use std::ffi::{CStr, CString, c_char, c_void};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::thread::JoinHandle;

use logos_sdk::abi::{
    LOGOS_OK, LOGOS_ROUTE_VTABLE_ABI_VERSION,
    LOGOS_RUNTIME_CONTROL_VTABLE_ABI_VERSION, LogosAsyncCall, LogosAsyncCallbacks, LogosAsyncOptions,
    LogosErrorCode, LogosEventHandler, LogosInvocationAccess, LogosInvocationContext,
    LogosModuleContext, LogosModuleInitInput, LogosResult, LogosRouteEndHandler, LogosRouteHandle,
    LogosRouteVtable, LogosRuntimeControlBinding, LogosRuntimeControlVtable,
    LogosSubscriptionEndHandler, LogosSubscriptionId,
};
use logos_sdk::failure::{ErrorCode, Failure};
use logos_sdk::provider::{decode_request, encode_checked_response, read_status};
use logos_sdk::runtime_control::logos::runtime as rt;
use logos_sdk::runtime_control::logos::runtime_control as rc;
use logos_sdk::typed::BoundedText;

pub use ffi::Hooks;
pub use ffi::nool_host_delivery_message as ffi_delivery_message;

// -- the two modules ----------------------------------------------------------------------------

type InitFn =
    unsafe extern "C" fn(*const LogosModuleInitInput, *mut *mut LogosModuleContext) -> LogosResult;
type DestroyFn = unsafe extern "C" fn(*mut LogosModuleContext);
type FreeFn = unsafe extern "C" fn(*mut LogosModuleContext, *mut c_void);
type DispatchFn = unsafe extern "C" fn(
    *mut LogosModuleContext,
    *const c_char,
    *const u8,
    usize,
    *mut *mut u8,
    *mut usize,
) -> LogosResult;

/// Which module a binding, publish callback or route belongs to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Who {
    Hub,
    /// The session of one side of the window, 0 or 1.
    Side(usize),
}

/// What a route reaches.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Target {
    Hub,
    Delivery,
}

struct Module {
    name: &'static str,
    // Dropped last: the functions below live in it.
    _lib: libloading::Library,
    ctx: *mut LogosModuleContext,
    destroy: DestroyFn,
    free: FreeFn,
    dispatch: DispatchFn,
}

// SAFETY: a shared-mode instance is callable from any thread (INTERFACE §2.6).
unsafe impl Send for Module {}
// SAFETY: as above.
unsafe impl Sync for Module {}

impl Module {
    /// Loads `path` and initialises the instance with `input`.
    ///
    /// # Safety
    ///
    /// `input` must stay valid, with everything it points to, until [`Module::destroy`].
    unsafe fn load(
        path: &Path,
        name: &'static str,
        input: &LogosModuleInitInput,
    ) -> Result<Module, String> {
        // SAFETY: loading a module library runs its initialisers, which the SDKs keep inert.
        let lib = unsafe { libloading::Library::new(path) }
            .map_err(|e| format!("load {}: {e}", path.display()))?;
        let sym = |kind: &str| format!("logos_{name}_MODULE_{kind}\0");
        // SAFETY: the symbols have the ABI's signatures (INTERFACE §2.6).
        let (init, destroy, free, dispatch) = unsafe {
            let init: InitFn = *lib.get(sym("init").as_bytes()).map_err(|e| e.to_string())?;
            let destroy: DestroyFn =
                *lib.get(sym("destroy").as_bytes()).map_err(|e| e.to_string())?;
            let free: FreeFn = *lib.get(sym("free").as_bytes()).map_err(|e| e.to_string())?;
            let dispatch: DispatchFn =
                *lib.get(sym("dispatch").as_bytes()).map_err(|e| e.to_string())?;
            (init, destroy, free, dispatch)
        };
        let mut ctx: *mut LogosModuleContext = std::ptr::null_mut();
        // SAFETY: `input` is valid per the caller; `ctx` is writable.
        let r = unsafe { init(input, &mut ctx) };
        if r.code != LOGOS_OK {
            // SAFETY: the status the module just returned.
            let f = unsafe { read_status(r) }.err().unwrap_or_else(|| Failure::module("init failed"));
            return Err(format!("{name} init: {}", describe(&f)));
        }
        Ok(Module { name, _lib: lib, ctx, destroy, free, dispatch })
    }

    /// One call, by bare method name, with the request's CBOR. The response is copied out.
    fn call(&self, method: &str, params: &[u8]) -> Result<Vec<u8>, Failure> {
        let c_method = CString::new(method)
            .map_err(|_| Failure::new(ErrorCode::InvalidParams, "method contains NUL"))?;
        let mut out: *mut u8 = std::ptr::null_mut();
        let mut out_len = 0usize;
        // SAFETY: a live instance; the buffers are valid for the call.
        let r = unsafe {
            (self.dispatch)(self.ctx, c_method.as_ptr(), params.as_ptr(), params.len(), &mut out, &mut out_len)
        };
        if r.code != LOGOS_OK {
            // SAFETY: the status the module just returned.
            return Err(unsafe { read_status(r) }
                .err()
                .unwrap_or_else(|| Failure::module(format!("{}.{method} failed", self.name))));
        }
        let bytes = if out.is_null() {
            Vec::new()
        } else {
            // SAFETY: the module returned `out_len` readable bytes at `out`.
            unsafe { std::slice::from_raw_parts(out, out_len) }.to_vec()
        };
        if !out.is_null() {
            // SAFETY: a response buffer this instance returned, released once.
            unsafe { (self.free)(self.ctx, out.cast()) };
        }
        Ok(bytes)
    }

    fn destroy(&self) {
        // SAFETY: destroyed once, by `Inner::stop`.
        unsafe { (self.destroy)(self.ctx) };
    }
}

pub(crate) fn describe(f: &Failure) -> String {
    match f.message() {
        Some(m) => format!("{:?}: {m}", f.code()),
        None => format!("{:?}", f.code()),
    }
}

// -- the host -----------------------------------------------------------------------------------

/// An event on its way to subscribers (or to the view).
enum Event {
    /// Published by the hub, or emulated for delivery: to the routes onto `from`.
    Module { from: Target, name: String, data: Vec<u8> },
    /// Published by the backend of a side: to its view.
    View { side: usize, name: CString, data: Vec<u8> },
    Stop,
}

struct Sub {
    id: LogosSubscriptionId,
    route: u64,
    target: Target,
    event: String,
    handler: LogosEventHandler,
    user_data: usize,
}

pub(crate) struct Inner {
    hooks: Hooks,
    hub: OnceLock<Module>,
    sides: [OnceLock<Module>; 2],
    /// The second side's, which is loaded when there is one.
    backend_lib: PathBuf,
    ui_state: PathBuf,
    opening: Mutex<()>,
    subs: Mutex<Vec<Sub>>,
    next_id: AtomicU64,
    events: Mutex<Option<Sender<Event>>>,
    stopping: AtomicBool,
    pub(crate) delivery: delivery::Delivery,
    // Stable addresses handed to the modules.
    bindings: Mutex<Vec<Box<Binding>>>,
}

/// What a module's Runtime Control binding and publish callback point back to.
struct Binding {
    rc: LogosRuntimeControlBinding,
    inner: *const Inner,
    who: Who,
}

// SAFETY: read-only after creation; `inner` outlives every module (destroyed first).
unsafe impl Send for Binding {}

/// The host: both modules and their Runtime. Dropping it stops them.
pub struct Host {
    inner: Arc<Inner>,
    pump: Option<JoinHandle<()>>,
}

impl Host {
    /// Loads and initialises the hub, then the backend (which opens its route to the hub on its
    /// `start` method, not here). State lives under `state_dir/{hub,ui}`.
    pub fn start(hub_lib: &Path, backend_lib: &Path, state_dir: &Path, hooks: Hooks) -> Result<Host, String> {
        let (tx, rx) = channel();
        let inner = Arc::new(Inner {
            hooks,
            hub: OnceLock::new(),
            sides: Default::default(),
            backend_lib: backend_lib.into(),
            ui_state: state_dir.join("ui"),
            opening: Mutex::new(()),
            subs: Mutex::new(Vec::new()),
            next_id: AtomicU64::new(1),
            events: Mutex::new(Some(tx)),
            stopping: AtomicBool::new(false),
            delivery: delivery::Delivery::new(),
            bindings: Mutex::new(Vec::new()),
        });
        let pump = {
            let inner = Arc::clone(&inner);
            std::thread::Builder::new()
                .name("nool-host-events".into())
                .spawn(move || pump(&inner, rx))
                .map_err(|e| format!("spawn the event thread: {e}"))?
        };
        let host = Host { inner, pump: Some(pump) };
        host.load(Who::Hub, hub_lib, &state_dir.join("hub"))?;
        host.load(Who::Side(0), backend_lib, &host.inner.ui_state)?;
        Ok(host)
    }

    fn load(&self, who: Who, lib: &Path, state: &Path) -> Result<(), String> {
        std::fs::create_dir_all(state).map_err(|e| format!("create {}: {e}", state.display()))?;
        let binding = Box::new(Binding {
            rc: LogosRuntimeControlBinding { vtable: &RC_VTABLE, state: std::ptr::null_mut() },
            inner: Arc::as_ptr(&self.inner),
            who,
        });
        let bptr: *const Binding = &*binding;
        // The binding's state is the binding itself; the box never moves.
        // SAFETY: `bptr` is the live box; nothing else aliases it mutably.
        unsafe { (*bptr.cast_mut()).rc.state = bptr.cast_mut().cast() };
        self.inner.lock_bindings().push(binding);
        // The init input only needs to live through init (the SDK copies what it keeps), but the
        // strings it points to are kept with the binding's lifetime anyway.
        let state_c = CString::new(state.to_string_lossy().as_bytes())
            .map_err(|_| "state dir contains NUL".to_string())?;
        let input = LogosModuleInitInput {
            abi_version: logos_sdk::abi::LOGOS_MODULE_INIT_ABI_VERSION,
            struct_size: std::mem::size_of::<LogosModuleInitInput>(),
            // SAFETY: `bptr` is live (see above).
            runtime_control: unsafe { &(*bptr).rc },
            publish_user_data: bptr.cast_mut().cast(),
            publish: Some(publish_cb),
            state_dir: state_c.as_ptr(),
            configuration_cbor: std::ptr::null(),
            configuration_cbor_len: 0,
            invocation_access: LogosInvocationAccess {
                state: bptr.cast_mut().cast(),
                current: Some(no_invocation),
            },
        };
        let (name, slot) = match who {
            Who::Hub => ("nool_module", &self.inner.hub),
            Who::Side(n) => ("nool_backend", &self.inner.sides[n]),
        };
        // SAFETY: `input` and what it points to are valid; bindings outlive the module.
        let module = unsafe { Module::load(lib, name, &input) }?;
        std::mem::forget(state_c); // the SDK may keep the pointer (cheap: two strings per host)
        let _ = slot.set(module);
        self.inner.log(&format!("nool-host: {name} loaded from {}", lib.display()));
        Ok(())
    }

    /// A view call: one of the backend's methods, by bare name, with its request's CBOR.
    pub fn call(&self, method: &str, params: &[u8]) -> Result<Vec<u8>, Failure> {
        self.call_side(0, method, params)
    }

    /// The same on a side: the second has a session of its own, from its first call on.
    pub fn call_side(&self, side: usize, method: &str, params: &[u8]) -> Result<Vec<u8>, Failure> {
        if self.inner.stopping.load(Ordering::Acquire) {
            return Err(Failure::new(ErrorCode::NotReady, "nool is stopping"));
        }
        let slot = self.inner.sides.get(side).ok_or_else(|| Failure::new(ErrorCode::InvalidParams, "no such side"))?;
        if slot.get().is_none() && side > 0 {
            let _one = self.inner.opening.lock().unwrap_or_else(|p| p.into_inner());
            if slot.get().is_none() {
                self.load(Who::Side(side), &self.inner.backend_lib, &self.inner.ui_state).map_err(Failure::module)?;
            }
        }
        match slot.get() {
            Some(b) => b.call(method, params),
            None => Err(Failure::new(ErrorCode::NotReady, "the backend is not loaded")),
        }
    }

    /// The same for one of the hub's own methods, which the view does not reach.
    pub fn call_hub(&self, method: &str, params: &[u8]) -> Result<Vec<u8>, Failure> {
        if self.inner.stopping.load(Ordering::Acquire) {
            return Err(Failure::new(ErrorCode::NotReady, "nool is stopping"));
        }
        match self.inner.hub.get() {
            Some(h) => h.call(method, params),
            None => Err(Failure::new(ErrorCode::NotReady, "the hub is not loaded")),
        }
    }

    pub(crate) fn inner(&self) -> &Arc<Inner> {
        &self.inner
    }

    /// Destroys the backend, then the hub (which still needs delivery while it flushes), then
    /// stops the event thread.
    pub fn stop(&mut self) {
        if self.inner.stopping.swap(true, Ordering::AcqRel) {
            return;
        }
        // The shim refuses delivery calls once it is stopping, so the starter ends promptly.
        self.inner.delivery.join_starter();
        // One that is being opened is open by then.
        drop(self.inner.opening.lock());
        self.inner.sides.iter().filter_map(OnceLock::get).for_each(Module::destroy);
        if let Some(h) = self.inner.hub.get() {
            h.destroy();
        }
        self.inner.send(Event::Stop);
        if let Some(p) = self.pump.take() {
            let _ = p.join();
        }
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        self.stop();
    }
}

impl Inner {
    fn lock_bindings(&self) -> MutexGuard<'_, Vec<Box<Binding>>> {
        self.bindings.lock().unwrap_or_else(|p| p.into_inner())
    }

    fn lock_subs(&self) -> MutexGuard<'_, Vec<Sub>> {
        self.subs.lock().unwrap_or_else(|p| p.into_inner())
    }

    fn send(&self, ev: Event) {
        if let Some(tx) = self.events.lock().unwrap_or_else(|p| p.into_inner()).as_ref() {
            let _ = tx.send(ev);
        }
    }

    pub(crate) fn log(&self, line: &str) {
        self.hooks.log(line);
    }

    /// An emulated delivery event, to the hub's subscriptions.
    pub(crate) fn delivery_event(&self, name: &str, data: Vec<u8>) {
        self.send(Event::Module { from: Target::Delivery, name: name.to_string(), data });
    }

    pub(crate) fn hooks(&self) -> &Hooks {
        &self.hooks
    }

    fn fresh_id(&self) -> u64 {
        self.next_id.fetch_add(1, Ordering::Relaxed)
    }
}

/// The event thread: delivers in publish order, outside every lock.
fn pump(inner: &Inner, rx: Receiver<Event>) {
    while let Ok(ev) = rx.recv() {
        match ev {
            Event::Stop => break,
            Event::View { side, name, data } => inner.hooks.view_event(side, &name, &data),
            Event::Module { from, name, data } => {
                let targets: Vec<(LogosEventHandler, usize)> = inner
                    .lock_subs()
                    .iter()
                    .filter(|s| s.target == from && event_matches(&s.event, &name))
                    .map(|s| (s.handler, s.user_data))
                    .collect();
                let Ok(c_name) = CString::new(name) else { continue };
                for (handler, ud) in targets {
                    // SAFETY: the subscriber's handler and user data, live until it unsubscribes
                    // (which the SDK does only after its handlers stop being called).
                    unsafe { handler(c_name.as_ptr(), data.as_ptr(), data.len(), ud as *mut c_void) };
                }
            }
        }
    }
}

/// Event ids are qualified (`nool.frame_event`); a subscription may name it bare.
fn event_matches(subscribed: &str, published: &str) -> bool {
    subscribed == published || published.rsplit('.').next() == Some(subscribed)
}

// -- callbacks the modules call -----------------------------------------------------------------

unsafe extern "C" fn no_invocation(_: *mut c_void) -> *const LogosInvocationContext {
    std::ptr::null()
}

unsafe extern "C" fn publish_cb(
    user_data: *mut c_void,
    event_name: *const c_char,
    cbor: *const u8,
    len: usize,
) -> LogosErrorCode {
    // SAFETY: `user_data` is the publisher's `Binding`; the name and bytes are valid for the call.
    let (b, name, data) = unsafe {
        let b = &*user_data.cast::<Binding>();
        let name = CStr::from_ptr(event_name);
        let data = if len == 0 { Vec::new() } else { std::slice::from_raw_parts(cbor, len).to_vec() };
        (b, name, data)
    };
    // SAFETY: the host outlives its modules.
    let inner = unsafe { &*b.inner };
    match b.who {
        Who::Side(side) => inner.send(Event::View { side, name: name.to_owned(), data }),
        Who::Hub => inner.send(Event::Module {
            from: Target::Hub,
            name: name.to_string_lossy().into_owned(),
            data,
        }),
    }
    LOGOS_OK
}

// -- Runtime Control ------------------------------------------------------------------------------

static RC_VTABLE: LogosRuntimeControlVtable = LogosRuntimeControlVtable {
    abi_version: LOGOS_RUNTIME_CONTROL_VTABLE_ABI_VERSION,
    struct_size: std::mem::size_of::<LogosRuntimeControlVtable>(),
    call: Some(rc_call),
    release_response: Some(rc_release_response),
    subscribe: Some(rc_subscribe),
    unsubscribe: Some(rc_unsubscribe),
    materialize_route: Some(rc_materialize_route),
    connect_remote: Some(rc_connect_remote),
    release: Some(rc_release),
    prepare_call: Some(rc_prepare_call),
    observe_subscription_end: Some(rc_observe_subscription_end),
};

/// The binding a Runtime Control function was called on.
unsafe fn binding<'a>(b: *const LogosRuntimeControlBinding) -> (&'a Inner, Who) {
    // SAFETY: `b` is the `rc` field of a live `Binding` whose state points to that `Binding`.
    unsafe {
        let binding = &*(*b).state.cast::<Binding>();
        (&*binding.inner, binding.who)
    }
}

fn fail(code: ErrorCode, msg: &str) -> LogosResult {
    logos_sdk::diag::failure_result(&Failure::new(code, msg.to_string()))
}

fn fail_with(f: &Failure) -> LogosResult {
    logos_sdk::diag::failure_result(f)
}

/// Hands `bytes` to the caller as a response it releases with `release_response`.
unsafe fn give(bytes: Vec<u8>, out: *mut *mut u8, out_len: *mut usize) {
    let boxed = bytes.into_boxed_slice();
    let len = boxed.len();
    let ptr = Box::into_raw(boxed).cast::<u8>();
    // SAFETY: the caller's out-pointers are writable.
    unsafe {
        *out = ptr;
        *out_len = len;
    }
}

unsafe fn take_back(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        // SAFETY: a buffer `give` produced, released once.
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
}

fn bt<const MIN: u64, const MAX: u64>(s: &str) -> BoundedText<MIN, MAX> {
    BoundedText::new(s).unwrap_or_else(|_| BoundedText::new("x").expect("a valid literal"))
}

fn record(target: Target, consumer: Who, route_id: &str) -> rc::RouteRecord {
    let module = match target {
        Target::Hub => "nool_module",
        Target::Delivery => "delivery_module",
    };
    let consumer = match consumer {
        Who::Hub => "nool_module",
        Who::Side(_) => "nool_backend",
    };
    rc::RouteRecord {
        access: rc::RouteAccess { methods: None, publish_events: None, subscribe_events: None },
        consumer: rt::ModuleInstanceAddress {
            module_instance_id: rt::ModuleInstanceId(bt(consumer)),
            runtime_instance_id: rt::RuntimeInstanceId(bt("basecamp")),
        },
        decision_id: None,
        expected_contract: None,
        expires_at: None,
        failure: None,
        instance: Some(rt::ModuleInstanceId(bt(module))),
        invocation: None,
        module: rt::ModuleName(bt(module)),
        route: rt::RouteId(bt(route_id)),
        state: rc::RouteState::Ready,
        target_provider: rt::ModuleProviderAddress {
            provider: rt::ModuleProviderId(bt(module)),
            runtime_instance_id: Some(rt::RuntimeInstanceId(bt("basecamp"))),
        },
    }
}

fn route_id(target: Target, who: Who) -> String {
    format!("nool:{who:?}->{target:?}").to_ascii_lowercase()
}

fn target_of(route_id: &str) -> Option<Target> {
    if route_id.ends_with("->hub") {
        Some(Target::Hub)
    } else if route_id.ends_with("->delivery") {
        Some(Target::Delivery)
    } else {
        None
    }
}

/// What each consumer's routes reach: the backend reaches the hub, the hub reaches delivery.
fn target_for(who: Who) -> Target {
    match who {
        Who::Side(_) => Target::Hub,
        Who::Hub => Target::Delivery,
    }
}

fn control(inner: &Inner, who: Who, method: &str, params: &[u8]) -> Result<Vec<u8>, Failure> {
    match method {
        "establish_route" => {
            let _req: rc::EstablishRouteRequest = decode_request(params, false)?;
            let target = target_for(who);
            if target == Target::Delivery {
                inner.delivery.ensure_started(inner);
            }
            let resp = rc::EstablishRouteResponse {
                continuations: Vec::new(),
                partial: false,
                routes: vec![record(target, who, &route_id(target, who))],
            };
            encode_checked_response(&resp, false)
        }
        "renew_route" => {
            let req: rc::RenewRouteRequest = decode_request(params, false)?;
            let id = req.route.0.as_str().to_string();
            let target = target_of(&id).unwrap_or_else(|| target_for(who));
            encode_checked_response(&rc::RenewRouteResponse { route: record(target, who, &id) }, false)
        }
        "close_route" => {
            let req: rc::CloseRouteRequest = decode_request(params, false)?;
            encode_checked_response(
                &rc::CloseRouteResponse { route: req.route, state: rc::RouteState::Closed },
                false,
            )
        }
        other => {
            inner.log(&format!("nool-host: unsupported Runtime Control call {other} from {who:?}"));
            Err(Failure::new(ErrorCode::MethodNotFound, format!("{other} is not available in Basecamp 0.4")))
        }
    }
}

unsafe extern "C" fn rc_call(
    b: *const LogosRuntimeControlBinding,
    method: *const c_char,
    params: *const u8,
    params_len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> LogosResult {
    // SAFETY: the ABI's arguments.
    let (inner, who) = unsafe { binding(b) };
    let method = unsafe { CStr::from_ptr(method) }.to_string_lossy();
    let params = if params_len == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(params, params_len) } };
    match control(inner, who, &method, params) {
        Ok(bytes) => {
            unsafe { give(bytes, out, out_len) };
            LogosResult::OK
        }
        Err(f) => fail_with(&f),
    }
}

unsafe extern "C" fn rc_release_response(_: *const LogosRuntimeControlBinding, ptr: *mut u8, len: usize) {
    unsafe { take_back(ptr, len) }
}

// Runtime events (inventory, configuration): accepted, never fired.
unsafe extern "C" fn rc_subscribe(
    b: *const LogosRuntimeControlBinding,
    _event: *const c_char,
    _handler: Option<LogosEventHandler>,
    _ud: *mut c_void,
    out_id: *mut LogosSubscriptionId,
) -> LogosResult {
    let (inner, _) = unsafe { binding(b) };
    unsafe { *out_id = inner.fresh_id() };
    LogosResult::OK
}

unsafe extern "C" fn rc_unsubscribe(_: *const LogosRuntimeControlBinding, _: LogosSubscriptionId) -> LogosResult {
    LogosResult::OK
}

unsafe extern "C" fn rc_connect_remote(
    _: *const LogosRuntimeControlBinding,
    _: *const u8,
    _: usize,
    _: *const [u8; 32],
    _: *mut LogosRuntimeControlBinding,
) -> LogosResult {
    fail(ErrorCode::MethodNotFound, "remote runtimes are not available in Basecamp 0.4")
}

unsafe extern "C" fn rc_release(_: *mut LogosRuntimeControlBinding) {}

unsafe extern "C" fn rc_prepare_call(
    _: *const LogosRuntimeControlBinding,
    _: *const c_char,
    _: *const u8,
    _: usize,
    _: *const LogosAsyncOptions,
    _: *const LogosAsyncCallbacks,
    _: *mut LogosAsyncCall,
) -> LogosResult {
    fail(ErrorCode::MethodNotFound, "asynchronous Runtime Control calls are not available in Basecamp 0.4")
}

unsafe extern "C" fn rc_observe_subscription_end(
    _: *const LogosRuntimeControlBinding,
    _: Option<LogosSubscriptionEndHandler>,
    _: *mut c_void,
) -> LogosResult {
    LogosResult::OK
}

// -- routes ---------------------------------------------------------------------------------------

struct Route {
    id: u64,
    inner: *const Inner,
    target: Target,
}

static ROUTE_VTABLE: LogosRouteVtable = LogosRouteVtable {
    abi_version: LOGOS_ROUTE_VTABLE_ABI_VERSION,
    struct_size: std::mem::size_of::<LogosRouteVtable>(),
    call: Some(route_call),
    release_response: Some(route_release_response),
    subscribe: Some(route_subscribe),
    unsubscribe: Some(route_unsubscribe),
    release: Some(route_release),
    prepare_call: Some(route_prepare_call),
    observe_end: Some(route_observe_end),
    observe_subscription_end: Some(route_observe_subscription_end),
};

unsafe extern "C" fn rc_materialize_route(
    b: *const LogosRuntimeControlBinding,
    route_id: *const c_char,
    _root: *const [u8; 32],
    _schema: *const u8,
    _schema_len: usize,
    out: *mut LogosRouteHandle,
) -> LogosResult {
    let (inner, who) = unsafe { binding(b) };
    let id = unsafe { CStr::from_ptr(route_id) }.to_string_lossy();
    let target = target_of(&id).unwrap_or_else(|| target_for(who));
    let route = Box::new(Route { id: inner.fresh_id(), inner, target });
    unsafe {
        *out = LogosRouteHandle { vtable: &ROUTE_VTABLE, state: Box::into_raw(route).cast() };
    }
    LogosResult::OK
}

unsafe fn route<'a>(h: *mut LogosRouteHandle) -> (&'a Route, &'a Inner) {
    // SAFETY: a handle `rc_materialize_route` made, not yet released.
    unsafe {
        let r = &*(*h).state.cast::<Route>();
        (r, &*r.inner)
    }
}

unsafe extern "C" fn route_call(
    h: *mut LogosRouteHandle,
    method: *const c_char,
    params: *const u8,
    params_len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
) -> LogosResult {
    let (r, inner) = unsafe { route(h) };
    let method = unsafe { CStr::from_ptr(method) }.to_string_lossy();
    let params = if params_len == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(params, params_len) } };
    if inner.stopping.load(Ordering::Acquire) && r.target == Target::Hub {
        return fail(ErrorCode::NotReady, "nool is stopping");
    }
    let result = match r.target {
        Target::Hub => match inner.hub.get() {
            Some(hub) => hub.call(&method, params),
            None => Err(Failure::new(ErrorCode::NotReady, "the hub is not loaded")),
        },
        Target::Delivery => inner.delivery.call(inner, &method, params),
    };
    match result {
        Ok(bytes) => {
            unsafe { give(bytes, out, out_len) };
            LogosResult::OK
        }
        Err(f) => fail_with(&f),
    }
}

unsafe extern "C" fn route_release_response(_: *mut LogosRouteHandle, ptr: *mut u8, len: usize) {
    unsafe { take_back(ptr, len) }
}

unsafe extern "C" fn route_subscribe(
    h: *mut LogosRouteHandle,
    event: *const c_char,
    handler: Option<LogosEventHandler>,
    ud: *mut c_void,
    out_id: *mut LogosSubscriptionId,
) -> LogosResult {
    let (r, inner) = unsafe { route(h) };
    let Some(handler) = handler else {
        return fail(ErrorCode::InvalidParams, "a subscription needs a handler");
    };
    let event = unsafe { CStr::from_ptr(event) }.to_string_lossy().into_owned();
    let id = inner.fresh_id();
    inner.lock_subs().push(Sub { id, route: r.id, target: r.target, event, handler, user_data: ud as usize });
    unsafe { *out_id = id };
    LogosResult::OK
}

unsafe extern "C" fn route_unsubscribe(h: *mut LogosRouteHandle, id: LogosSubscriptionId) -> LogosResult {
    let (_, inner) = unsafe { route(h) };
    inner.lock_subs().retain(|s| s.id != id);
    LogosResult::OK
}

unsafe extern "C" fn route_release(h: *mut LogosRouteHandle) {
    let state = unsafe { (*h).state };
    if state.is_null() {
        return;
    }
    let (r, inner) = unsafe { route(h) };
    let id = r.id;
    inner.lock_subs().retain(|s| s.route != id);
    // SAFETY: the box `rc_materialize_route` made, released once.
    drop(unsafe { Box::from_raw(state.cast::<Route>()) });
    unsafe { (*h).state = std::ptr::null_mut() };
}

unsafe extern "C" fn route_prepare_call(
    _: *mut LogosRouteHandle,
    _: *const c_char,
    _: *const u8,
    _: usize,
    _: *const LogosAsyncOptions,
    _: *const LogosAsyncCallbacks,
    _: *mut LogosAsyncCall,
) -> LogosResult {
    fail(ErrorCode::MethodNotFound, "asynchronous route calls are not available in Basecamp 0.4")
}

// Routes never end on their own here; the end handlers are never called.
unsafe extern "C" fn route_observe_end(
    _: *mut LogosRouteHandle,
    _: Option<LogosRouteEndHandler>,
    _: *mut c_void,
) -> LogosResult {
    LogosResult::OK
}

unsafe extern "C" fn route_observe_subscription_end(
    _: *mut LogosRouteHandle,
    _: Option<LogosSubscriptionEndHandler>,
    _: *mut c_void,
) -> LogosResult {
    LogosResult::OK
}
