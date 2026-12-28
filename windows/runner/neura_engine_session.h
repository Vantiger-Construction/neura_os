#pragma once

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <memory>
#include <cstdint>

#include "neura_kokoro_player.h"

// Primary Windows owner for the fixed synthetic protocol and the separate,
// explicitly selected text-only Ollama request path. Endpoints and credentials
// are never accepted from Dart.
class NeuraEngineSession {
 public:
  NeuraEngineSession(flutter::BinaryMessenger* messenger, HWND window);
  ~NeuraEngineSession();
  NeuraEngineSession(const NeuraEngineSession&) = delete;
  NeuraEngineSession& operator=(const NeuraEngineSession&) = delete;
  // The window was minimized, hidden or closed, or the computer is suspending.
  void Background();
  // Another window has focus. Voice stops; a requested written reply may finish.
  void Deactivate();

 private:
  using StateFunction = int (*)();
  using StopFunction = void (*)();
  using ForegroundFunction = void (*)(int);
  using OllamaBegin = int64_t (*)(const unsigned char*, size_t);
  using OllamaPoll = int (*)(int64_t, unsigned char*, size_t);
  using OllamaCancel = void (*)(int64_t);
  using OllamaTiming = int (*)(int64_t, uint64_t*, size_t);
  using OllamaReadinessBegin = int64_t (*)();
  using OllamaInstallBegin = int64_t (*)(int);
  using KokoroInstalled = int (*)();
  using KokoroInstallBegin = int64_t (*)();
  bool Load();
  HWND window_;
  HMODULE library_ = nullptr;
  StateFunction start_ = nullptr;
  StateFunction start_local_ = nullptr;
  StateFunction pause_ = nullptr;
  StateFunction resume_ = nullptr;
  StateFunction status_ = nullptr;
  StopFunction stop_ = nullptr;
  StopFunction block_ = nullptr;
  ForegroundFunction foreground_ = nullptr;
  bool blocked_ = false;
  OllamaBegin ollama_begin_ = nullptr;
  OllamaPoll ollama_poll_ = nullptr;
  OllamaPoll ollama_peek_ = nullptr;
  OllamaCancel ollama_cancel_ = nullptr;
  OllamaTiming ollama_timing_ = nullptr;
  OllamaReadinessBegin ollama_readiness_begin_ = nullptr;
  OllamaTiming ollama_readiness_poll_ = nullptr;
  OllamaInstallBegin ollama_install_begin_ = nullptr;
  OllamaTiming ollama_install_poll_ = nullptr;
  OllamaCancel ollama_install_cancel_ = nullptr;
  KokoroInstalled kokoro_installed_ = nullptr;
  KokoroInstallBegin kokoro_install_begin_ = nullptr;
  OllamaTiming kokoro_install_poll_ = nullptr;
  OllamaCancel kokoro_install_cancel_ = nullptr;
  ForegroundFunction kokoro_foreground_ = nullptr;
  NeuraKokoroPlayer kokoro_player_;
  StopFunction ollama_clear_timing_ = nullptr;
  ForegroundFunction ollama_foreground_ = nullptr;
  StopFunction ollama_block_ = nullptr;
  StopFunction ollama_shutdown_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};


