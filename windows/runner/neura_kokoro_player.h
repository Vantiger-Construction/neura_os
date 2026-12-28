#pragma once

#include <windows.h>

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>

// Plays one Kokoro reply at a time through waveOut. Samples come from the
// Rust session (16-bit mono 24 kHz); this owns only the audio device. Stop checks
// the device reset and close results before acknowledging shutdown.
class NeuraKokoroPlayer {
 public:
  using Begin = int64_t (*)(const unsigned char*, size_t, float);
  using Read = int (*)(int64_t, int16_t*, size_t);
  using Cancel = void (*)(int64_t);

  enum class State { kPlaying = 0, kFinished = 1, kFailed = 2 };

  NeuraKokoroPlayer() = default;
  ~NeuraKokoroPlayer();
  NeuraKokoroPlayer(const NeuraKokoroPlayer&) = delete;
  NeuraKokoroPlayer& operator=(const NeuraKokoroPlayer&) = delete;

  void Bind(Begin begin, Read read, Cancel cancel);
  bool Bound() const { return begin_ && read_ && cancel_; }

  // Stops any current reply, then starts this one. Returns the reply id, or
  // the session's negative refusal code.
  int64_t Speak(const std::string& text, float speed);
  // Unconfirmed driver cleanup permanently disarms this player.
  bool Stop();
  // State of reply `id`; a superseded or stopped id reports kFinished.
  State StateOf(int64_t id) const;

 private:
  bool StopLocked();
  void Play(int64_t id);
  std::atomic<bool> cleanup_ok_{true};

  Begin begin_ = nullptr;
  Read read_ = nullptr;
  Cancel cancel_ = nullptr;
  std::mutex mutex_;
  std::thread thread_;
  std::atomic<bool> stop_{false};
  std::atomic<int64_t> id_{0};
  std::atomic<int> state_{static_cast<int>(State::kFinished)};
};
