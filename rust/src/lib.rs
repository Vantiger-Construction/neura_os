//! `neura_swarm` -- the Rust half of Neura's chat swarm: a small,
//! concurrent critic + memory-extractor pipeline that runs alongside the
//! existing Dart-side persona responder (`NeuraAiService.streamReply`,
//! unchanged). See `api.rs` for the surface exposed to Dart via
//! `flutter_rust_bridge`.

pub mod agents;
pub mod anthropic_client;
pub mod api;
pub mod attunement;
mod engine_session;
mod frb_generated;
pub mod http_client;
mod kokoro;
mod kokoro_install;
mod kokoro_session;
pub mod local_conversation;
pub mod local_model;
mod local_session;
mod ollama_conversation;
mod ollama_install;
mod ollama_latency;
pub mod orchestrator;
