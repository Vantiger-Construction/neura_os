#include "../../windows/runner/neura_asr_trust.h"

int wmain(int argc, wchar_t** argv) {
  if (argc != 2) return 2;
  winrt::init_apartment();
  neura::VerifiedModelFiles files;
  return files.Verify(std::filesystem::absolute(argv[1]), L"fixture") ? 0 : 1;
}
