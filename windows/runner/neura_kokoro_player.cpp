#include "neura_kokoro_player.h"

#include <mmsystem.h>

#include <array>
#include <memory>
#include <vector>

namespace {
constexpr DWORD kSampleRate = 24000;
// Four 200 ms buffers: enough to ride out a slow chunk, small enough that
// Stop leaves no audible tail.
constexpr size_t kBufferSamples = kSampleRate / 5;
constexpr size_t kBuffers = 4;
}  // namespace

NeuraKokoroPlayer::~NeuraKokoroPlayer() { Stop(); }

void NeuraKokoroPlayer::Bind(Begin begin, Read read, Cancel cancel) {
  std::lock_guard<std::mutex> lock(mutex_);
  begin_ = begin;
  read_ = read;
  cancel_ = cancel;
}

int64_t NeuraKokoroPlayer::Speak(const std::string& text, float speed) {
  std::lock_guard<std::mutex> lock(mutex_);
  if (!StopLocked()) return -1;
  if (!begin_ || !read_ || !cancel_) return -1;
  const int64_t id = begin_(reinterpret_cast<const unsigned char*>(text.data()),
                            text.size(), speed);
  if (id <= 0) return id;
  id_ = id;
  state_ = static_cast<int>(State::kPlaying);
  stop_ = false;
  thread_ = std::thread([this, id] { Play(id); });
  return id;
}

bool NeuraKokoroPlayer::Stop() {
  std::lock_guard<std::mutex> lock(mutex_);
  return StopLocked();
}

bool NeuraKokoroPlayer::StopLocked() {
  stop_ = true;
  const int64_t id = id_.load();
  if (cancel_ && id > 0) cancel_(id);
  if (thread_.joinable()) thread_.join();
  if (!cleanup_ok_) return false;
  if (state_ == static_cast<int>(State::kPlaying)) {
    state_ = static_cast<int>(State::kFinished);
  }
  return true;
}

NeuraKokoroPlayer::State NeuraKokoroPlayer::StateOf(int64_t id) const {
  if (id != id_.load()) return State::kFinished;
  return static_cast<State>(state_.load());
}

void NeuraKokoroPlayer::Play(int64_t id) {
  WAVEFORMATEX format{};
  format.wFormatTag = WAVE_FORMAT_PCM;
  format.nChannels = 1;
  format.nSamplesPerSec = kSampleRate;
  format.wBitsPerSample = 16;
  format.nBlockAlign = 2;
  format.nAvgBytesPerSec = kSampleRate * 2;
  HANDLE done = CreateEventW(nullptr, FALSE, FALSE, nullptr);
  HWAVEOUT device = nullptr;
  if (!done || waveOutOpen(&device, WAVE_MAPPER, &format,
                           reinterpret_cast<DWORD_PTR>(done), 0,
                           CALLBACK_EVENT) != MMSYSERR_NOERROR) {
    if (done) CloseHandle(done);
    cancel_(id);
    state_ = static_cast<int>(State::kFailed);
    return;
  }
  struct Buffers {
    std::array<std::vector<int16_t>, kBuffers> samples;
    std::array<WAVEHDR, kBuffers> headers{};
  };
  auto storage = std::make_unique<Buffers>();
  auto& samples = storage->samples;
  auto& headers = storage->headers;
  for (size_t i = 0; i < kBuffers; ++i) {
    samples[i].resize(kBufferSamples);
    headers[i].lpData = reinterpret_cast<LPSTR>(samples[i].data());
    headers[i].dwFlags = WHDR_DONE;  // Free until first written.
  }
  bool ended = false;
  bool failed = false;
  while (!stop_) {
    bool queued = false;
    for (size_t i = 0; i < kBuffers && !ended && !stop_; ++i) {
      if (!(headers[i].dwFlags & WHDR_DONE)) continue;
      if (headers[i].dwFlags & WHDR_PREPARED) {
        if (waveOutUnprepareHeader(device, &headers[i], sizeof(WAVEHDR)) !=
            MMSYSERR_NOERROR) {
          failed = ended = true;
          break;
        }
      }
      const int count = read_(id, samples[i].data(), kBufferSamples);
      if (count > 0) {
        headers[i].dwBufferLength = static_cast<DWORD>(count) * 2;
        headers[i].dwFlags = 0;
        if (waveOutPrepareHeader(device, &headers[i], sizeof(WAVEHDR)) !=
                MMSYSERR_NOERROR ||
            waveOutWrite(device, &headers[i], sizeof(WAVEHDR)) !=
                MMSYSERR_NOERROR) {
          headers[i].dwFlags |= WHDR_DONE;
          failed = true;
          ended = true;
        }
        queued = true;
      } else if (count == -10) {
        ended = true;  // Every sample read; let the device drain.
      } else if (count < 0) {
        failed = count != -2;  // -2: stopped or superseded elsewhere.
        ended = true;
      }
    }
    bool busy = false;
    for (const auto& header : headers) {
      if (!(header.dwFlags & WHDR_DONE)) busy = true;
    }
    if (ended && !busy) break;
    // Wake when a buffer finishes, or soon to look for new samples / Stop.
    if (!queued) WaitForSingleObject(done, 20);
  }
  bool ok = waveOutReset(device) == MMSYSERR_NOERROR;
  for (auto& header : headers) {
    if ((header.dwFlags & WHDR_PREPARED) &&
        waveOutUnprepareHeader(device, &header, sizeof(WAVEHDR)) !=
            MMSYSERR_NOERROR) {
      ok = false;
    }
  }
  if (waveOutClose(device) == MMSYSERR_NOERROR) {
    CloseHandle(done);
  } else {
    // The driver can still hold pointers and the event handle. Quarantine
    // this one set until process exit and never open a replacement player.
    (void)storage.release();
    ok = false;
  }
  if (!ok) {
    cleanup_ok_ = false;
    state_ = static_cast<int>(State::kFailed);
  } else if (!stop_) {
    state_ = static_cast<int>(failed ? State::kFailed : State::kFinished);
  }
}
