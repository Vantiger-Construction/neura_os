//! Person-initiated install of the Kokoro offline voice files.
//!
//! Nothing here runs unless the person presses Install. Three fixed HTTPS
//! files are fetched: the Kokoro-82M int8 model and one voice from a pinned
//! Hugging Face commit, and Microsoft's ONNX Runtime release zip. Each is
//! checked against a pinned size and SHA-256 before it is kept; the runtime
//! DLL is then extracted from the zip and checked against its own pin. URLs
//! and hashes are constants, never taken from IPC. Progress is numeric only,
//! the install can be cancelled at any time, and Safe Mode refuses or stops it.
use ring::digest::{Context, SHA256};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;
use tokio::sync::watch;

/// One pinned download.
pub struct Asset {
    pub url: &'static str,
    pub size: u64,
    pub sha256: &'static str,
    /// Where the verified bytes are kept, relative to the install folder.
    pub file: &'static str,
    /// For a zip: the entry to extract, its size and SHA-256, and where to
    /// keep it. The zip itself is deleted afterwards.
    pub extract: Option<Extract>,
}

pub struct Extract {
    pub entry: &'static str,
    pub size: u64,
    pub sha256: &'static str,
    pub file: &'static str,
}

/// A file from the pinned Hugging Face commit of Kokoro-82M v1.0 ONNX.
macro_rules! hf {
    ($path:literal) => {
        concat!(
            "https://huggingface.co/onnx-community/Kokoro-82M-v1.0-ONNX/resolve/",
            "1939ad2a8e416c0acfeecc08a694d14ef25f2231",
            $path
        )
    };
}

/// Reviewed 2026-12-12; hashes cross-checked with Hugging Face LFS ids and
/// the GitHub release digest.
pub const ASSETS: [Asset; 3] = [
    Asset {
        url: hf!("/onnx/model_quantized.onnx"),
        size: 92_361_116,
        sha256: "fbae9257e1e05ffc727e951ef9b9c98418e6d79f1c9b6b13bd59f5c9028a1478",
        file: "model_quantized.onnx",
        extract: None,
    },
    Asset {
        url: hf!("/voices/af_heart.bin"),
        size: 522_240,
        sha256: "d583ccff3cdca2f7fae535cb998ac07e9fcb90f09737b9a41fa2734ec44a8f0b",
        file: "af_heart.bin",
        extract: None,
    },
    Asset {
        url: "https://github.com/microsoft/onnxruntime/releases/download/v1.32.0/onnxruntime-win-x64-1.32.0.zip",
        size: 96_945_131,
        sha256: "aaa1d04fcf86bd31e84b90bc0cbde80e632bd0720dcc5d8ba05c4fe45c09d127",
        file: "onnxruntime-win-x64-1.32.0.zip",
        extract: Some(Extract {
            entry: "onnxruntime-win-x64-1.32.0/lib/onnxruntime.dll",
            size: 20_602_168,
            sha256: "348c3d29d6995eee37e3451825eaddb7ea7400be3afda6ca2286b12bc775f042",
            file: "onnxruntime.dll",
        }),
    },
];

/// Written only after every file verified.
const MARKER: &str = "installed.v1";
const STALL: Duration = Duration::from_secs(60);
const DEADLINE: Duration = Duration::from_secs(4 * 60 * 60);

pub const INSTALL_FIELDS: usize = 4;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u64)]
pub enum Phase {
    Downloading = 1,
    Verifying = 2,
    Installed = 3,
    Failed = 4,
    Cancelled = 5,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(u64)]
pub enum Failure {
    None = 0,
    Unreachable = 1,
    Refused = 2,
    Stalled = 3,
    /// A file did not match its pinned size or SHA-256.
    Mismatch = 4,
    /// The folder could not be written (disk full, permissions).
    Storage = 5,
}

/// Neura's Kokoro folder: `%LOCALAPPDATA%\Neura\kokoro` on Windows.
pub fn install_dir() -> Option<PathBuf> {
    if !cfg!(windows) {
        return None;
    }
    let base = PathBuf::from(std::env::var_os("LOCALAPPDATA")?);
    base.is_absolute()
        .then(|| base.join("Neura").join("kokoro"))
}

/// The files the engine loads: (runtime, model, voice).
pub fn engine_files(dir: &Path) -> (PathBuf, PathBuf, PathBuf) {
    (
        dir.join("onnxruntime.dll"),
        dir.join(ASSETS[0].file),
        dir.join(ASSETS[1].file),
    )
}

/// True when a completed install is present with the pinned sizes.
pub fn installed(dir: &Path) -> bool {
    let size = |name: &str| std::fs::metadata(dir.join(name)).map(|m| m.len()).ok();
    let runtime = ASSETS[2].extract.as_ref().map(|e| (e.file, e.size));
    dir.join(MARKER).is_file()
        && size(ASSETS[0].file) == Some(ASSETS[0].size)
        && size(ASSETS[1].file) == Some(ASSETS[1].size)
        && runtime.is_some_and(|(file, bytes)| size(file) == Some(bytes))
}

fn total_bytes() -> u64 {
    ASSETS.iter().map(|a| a.size).sum()
}

fn hex(digest: &[u8]) -> String {
    digest.iter().map(|b| format!("{b:02x}")).collect()
}

fn client() -> Result<reqwest::Client, Failure> {
    crate::http_client::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::limited(5))
        .connect_timeout(Duration::from_secs(15))
        .read_timeout(STALL)
        .timeout(DEADLINE)
        .build()
        .map_err(|_| Failure::Unreachable)
}

/// Streams `url` into `dest`, checking size and SHA-256 as it goes.
async fn download(
    client: &reqwest::Client,
    url: &str,
    size: u64,
    sha256: &str,
    dest: &Path,
    mut progress: impl FnMut(u64),
) -> Result<(), Failure> {
    let mut response = client.get(url).send().await.map_err(|error| {
        if error.is_timeout() {
            Failure::Stalled
        } else {
            Failure::Unreachable
        }
    })?;
    if !response.status().is_success() {
        return Err(Failure::Refused);
    }
    if response.content_length().is_some_and(|len| len != size) {
        return Err(Failure::Mismatch);
    }
    let part = dest.with_extension("part");
    let mut file = std::fs::File::create(&part).map_err(|_| Failure::Storage)?;
    let mut hash = Context::new(&SHA256);
    let mut received = 0u64;
    let result = async {
        loop {
            let chunk = match response.chunk().await {
                Ok(Some(chunk)) => chunk,
                Ok(None) => break,
                Err(error) if error.is_timeout() => return Err(Failure::Stalled),
                Err(_) => return Err(Failure::Unreachable),
            };
            received += chunk.len() as u64;
            if received > size {
                return Err(Failure::Mismatch);
            }
            hash.update(&chunk);
            file.write_all(&chunk).map_err(|_| Failure::Storage)?;
            progress(chunk.len() as u64);
        }
        if received != size || hex(hash.finish().as_ref()) != sha256 {
            return Err(Failure::Mismatch);
        }
        file.sync_all().map_err(|_| Failure::Storage)?;
        Ok(())
    }
    .await;
    drop(file);
    if result.is_err() {
        let _ = std::fs::remove_file(&part);
        return result;
    }
    std::fs::rename(&part, dest).map_err(|_| Failure::Storage)
}

fn u16_at(b: &[u8], at: usize) -> Option<u64> {
    b.get(at..at + 2)
        .map(|s| u64::from(u16::from_le_bytes([s[0], s[1]])))
}

fn u32_at(b: &[u8], at: usize) -> Option<u64> {
    b.get(at..at + 4)
        .map(|s| u64::from(u32::from_le_bytes([s[0], s[1], s[2], s[3]])))
}

/// Extracts one stored or deflated entry from a (non-zip64) zip, checking
/// its size and SHA-256. The zip itself was already verified by hash.
fn extract(zip: &Path, want: &Extract, dest: &Path) -> Result<(), Failure> {
    let bad = |_| Failure::Mismatch;
    let mut file = std::fs::File::open(zip).map_err(|_| Failure::Storage)?;
    let len = file.seek(SeekFrom::End(0)).map_err(|_| Failure::Storage)?;
    let tail_len = len.min(65_557);
    let mut tail = vec![0; tail_len as usize];
    file.seek(SeekFrom::Start(len - tail_len))
        .and_then(|_| file.read_exact(&mut tail))
        .map_err(|_| Failure::Storage)?;
    let eocd = (0..tail.len().saturating_sub(21))
        .rev()
        .find(|&i| tail[i..i + 4] == [0x50, 0x4b, 0x05, 0x06])
        .ok_or(Failure::Mismatch)?;
    let entries = u16_at(&tail, eocd + 10).ok_or(Failure::Mismatch)?;
    let dir_size = u32_at(&tail, eocd + 12).ok_or(Failure::Mismatch)?;
    let dir_offset = u32_at(&tail, eocd + 16).ok_or(Failure::Mismatch)?;
    if dir_size > 16 * 1024 * 1024 || dir_offset + dir_size > len {
        return Err(Failure::Mismatch);
    }
    let mut directory = vec![0; dir_size as usize];
    file.seek(SeekFrom::Start(dir_offset))
        .and_then(|_| file.read_exact(&mut directory))
        .map_err(|_| Failure::Storage)?;
    let mut at = 0usize;
    let mut found = None;
    for _ in 0..entries {
        if u32_at(&directory, at) != Some(0x0201_4b50) {
            return Err(Failure::Mismatch);
        }
        let field = |offset| u16_at(&directory, at + offset).ok_or(Failure::Mismatch);
        let wide = |offset| u32_at(&directory, at + offset).ok_or(Failure::Mismatch);
        let (method, compressed, size) = (field(10)?, wide(20)?, wide(24)?);
        let (name_len, extra_len, comment_len) = (field(28)?, field(30)?, field(32)?);
        let local = wide(42)?;
        let name = directory
            .get(at + 46..at + 46 + name_len as usize)
            .ok_or(Failure::Mismatch)?;
        if name == want.entry.as_bytes() {
            found = Some((method, compressed, size, local));
            break;
        }
        at += 46 + (name_len + extra_len + comment_len) as usize;
    }
    let (method, compressed, size, local) = found.ok_or(Failure::Mismatch)?;
    if size != want.size || compressed > len || local + 30 > len {
        return Err(Failure::Mismatch);
    }
    let mut header = [0u8; 30];
    file.seek(SeekFrom::Start(local))
        .and_then(|_| file.read_exact(&mut header))
        .map_err(|_| Failure::Storage)?;
    if u32_at(&header, 0) != Some(0x0403_4b50) {
        return Err(Failure::Mismatch);
    }
    let skip = u16_at(&header, 26).ok_or(Failure::Mismatch)?
        + u16_at(&header, 28).ok_or(Failure::Mismatch)?;
    let mut data = vec![0; compressed as usize];
    file.seek(SeekFrom::Start(local + 30 + skip))
        .and_then(|_| file.read_exact(&mut data))
        .map_err(|_| Failure::Storage)?;
    let bytes = match method {
        0 => data,
        8 => miniz_oxide::inflate::decompress_to_vec_with_limit(&data, want.size as usize)
            .map_err(bad)?,
        _ => return Err(Failure::Mismatch),
    };
    if bytes.len() as u64 != want.size
        || hex(ring::digest::digest(&SHA256, &bytes).as_ref()) != want.sha256
    {
        return Err(Failure::Mismatch);
    }
    let part = dest.with_extension("part");
    std::fs::write(&part, &bytes)
        .and_then(|_| std::fs::rename(&part, dest))
        .map_err(|_| Failure::Storage)
}

#[derive(Debug)]
struct State {
    generation: i64,
    phase: Phase,
    completed: u64,
    failure: Failure,
    blocked: bool,
}

async fn run(
    assets: &[Asset],
    dir: &Path,
    state: &Arc<Mutex<State>>,
    generation: i64,
) -> Result<(), Failure> {
    std::fs::create_dir_all(dir).map_err(|_| Failure::Storage)?;
    let _ = std::fs::remove_file(dir.join(MARKER));
    let client = client()?;
    for asset in assets {
        let dest = dir.join(asset.file);
        let extracted = asset.extract.as_ref().map(|e| dir.join(e.file));
        let done = extracted.as_ref().map_or_else(
            || std::fs::metadata(&dest).is_ok_and(|m| m.len() == asset.size),
            |path| {
                std::fs::metadata(path)
                    .is_ok_and(|m| Some(m.len()) == asset.extract.as_ref().map(|e| e.size))
            },
        );
        if done {
            // Re-check what a previous run kept before trusting it.
            let verified = match (&asset.extract, &extracted) {
                (Some(want), Some(path)) => std::fs::read(path)
                    .is_ok_and(|b| hex(ring::digest::digest(&SHA256, &b).as_ref()) == want.sha256),
                _ => std::fs::read(&dest)
                    .is_ok_and(|b| hex(ring::digest::digest(&SHA256, &b).as_ref()) == asset.sha256),
            };
            if verified {
                advance(state, generation, asset.size);
                continue;
            }
        }
        download(
            &client,
            asset.url,
            asset.size,
            asset.sha256,
            &dest,
            |bytes| advance(state, generation, bytes),
        )
        .await?;
        if let (Some(want), Some(path)) = (&asset.extract, &extracted) {
            set_phase(state, generation, Phase::Verifying);
            let result = extract(&dest, want, path);
            let _ = std::fs::remove_file(&dest);
            result?;
            set_phase(state, generation, Phase::Downloading);
        }
    }
    std::fs::write(
        dir.join(MARKER),
        b"kokoro-82m-v1.0 q8 af_heart ort-1.32.0\n",
    )
    .map_err(|_| Failure::Storage)
}

fn advance(state: &Arc<Mutex<State>>, generation: i64, bytes: u64) {
    let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
    if s.generation == generation {
        s.completed = (s.completed + bytes).min(total_bytes());
    }
}

fn set_phase(state: &Arc<Mutex<State>>, generation: i64, phase: Phase) {
    let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
    if s.generation == generation {
        s.phase = phase;
    }
}

struct Install {
    state: Arc<Mutex<State>>,
    cancel: Option<watch::Sender<bool>>,
    worker: Option<std::thread::JoinHandle<()>>,
}

impl Install {
    fn new() -> Self {
        Self {
            state: Arc::new(Mutex::new(State {
                generation: 0,
                phase: Phase::Cancelled,
                completed: 0,
                failure: Failure::None,
                blocked: false,
            })),
            cancel: None,
            worker: None,
        }
    }

    fn begin(&mut self, assets: &'static [Asset], dir: PathBuf) -> i64 {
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
            let mut s = self.state.lock().unwrap_or_else(|p| p.into_inner());
            s.generation += 1;
            s.phase = Phase::Downloading;
            s.completed = 0;
            s.failure = Failure::None;
            s.generation
        };
        let (cancel, mut receiver) = watch::channel(false);
        let state = self.state.clone();
        let spawned = std::thread::Builder::new()
            .name("neura-kokoro-install".into())
            .spawn(move || {
                let result = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .map_err(|_| Failure::Storage)
                    .map(|runtime| {
                        runtime.block_on(async {
                            tokio::select! {
                                result = run(assets, &dir, &state, generation) => Some(result),
                                _ = receiver.wait_for(|c| *c) => None,
                            }
                        })
                    });
                let mut s = state.lock().unwrap_or_else(|p| p.into_inner());
                if s.generation != generation {
                    return;
                }
                match result {
                    Ok(Some(Ok(()))) => s.phase = Phase::Installed,
                    Ok(None) => s.phase = Phase::Cancelled,
                    Ok(Some(Err(failure))) | Err(failure) => {
                        s.phase = Phase::Failed;
                        s.failure = failure;
                    }
                }
            });
        match spawned {
            Ok(worker) => {
                self.cancel = Some(cancel);
                self.worker = Some(worker);
            }
            Err(_) => {
                let mut s = self.state.lock().unwrap_or_else(|p| p.into_inner());
                s.phase = Phase::Failed;
                s.failure = Failure::Storage;
            }
        }
        generation
    }

    fn cancel(&mut self) {
        if let Some(cancel) = self.cancel.take() {
            let _ = cancel.send(true);
        }
    }

    fn snapshot(&self, id: i64) -> Option<[u64; INSTALL_FIELDS]> {
        let s = self.state.lock().unwrap_or_else(|p| p.into_inner());
        (id == s.generation).then(|| [s.phase as u64, s.completed, total_bytes(), s.failure as u64])
    }
}

fn install() -> &'static Mutex<Install> {
    static INSTALL: OnceLock<Mutex<Install>> = OnceLock::new();
    INSTALL.get_or_init(|| Mutex::new(Install::new()))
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

/// Cancel and join the worker before the DLL can be released.
pub(crate) fn shutdown() {
    block();
    let worker = install()
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .worker
        .take();
    if let Some(worker) = worker {
        let _ = worker.join();
    }
}

/// 1 when the Kokoro voice is installed, 0 when not, -1 off Windows.
#[no_mangle]
pub extern "C" fn neura_kokoro_installed() -> i32 {
    install_dir().map_or(-1, |dir| i32::from(installed(&dir)))
}

/// Starts the install. Returns its id, -1 off Windows, -3 while one runs,
/// -5 when blocked by Safe Mode.
#[no_mangle]
pub extern "C" fn neura_kokoro_install_begin() -> i64 {
    let Some(dir) = install_dir() else {
        return -1;
    };
    install()
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .begin(&ASSETS, dir)
}

/// Writes `[phase, completed bytes, total bytes, failure]` for install `id`.
/// Returns the field count, -1 for a bad buffer, -2 for a stale id.
///
/// # Safety
/// `buffer` must point to `capacity` aligned, writable u64 elements.
#[no_mangle]
pub unsafe extern "C" fn neura_kokoro_install_poll(
    id: i64,
    buffer: *mut u64,
    capacity: usize,
) -> i32 {
    if buffer.is_null() || capacity < INSTALL_FIELDS {
        return -1;
    }
    let Some(snapshot) = install()
        .lock()
        .unwrap_or_else(|p| p.into_inner())
        .snapshot(id)
    else {
        return -2;
    };
    // SAFETY: the caller supplies a separate aligned output buffer of sufficient size.
    unsafe { std::ptr::copy_nonoverlapping(snapshot.as_ptr(), buffer, INSTALL_FIELDS) };
    INSTALL_FIELDS as i32
}

/// Cancels install `id`; a stale id is ignored.
#[no_mangle]
pub extern "C" fn neura_kokoro_install_cancel(id: i64) {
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
    use axum::{routing::get, Router};

    fn sha(bytes: &[u8]) -> String {
        hex(ring::digest::digest(&SHA256, bytes).as_ref())
    }

    fn temp() -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "neura-kokoro-test-{}-{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    async fn serve(router: Router) -> String {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        format!("http://{address}")
    }

    fn plain_client() -> reqwest::Client {
        crate::http_client::builder().no_proxy().build().unwrap()
    }

    /// A minimal one-entry zip, laid out like Microsoft's release zips.
    fn zip_with(name: &str, contents: &[u8], deflate: bool) -> Vec<u8> {
        let (method, data) = if deflate {
            (8u16, miniz_oxide::deflate::compress_to_vec(contents, 6))
        } else {
            (0u16, contents.to_vec())
        };
        let header = |zip: &mut Vec<u8>, central: bool| {
            if central {
                zip.extend_from_slice(&0x0201_4b50u32.to_le_bytes());
                zip.extend_from_slice(&[20, 0]);
            } else {
                zip.extend_from_slice(&0x0403_4b50u32.to_le_bytes());
            }
            zip.extend_from_slice(&[20, 0, 0, 0]);
            zip.extend_from_slice(&method.to_le_bytes());
            zip.extend_from_slice(&[0; 8]); // time, date, crc (unchecked)
            zip.extend_from_slice(&(data.len() as u32).to_le_bytes());
            zip.extend_from_slice(&(contents.len() as u32).to_le_bytes());
            zip.extend_from_slice(&(name.len() as u16).to_le_bytes());
            zip.extend_from_slice(&[0, 0]);
            if central {
                zip.extend_from_slice(&[0; 10]); // comment, disk, attributes
                zip.extend_from_slice(&0u32.to_le_bytes()); // local offset
            }
            zip.extend_from_slice(name.as_bytes());
        };
        let mut zip = Vec::new();
        header(&mut zip, false);
        zip.extend_from_slice(&data);
        let directory = zip.len();
        header(&mut zip, true);
        let directory_len = zip.len() - directory;
        zip.extend_from_slice(&0x0605_4b50u32.to_le_bytes());
        zip.extend_from_slice(&[0, 0, 0, 0, 1, 0, 1, 0]);
        zip.extend_from_slice(&(directory_len as u32).to_le_bytes());
        zip.extend_from_slice(&(directory as u32).to_le_bytes());
        zip.extend_from_slice(&[0, 0]);
        zip
    }

    #[test]
    fn pinned_assets_are_https_and_complete() {
        for asset in &ASSETS {
            assert!(asset.url.starts_with("https://"), "{}", asset.url);
            assert_eq!(asset.sha256.len(), 64);
            assert!(asset.size > 0);
        }
        assert!(ASSETS[0]
            .url
            .ends_with("/1939ad2a8e416c0acfeecc08a694d14ef25f2231/onnx/model_quantized.onnx"));
        assert!(ASSETS[1]
            .url
            .ends_with("/1939ad2a8e416c0acfeecc08a694d14ef25f2231/voices/af_heart.bin"));
        assert_eq!(ASSETS[2].extract.as_ref().unwrap().file, "onnxruntime.dll");
        if !cfg!(windows) {
            assert_eq!(install_dir(), None);
            assert_eq!(neura_kokoro_installed(), -1);
            assert_eq!(neura_kokoro_install_begin(), -1);
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn downloads_are_kept_only_when_size_and_hash_match() {
        let body = b"synthetic voice bytes".to_vec();
        let served = body.clone();
        let base = serve(
            Router::new()
                .route("/ok", get(move || async move { served.clone() }))
                .route(
                    "/missing",
                    get(|| async { (axum::http::StatusCode::NOT_FOUND, "") }),
                ),
        )
        .await;
        let dir = temp();
        let client = plain_client();
        let ok = format!("{base}/ok");
        let len = body.len() as u64;
        let dest = dir.join("voice.bin");
        let mut seen = 0;
        download(&client, &ok, len, &sha(&body), &dest, |b| seen += b)
            .await
            .unwrap();
        assert_eq!(std::fs::read(&dest).unwrap(), body);
        assert_eq!(seen, len);

        let wrong = dir.join("wrong.bin");
        let zeros = "0".repeat(64);
        let result = download(&client, &ok, len, &zeros, &wrong, |_| {}).await;
        assert_eq!(result, Err(Failure::Mismatch));
        assert!(!wrong.exists(), "nothing unverified is kept");
        assert!(!wrong.with_extension("part").exists());

        let sized = download(&client, &ok, 3, &sha(&body), &wrong, |_| {}).await;
        assert_eq!(sized, Err(Failure::Mismatch));
        let missing = format!("{base}/missing");
        let refused = download(&client, &missing, 1, &sha(b""), &wrong, |_| {}).await;
        assert_eq!(refused, Err(Failure::Refused));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn the_runtime_is_extracted_only_when_it_matches_its_pin() {
        let dir = temp();
        let dll = b"synthetic runtime library bytes, repeated ".repeat(50);
        let dll_sha: &'static str = Box::leak(sha(&dll).into_boxed_str());
        let ones: &'static str = Box::leak("1".repeat(64).into_boxed_str());
        for deflate in [true, false] {
            let zip = dir.join("rt.zip");
            std::fs::write(&zip, zip_with("pkg/lib/onnxruntime.dll", &dll, deflate)).unwrap();
            let want = Extract {
                entry: "pkg/lib/onnxruntime.dll",
                size: dll.len() as u64,
                sha256: dll_sha,
                file: "onnxruntime.dll",
            };
            let out = dir.join("onnxruntime.dll");
            extract(&zip, &want, &out).unwrap();
            assert_eq!(std::fs::read(&out).unwrap(), dll);
            std::fs::remove_file(&out).unwrap();

            let tampered = Extract {
                sha256: ones,
                ..want
            };
            assert_eq!(extract(&zip, &tampered, &out), Err(Failure::Mismatch));
            assert!(!out.exists());
            let elsewhere = Extract {
                entry: "pkg/other.dll",
                ..tampered
            };
            assert_eq!(extract(&zip, &elsewhere, &out), Err(Failure::Mismatch));
        }
        std::fs::write(dir.join("junk.zip"), b"not a zip").unwrap();
        let want = Extract {
            entry: "x",
            size: 1,
            sha256: "",
            file: "x",
        };
        let junk = extract(&dir.join("junk.zip"), &want, &dir.join("x"));
        assert_eq!(junk, Err(Failure::Mismatch));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn installed_needs_the_marker_and_pinned_sizes() {
        let dir = temp();
        assert!(!installed(&dir));
        let sized = |name: &str, len: u64| {
            let file = std::fs::File::create(dir.join(name)).unwrap();
            file.set_len(len).unwrap();
        };
        sized(ASSETS[0].file, ASSETS[0].size);
        sized(ASSETS[1].file, ASSETS[1].size);
        sized("onnxruntime.dll", ASSETS[2].extract.as_ref().unwrap().size);
        assert!(!installed(&dir), "no marker until every file verified");
        std::fs::write(dir.join(MARKER), b"x").unwrap();
        assert!(installed(&dir));
        sized(ASSETS[1].file, 10);
        assert!(!installed(&dir));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn a_blocked_install_is_refused_and_stale_ids_are_ignored() {
        let mut install = Install::new();
        install.state.lock().unwrap().blocked = true;
        assert_eq!(install.begin(&ASSETS, temp()), -5);
        assert!(install.snapshot(99).is_none());
        let mut out = [0u64; INSTALL_FIELDS];
        // SAFETY: `out` holds INSTALL_FIELDS elements; null is rejected first.
        unsafe {
            assert_eq!(
                neura_kokoro_install_poll(i64::MAX, out.as_mut_ptr(), out.len()),
                -2
            );
            assert_eq!(neura_kokoro_install_poll(1, std::ptr::null_mut(), 4), -1);
        }
    }
}
