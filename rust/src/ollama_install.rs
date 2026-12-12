//! Person-initiated installation of a reviewed offline model.
//!
//! Nothing here runs unless the person presses Install. The request goes only
//! to the fixed numeric loopback daemon, names only a reviewed [ModelPin] tag,
//! reports numeric progress, can be cancelled at any time, and is refused or
//! cancelled by the Safe Mode block. Once the daemon reports success the model
//! is checked with the same pinned-digest verifier as chat; a download whose
//! manifest does not match the reviewed digest is reported and never used.
//! No daemon text (status lines, errors) is passed back to the app.
use crate::local_model::{self, LoopbackClient, ModelPin, ModelUnavailable};
use serde_json::{json, Value};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;
use tokio::sync::watch;

/// Longest single progress line accepted from the daemon.
const MAX_LINE: usize = 4_096;
/// Longest silence from the daemon before the install fails as stalled.
const STALL: Duration = Duration::from_secs(120);
/// Whole-install cap: a 5 GB model over a slow link still fits.
const DEADLINE: Duration = Duration::from_secs(6 * 60 * 60);

/// Numeric fields returned by [neura_ollama_install_poll].
pub const INSTALL_FIELDS: usize = 4;

/// Install phase: running states first, then terminal states.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u64)]
pub enum Phase {
    Downloading = 1,
    Verifying = 2,
    Installed = 3,
    Failed = 4,
    Cancelled = 5,
}

/// Content-free reason an install failed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u64)]
pub enum Failure {
    None = 0,
    /// The daemon did not answer or the connection dropped.
    Unreachable = 1,
    /// The daemon refused the pull or reported an error.
    Refused = 2,
    /// The daemon went quiet for longer than [STALL].
    Stalled = 3,
    /// The download finished but is not the reviewed model.
    Mismatch = 4,
    /// The daemon's progress stream could not be read.
    Malformed = 5,
}

#[derive(Debug)]
struct State {
    generation: i64,
    phase: Phase,
    completed: u64,
    total: u64,
    failure: Failure,
    blocked: bool,
}

struct Install {
    state: Arc<Mutex<State>>,
    cancel: Option<watch::Sender<bool>>,
    worker: Option<std::thread::JoinHandle<()>>,
}

fn install() -> &'static Mutex<Install> {
    static INSTALL: OnceLock<Mutex<Install>> = OnceLock::new();
    INSTALL.get_or_init(|| {
        Mutex::new(Install {
            state: Arc::new(Mutex::new(State {
                generation: 0,
                phase: Phase::Cancelled,
                completed: 0,
                total: 0,
                failure: Failure::None,
                blocked: false,
            })),
            cancel: None,
            worker: None,
        })
    })
}

/// Reviewed model for an index: 0 standard, 1 larger. Anything else is refused.
pub fn pin_for(index: i32) -> Option<&'static ModelPin> {
    match index {
        0 => Some(&local_model::STANDARD_PIN),
        1 => Some(&local_model::LARGE_PIN),
        _ => None,
    }
}

/// Folds one daemon progress line into (completed, total). Returns
/// `Err(Refused)` for an error line and `Ok(true)` once the pull succeeded.
fn apply_line(line: &[u8], progress: &mut (u64, u64)) -> Result<bool, Failure> {
    let value: Value = serde_json::from_slice(line).map_err(|_| Failure::Malformed)?;
    if value.get("error").is_some() {
        return Err(Failure::Refused);
    }
    if let (Some(total), Some(completed)) = (
        value.get("total").and_then(Value::as_u64),
        value.get("completed").and_then(Value::as_u64),
    ) {
        if total > 0 {
            *progress = (completed.min(total), total);
        }
    }
    Ok(value.get("status").and_then(Value::as_str) == Some("success"))
}

async fn pull(
    endpoint: &str,
    pin: &ModelPin,
    state: &Arc<Mutex<State>>,
    generation: i64,
) -> Result<(), Failure> {
    let client =
        LoopbackClient::streaming(endpoint, DEADLINE, STALL).map_err(|_| Failure::Unreachable)?;
    let mut response = client
        .post_json("/api/pull", &json!({"model": pin.tag, "stream": true}))
        .send()
        .await
        .map_err(|_| Failure::Unreachable)?;
    if !response.status().is_success() {
        return Err(Failure::Refused);
    }
    let mut buffer = Vec::new();
    let mut progress = (0, 0);
    let mut succeeded = false;
    loop {
        let chunk = match response.chunk().await {
            Ok(Some(chunk)) => chunk,
            Ok(None) => break,
            Err(error) if error.is_timeout() => return Err(Failure::Stalled),
            Err(_) => return Err(Failure::Unreachable),
        };
        buffer.extend_from_slice(&chunk);
        while let Some(end) = buffer.iter().position(|b| *b == b'\n') {
            let line: Vec<u8> = buffer.drain(..=end).collect();
            let line = &line[..line.len() - 1];
            if line.iter().all(u8::is_ascii_whitespace) {
                continue;
            }
            succeeded |= apply_line(line, &mut progress)?;
            let mut state = state.lock().unwrap_or_else(|p| p.into_inner());
            if state.generation == generation {
                (state.completed, state.total) = progress;
            }
        }
        if buffer.len() > MAX_LINE {
            return Err(Failure::Malformed);
        }
    }
    if !buffer.iter().all(u8::is_ascii_whitespace) {
        succeeded |= apply_line(&buffer, &mut progress)?;
    }
    if !succeeded {
        return Err(Failure::Unreachable);
    }
    {
        let mut state = state.lock().unwrap_or_else(|p| p.into_inner());
        if state.generation == generation {
            state.phase = Phase::Verifying;
        }
    }
    let client =
        LoopbackClient::new(endpoint, Duration::from_secs(30)).map_err(|_| Failure::Unreachable)?;
    match local_model::verify_pin(&client, pin).await {
        Ok(()) => Ok(()),
        Err(ModelUnavailable::Unreachable) => Err(Failure::Unreachable),
        Err(_) => Err(Failure::Mismatch),
    }
}

impl Install {
    fn begin(&mut self, endpoint: String, pin: &'static ModelPin) -> i64 {
        if self.state.lock().unwrap_or_else(|p| p.into_inner()).blocked {
            return -5;
        }
        if self.worker.as_ref().is_some_and(|w| !w.is_finished()) {
            return -3;
        }
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
        let generation = {
            let mut state = self.state.lock().unwrap_or_else(|p| p.into_inner());
            state.generation += 1;
            state.phase = Phase::Downloading;
            state.completed = 0;
            state.total = 0;
            state.failure = Failure::None;
            state.generation
        };
        let (cancel, mut receiver) = watch::channel(false);
        let state = self.state.clone();
        let worker = std::thread::Builder::new()
            .name("neura-ollama-install".into())
            .spawn(move || {
                let Ok(runtime) = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                else {
                    let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
                    if s.generation == generation {
                        s.phase = Phase::Failed;
                        s.failure = Failure::Unreachable;
                    }
                    return;
                };
                let result = runtime.block_on(async {
                    tokio::select! {
                        result = pull(&endpoint, pin, &state, generation) => Some(result),
                        _ = receiver.wait_for(|cancelled| *cancelled) => None,
                    }
                });
                let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
                if s.generation != generation {
                    return;
                }
                match result {
                    Some(Ok(())) => s.phase = Phase::Installed,
                    Some(Err(failure)) => {
                        s.phase = Phase::Failed;
                        s.failure = failure;
                    }
                    None => s.phase = Phase::Cancelled,
                }
            });
        let Ok(worker) = worker else {
            let mut s = self.state.lock().unwrap_or_else(|p| p.into_inner());
            s.phase = Phase::Failed;
            s.failure = Failure::Unreachable;
            return generation;
        };
        self.cancel = Some(cancel);
        self.worker = Some(worker);
        generation
    }

    fn cancel(&mut self) {
        if let Some(cancel) = self.cancel.take() {
            let _ = cancel.send(true);
        }
    }

    fn join(&mut self) {
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

/// Snapshot `[phase, completed, total, failure]` for `id`, or None if `id`
/// is not the current install.
fn snapshot(id: i64) -> Option<[u64; INSTALL_FIELDS]> {
    let install = install().lock().unwrap_or_else(|p| p.into_inner());
    let state = install.state.lock().unwrap_or_else(|p| p.into_inner());
    (id == state.generation).then(|| {
        [
            state.phase as u64,
            state.completed,
            state.total,
            state.failure as u64,
        ]
    })
}

/// Safe Mode: cancel any install and refuse new ones for this process.
pub(crate) fn block() {
    let mut install = install().lock().unwrap_or_else(|p| p.into_inner());
    install
        .state
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .blocked = true;
    install.cancel();
}

/// Cancel and join the install worker before the DLL can be released.
pub(crate) fn shutdown() {
    block();
    let mut install = install().lock().unwrap_or_else(|p| p.into_inner());
    install.join();
}

/// Starts installing reviewed model `pin` (0 standard, 1 larger) from the
/// loopback daemon. Returns the install id, or -1 for an unknown model, -3
/// while another install runs, -5 when blocked by Safe Mode.
#[no_mangle]
pub extern "C" fn neura_ollama_install_begin(pin: i32) -> i64 {
    let Some(pin) = pin_for(pin) else {
        return -1;
    };
    install()
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .begin(local_model::ENDPOINT.to_owned(), pin)
}

/// Writes `[phase, completed bytes, total bytes, failure]` for install `id`.
/// Returns the field count, -1 for a bad buffer, -2 for a stale id.
///
/// # Safety
/// `buffer` must point to `capacity` aligned, writable u64 elements.
#[no_mangle]
pub unsafe extern "C" fn neura_ollama_install_poll(
    id: i64,
    buffer: *mut u64,
    capacity: usize,
) -> i32 {
    if buffer.is_null() || capacity < INSTALL_FIELDS {
        return -1;
    }
    let Some(snapshot) = snapshot(id) else {
        return -2;
    };
    // SAFETY: the caller supplies a separate aligned output buffer of sufficient size.
    unsafe { std::ptr::copy_nonoverlapping(snapshot.as_ptr(), buffer, INSTALL_FIELDS) };
    INSTALL_FIELDS as i32
}

/// Cancels install `id`. A stale id is ignored.
#[no_mangle]
pub extern "C" fn neura_ollama_install_cancel(id: i64) {
    let mut install = install().lock().unwrap_or_else(|p| p.into_inner());
    let current = install
        .state
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .generation;
    if id == current {
        install.cancel();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{routing::get, routing::post, Json, Router};

    fn run_install(endpoint: String, pin: &'static ModelPin) -> [u64; INSTALL_FIELDS] {
        let mut install = Install {
            state: Arc::new(Mutex::new(State {
                generation: 0,
                phase: Phase::Cancelled,
                completed: 0,
                total: 0,
                failure: Failure::None,
                blocked: false,
            })),
            cancel: None,
            worker: None,
        };
        let id = install.begin(endpoint, pin);
        assert!(id > 0);
        install.join();
        let s = install.state.lock().unwrap();
        [s.phase as u64, s.completed, s.total, s.failure as u64]
    }

    async fn serve(router: Router) -> String {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        format!("http://{address}")
    }

    #[test]
    fn only_reviewed_pins_are_installable() {
        assert_eq!(pin_for(0).unwrap().tag, local_model::MODEL);
        assert_eq!(pin_for(1).unwrap().tag, local_model::LARGE_PIN.tag);
        assert!(pin_for(2).is_none());
        assert!(pin_for(-1).is_none());
        assert_eq!(neura_ollama_install_begin(7), -1);
    }

    #[test]
    fn progress_lines_are_folded_without_keeping_text() {
        let mut progress = (0, 0);
        assert_eq!(
            apply_line(br#"{"status":"pulling manifest"}"#, &mut progress),
            Ok(false)
        );
        assert_eq!(
            apply_line(
                br#"{"status":"pulling x","total":100,"completed":40}"#,
                &mut progress
            ),
            Ok(false)
        );
        assert_eq!(progress, (40, 100));
        assert_eq!(
            apply_line(br#"{"total":100,"completed":400}"#, &mut progress),
            Ok(false)
        );
        assert_eq!(progress, (100, 100));
        assert_eq!(
            apply_line(br#"{"status":"success"}"#, &mut progress),
            Ok(true)
        );
        assert_eq!(
            apply_line(br#"{"error":"no space"}"#, &mut progress),
            Err(Failure::Refused)
        );
        assert_eq!(
            apply_line(b"not json", &mut progress),
            Err(Failure::Malformed)
        );
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn a_refused_pull_fails_without_verifying() {
        let router = Router::new().route(
            "/api/pull",
            post(|| async { "{\"error\":\"pull model manifest: file does not exist\"}\n" }),
        );
        let endpoint = serve(router).await;
        let result =
            tokio::task::spawn_blocking(move || run_install(endpoint, &local_model::STANDARD_PIN))
                .await
                .unwrap();
        assert_eq!(result[0], Phase::Failed as u64);
        assert_eq!(result[3], Failure::Refused as u64);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn a_download_that_is_not_the_reviewed_model_is_reported() {
        let router = Router::new()
            .route(
                "/api/pull",
                post(|Json(body): Json<Value>| async move {
                    assert_eq!(body, json!({"model": local_model::MODEL, "stream": true}));
                    concat!(
                        "{\"status\":\"pulling manifest\"}\n",
                        "{\"status\":\"pulling\",\"total\":10,\"completed\":10}\n",
                        "{\"status\":\"success\"}\n"
                    )
                }),
            )
            .route("/api/version", get(|| async { Json(json!({"version":"0.20.0"})) }))
            .route(
                "/api/tags",
                get(|| async {
                    Json(json!({"models":[{"name":local_model::MODEL,"model":local_model::MODEL,
                        "digest":"0000000000000000000000000000000000000000000000000000000000000000"}]}))
                }),
            );
        let endpoint = serve(router).await;
        let result =
            tokio::task::spawn_blocking(move || run_install(endpoint, &local_model::STANDARD_PIN))
                .await
                .unwrap();
        assert_eq!(result[0], Phase::Failed as u64);
        assert_eq!(result[3], Failure::Mismatch as u64);
        assert_eq!((result[1], result[2]), (10, 10));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn an_unreachable_daemon_fails_closed() {
        let result = tokio::task::spawn_blocking(|| {
            run_install("http://127.0.0.1:9".into(), &local_model::STANDARD_PIN)
        })
        .await
        .unwrap();
        assert_eq!(result[0], Phase::Failed as u64);
        assert_eq!(result[3], Failure::Unreachable as u64);
    }

    #[test]
    fn a_blocked_session_refuses_and_a_stale_id_is_ignored() {
        let mut install = Install {
            state: Arc::new(Mutex::new(State {
                generation: 0,
                phase: Phase::Cancelled,
                completed: 0,
                total: 0,
                failure: Failure::None,
                blocked: true,
            })),
            cancel: None,
            worker: None,
        };
        assert_eq!(
            install.begin(local_model::ENDPOINT.into(), &local_model::STANDARD_PIN),
            -5
        );
        let mut out = [0u64; INSTALL_FIELDS];
        // SAFETY: `out` is a valid buffer of INSTALL_FIELDS elements.
        assert_eq!(
            unsafe { neura_ollama_install_poll(i64::MAX, out.as_mut_ptr(), out.len()) },
            -2
        );
        // SAFETY: a null buffer is rejected before any write.
        assert_eq!(
            unsafe { neura_ollama_install_poll(1, std::ptr::null_mut(), 4) },
            -1
        );
    }
}
