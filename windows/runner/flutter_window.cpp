#include "flutter_window.h"

#include <cstdlib>
#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include <screen_retriever_windows/screen_retriever_windows_plugin_c_api.h>
#include <window_manager_plus/window_manager_plus_plugin.h>

#include "neura_native_diagnostics.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             int window_id, bool is_mascot)
    : project_(project), window_id_(window_id), is_mascot_(is_mascot) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    RecordNeuraNativeBreadcrumb("flutter_controller_create_failed");
    return false;
  }
  RecordNeuraNativeBreadcrumb("flutter_controller_created");

  auto* engine = flutter_controller_->engine();

  // Dart asks for this role immediately after attaching its dependency-free
  // bootstrap frame. Install the channel before plugins so discovery cannot
  // race plugin registration.
  window_role_ = std::make_unique<NeuraWindowRole>(
      engine->messenger(), window_id_, is_mascot_);
  RecordNeuraNativeBreadcrumb("window_role_channel_registered");

  if (is_mascot_) {
    // The mascot owns a second Flutter engine but uses only these two plugins.
    // Registering the complete plugin set here would duplicate process-global
    // plugin state, including flutter_tts, and could clobber the primary
    // engine's method channels. This is independent of issue #32's native TTS
    // crash and remains worthwhile even while spoken startup audio stays off.
    WindowManagerPlusPluginRegisterWithRegistrar(
        engine->GetRegistrarForPlugin("WindowManagerPlusPlugin"));
    ScreenRetrieverWindowsPluginCApiRegisterWithRegistrar(
        engine->GetRegistrarForPlugin("ScreenRetrieverWindowsPluginCApi"));
  } else {
    RegisterPlugins(engine);
  }

  // A plugin may install its own unhandled-exception filter. Reassert Neura's
  // pass-through logger afterward; it records a privacy-safe breadcrumb and
  // still returns EXCEPTION_CONTINUE_SEARCH for normal Windows reporting.
  InstallNeuraNativeCrashHandlers();
  RecordNeuraNativeBreadcrumb("plugins_registered");

  speech_recognizer_ =
      std::make_unique<NeuraSpeechRecognizer>(engine->messenger());
  if (!is_mascot_) {
    local_tts_ = std::make_unique<NeuraWindowsTts>(engine->messenger());
    local_speech_input_ =
        std::make_unique<NeuraLocalSpeechInput>(engine->messenger(), GetHandle());
    on_device_asr_ =
        std::make_unique<NeuraOnDeviceAsr>(engine->messenger(), GetHandle());
    if (window_id_ == 0) {
      engine_session_ =
          std::make_unique<NeuraEngineSession>(engine->messenger(), GetHandle());
      local_conversation_ =
          std::make_unique<NeuraLocalConversation>(engine->messenger(), GetHandle());
    }
  }
  RecordNeuraNativeBreadcrumb("native_channels_registered");
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([this]() {
    RecordNeuraNativeBreadcrumb(is_mascot_ ? "mascot_first_frame"
                                           : "primary_first_frame");
    if (is_mascot_) {
      this->Show();
    } else {
      // Use the available desktop area for the main app, while retaining the
      // normal title bar and Restore control. The floating companion keeps
      // its separate compact size.
      ::ShowWindow(GetHandle(), SW_SHOWMAXIMIZED);
    }
  });

  // Flutter can complete the first frame before the show callback is
  // registered. This ensures a frame is pending; it is a no-op otherwise.
  flutter_controller_->ForceRedraw();

  return true;
}


void FlutterWindow::OnDestroy() {
  local_speech_input_.reset();
  local_tts_.reset();
  local_conversation_.reset();
  engine_session_.reset();
  // Both custom channel owners retain the engine's BinaryMessenger. Release
  // them before destroying the FlutterViewController/engine.
  window_role_.reset();
  // This synchronously stops PortAudio, joins the decoder, and discards any
  // queued segments before the engine or window can disappear.
  on_device_asr_.reset();
  speech_recognizer_.reset();

  if (!is_mascot_ && flutter_controller_) {
    // Closing the main window ends Neura. Every native resource Neura owns
    // (speech, voice, offline engine, recorder) has been released above.
    // Destroying the engine now would also run window_manager_plus 1.0.5's
    // plugin teardown, which unregisters its channel after the engine has
    // detached the messenger and dereferences a null engine in
    // FlutterDesktopMessengerSetCallback (0xC0000005, flutter_windows.dll
    // +0x1551f) on every close. That package has no newer release, so end the
    // process here instead of destroying the engine.
    RecordNeuraNativeBreadcrumb("primary_window_closed");
    ::TerminateProcess(::GetCurrentProcess(), EXIT_SUCCESS);
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Enforce host lifecycle before plugins can consume the window message.
  // Returning to the foreground never restarts a synthetic session.
  // Losing focus stops voice and capture; only leaving the screen also stops a
  // written reply.
  const bool deactivated =
      (message == WM_ACTIVATEAPP && !wparam) ||
      (message == WM_ACTIVATE && LOWORD(wparam) == WA_INACTIVE);
  const bool off_screen =
      (message == WM_SIZE && wparam == SIZE_MINIMIZED) ||
      (message == WM_SHOWWINDOW && !wparam) ||
      (message == WM_POWERBROADCAST && wparam == PBT_APMSUSPEND) ||
      message == WM_CLOSE;
  if (deactivated || off_screen) {
    if (local_tts_) local_tts_->Background();
    if (local_speech_input_) local_speech_input_->Background();
    if (local_conversation_) local_conversation_->Background();
    if (engine_session_) {
      if (off_screen) {
        engine_session_->Background();
      } else {
        engine_session_->Deactivate();
      }
    }
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case NeuraOnDeviceAsr::kDrainMessage:
      if (on_device_asr_) {
        on_device_asr_->DrainPendingSegments();
      }
      return 0;
    case WM_FONTCHANGE:
      // A font broadcast can arrive while a window is being torn down.
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
