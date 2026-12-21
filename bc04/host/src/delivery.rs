//! delivery_module v1, as the hub sees it, over Basecamp 0.4.x's delivery_module.
//!
//! v1 is a node the Runtime started; 0.4.x's is one each consumer creates and starts. So the
//! first route to delivery starts the node (createNode, then start; "already" answers count as
//! success, another app may own the node), off the caller's thread, and reports the state
//! changes as v1's `node_state_changed_event`. Sends, subscriptions and inbound messages map one
//! to one; the Qt shim performs the 0.4.x calls ([`crate::Hooks::delivery`]) and feeds its
//! events back ([`Delivery::message`], [`Delivery::connection`]).

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Condvar, Mutex, MutexGuard};
use std::time::Duration;

use logos_sdk::failure::{ErrorCode, Failure};
use logos_sdk::provider::{decode_request, encode_checked_response};
use logos_sdk::typed::{BoundedBytes, BoundedText};

use crate::Inner;
use crate::delivery_types::delivery as dt;

pub(crate) struct Delivery {
    state: Mutex<State>,
    started: AtomicBool,
    next_request: AtomicU64,
    starter: Mutex<Option<std::thread::JoinHandle<()>>>,
    stopping: Mutex<bool>,
    stopped: Condvar,
}

/// The waits between attempts at starting the node; the last repeats.
const RETRY: [u64; 4] = [5, 15, 30, 60];

struct State {
    node: dt::NodeStatus,
    reason: Option<String>,
    connectivity: Option<dt::ConnectivityStatus>,
}

fn failure(code: dt::FailureCode, detail: &str) -> dt::Failure {
    let detail = if detail.is_empty() { None } else { BoundedText::new(clip(detail, 512)).ok() };
    dt::Failure { code, detail }
}

fn clip(s: &str, max: usize) -> &str {
    if s.len() <= max {
        return s;
    }
    let mut n = max;
    while !s.is_char_boundary(n) {
        n -= 1;
    }
    &s[..n]
}

impl Delivery {
    pub(crate) fn new() -> Self {
        Delivery {
            state: Mutex::new(State { node: dt::NodeStatus::Stopped, reason: None, connectivity: None }),
            started: AtomicBool::new(false),
            next_request: AtomicU64::new(1),
            starter: Mutex::new(None),
            stopping: Mutex::new(false),
            stopped: Condvar::new(),
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(|p| p.into_inner())
    }

    /// Starts the node once, in the background, trying until it runs: it may only be slow (a
    /// start that answers late finds the node running at the next attempt), or its module not up
    /// yet, and nothing else would ever try again.
    pub(crate) fn ensure_started(&self, inner: &Inner) {
        if self.started.swap(true, Ordering::AcqRel) {
            return;
        }
        self.set_node(inner, dt::NodeStatus::Starting, None);
        let ptr = inner as *const Inner as usize;
        let handle = std::thread::Builder::new().name("nool-host-delivery-start".into()).spawn(move || {
            // SAFETY: `Inner` outlives this thread: `Host::stop` joins it before the host goes.
            let inner = unsafe { &*(ptr as *const Inner) };
            for attempt in 0.. {
                let Err(e) = inner.hooks().delivery("start", "", &[]) else {
                    return inner.delivery.set_node(inner, dt::NodeStatus::Running, None);
                };
                let wait = RETRY[RETRY.len().min(attempt + 1) - 1];
                inner.log(&format!("nool-host: delivery start failed: {e}; again in {wait} s"));
                inner.delivery.set_node(inner, dt::NodeStatus::Failed, Some(e));
                if inner.delivery.wait_stopping(Duration::from_secs(wait)) {
                    return;
                }
            }
        });
        match handle {
            Ok(h) => *self.starter.lock().unwrap_or_else(|p| p.into_inner()) = Some(h),
            Err(e) => self.set_node(inner, dt::NodeStatus::Failed, Some(format!("spawn: {e}"))),
        }
    }

    /// Waits; true at once when the host stops.
    fn wait_stopping(&self, wait: Duration) -> bool {
        let stopping = self.stopping.lock().unwrap_or_else(|p| p.into_inner());
        let (stopping, _) = self
            .stopped
            .wait_timeout_while(stopping, wait, |s| !*s)
            .unwrap_or_else(|p| p.into_inner());
        *stopping
    }

    pub(crate) fn join_starter(&self) {
        *self.stopping.lock().unwrap_or_else(|p| p.into_inner()) = true;
        self.stopped.notify_all();
        let h = self.starter.lock().unwrap_or_else(|p| p.into_inner()).take();
        if let Some(h) = h {
            let _ = h.join();
        }
    }

    fn set_node(&self, inner: &Inner, node: dt::NodeStatus, reason: Option<String>) {
        {
            let mut st = self.lock();
            st.node = node.clone();
            st.reason = reason.clone();
        }
        let ev = dt::NodeStateChangedEvent {
            state: node,
            reason: reason.as_deref().and_then(|r| BoundedText::new(clip(r, 512)).ok()),
        };
        match encode_checked_response(&ev, false) {
            Ok(bytes) => inner.delivery_event("delivery.node_state_changed_event", bytes),
            Err(e) => inner.log(&format!("nool-host: encode node state: {}", crate::describe(&e))),
        }
    }

    /// A message from 0.4.x's `messageReceived`.
    pub(crate) fn message(&self, inner: &Inner, hash: &str, topic: &str, payload: &[u8], timestamp_ns: i64) {
        let (Ok(content_topic), Ok(payload)) = (BoundedText::new(topic), BoundedBytes::new(payload)) else {
            return;
        };
        let ev = dt::MessageReceivedEvent {
            content_topic: dt::ContentTopic(content_topic),
            message_hash: dt::MessageHash(BoundedText::new(clip(hash, 130)).unwrap_or_else(|_| {
                BoundedText::new("").expect("empty is in range")
            })),
            payload,
            source: dt::MessageSource::Live,
            timestamp_ns,
        };
        self.observed(inner, dt::ConnectivityStatus::Connected);
        match encode_checked_response(&ev, false) {
            Ok(bytes) => inner.delivery_event("delivery.message_received_event", bytes),
            Err(e) => inner.log(&format!("nool-host: encode message: {}", crate::describe(&e))),
        }
    }

    /// 0.4.x's `connectionStateChanged`. Logged, not believed: 0.4.2 reports Connected,
    /// PartiallyConnected, Disconnected within a third of a second of starting and then nothing,
    /// while the node relays fine. Believing it left the hub "reconnecting" for the whole
    /// session, which disables the join form. Connectivity comes from traffic instead.
    pub(crate) fn connection(&self, inner: &Inner, status: &str) {
        inner.log(&format!("nool-host: delivery says {status} (connectivity is judged by traffic)"));
    }

    /// Connectivity as traffic shows it: a message in, or a send the node took, is Connected; a
    /// send refused for anything but a full queue is Disconnected. Emits on change only.
    fn observed(&self, inner: &Inner, status: dt::ConnectivityStatus) {
        {
            let mut st = self.lock();
            if st.connectivity.as_ref() == Some(&status) {
                return;
            }
            st.connectivity = Some(status.clone());
        }
        match encode_checked_response(&dt::ConnectionStatusChangedEvent { status }, false) {
            Ok(bytes) => inner.delivery_event("delivery.connection_status_changed_event", bytes),
            Err(e) => inner.log(&format!("nool-host: encode connection: {}", crate::describe(&e))),
        }
    }

    fn running(&self) -> bool {
        matches!(self.lock().node, dt::NodeStatus::Running)
    }

    /// One v1 call from the hub.
    pub(crate) fn call(&self, inner: &Inner, method: &str, params: &[u8]) -> Result<Vec<u8>, Failure> {
        match method {
            "node_state" => {
                let _: dt::NodeStateRequest = decode_request(params, false)?;
                let st = self.lock();
                let resp = dt::NodeStateResponse::MapState(dt::NodeStateResponse_MapState {
                    state: st.node.clone(),
                    reason: st.reason.as_deref().and_then(|r| BoundedText::new(clip(r, 512)).ok()),
                });
                drop(st);
                encode_checked_response(&resp, false)
            }
            "connection_status" => {
                let _: dt::ConnectionStatusRequest = decode_request(params, false)?;
                let st = self.lock();
                let resp = match (&st.node, &st.connectivity) {
                    (dt::NodeStatus::Running, Some(c)) => {
                        dt::ConnectionStatusResponse::MapStatus(dt::ConnectionStatusResponse_MapStatus {
                            status: c.clone(),
                        })
                    }
                    _ => dt::ConnectionStatusResponse::MapFailure(dt::ConnectionStatusResponse_MapFailure {
                        failure: failure(dt::FailureCode::NotStarted, ""),
                    }),
                };
                drop(st);
                encode_checked_response(&resp, false)
            }
            "start" => {
                let _: dt::StartRequest = decode_request(params, false)?;
                self.ensure_started(inner);
                let state = self.lock().node.clone();
                encode_checked_response(&dt::StartResponse::MapState(dt::StartResponse_MapState { state }), false)
            }
            "subscribe" | "unsubscribe" => {
                let topic = if method == "subscribe" {
                    let req: dt::SubscribeRequest = decode_request(params, false)?;
                    req.content_topic.0.as_str().to_string()
                } else {
                    let req: dt::UnsubscribeRequest = decode_request(params, false)?;
                    req.content_topic.0.as_str().to_string()
                };
                let outcome = if self.running() {
                    inner.hooks().delivery(method, &topic, &[]).map_err(|e| failure(dt::FailureCode::Failed, &e))
                } else {
                    Err(failure(dt::FailureCode::NotStarted, ""))
                };
                if method == "subscribe" {
                    let resp = match outcome {
                        Ok(()) => dt::SubscribeResponse::Map(dt::SubscribeResponse_Map {}),
                        Err(failure) => dt::SubscribeResponse::MapFailure(dt::SubscribeResponse_MapFailure { failure }),
                    };
                    encode_checked_response(&resp, false)
                } else {
                    let resp = match outcome {
                        Ok(()) => dt::UnsubscribeResponse::Map(dt::UnsubscribeResponse_Map {}),
                        Err(failure) => {
                            dt::UnsubscribeResponse::MapFailure(dt::UnsubscribeResponse_MapFailure { failure })
                        }
                    };
                    encode_checked_response(&resp, false)
                }
            }
            "send" => {
                let req: dt::SendRequest = decode_request(params, false)?;
                let outcome = if self.running() {
                    let r = inner.hooks().delivery("send", req.content_topic.0.as_str(), req.payload.as_bytes());
                    match &r {
                        Ok(()) => self.observed(inner, dt::ConnectivityStatus::Connected),
                        Err(e) if !e.to_ascii_lowercase().contains("queue") => {
                            self.observed(inner, dt::ConnectivityStatus::Disconnected)
                        }
                        Err(_) => {}
                    }
                    r.map_err(|e| failure(dt::FailureCode::Failed, &e))
                } else {
                    Err(failure(dt::FailureCode::NotStarted, ""))
                };
                let resp = match outcome {
                    Ok(()) => {
                        let n = self.next_request.fetch_add(1, Ordering::Relaxed);
                        dt::SendResponse::MapRequestId(dt::SendResponse_MapRequestId {
                            request_id: dt::RequestId(BoundedText::new(&format!("nool-{n}")).expect("short")),
                        })
                    }
                    Err(failure) => dt::SendResponse::MapFailure(dt::SendResponse_MapFailure { failure }),
                };
                encode_checked_response(&resp, false)
            }
            other => Err(Failure::new(
                ErrorCode::MethodNotFound,
                format!("delivery_module.{other} is not available in Basecamp 0.4"),
            )),
        }
    }
}
