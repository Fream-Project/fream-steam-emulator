# Fream build of gbe_fork's regular steam_api (Windows, MinGW), mirroring premake5.lua's api_regular.
cmake_minimum_required(VERSION 3.20)
project(gbe_api CXX C)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(SRC "${GBE_SRC}")
set(DEPS "${GBE_DEPS}")
# GBE_SHIM: headers that forward Windows header names written in mixed case (e.g. DbgHelp.h) to MinGW's lower case.

file(GLOB_RECURSE EMU_SOURCES
    "${SRC}/dll/*.cpp" "${SRC}/dll/*.cc" "${SRC}/dll/*.c"
    "${SRC}/proto_gen/win/*.cc"
    "${SRC}/libs/*.cpp" "${SRC}/libs/*.c" "${SRC}/libs/*.cc")
list(FILTER EMU_SOURCES EXCLUDE REGEX "/libs/detours/")
list(FILTER EMU_SOURCES EXCLUDE REGEX "/dll/wrap\\.cpp$")
list(APPEND EMU_SOURCES
    "${SRC}/crash_printer/win.cpp"
    "${SRC}/helpers/common_helpers.cpp"
    "${SRC}/helpers/dbg_log.cpp")

add_library(steam_api SHARED ${EMU_SOURCES})
set_target_properties(steam_api PROPERTIES PREFIX "" OUTPUT_NAME "${GBE_NAME}")
target_include_directories(steam_api PRIVATE
    "${GBE_SHIM}"
    "${SRC}/dll" "${SRC}/proto_gen/win" "${SRC}/libs" "${SRC}/libs/utfcpp" "${SRC}/helpers"
    "${SRC}/crash_printer" "${SRC}/sdk" "${SRC}/overlay_experimental"
    "${DEPS}/include" "${GBE_SSQ_INCLUDE}")
option(GBE_DEBUG_LOG "Write STEAM_LOG_*.log next to the DLL" OFF)
if(GBE_DEBUG_LOG)
    set(GBE_MODE DEBUG)
else()
    set(GBE_MODE NDEBUG EMU_RELEASE_BUILD)
endif()
target_compile_definitions(steam_api PRIVATE
    UTF_CPP_CPLUSPLUS=201703L CURL_STATICLIB CONTROLLER_SUPPORT "EMU_BUILD_STRING=fream"
    ${GBE_MODE} _CRT_SECURE_NO_WARNINGS _CRT_DECLARE_NONSTDC_NAMES)
target_link_directories(steam_api PRIVATE "${DEPS}/lib")
file(GLOB ABSL_LIBS "${DEPS}/lib/libabsl_*.a")
target_link_options(steam_api PRIVATE -static)
target_link_libraries(steam_api PRIVATE
    ssq curl mbedtls mbedx509 mbedcrypto everest p256m opus portaudio SDL3 protobuf
    -Wl,--start-group ${ABSL_LIBS} -Wl,--end-group
    utf8_range utf8_validity zs
    ws2_32 iphlpapi wldap32 winmm bcrypt dbghelp ntdll xinput gdi32 dwmapi opengl32 dxgi crypt32 secur32
    setupapi ole32 oleaut32 uuid imm32 version cfgmgr32 ksuser avrt)
