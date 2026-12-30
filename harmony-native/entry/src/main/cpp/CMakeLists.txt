cmake_minimum_required(VERSION 3.5.0)
project(voice_note_encoder)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_library(voice_note_encoder SHARED voice_note_encoder.cpp)

find_library(ACE_NAPI_LIB ace_napi.z)
find_library(MEDIA_ACODEC_LIB native_media_acodec)
find_library(MEDIA_AVMUXER_LIB native_media_avmuxer)
find_library(MEDIA_CORE_LIB native_media_core)
find_library(MEDIA_CODECBASE_LIB native_media_codecbase)
find_library(DL_LIB dl)

target_link_libraries(voice_note_encoder PUBLIC
  ${ACE_NAPI_LIB}
  ${MEDIA_ACODEC_LIB}
  ${MEDIA_AVMUXER_LIB}
  ${MEDIA_CORE_LIB}
  ${MEDIA_CODECBASE_LIB}
  ${DL_LIB}
)
