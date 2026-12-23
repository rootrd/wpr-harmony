cmake_minimum_required(VERSION 3.5.0)
project(wprhost)

set(MONO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../mono-ohos" CACHE PATH "OHOS-built Mono install prefix")

add_library(wprhost SHARED wpr_host.cpp)

target_compile_options(wprhost PRIVATE -O2 -fvisibility=hidden)
target_link_options(wprhost PRIVATE -Wl,-soname,libwprhost.so -Wl,-z,max-page-size=4096)

target_include_directories(wprhost PRIVATE
    ${MONO_ROOT}/include/mono-2.0
)

target_link_libraries(wprhost PUBLIC
    ${MONO_ROOT}/lib/libmonosgen-2.0.so
    libdl.so
    liblog.so
)
