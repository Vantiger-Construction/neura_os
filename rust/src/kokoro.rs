//! Kokoro-82M offline voice: text to 24 kHz audio, entirely on this computer.
//!
//! Text becomes phonemes with a dictionary-only English G2P (misaki-rs with
//! espeak off, so no GPL code and no outside process). A word the dictionary
//! does not know is looked up in a short list of fixed names, then spelled
//! letter by letter; it is never sent anywhere. Phonemes map to Kokoro's
//! 115-entry vocabulary, at most [MAX_TOKENS] per run.
//!
//! Inference uses ONNX Runtime loaded at run time from an explicit path the
//! person installed (`ort` with `load-dynamic`): nothing is downloaded or
//! linked at build time, and no path comes from model output or IPC text.
//! A run can be terminated mid-inference so Stop is immediate.
#![allow(dead_code)] // The playback seam that calls this lands separately.

use misaki_rs::fallback::FallbackError;
use misaki_rs::{Fallback, Language, G2P};
use std::path::Path;
use std::sync::Mutex;

/// Kokoro's context is 512 ids including the pad at each end.
pub const MAX_TOKENS: usize = 510;
/// Kokoro's output sample rate.
pub const SAMPLE_RATE: u32 = 24_000;
/// Width of one voice style vector.
pub const STYLE_WIDTH: usize = 256;
/// Longest text accepted for one reply, in bytes.
pub const MAX_TEXT: usize = 16_384;

/// Kokoro v1.0 vocabulary from onnx-community/Kokoro-82M-v1.0-ONNX
/// `tokenizer.json` (`model.vocab`, 115 entries, id 0 is the pad `$`).
const VOCAB: &[(char, i64)] = &[
    ('$', 0),
    (';', 1),
    (':', 2),
    (',', 3),
    ('.', 4),
    ('!', 5),
    ('?', 6),
    ('\u{2014}', 9),
    ('\u{2026}', 10),
    ('"', 11),
    ('(', 12),
    (')', 13),
    ('\u{201c}', 14),
    ('\u{201d}', 15),
    (' ', 16),
    ('\u{0303}', 17),
    ('\u{02a3}', 18),
    ('\u{02a5}', 19),
    ('\u{02a6}', 20),
    ('\u{02a8}', 21),
    ('\u{1d5d}', 22),
    ('\u{ab67}', 23),
    ('A', 24),
    ('I', 25),
    ('O', 31),
    ('Q', 33),
    ('S', 35),
    ('T', 36),
    ('W', 39),
    ('Y', 41),
    ('\u{1d4a}', 42),
    ('a', 43),
    ('b', 44),
    ('c', 45),
    ('d', 46),
    ('e', 47),
    ('f', 48),
    ('h', 50),
    ('i', 51),
    ('j', 52),
    ('k', 53),
    ('l', 54),
    ('m', 55),
    ('n', 56),
    ('o', 57),
    ('p', 58),
    ('q', 59),
    ('r', 60),
    ('s', 61),
    ('t', 62),
    ('u', 63),
    ('v', 64),
    ('w', 65),
    ('x', 66),
    ('y', 67),
    ('z', 68),
    ('\u{0251}', 69),
    ('\u{0250}', 70),
    ('\u{0252}', 71),
    ('\u{00e6}', 72),
    ('\u{03b2}', 75),
    ('\u{0254}', 76),
    ('\u{0255}', 77),
    ('\u{00e7}', 78),
    ('\u{0256}', 80),
    ('\u{00f0}', 81),
    ('\u{02a4}', 82),
    ('\u{0259}', 83),
    ('\u{025a}', 85),
    ('\u{025b}', 86),
    ('\u{025c}', 87),
    ('\u{025f}', 90),
    ('\u{0261}', 92),
    ('\u{0265}', 99),
    ('\u{0268}', 101),
    ('\u{026a}', 102),
    ('\u{029d}', 103),
    ('\u{026f}', 110),
    ('\u{0270}', 111),
    ('\u{014b}', 112),
    ('\u{0273}', 113),
    ('\u{0272}', 114),
    ('\u{0274}', 115),
    ('\u{00f8}', 116),
    ('\u{0278}', 118),
    ('\u{03b8}', 119),
    ('\u{0153}', 120),
    ('\u{0279}', 123),
    ('\u{027e}', 125),
    ('\u{027b}', 126),
    ('\u{0281}', 128),
    ('\u{027d}', 129),
    ('\u{0282}', 130),
    ('\u{0283}', 131),
    ('\u{0288}', 132),
    ('\u{02a7}', 133),
    ('\u{028a}', 135),
    ('\u{028b}', 136),
    ('\u{028c}', 138),
    ('\u{0263}', 139),
    ('\u{0264}', 140),
    ('\u{03c7}', 142),
    ('\u{028e}', 143),
    ('\u{0292}', 147),
    ('\u{0294}', 148),
    ('\u{02c8}', 156),
    ('\u{02cc}', 157),
    ('\u{02d0}', 158),
    ('\u{02b0}', 162),
    ('\u{02b2}', 164),
    ('\u{2193}', 169),
    ('\u{2192}', 171),
    ('\u{2197}', 172),
    ('\u{2198}', 173),
    ('\u{1d7b}', 177),
];

fn vocab_id(c: char) -> Option<i64> {
    VOCAB.iter().find(|(v, _)| *v == c).map(|(_, id)| *id)
}

/// Fixed pronunciations for names the dictionary lacks.
const NAMES: &[(&str, &str)] = &[("neura", "nˈʊɹə")];

/// US letter names from misaki's own dictionary, stressed for spelling.
const LETTERS: [&str; 26] = [
    "ˈA",
    "bˈi",
    "sˈi",
    "dˈi",
    "ˈi",
    "ˈɛf",
    "ʤˈi",
    "ˈAʧ",
    "ˈI",
    "ʤˈA",
    "kˈA",
    "ˈɛl",
    "ˈɛm",
    "ˈɛn",
    "ˈO",
    "pˈi",
    "kjˈu",
    "ˈɑɹ",
    "ˈɛs",
    "tˈi",
    "jˈu",
    "vˈi",
    "dˈʌbᵊlju",
    "ˈɛks",
    "wˈI",
    "zˈi",
];

/// Unknown words: a fixed name, else spelled out; never an outside process.
struct LocalFallback;

impl Fallback for LocalFallback {
    fn phonemize(&self, word: &str) -> Result<String, FallbackError> {
        let lower = word.to_lowercase();
        if let Some((_, phonemes)) = NAMES.iter().find(|(name, _)| *name == lower) {
            return Ok((*phonemes).to_owned());
        }
        let spelled: Vec<&str> = lower
            .bytes()
            .filter(u8::is_ascii_lowercase)
            .map(|b| LETTERS[usize::from(b - b'a')])
            .collect();
        if spelled.is_empty() {
            return Err(FallbackError::NoPhonemes {
                word: String::new(),
            });
        }
        Ok(spelled.join(" "))
    }
}

/// English text to Kokoro phonemes. Building it parses the embedded
/// dictionaries, so keep one per engine rather than one per reply.
pub struct Phonemizer {
    g2p: G2P,
}

impl Phonemizer {
    pub fn new() -> Self {
        Self {
            g2p: G2P::with_fallback(Language::EnglishUS, Some(Box::new(LocalFallback))),
        }
    }

    /// Phonemes for `text`, or None when there is nothing speakable.
    pub fn phonemize(&self, text: &str) -> Option<String> {
        if text.len() > MAX_TEXT {
            return None;
        }
        let (phonemes, _) = self.g2p.g2p(text).ok()?;
        let phonemes = phonemes.trim().to_owned();
        (!tokenize(&phonemes).is_empty()).then_some(phonemes)
    }
}

impl Default for Phonemizer {
    fn default() -> Self {
        Self::new()
    }
}

/// Kokoro ids for a phoneme string; characters outside the vocabulary
/// (such as the unknown marker) are dropped.
pub fn tokenize(phonemes: &str) -> Vec<i64> {
    phonemes.chars().filter_map(vocab_id).collect()
}

const SENTENCE: [i64; 5] = [4, 5, 6, 1, 10]; // . ! ? ; …
const SPACE: i64 = 16;

/// Fewest tokens before the first run may end, so a short "Sure." is spoken
/// together with the sentence after it.
const FIRST_MIN: usize = 12;

/// Splits ids for speaking: the first run ends at the first sentence end
/// (at least [FIRST_MIN] tokens in), so the first words play after one
/// sentence is synthesized instead of a whole run; later runs use [chunk].
pub fn speech_chunks(tokens: &[i64], limit: usize) -> Vec<Vec<i64>> {
    let skip = tokens.iter().take_while(|t| **t == SPACE).count();
    let rest = &tokens[skip..];
    let window = &rest[..rest.len().min(limit)];
    let first = window
        .iter()
        .enumerate()
        .skip(FIRST_MIN)
        .find(|(_, t)| SENTENCE.contains(t))
        .map(|(i, _)| i + 1);
    match first {
        Some(end) if end < rest.len() => {
            let mut chunks = vec![rest[..end].to_vec()];
            chunks.extend(chunk(&rest[end..], limit));
            chunks
        }
        _ => chunk(rest, limit),
    }
}

/// Splits ids into runs of at most `limit`, preferring to end a run after
/// sentence punctuation, then after a space, so speech pauses naturally.
pub fn chunk(tokens: &[i64], limit: usize) -> Vec<Vec<i64>> {
    let mut chunks = Vec::new();
    let mut rest = tokens;
    loop {
        // No run starts with a space: drop the ones left after a cut.
        let skip = rest.iter().take_while(|t| **t == SPACE).count();
        rest = &rest[skip..];
        if rest.is_empty() {
            return chunks;
        }
        if rest.len() <= limit {
            chunks.push(rest.to_vec());
            return chunks;
        }
        let window = &rest[..limit];
        let cut = window
            .iter()
            .rposition(|t| SENTENCE.contains(t))
            .or_else(|| window.iter().rposition(|t| *t == SPACE))
            .map_or(limit, |i| i + 1);
        let (head, tail) = rest.split_at(cut);
        chunks.push(head.to_vec());
        rest = tail;
    }
}

/// One Kokoro voice: rows of 256 float32 style values, indexed by token count.
pub struct Voice {
    rows: Vec<[f32; STYLE_WIDTH]>,
}

impl Voice {
    /// Parses a raw little-endian float32 voice file (e.g. 510×1×256).
    pub fn from_bytes(bytes: &[u8]) -> Option<Self> {
        const ROW: usize = STYLE_WIDTH * 4;
        if bytes.is_empty() || !bytes.len().is_multiple_of(ROW) || bytes.len() / ROW > 1024 {
            return None;
        }
        let rows = bytes
            .as_chunks::<ROW>()
            .0
            .iter()
            .map(|row| {
                let mut style = [0f32; STYLE_WIDTH];
                for (value, raw) in style.iter_mut().zip(row.as_chunks::<4>().0) {
                    *value = f32::from_le_bytes(*raw);
                }
                style
            })
            .collect::<Vec<_>>();
        rows.iter()
            .all(|row| row.iter().all(|v| v.is_finite()))
            .then_some(Self { rows })
    }

    /// Style for a run of `tokens` ids (pads excluded), clamped to the file.
    pub fn style(&self, tokens: usize) -> &[f32; STYLE_WIDTH] {
        &self.rows[tokens.min(self.rows.len() - 1)]
    }
}

/// ONNX Runtime allows one environment per process: load the runtime once
/// and reuse it. A failed load is retried on the next explicit start.
fn environment(runtime: &Path) -> Result<ort::environment::Environment, EngineError> {
    static ENVIRONMENT: Mutex<Option<ort::environment::Environment>> = Mutex::new(None);
    let mut slot = ENVIRONMENT.lock().unwrap_or_else(|p| p.into_inner());
    if let Some(environment) = slot.as_ref() {
        return Ok(environment.clone());
    }
    let environment = ort::init_from(runtime)
        .map_err(|_| EngineError::Runtime)?
        .with_name("neura-kokoro")
        .build()
        .map_err(|_| EngineError::Runtime)?;
    *slot = Some(environment.clone());
    Ok(environment)
}

/// Options for one synthesis run. ONNX Runtime otherwise keeps the memory of
/// the longest sentence spoken so far until the process ends: on the 2026-12
/// test PC, 422 MB instead of 195 MB after a 12 s sentence, at the same speed.
/// The local chat model needs that memory on small PCs.
pub fn run_options() -> Result<ort::session::RunOptions, EngineError> {
    let mut run = ort::session::RunOptions::new().map_err(|_| EngineError::Runtime)?;
    // Only an optimization: speech must still work if a runtime rejects it.
    let _ = run.set("memory.enable_memory_arena_shrinkage", "cpu:0");
    Ok(run)
}

/// A loaded Kokoro model. Runs are serialized by `&mut self`.
pub struct Engine {
    session: ort::session::Session,
}

/// Why the engine could not start or speak. Never carries text.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EngineError {
    Runtime,
    Model,
    Cancelled,
    Inference,
}

impl Engine {
    /// Loads ONNX Runtime from `runtime` and the model from `model`. Both
    /// paths come from Neura's own install folder, never from IPC text.
    pub fn load(runtime: &Path, model: &Path) -> Result<Self, EngineError> {
        let environment = environment(runtime)?;
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().clamp(1, 4))
            .unwrap_or(2);
        let session = ort::session::Session::builder(&environment)
            .map_err(|_| EngineError::Runtime)?
            .with_intra_threads(threads)
            .map_err(|_| EngineError::Runtime)?
            .commit_from_file(model)
            .map_err(|_| EngineError::Model)?;
        Ok(Self { session })
    }

    /// Synthesizes one chunk of at most [MAX_TOKENS] ids at `speed`
    /// (1.0 normal). `run` lets another thread terminate it mid-inference.
    pub fn synthesize(
        &mut self,
        tokens: &[i64],
        voice: &Voice,
        speed: f32,
        run: &ort::session::RunOptions,
    ) -> Result<Vec<f32>, EngineError> {
        if tokens.is_empty() || tokens.len() > MAX_TOKENS || !(0.5..=2.0).contains(&speed) {
            return Err(EngineError::Inference);
        }
        let mut ids = Vec::with_capacity(tokens.len() + 2);
        ids.push(0);
        ids.extend_from_slice(tokens);
        ids.push(0);
        let input_ids = ort::value::Tensor::from_array(([1usize, ids.len()], ids))
            .map_err(|_| EngineError::Inference)?;
        let style = ort::value::Tensor::from_array((
            [1usize, STYLE_WIDTH],
            voice.style(tokens.len()).to_vec(),
        ))
        .map_err(|_| EngineError::Inference)?;
        let speed = ort::value::Tensor::from_array(([1usize], vec![speed]))
            .map_err(|_| EngineError::Inference)?;
        let outputs = self
            .session
            .run_with_options(ort::inputs![input_ids, style, speed], run)
            .map_err(|_| EngineError::Cancelled)?;
        let (_, samples) = outputs[0]
            .try_extract_tensor::<f32>()
            .map_err(|_| EngineError::Inference)?;
        Ok(samples.iter().map(|s| s.clamp(-1.0, 1.0)).collect())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::OnceLock;

    fn phonemizer() -> &'static Phonemizer {
        static P: OnceLock<Phonemizer> = OnceLock::new();
        P.get_or_init(Phonemizer::new)
    }

    #[test]
    fn vocabulary_matches_the_published_tokenizer() {
        assert_eq!(VOCAB.len(), 115);
        assert_eq!(VOCAB.iter().map(|(_, id)| *id).max(), Some(177));
        assert_eq!(vocab_id('$'), Some(0));
        assert_eq!(vocab_id(' '), Some(16));
        assert_eq!(vocab_id('ˈ'), Some(156));
        assert_eq!(vocab_id('ə'), Some(83));
        let mut ids: Vec<_> = VOCAB.iter().map(|(_, id)| *id).collect();
        ids.dedup();
        assert_eq!(ids.len(), 115, "ids are unique and ascending");
    }

    #[test]
    fn known_words_use_the_dictionary_and_unknown_ones_stay_local() {
        let p = phonemizer();
        assert_eq!(
            p.phonemize("Hello, world!").as_deref(),
            Some("həlˈO, wˈɜɹld!")
        );
        assert_eq!(
            p.phonemize("Neura is here.").as_deref(),
            Some("nˈʊɹə ɪz hˈɪɹ.")
        );
        let spelled = p.phonemize("qzx").unwrap();
        assert_eq!(spelled, "kjˈu zˈi ˈɛks");
        assert!(!spelled.contains('❓'));
        assert_eq!(p.phonemize("   "), None);
        assert_eq!(p.phonemize(&"a".repeat(MAX_TEXT + 1)), None);
    }

    #[test]
    fn every_letter_and_name_tokenizes_completely() {
        for phonemes in LETTERS.iter().chain(NAMES.iter().map(|(_, p)| p)) {
            assert_eq!(
                tokenize(phonemes).len(),
                phonemes.chars().count(),
                "{phonemes} has a character outside Kokoro's vocabulary"
            );
        }
    }

    #[test]
    fn long_text_is_chunked_at_sentence_ends_within_the_limit() {
        let sentence = tokenize("həlˈO wˈɜɹld. ");
        let tokens: Vec<i64> = sentence.iter().copied().cycle().take(1200).collect();
        let chunks = chunk(&tokens, MAX_TOKENS);
        assert!(chunks.len() >= 3);
        for c in &chunks {
            assert!(!c.is_empty() && c.len() <= MAX_TOKENS);
            assert_ne!(c[0], 16, "no chunk starts with a space");
        }
        for c in &chunks[..chunks.len() - 1] {
            assert_eq!(*c.last().unwrap(), 4, "ends after a full stop");
        }
        let unbroken = vec![43i64; 1100];
        assert!(chunk(&unbroken, MAX_TOKENS)
            .iter()
            .all(|c| c.len() <= MAX_TOKENS));
        assert_eq!(chunk(&unbroken, MAX_TOKENS).concat(), unbroken);
    }

    #[test]
    fn the_first_spoken_run_ends_after_the_first_full_sentence() {
        let sentence = tokenize("həlˈO wˈɜɹld. ");
        let tokens: Vec<i64> = sentence.iter().copied().cycle().take(1200).collect();
        let chunks = speech_chunks(&tokens, MAX_TOKENS);
        assert_eq!(chunks[0], tokenize("həlˈO wˈɜɹld."), "one sentence first");
        // A sentence shorter than FIRST_MIN is spoken with the next one.
        let short = tokenize("ʃˈʊɹ. ");
        let replies: Vec<i64> = short.iter().copied().cycle().take(600).collect();
        let first = &speech_chunks(&replies, MAX_TOKENS)[0];
        assert!(first.len() > FIRST_MIN && first.len() < 2 * FIRST_MIN);
        assert_eq!(*first.last().unwrap(), 4);
        assert!(chunks[1].len() > chunks[0].len(), "later runs stay large");
        for c in &chunks {
            assert!(!c.is_empty() && c.len() <= MAX_TOKENS);
            assert_ne!(c[0], SPACE, "no run starts with a space");
        }
        let joined: Vec<i64> = tokens.iter().copied().filter(|t| *t != SPACE).collect();
        let spoken: Vec<i64> = chunks
            .concat()
            .into_iter()
            .filter(|t| *t != SPACE)
            .collect();
        assert_eq!(spoken, joined, "nothing but spaces is dropped");

        // Without a sentence end, or with one only at the end, it is chunk().
        let unbroken = vec![43i64; 1100];
        assert_eq!(
            speech_chunks(&unbroken, MAX_TOKENS),
            chunk(&unbroken, MAX_TOKENS)
        );
        let one = tokenize("ðɪs ɪz ə lˈɔŋɡɚ sˈɛntəns.");
        assert_eq!(speech_chunks(&one, MAX_TOKENS), vec![one.clone()]);
        assert!(speech_chunks(&[SPACE, SPACE], MAX_TOKENS).is_empty());
    }

    #[test]
    fn voice_files_are_validated_and_styles_clamped() {
        let mut bytes = Vec::new();
        for row in 0..510u32 {
            for _ in 0..STYLE_WIDTH {
                bytes.extend_from_slice(&(row as f32).to_le_bytes());
            }
        }
        let voice = Voice::from_bytes(&bytes).unwrap();
        assert_eq!(voice.style(3)[0], 3.0);
        assert_eq!(
            voice.style(510)[0],
            509.0,
            "510 tokens clamps to the last row"
        );
        assert!(Voice::from_bytes(&bytes[..bytes.len() - 4]).is_none());
        assert!(Voice::from_bytes(&[]).is_none());
        let mut bad = bytes.clone();
        bad[..4].copy_from_slice(&f32::NAN.to_le_bytes());
        assert!(Voice::from_bytes(&bad).is_none());
    }

    #[test]
    fn a_missing_runtime_fails_closed() {
        let missing = Path::new("definitely-missing-onnxruntime.dll");
        assert!(matches!(
            Engine::load(missing, Path::new("missing.onnx")),
            Err(EngineError::Runtime)
        ));
    }

    /// Real model check. Set NEURA_KOKORO_DIR to a folder holding
    /// onnxruntime.dll (or .so), model_quantized.onnx and af_heart.bin.
    #[test]
    #[ignore]
    fn speaks_with_the_installed_model() {
        let dir = std::path::PathBuf::from(std::env::var("NEURA_KOKORO_DIR").unwrap());
        let runtime = if cfg!(windows) {
            "onnxruntime.dll"
        } else {
            "libonnxruntime.so"
        };
        let mut engine =
            Engine::load(&dir.join(runtime), &dir.join("model_quantized.onnx")).unwrap();
        let voice = Voice::from_bytes(&std::fs::read(dir.join("af_heart.bin")).unwrap()).unwrap();
        let tokens = tokenize(&phonemizer().phonemize("Hi, I'm Neura.").unwrap());
        let run = run_options().unwrap();
        let samples = engine.synthesize(&tokens, &voice, 1.0, &run).unwrap();
        let seconds = samples.len() as f32 / SAMPLE_RATE as f32;
        assert!((0.4..5.0).contains(&seconds), "{seconds}s");
        assert!(samples.iter().any(|s| s.abs() > 0.05), "not silent");
    }
}
