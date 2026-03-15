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
    if(WIN32 AND NOT MSVC)
        # The bundled jni.h defines JNIEXPORT as __attribute__((visibility)),
        # which doesn't produce DLL exports on Windows. Generate a wrapper
        # jni.h that includes the real one then overrides the export macros.
        get_filename_component(JNI_REAL_DIR "${YOGA_JNI_INCLUDE_DIRS}" ABSOLUTE)
        set(JNI_WRAPPER_DIR ${CMAKE_CURRENT_BINARY_DIR}/jni-wrapper)
        file(MAKE_DIRECTORY ${JNI_WRAPPER_DIR})
        file(WRITE ${JNI_WRAPPER_DIR}/jni.h
            "#include \"${JNI_REAL_DIR}/jni.h\"\n"
            "#undef JNIEXPORT\n"
            "#define JNIEXPORT __declspec(dllexport)\n"
            "#undef JNIIMPORT\n"
            "#define JNIIMPORT __declspec(dllimport)\n")
        target_include_directories(yoga PRIVATE ${JNI_WRAPPER_DIR})
    else()
        target_include_directories(yoga PRIVATE ${YOGA_JNI_INCLUDE_DIRS})
    endif()
else()
    find_package(JNI REQUIRED)
    target_include_directories(yoga PRIVATE ${JNI_INCLUDE_DIRS})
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
