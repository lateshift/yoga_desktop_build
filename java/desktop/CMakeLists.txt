# Copyright (c) Meta Platforms, Inc. and affiliates.
#
# This source code is licensed under the MIT license found in the
# LICENSE file in the root directory of this source tree.

cmake_minimum_required(VERSION 3.13...3.26)
project(yogajni)
set(CMAKE_VERBOSE_MAKEFILE on)

set(YOGA_ROOT ${CMAKE_CURRENT_SOURCE_DIR}/../..)
include(${YOGA_ROOT}/cmake/project-defaults.cmake)

add_subdirectory(${YOGA_ROOT}/yoga ${CMAKE_CURRENT_BINARY_DIR}/yoga)

file(GLOB SOURCES CONFIGURE_DEPENDS
    ${CMAKE_CURRENT_SOURCE_DIR}/../jni/*.cpp)

add_library(yoga SHARED ${SOURCES})
target_link_libraries(yoga yogacore)

# When cross-compiling, YOGA_JNI_INCLUDE_DIRS can be set to use bundled JNI
# headers instead of the system JDK's
if(YOGA_JNI_INCLUDE_DIRS)
    target_include_directories(yoga PRIVATE ${YOGA_JNI_INCLUDE_DIRS})
else()
    find_package(JNI REQUIRED)
    target_include_directories(yoga PRIVATE ${JNI_INCLUDE_DIRS})
endif()

# The bundled JNI header uses __attribute__((visibility)) for JNIEXPORT, which
# doesn't produce DLL exports on Windows. Override for MinGW cross-compilation.
if(WIN32 AND NOT MSVC)
    target_compile_definitions(yoga PRIVATE
        JNIEXPORT=__declspec\(dllexport\)
        JNIIMPORT=__declspec\(dllimport\))
endif()

# System JDK jni.h uses char* (not const char*) in JNINativeMethod,
# which triggers -Wwritable-strings with string literals (GCC/Clang only)
if(NOT MSVC)
    target_compile_options(yoga PRIVATE -Wno-writable-strings -Wno-write-strings)
endif()

if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    file(GLOB VERSION_SCRIPT CONFIGURE_DEPENDS
        ${CMAKE_CURRENT_SOURCE_DIR}/../yogajni.version)
    target_link_options(yoga PRIVATE -Wl,--version-script=${VERSION_SCRIPT})
endif()
