cmake_minimum_required(VERSION 3.14)
project(neura_asr_harness LANGUAGES CXX)

# Standalone: no Flutter, PortAudio, Sherpa SDK, model, download, or microphone.
find_package(Threads REQUIRED)
# Exercise the exact production catalog before any SDK or model is installed.
include("${CMAKE_CURRENT_SOURCE_DIR}/../../windows/cmake/NeuraSpeechPins.cmake")
neura_generate_speech_pins(
  "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/runner/neura_asr_pins.csv"
  "${CMAKE_CURRENT_BINARY_DIR}/neura_asr_pins.inc")
add_executable(neura_asr_session_test neura_asr_session_test.cpp)
target_compile_features(neura_asr_session_test PRIVATE cxx_std_20)
target_link_libraries(neura_asr_session_test PRIVATE Threads::Threads)
if(MSVC)
  target_compile_options(neura_asr_session_test PRIVATE /W4 /WX /EHsc)
else()
  target_compile_options(neura_asr_session_test PRIVATE -Wall -Wextra -Werror)
endif()
enable_testing()
add_test(NAME neura_asr_session COMMAND neura_asr_session_test)
set_tests_properties(neura_asr_session PROPERTIES TIMEOUT 30)

# Multilingual VAD + whole-phrase pipeline (Windows Whisper profile).
add_executable(neura_segmented_asr_test neura_segmented_asr_test.cpp)
target_compile_features(neura_segmented_asr_test PRIVATE cxx_std_20)
target_link_libraries(neura_segmented_asr_test PRIVATE Threads::Threads)
if(MSVC)
  target_compile_options(neura_segmented_asr_test PRIVATE /W4 /WX /EHsc)
else()
  target_compile_options(neura_segmented_asr_test PRIVATE -Wall -Wextra -Werror)
endif()
add_test(NAME neura_segmented_asr COMMAND neura_segmented_asr_test)
set_tests_properties(neura_segmented_asr PROPERTIES TIMEOUT 30)
