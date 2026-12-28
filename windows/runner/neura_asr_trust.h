#pragma once

#include <windows.h>
#include <wincrypt.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Data.Json.h>

#include <array>
#include <filesystem>
#include <string>
#include <vector>

namespace neura {
struct ModelPin {
  const wchar_t* profile;
  const wchar_t* filename;
  const wchar_t* digest;
};
constexpr ModelPin kModelPins[] = {
#include "neura_asr_pins.inc"
};

// Keep read-only file handles and parent directory handles alive until Sherpa
// has finished opening its model. Prevent replacement or renaming during load.
class VerifiedModelFiles {
 public:
  VerifiedModelFiles() = default;
  VerifiedModelFiles(const VerifiedModelFiles&) = delete;
  VerifiedModelFiles& operator=(const VerifiedModelFiles&) = delete;
  ~VerifiedModelFiles() {
    for (const auto handle : handles_) CloseHandle(handle);
  }

  bool Verify(const std::filesystem::path& root, const std::wstring& profile) {
    try {
      auto current = root.root_path();
      for (const auto& part : root.relative_path()) {
        current /= part;
        if (Open(current, true) == INVALID_HANDLE_VALUE) return false;
      }
      auto manifest = Open(root / L"neura-asr-manifest.json", false);
      if (manifest == INVALID_HANDLE_VALUE) return false;
      LARGE_INTEGER size{};
      if (!GetFileSizeEx(manifest, &size) || size.QuadPart <= 0 ||
          size.QuadPart > 65536) return false;
      std::string bytes(static_cast<size_t>(size.QuadPart), '\0');
      DWORD count{};
      if (!ReadFile(manifest, bytes.data(), static_cast<DWORD>(bytes.size()),
                    &count, nullptr) || count != bytes.size()) return false;
      if (bytes.compare(0, 3, "\xEF\xBB\xBF") == 0) bytes.erase(0, 3);
      auto record = winrt::Windows::Data::Json::JsonObject::Parse(winrt::to_hstring(bytes));
      if (record.GetNamedString(L"profileId") != profile ||
          record.GetNamedBoolean(L"networkRequired") ||
          record.GetNamedString(L"licenseEvidence").empty()) return false;
      const auto hashes = record.GetNamedObject(L"fileSha256");
      unsigned matched = 0;
      for (const auto& pin : kModelPins) {
        if (profile != pin.profile) continue;
        if (hashes.GetNamedString(pin.filename) != pin.digest) return false;
        auto file = Open(root / pin.filename, false);
        if (file == INVALID_HANDLE_VALUE || Digest(file) != pin.digest) return false;
        ++matched;
      }
      return matched == 4 && hashes.Size() == matched;
    } catch (...) {
      return false;
    }
  }

 private:
  HANDLE Open(const std::filesystem::path& path, bool directory) {
    const DWORD access = directory ? FILE_READ_ATTRIBUTES : GENERIC_READ;
    const DWORD sharing = FILE_SHARE_READ | (directory ? FILE_SHARE_WRITE : 0);
    HANDLE handle = CreateFileW(path.c_str(), access, sharing, nullptr,
        OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT |
        (directory ? FILE_FLAG_BACKUP_SEMANTICS : FILE_FLAG_SEQUENTIAL_SCAN), nullptr);
    if (handle == INVALID_HANDLE_VALUE) return handle;
    handles_.push_back(handle);
    BY_HANDLE_FILE_INFORMATION info{};
    if (!GetFileInformationByHandle(handle, &info) ||
        (info.dwFileAttributes & (FILE_ATTRIBUTE_REPARSE_POINT | FILE_ATTRIBUTE_OFFLINE)) ||
        ((info.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) != directory)
      return INVALID_HANDLE_VALUE;
    return handle;
  }

  static std::wstring Digest(HANDLE file) {
    HCRYPTPROV provider{};
    HCRYPTHASH hash{};
    if (!CryptAcquireContextW(&provider, nullptr, nullptr, PROV_RSA_AES,
                              CRYPT_VERIFYCONTEXT)) return {};
    bool ok = CryptCreateHash(provider, CALG_SHA_256, 0, 0, &hash) != FALSE;
    std::array<BYTE, 32768> buffer{};
    DWORD read{};
    while (ok) {
      ok = ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &read, nullptr) != FALSE;
      if (!ok || read == 0) break;
      ok = CryptHashData(hash, buffer.data(), read, 0) != FALSE;
    }
    std::array<BYTE, 32> bytes{};
    DWORD size = static_cast<DWORD>(bytes.size());
    ok = ok && CryptGetHashParam(hash, HP_HASHVAL, bytes.data(), &size, 0) && size == bytes.size();
    if (hash) CryptDestroyHash(hash);
    CryptReleaseContext(provider, 0);
    if (!ok) return {};
    constexpr wchar_t hex[] = L"0123456789abcdef";
    std::wstring result;
    for (BYTE byte : bytes) {
      result += hex[byte >> 4];
      result += hex[byte & 15];
    }
    return result;
  }
  std::vector<HANDLE> handles_;
};
}  // namespace neura
