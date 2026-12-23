cmake_minimum_required(VERSION 3.5.0)
project(wpr)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

add_library(entry SHARED
    ${NATIVERENDER_ROOT_PATH}/wpr_core.cpp
    ${NATIVERENDER_ROOT_PATH}/zip_reader.cpp
)

target_link_libraries(entry PUBLIC
    libace_napi.z.so
    libhilog_ndk.z.so
    libz.so
    libdl.so
)
