//! One reply at a time, spoken with the installed Kokoro voice.
//!
//! `begin` starts synthesizing a reply on a worker thread and returns its id;
//! a newer reply supersedes an older one. The app reads 16-bit mono 24 kHz
//! samples as they are made. Cancel, Safe Mode (`block`), leaving the
//! foreground and shutdown stop synthesis mid-inference and drop buffered
//! audio, and a superseded or stopped reply never produces late samples.
//! Synthesis pauses while about 30 s of audio is waiting, so memory stays
//! bounded however long the reply is.
use crate::kokoro::{self, Engine, Phonemizer, Voice};
use crate::kokoro_install;
use std::collections::VecDeque;
use std::path::Path;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

/// Buffered samples above which synthesis waits for playback.
const BACKLOG: usize = kokoro::SAMPLE_RATE as usize * 30;

/// Reply status, read alongside samples.
const RUNNING: i32 = 0;
const FINISHED: i32 = 1;
const FAILED: i32 = -1;

struct State {
    generation: i64,
    status: i32,
    pcm: VecDeque<i16>,
    blocked: bool,
    foreground: bool,
    run: Option<Arc<ort::session::RunOptions>>,
}

impl State {
    fn current(&self, generation: i64) -> bool {
        generation == self.generation && !self.blocked && self.foreground
    }

    /// Stops the reply in flight and drops what it buffered.
    fn stop(&mut self) {
        self.generation += 1;
        self.pcm.clear();
        self.status = FINISHED;
        if let Some(run) = self.run.take() {
            let _ = run.terminate();
        }
    }
}

struct Session {
    state: Arc<Mutex<State>>,
    /// Workers not yet joined; a superseded one exits on its own.
    workers: Vec<std::thread::JoinHandle<()>>,
}

fn session() -> &'static Mutex<Session> {
    static SESSION: OnceLock<Mutex<Session>> = OnceLock::new();
    SESSION.get_or_init(|| {
        Mutex::new(Session {
            state: Arc::new(Mutex::new(State {
                generation: 0,
                status: FINISHED,
                pcm: VecDeque::new(),
                blocked: false,
                foreground: true,
                run: None,
            })),
            workers: Vec::new(),
        })
    })
}

/// The loaded voice, kept between replies. Loading takes a few seconds.
struct Loaded {
    engine: Engine,
    voice: Voice,
    phonemizer: Phonemizer,
}

fn loaded() -> &'static Mutex<Option<Loaded>> {
    static LOADED: OnceLock<Mutex<Option<Loaded>>> = OnceLock::new();
    LOADED.get_or_init(|| Mutex::new(None))
}

fn load(dir: &Path) -> Option<Loaded> {
    let (runtime, model, voice) = kokoro_install::engine_files(dir);
    let voice = Voice::from_bytes(&std::fs::read(voice).ok()?)?;
    let engine = Engine::load(&runtime, &model).ok()?;
    Some(Loaded {
        engine,
        voice,
        phonemizer: Phonemizer::new(),
    })
}

/// Float samples to 16-bit PCM.
fn to_pcm(samples: &[f32]) -> impl Iterator<Item = i16> + '_ {
    samples
        .iter()
        .map(|s| (s.clamp(-1.0, 1.0) * f32::from(i16::MAX)).round() as i16)
}

fn speak(dir: &Path, text: &str, speed: f32, state: &Arc<Mutex<State>>, generation: i64) -> i32 {
    let mut slot = loaded().lock().unwrap_or_else(|p| p.into_inner());
    if slot.is_none() {
        *slot = load(dir);
    }
    let Some(loaded) = slot.as_mut() else {
        return FAILED;
    };
    let Some(phonemes) = loaded.phonemizer.phonemize(text) else {
        return FINISHED;
    };
    for chunk in kokoro::speech_chunks(&kokoro::tokenize(&phonemes), kokoro::MAX_TOKENS) {
        // Wait for playback to catch up, or stop if this reply is over.
        loop {
            let s = state.lock().unwrap_or_else(|p| p.into_inner());
            if !s.current(generation) {
                return FINISHED;
            }
            if s.pcm.len() < BACKLOG {
                break;
            }
            drop(s);
            std::thread::sleep(Duration::from_millis(50));
        }
        let Ok(run) = ort::session::RunOptions::new().map(Arc::new) else {
            return FAILED;
        };
        {
            let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
            if !s.current(generation) {
                return FINISHED;
            }
            s.run = Some(run.clone());
        }
        let result = loaded.engine.synthesize(&chunk, &loaded.voice, speed, &run);
        let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
        if !s.current(generation) {
            return FINISHED;
        }
        s.run = None;
        match result {
            Ok(samples) => s.pcm.extend(to_pcm(&samples)),
            Err(_) => return FAILED,
        }
    }
    FINISHED
}

impl Session {
    fn begin(&mut self, dir: Option<std::path::PathBuf>, text: String, speed: f32) -> i64 {
        let generation = {
            let mut s = self.state.lock().unwrap_or_else(|p| p.into_inner());
            if s.blocked {
                return -5;
            }
            let Some(dir) = dir.as_ref() else {
                return -1;
            };
            if !kokoro_install::installed(dir) {
                return -4;
            }
            if text.is_empty() || text.len() > kokoro::MAX_TEXT || !(0.5..=2.0).contains(&speed) {
                return -1;
            }
            s.stop();
            s.status = RUNNING;
            s.generation
        };
        // A previous worker sees its generation is stale and returns (its
        // in-flight run was terminated by `stop`); never wait for it here.
        self.workers.retain(|worker| !worker.is_finished());
        let state = self.state.clone();
        let dir = dir.expect("checked above");
        let spawned = std::thread::Builder::new()
            .name("neura-kokoro".into())
            .spawn(move || {
                let status = speak(&dir, &text, speed, &state, generation);
                let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
                if s.generation == generation {
                    s.status = status;
                    s.run = None;
                }
            });
        match spawned {
            Ok(worker) => self.workers.push(worker),
            Err(_) => self.state.lock().unwrap_or_else(|p| p.into_inner()).status = FAILED,
        }
        generation
    }
}

/// Reads up to `capacity` samples for reply `id`. Returns the count (0 while
/// more is coming), -10 once the reply has finished and every sample was
/// read, -11 if it failed, -2 for a stale or stopped id, -1 for a bad buffer.
fn read(id: i64, out: &mut [i16]) -> i32 {
    let session = session().lock().unwrap_or_else(|p| p.into_inner());
    let mut s = session.state.lock().unwrap_or_else(|p| p.into_inner());
    if !s.current(id) {
        return -2;
    }
    let count = out.len().min(s.pcm.len()).min(i32::MAX as usize);
    for (slot, sample) in out.iter_mut().zip(s.pcm.drain(..count)) {
        *slot = sample;
    }
    match (count, s.status) {
        (0, FINISHED) => -10,
        (0, FAILED) => -11,
        _ => count as i32,
    }
}

/// Safe Mode: stop speaking and refuse new replies for this process.
pub(crate) fn block() {
    let session = session().lock().unwrap_or_else(|p| p.into_inner());
    let mut s = session.state.lock().unwrap_or_else(|p| p.into_inner());
    s.blocked = true;
    s.stop();
}

/// Stop and join before the DLL can be released.
pub(crate) fn shutdown() {
    block();
    let workers = std::mem::take(&mut session().lock().unwrap_or_else(|p| p.into_inner()).workers);
    for worker in workers {
        let _ = worker.join();
    }
    *loaded().lock().unwrap_or_else(|p| p.into_inner()) = None;
}

/// Leaving the foreground stops the reply; returning allows new ones.
#[no_mangle]
pub extern "C" fn neura_kokoro_foreground(value: i32) {
    let session = session().lock().unwrap_or_else(|p| p.into_inner());
    let mut s = session.state.lock().unwrap_or_else(|p| p.into_inner());
    s.foreground = value != 0;
    if !s.foreground {
        s.stop();
    }
}

/// Starts speaking UTF-8 `text` at `speed` (0.5-2.0). Returns the reply id,
/// -1 for bad input or off Windows, -4 when the voice is not installed, -5
/// when blocked by Safe Mode.
///
/// # Safety
/// `data` must point to `len` readable bytes for this synchronous call.
#[no_mangle]
pub unsafe extern "C" fn neura_kokoro_begin(data: *const u8, len: usize, speed: f32) -> i64 {
    if data.is_null() || len == 0 || len > kokoro::MAX_TEXT {
        return -1;
    }
    // SAFETY: the caller guarantees `len` readable bytes at `data`.
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return -1;
    };
    session().lock().unwrap_or_else(|p| p.into_inner()).begin(
        kokoro_install::install_dir(),
        text.to_owned(),
        speed,
    )
}

/// See [read].
///
/// # Safety
/// `buffer` must point to `capacity` aligned, writable i16 elements.
#[no_mangle]
pub unsafe extern "C" fn neura_kokoro_read(id: i64, buffer: *mut i16, capacity: usize) -> i32 {
    if buffer.is_null() || capacity == 0 {
        return -1;
    }
    // SAFETY: the caller supplies `capacity` writable elements.
    let out = unsafe { std::slice::from_raw_parts_mut(buffer, capacity) };
    read(id, out)
}

/// Stops reply `id` and drops its audio; a stale id is ignored.
#[no_mangle]
pub extern "C" fn neura_kokoro_cancel(id: i64) {
    let session = session().lock().unwrap_or_else(|p| p.into_inner());
    let mut s = session.state.lock().unwrap_or_else(|p| p.into_inner());
    if id == s.generation {
        s.stop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fresh() -> Session {
        Session {
            state: Arc::new(Mutex::new(State {
                generation: 0,
                status: FINISHED,
                pcm: VecDeque::new(),
                blocked: false,
                foreground: true,
                run: None,
            })),
            workers: Vec::new(),
        }
    }

    #[test]
    fn samples_convert_to_clamped_pcm() {
        let pcm: Vec<i16> = to_pcm(&[0.0, 1.0, -1.0, 2.0, -3.0, 0.5]).collect();
        assert_eq!(pcm, vec![0, 32767, -32767, 32767, -32767, 16384]);
    }

    #[test]
    fn replies_are_refused_without_an_install_or_in_safe_mode() {
        let mut s = fresh();
        let empty = std::env::temp_dir().join("neura-kokoro-missing");
        assert_eq!(s.begin(None, "hi".into(), 1.0), -1);
        assert_eq!(s.begin(Some(empty.clone()), "hi".into(), 1.0), -4);
        s.state.lock().unwrap().blocked = true;
        assert_eq!(s.begin(Some(empty), "hi".into(), 1.0), -5);
        assert!(s.workers.is_empty(), "nothing ran");
    }

    #[test]
    fn stopping_drops_audio_and_stale_ids_read_nothing() {
        let mut s = State {
            generation: 3,
            status: RUNNING,
            pcm: VecDeque::from(vec![1, 2, 3]),
            blocked: false,
            foreground: true,
            run: None,
        };
        assert!(s.current(3));
        s.stop();
        assert_eq!(s.generation, 4);
        assert!(s.pcm.is_empty());
        assert!(!s.current(3), "the stopped reply can never write again");
        s.foreground = false;
        assert!(!s.current(4));
    }

    #[test]
    fn reads_drain_in_order_then_report_the_end() {
        let guard = session().lock().unwrap();
        let id = {
            let mut s = guard.state.lock().unwrap();
            s.stop();
            s.blocked = false;
            s.foreground = true;
            s.status = RUNNING;
            s.pcm.extend([10, 20, 30]);
            s.generation
        };
        drop(guard);
        let mut out = [0i16; 2];
        assert_eq!(read(id, &mut out), 2);
        assert_eq!(out, [10, 20]);
        assert_eq!(read(id, &mut out), 1);
        assert_eq!(out[0], 30);
        assert_eq!(read(id, &mut out), 0, "still running");
        session().lock().unwrap().state.lock().unwrap().status = FINISHED;
        assert_eq!(read(id, &mut out), -10);
        assert_eq!(read(id + 1, &mut out), -2);
        neura_kokoro_cancel(id);
        assert_eq!(read(id, &mut out), -2, "cancelled");
        // SAFETY: null and empty buffers are rejected before any access.
        unsafe {
            assert_eq!(neura_kokoro_read(id, std::ptr::null_mut(), 4), -1);
            assert_eq!(neura_kokoro_begin(std::ptr::null(), 0, 1.0), -1);
        }
    }
}
