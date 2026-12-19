#include "neura_engine_session.h"

#include <cstring>
#include <string>

namespace {
template <typename T>
T Lookup(HMODULE library, const char* name) {
  const FARPROC address = GetProcAddress(library, name);
  T result = nullptr;
  static_assert(sizeof(result) == sizeof(address));
  std::memcpy(&result, &address, sizeof(result));
  return result;
}

const char* StateName(int state) {
  switch (state) {
    case 0: return "disabled";
    case 1: return "starting";
    case 2: return "idle";
    case 4: return "unavailable";
    case 5: return "blocked";
    case 6: return "working";
    case 7: return "paused";
    case 8: return "model_unavailable";
    default: return "error";
  }
}
}  // namespace

NeuraEngineSession::NeuraEngineSession(flutter::BinaryMessenger* messenger,
                                     HWND window)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "neura/engine_synthetic_session",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    // Explicit text-only Ollama operations share the native window owner,
    // while the original synthetic protocol keeps its no-argument boundary.
    if (method == "blockOllama") {
      blocked_ = true;
      kokoro_player_.Stop();
      if (ollama_block_) ollama_block_();
      result->Success();
      return;
    }
    if (method == "readOfflineMemory") {
      // Explicit content-free OS query: no DLL load, daemon call or inference.
      if ((call.arguments() &&
           !std::holds_alternative<std::monostate>(*call.arguments())) ||
          blocked_ || !IsWindowVisible(window_) || IsIconic(window_) ||
          GetForegroundWindow() != window_) {
        result->Error("local_unavailable", "Memory snapshot is unavailable.");
        return;
      }
      MEMORYSTATUSEX memory = {};
      memory.dwLength = sizeof(memory);
      if (!GlobalMemoryStatusEx(&memory)) {
        result->Success();
        return;
      }
      flutter::EncodableMap snapshot;
      snapshot[flutter::EncodableValue("totalMiB")] =
          flutter::EncodableValue(static_cast<int64_t>(memory.ullTotalPhys / (1024 * 1024)));
      snapshot[flutter::EncodableValue("availableMiB")] =
          flutter::EncodableValue(static_cast<int64_t>(memory.ullAvailPhys / (1024 * 1024)));
      result->Success(flutter::EncodableValue(snapshot));
      return;
    }
    if (method == "beginOllamaReadiness") {
      const bool visible = IsWindowVisible(window_) && !IsIconic(window_) &&
                           GetForegroundWindow() == window_;
      if ((call.arguments() &&
           !std::holds_alternative<std::monostate>(*call.arguments())) ||
          blocked_ || !visible || !Load() || !ollama_readiness_begin_ ||
          !ollama_readiness_poll_) {
        result->Error("local_unavailable", "Offline readiness check is unavailable in this build or state.");
        return;
      }
      ollama_foreground_(1);
      const auto id = ollama_readiness_begin_();
      if (id <= 0) result->Error("local_unavailable", "Offline worker is unavailable or busy.");
      else result->Success(flutter::EncodableValue(id));
      return;
    }
    if (method == "beginOllamaInstall") {
      // Person-initiated only: the window must be visible and in front,
      // because Install was just pressed. Safe Mode refuses it.
      const bool visible = IsWindowVisible(window_) && !IsIconic(window_) &&
                           GetForegroundWindow() == window_;
      const auto* pin = call.arguments() == nullptr ? nullptr :
          std::get_if<int32_t>(call.arguments());
      if (!pin || (*pin != 0 && *pin != 1) || blocked_ || !visible ||
          !Load() || !ollama_install_begin_ || !ollama_install_poll_ ||
          !ollama_install_cancel_) {
        result->Error("local_unavailable", "Offline model install is unavailable in this build or state.");
        return;
      }
      const auto id = ollama_install_begin_(*pin);
      if (id == -3) result->Error("local_busy", "An offline model install is already running.");
      else if (id <= 0) result->Error("local_unavailable", "Offline model install is unavailable.");
      else result->Success(flutter::EncodableValue(id));
      return;
    }
    if (method == "pollOllamaInstall" || method == "cancelOllamaInstall") {
      const auto* id = call.arguments() == nullptr ? nullptr :
          std::get_if<int64_t>(call.arguments());
      const auto* small_id = call.arguments() == nullptr ? nullptr :
          std::get_if<int32_t>(call.arguments());
      if ((!id && !small_id) || !library_ || !ollama_install_poll_ ||
          !ollama_install_cancel_) {
        result->Error("local_unavailable", "Offline model install is unavailable.");
        return;
      }
      const int64_t generation = id ? *id : *small_id;
      if (method == "cancelOllamaInstall") {
        ollama_install_cancel_(generation);
        result->Success();
        return;
      }
      uint64_t values[4] = {};
      const int count = ollama_install_poll_(generation, values, 4);
      // phase 1..5, failure 0..5, completed never above a known total.
      if (count == 4 && values[0] >= 1 && values[0] <= 5 && values[3] <= 5 &&
          values[2] <= static_cast<uint64_t>(INT64_MAX) &&
          (values[2] == 0 || values[1] <= values[2])) {
        flutter::EncodableMap snapshot;
        snapshot[flutter::EncodableValue("phase")] =
            flutter::EncodableValue(static_cast<int64_t>(values[0]));
        snapshot[flutter::EncodableValue("completed")] =
            flutter::EncodableValue(static_cast<int64_t>(values[1]));
        snapshot[flutter::EncodableValue("total")] =
            flutter::EncodableValue(static_cast<int64_t>(values[2]));
        snapshot[flutter::EncodableValue("failure")] =
            flutter::EncodableValue(static_cast<int64_t>(values[3]));
        result->Success(flutter::EncodableValue(snapshot));
      } else {
        result->Error("local_unavailable", "Offline model install stopped.");
      }
      return;
    }
    if (method == "kokoroInstalled") {
      if (!Load() || !kokoro_installed_) {
        result->Success(flutter::EncodableValue(false));
      } else {
        result->Success(flutter::EncodableValue(kokoro_installed_() == 1));
      }
      return;
    }
    if (method == "beginKokoroInstall") {
      // Person-initiated only: Install was just pressed in a visible window.
      const bool visible = IsWindowVisible(window_) && !IsIconic(window_) &&
                           GetForegroundWindow() == window_;
      if ((call.arguments() &&
           !std::holds_alternative<std::monostate>(*call.arguments())) ||
          blocked_ || !visible || !Load() || !kokoro_install_begin_ ||
          !kokoro_install_poll_ || !kokoro_install_cancel_) {
        result->Error("local_unavailable", "Offline voice install is unavailable in this build or state.");
        return;
      }
      const auto id = kokoro_install_begin_();
      if (id == -3) result->Error("local_busy", "An offline voice install is already running.");
      else if (id <= 0) result->Error("local_unavailable", "Offline voice install is unavailable.");
      else result->Success(flutter::EncodableValue(id));
      return;
    }
    if (method == "pollKokoroInstall" || method == "cancelKokoroInstall" ||
        method == "kokoroState") {
      const auto* id = call.arguments() == nullptr ? nullptr :
          std::get_if<int64_t>(call.arguments());
      const auto* small_id = call.arguments() == nullptr ? nullptr :
          std::get_if<int32_t>(call.arguments());
      if ((!id && !small_id) || !library_) {
        result->Error("local_unavailable", "Offline voice is unavailable.");
        return;
      }
      const int64_t generation = id ? *id : *small_id;
      if (method == "kokoroState") {
        result->Success(flutter::EncodableValue(
            static_cast<int>(kokoro_player_.StateOf(generation))));
        return;
      }
      if (!kokoro_install_poll_ || !kokoro_install_cancel_) {
        result->Error("local_unavailable", "Offline voice install is unavailable.");
        return;
      }
      if (method == "cancelKokoroInstall") {
        kokoro_install_cancel_(generation);
        result->Success();
        return;
      }
      uint64_t values[4] = {};
      const int count = kokoro_install_poll_(generation, values, 4);
      if (count == 4 && values[0] >= 1 && values[0] <= 5 && values[3] <= 5 &&
          values[2] <= static_cast<uint64_t>(INT64_MAX) &&
          values[1] <= values[2]) {
        flutter::EncodableMap snapshot;
        snapshot[flutter::EncodableValue("phase")] =
            flutter::EncodableValue(static_cast<int64_t>(values[0]));
        snapshot[flutter::EncodableValue("completed")] =
            flutter::EncodableValue(static_cast<int64_t>(values[1]));
        snapshot[flutter::EncodableValue("total")] =
            flutter::EncodableValue(static_cast<int64_t>(values[2]));
        snapshot[flutter::EncodableValue("failure")] =
            flutter::EncodableValue(static_cast<int64_t>(values[3]));
        result->Success(flutter::EncodableValue(snapshot));
      } else {
        result->Error("local_unavailable", "Offline voice install stopped.");
      }
      return;
    }
    if (method == "speakKokoro") {
      const auto* args = call.arguments() == nullptr ? nullptr :
          std::get_if<flutter::EncodableMap>(call.arguments());
      const std::string* text = nullptr;
      const double* speed = nullptr;
      if (args) {
        const auto t = args->find(flutter::EncodableValue("text"));
        const auto r = args->find(flutter::EncodableValue("speed"));
        if (t != args->end()) text = std::get_if<std::string>(&t->second);
        if (r != args->end()) speed = std::get_if<double>(&r->second);
      }
      // Matches MAX_TEXT in rust/src/kokoro.rs.
      if (!text || text->empty() || text->size() > 16384 || !speed ||
          !(*speed >= 0.5 && *speed <= 2.0) || blocked_ || !Load() ||
          !kokoro_player_.Bound() || !kokoro_foreground_) {
        result->Error("local_unavailable", "Offline voice is unavailable.");
        return;
      }
      const bool visible = IsWindowVisible(window_) && !IsIconic(window_);
      if (!visible) {
        result->Error("local_unavailable", "Offline voice speaks only while Neura is open.");
        return;
      }
      kokoro_foreground_(1);
      const auto id = kokoro_player_.Speak(*text, static_cast<float>(*speed));
      if (id == -4) result->Error("voice_not_installed", "The offline voice is not installed.");
      else if (id <= 0) result->Error("local_unavailable", "Offline voice is unavailable.");
      else result->Success(flutter::EncodableValue(id));
      return;
    }
    if (method == "stopKokoro") {
      if (!kokoro_player_.Stop()) {
        result->Error("stop_unconfirmed", "Voice shutdown could not be confirmed.");
        return;
      }
      result->Success();
      return;
    }
    if (method == "beginOllama") {
      const auto* input = call.arguments() == nullptr ? nullptr :
          std::get_if<std::string>(call.arguments());
      // Matches MAX_REQUEST in rust/src/ollama_conversation.rs.
      if (!input || input->empty() || input->size() > 24576 || blocked_ || !Load()) {
        result->Error("local_unavailable", "Offline chat is unavailable.");
        return;
      }
      // Focus is not required: a reply that used a tool continues with another
      // request, possibly after the person clicked a different window. The
      // chat screen requires focus to start a turn.
      const bool visible = IsWindowVisible(window_) && !IsIconic(window_);
      ollama_foreground_(visible ? 1 : 0);
      const auto id = ollama_begin_(
          reinterpret_cast<const unsigned char*>(input->data()), input->size());
      if (id <= 0) result->Error("local_unavailable", "Offline chat is unavailable or busy.");
      else result->Success(flutter::EncodableValue(id));
      return;
    }
    if (method == "clearOllamaTiming") {
      if (call.arguments() &&
          !std::holds_alternative<std::monostate>(*call.arguments())) {
        result->Error("invalid_request", "Timing clear accepts no arguments.");
        return;
      }
      if (ollama_clear_timing_) ollama_clear_timing_();
      result->Success();
      return;
    }
    if (method == "pollOllama" || method == "peekOllama" ||
        method == "cancelOllama" || method == "readOllamaTiming" ||
        method == "pollOllamaReadiness") {
      const auto* id = call.arguments() == nullptr ? nullptr :
          std::get_if<int64_t>(call.arguments());
      // StandardMethodCodec encodes small Dart ints as int32_t.
      const auto* small_id = call.arguments() == nullptr ? nullptr :
          std::get_if<int32_t>(call.arguments());
      if ((!id && !small_id) || !library_) {
        result->Error("local_unavailable", "Offline chat is unavailable.");
        return;
      }
      const int64_t generation = id ? *id : *small_id;
      if (method == "pollOllamaReadiness") {
        const bool visible = IsWindowVisible(window_) && !IsIconic(window_) &&
                             GetForegroundWindow() == window_;
        if (!visible) Background();
        if (blocked_ || !visible || !ollama_readiness_poll_) {
          result->Error("local_unavailable", "Offline readiness check stopped.");
          return;
        }
        uint64_t values[7] = {};
        const int count = ollama_readiness_poll_(generation, values, 7);
        if (count == 0) {
          result->Success();
        } else if (count == 7 && values[0] == 1 && values[1] <= 2 &&
                   values[2] <= 2 && values[3] <= 6 && values[4] <= 2 &&
                   values[5] <= static_cast<uint64_t>(INT64_MAX) &&
                   values[6] <= values[5]) {
          const char* keys[] = {"version", "daemon", "daemonVersion", "model",
                                "memory", "totalMiB", "availableMiB"};
          flutter::EncodableMap snapshot;
          for (size_t index = 0; index < 7; ++index) {
            snapshot[flutter::EncodableValue(keys[index])] =
                flutter::EncodableValue(static_cast<int64_t>(values[index]));
          }
          result->Success(flutter::EncodableValue(snapshot));
        } else {
          result->Error("local_unavailable", "Offline readiness check stopped or timed out.");
        }
        return;
      }
      if (method == "readOllamaTiming") {
        const bool visible = IsWindowVisible(window_) && !IsIconic(window_) &&
                             GetForegroundWindow() == window_;
        if (!visible) Background();
        uint64_t values[7] = {};
        if (blocked_ || !visible || !ollama_timing_ ||
            ollama_timing_(generation, values, 7) != 7 || values[0] != 1 ||
            values[1] > 4) {
          result->Success();
          return;
        }
        // Fixed numeric ABI only: no daemon strings, errors or request text.
        const char* keys[] = {"version", "outcome", "preflightUs", "inferenceUs",
                              "deliveryUs", "cancellationUs", "totalUs"};
        flutter::EncodableMap timing;
        for (size_t index = 0; index < 7; ++index) {
          timing[flutter::EncodableValue(keys[index])] = values[index] == UINT64_MAX
              ? flutter::EncodableValue()
              : flutter::EncodableValue(static_cast<int64_t>(values[index]));
        }
        result->Success(flutter::EncodableValue(timing));
        return;
      }
      if (method == "cancelOllama") {
        ollama_cancel_(generation);
        result->Success();
        return;
      }
      if (method == "peekOllama") {
        // Streamed text so far; null before the first token or on an older DLL.
        if (!ollama_peek_) {
          result->Success();
          return;
        }
        unsigned char partial[8192];
        const auto count = ollama_peek_(generation, partial, sizeof(partial));
        if (count > 0 && count <= static_cast<int>(sizeof(partial))) {
          const std::string text(reinterpret_cast<const char*>(partial), count);
          SecureZeroMemory(partial, sizeof(partial));
          result->Success(flutter::EncodableValue(text));
        } else if (count >= 0) result->Success();
        else result->Error("local_unavailable", "Offline request stopped or failed. Check Ollama and the installed model.");
        return;
      }
      unsigned char buffer[8192];
      const auto count = ollama_poll_(generation, buffer, sizeof(buffer));
      if (count > 0 && count <= static_cast<int>(sizeof(buffer))) {
        const std::string text(reinterpret_cast<const char*>(buffer), count);
        SecureZeroMemory(buffer, sizeof(buffer));
        result->Success(flutter::EncodableValue(text));
      } else if (count == 0) result->Success();
      else result->Error("local_unavailable", "Offline request stopped or failed. Check Ollama and the installed model.");
      return;
    }
    if (call.arguments() != nullptr &&
        !std::holds_alternative<std::monostate>(*call.arguments())) {
      result->Error("invalid_request", "Synthetic operations accept no arguments.");
      return;
    }
    if (method == "stopSynthetic") {
      if (stop_) stop_();
      result->Success(flutter::EncodableValue(blocked_ ? "blocked" : "disabled"));
    } else if (method == "blockSynthetic") {
      // Latch even before the DLL has been loaded. Safe Mode/recovery cannot
      // be reversed by reopening the Console or returning to the foreground.
      blocked_ = true;
      if (block_) block_();
      kokoro_player_.Stop();
      if (ollama_block_) ollama_block_();
      result->Success(flutter::EncodableValue("blocked"));
    } else if (method == "pauseSynthetic") {
      result->Success(flutter::EncodableValue(
          blocked_ ? "blocked" : (pause_ ? StateName(pause_()) : "disabled")));
    } else if (method == "startSynthetic" || method == "startLocalCheck" ||
               method == "resumeSynthetic") {
      if (blocked_) {
        result->Success(flutter::EncodableValue("blocked"));
        return;
      }
      if (!Load()) {
        result->Success(flutter::EncodableValue("unavailable"));
        return;
      }
      const bool visible = IsWindowVisible(window_) && !IsIconic(window_) &&
                           GetForegroundWindow() == window_;
      foreground_(visible ? 1 : 0);
      // The local adapter is chosen only by this fixed, argument-free method;
      // Resume keeps whichever adapter the paused session was started on.
      const int state = method == "startSynthetic"    ? start_()
                        : method == "startLocalCheck" ? start_local_()
                                                      : resume_();
      result->Success(flutter::EncodableValue(StateName(state)));
    } else if (method == "syntheticStatus") {
      result->Success(flutter::EncodableValue(
          blocked_ ? "blocked" : (status_ ? StateName(status_()) : "disabled")));
    } else {
      result->NotImplemented();
    }
  });
}

bool NeuraEngineSession::Load() {
  if (library_) return true;
  wchar_t executable[32768];
  const DWORD count = GetModuleFileNameW(nullptr, executable, 32768);
  if (count == 0 || count >= 32768) return false;
  const std::wstring path(executable, count);
  const auto separator = path.find_last_of(L"\\/");
  if (separator == std::wstring::npos) return false;
  const auto library_path = path.substr(0, separator + 1) + L"neura_swarm.dll";
  library_ = LoadLibraryExW(library_path.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (!library_) return false;
  start_ = Lookup<StateFunction>(library_, "neura_engine_start_synthetic");
  start_local_ = Lookup<StateFunction>(library_, "neura_engine_start_local_check");
  pause_ = Lookup<StateFunction>(library_, "neura_engine_pause_synthetic");
  resume_ = Lookup<StateFunction>(library_, "neura_engine_resume_synthetic");
  status_ = Lookup<StateFunction>(library_, "neura_engine_synthetic_status");
  stop_ = Lookup<StopFunction>(library_, "neura_engine_stop_synthetic");
  block_ = Lookup<StopFunction>(library_, "neura_engine_block_synthetic");
  foreground_ = Lookup<ForegroundFunction>(library_, "neura_engine_synthetic_foreground");
  ollama_begin_ = Lookup<OllamaBegin>(library_, "neura_ollama_begin");
  ollama_poll_ = Lookup<OllamaPoll>(library_, "neura_ollama_poll");
  // Optional: streaming falls back to the complete reply without it.
  ollama_peek_ = Lookup<OllamaPoll>(library_, "neura_ollama_peek");
  ollama_cancel_ = Lookup<OllamaCancel>(library_, "neura_ollama_cancel");
  // Optional for compatibility with an older packaged Rust DLL.
  ollama_timing_ = Lookup<OllamaTiming>(library_, "neura_ollama_timing");
  ollama_readiness_begin_ = Lookup<OllamaReadinessBegin>(library_, "neura_ollama_readiness_begin");
  ollama_readiness_poll_ = Lookup<OllamaTiming>(library_, "neura_ollama_readiness_poll");
  // Optional: an older packaged Rust DLL has no person-initiated install.
  ollama_install_begin_ = Lookup<OllamaInstallBegin>(library_, "neura_ollama_install_begin");
  ollama_install_poll_ = Lookup<OllamaTiming>(library_, "neura_ollama_install_poll");
  ollama_install_cancel_ = Lookup<OllamaCancel>(library_, "neura_ollama_install_cancel");
  // Optional: an older packaged Rust DLL has no Kokoro voice.
  kokoro_installed_ = Lookup<KokoroInstalled>(library_, "neura_kokoro_installed");
  kokoro_install_begin_ = Lookup<KokoroInstallBegin>(library_, "neura_kokoro_install_begin");
  kokoro_install_poll_ = Lookup<OllamaTiming>(library_, "neura_kokoro_install_poll");
  kokoro_install_cancel_ = Lookup<OllamaCancel>(library_, "neura_kokoro_install_cancel");
  kokoro_foreground_ = Lookup<ForegroundFunction>(library_, "neura_kokoro_foreground");
  kokoro_player_.Bind(
      Lookup<NeuraKokoroPlayer::Begin>(library_, "neura_kokoro_begin"),
      Lookup<NeuraKokoroPlayer::Read>(library_, "neura_kokoro_read"),
      Lookup<NeuraKokoroPlayer::Cancel>(library_, "neura_kokoro_cancel"));
  ollama_clear_timing_ = Lookup<StopFunction>(library_, "neura_ollama_clear_timing");
  ollama_foreground_ = Lookup<ForegroundFunction>(library_, "neura_ollama_foreground");
  ollama_block_ = Lookup<StopFunction>(library_, "neura_ollama_block");
  ollama_shutdown_ = Lookup<StopFunction>(library_, "neura_ollama_shutdown");
  if (start_ && start_local_ && pause_ && resume_ && status_ && stop_ && block_ && foreground_ &&
      ollama_begin_ && ollama_poll_ && ollama_cancel_ && ollama_foreground_ && ollama_block_ && ollama_shutdown_) return true;
  FreeLibrary(library_);
  library_ = nullptr;
  start_ = nullptr;
  start_local_ = nullptr;
  pause_ = nullptr;
  resume_ = nullptr;
  status_ = nullptr;
  stop_ = nullptr;
  block_ = nullptr;
  foreground_ = nullptr;
  ollama_begin_ = nullptr;
  ollama_poll_ = nullptr;
  ollama_peek_ = nullptr;
  ollama_cancel_ = nullptr;
  ollama_timing_ = nullptr;
  ollama_readiness_begin_ = nullptr;
  ollama_readiness_poll_ = nullptr;
  ollama_install_begin_ = nullptr;
  ollama_install_poll_ = nullptr;
  ollama_install_cancel_ = nullptr;
  kokoro_installed_ = nullptr;
  kokoro_install_begin_ = nullptr;
  kokoro_install_poll_ = nullptr;
  kokoro_install_cancel_ = nullptr;
  kokoro_foreground_ = nullptr;
  kokoro_player_.Bind(nullptr, nullptr, nullptr);
  ollama_clear_timing_ = nullptr;
  ollama_foreground_ = nullptr;
  ollama_block_ = nullptr;
  ollama_shutdown_ = nullptr;
  return false;
}

void NeuraEngineSession::Background() {
  Deactivate();
  if (ollama_foreground_) ollama_foreground_(0);
}

void NeuraEngineSession::Deactivate() {
  if (foreground_) foreground_(0);
  kokoro_player_.Stop();
  if (kokoro_foreground_) kokoro_foreground_(0);
}

NeuraEngineSession::~NeuraEngineSession() {
  channel_->SetMethodCallHandler(nullptr);
  if (stop_) stop_();
  // Stop playback while the DLL it calls into is still loaded.
  kokoro_player_.Stop();
  kokoro_player_.Bind(nullptr, nullptr, nullptr);
  if (ollama_shutdown_) ollama_shutdown_();
  if (library_) FreeLibrary(library_);
}


