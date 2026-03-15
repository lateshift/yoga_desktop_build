#!/usr/bin/env bash
# Copyright (c) Meta Platforms, Inc. and affiliates.
#
# This source code is licensed under the MIT license found in the
# LICENSE file in the root directory of this source tree.

# Build Yoga Java/JNI bindings for desktop (macOS/Linux/Windows cross-compile).
# Produces build/desktop/yoga.jar and the native shared library.
#
# Usage:
#   ./build_jni_desktop.sh                  # build for current OS
#   ./build_jni_desktop.sh --target windows # cross-compile Windows DLL via mingw-w64
#
# Requirements:
#   - JAVA_HOME set to a JDK with JNI headers (not needed for --target windows)
#   - CMake
#   - kotlinc (Kotlin compiler)
#   - For --target windows: mingw-w64 cross-compiler (brew install mingw-w64)

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$REPO_ROOT/build/desktop"
TARGET=""
CROSS_COMPILE=false

# ---------- Parse arguments ----------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --target)
            TARGET="$2"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1" >&2
            echo "Usage: $0 [--target windows]" >&2
            exit 1
            ;;
    esac
done

# ---------- Detect OS / target ----------
if [ "$TARGET" = "windows" ]; then
    CROSS_COMPILE=true
    LIB_NAME="yoga.dll"
    LIB_PATTERN="*yoga*.dll"
else
    case "$(uname -s)" in
        Darwin) LIB_NAME="libyoga.dylib" ;;
        Linux)  LIB_NAME="libyoga.so" ;;
        *)      echo "Unsupported OS: $(uname -s)" >&2; exit 1 ;;
    esac
    LIB_PATTERN="$LIB_NAME"
fi

# ---------- Validate prerequisites ----------
if [ "$CROSS_COMPILE" = false ]; then
    if [ -z "${JAVA_HOME:-}" ]; then
        # Try to auto-detect on macOS
        if [ "$(uname -s)" = "Darwin" ] && command -v /usr/libexec/java_home &>/dev/null; then
            JAVA_HOME="$(/usr/libexec/java_home 2>/dev/null)" || true
        fi
        if [ -z "${JAVA_HOME:-}" ]; then
            echo "Error: JAVA_HOME is not set and could not be auto-detected." >&2
            exit 1
        fi
        echo "Auto-detected JAVA_HOME=$JAVA_HOME"
    fi

    if [ ! -d "$JAVA_HOME/include" ]; then
        echo "Error: JAVA_HOME ($JAVA_HOME) does not contain an include/ directory." >&2
        exit 1
    fi
else
    # Cross-compiling for Windows — need mingw-w64
    if ! command -v x86_64-w64-mingw32-g++ &>/dev/null; then
        echo "Error: x86_64-w64-mingw32-g++ not found." >&2
        echo "       Install mingw-w64: brew install mingw-w64" >&2
        exit 1
    fi
fi

if ! command -v cmake &>/dev/null; then
    echo "Error: cmake not found in PATH." >&2
    exit 1
fi

if ! command -v kotlinc &>/dev/null; then
    echo "Error: kotlinc not found in PATH. Install the Kotlin compiler." >&2
    exit 1
fi

mkdir -p "$BUILD_DIR"

# ============================================================
# Step 1: Build native shared library via CMake
# ============================================================
echo "==> Building native library ($LIB_NAME)..."

CMAKE_BUILD_DIR="$BUILD_DIR/cmake-build"
if [ "$CROSS_COMPILE" = true ]; then
    CMAKE_BUILD_DIR="$BUILD_DIR/cmake-build-windows"
fi
mkdir -p "$CMAKE_BUILD_DIR"

CMAKE_EXTRA_ARGS=()

if [ "$CROSS_COMPILE" = true ]; then
    # Generate a MinGW toolchain file
    TOOLCHAIN_FILE="$CMAKE_BUILD_DIR/mingw-toolchain.cmake"
    cat > "$TOOLCHAIN_FILE" << 'TOOLCHAIN_EOF'
set(CMAKE_SYSTEM_NAME Windows)
set(CMAKE_C_COMPILER x86_64-w64-mingw32-gcc)
set(CMAKE_CXX_COMPILER x86_64-w64-mingw32-g++)
set(CMAKE_RC_COMPILER x86_64-w64-mingw32-windres)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
TOOLCHAIN_EOF

    # Use bundled self-contained JNI header (no jni_md.h needed)
    CMAKE_EXTRA_ARGS+=(
        "-DCMAKE_TOOLCHAIN_FILE=$TOOLCHAIN_FILE"
        "-DYOGA_JNI_INCLUDE_DIRS=$REPO_ROOT/lib/jni/real"
    )
else
    CMAKE_EXTRA_ARGS+=("-DJAVA_HOME=$JAVA_HOME")
fi

cmake \
    -S "$REPO_ROOT/java/desktop" \
    -B "$CMAKE_BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    "${CMAKE_EXTRA_ARGS[@]}"

cmake --build "$CMAKE_BUILD_DIR" --config Release --parallel

# Find and copy the shared library
NATIVE_LIB="$(find "$CMAKE_BUILD_DIR" -name "$LIB_PATTERN" -print -quit)"
if [ -z "$NATIVE_LIB" ]; then
    echo "Error: $LIB_NAME not found after build." >&2
    exit 1
fi
cp "$NATIVE_LIB" "$BUILD_DIR/$LIB_NAME"
echo "    -> $BUILD_DIR/$LIB_NAME"

# ============================================================
# Step 2: Compile Java/Kotlin sources into yoga.jar
# ============================================================
echo "==> Compiling Java/Kotlin sources..."

JAVA_SRC_DIR="$REPO_ROOT/java/com/facebook/yoga"
CLASSES_DIR="$BUILD_DIR/classes"
PATCHED_DIR="$BUILD_DIR/patched-sources"
rm -rf "$CLASSES_DIR" "$PATCHED_DIR"
mkdir -p "$CLASSES_DIR" "$PATCHED_DIR/com/facebook/yoga"

# Create a patched YogaNative.kt that uses System.loadLibrary instead of SoLoader
cat > "$PATCHED_DIR/com/facebook/yoga/YogaNative.kt" << 'KOTLIN_EOF'
/*
 * Copyright (c) Meta Platforms, Inc. and affiliates.
 *
 * This source code is licensed under the MIT license found in the
 * LICENSE file in the root directory of this source tree.
 */

package com.facebook.yoga

import com.facebook.yoga.annotations.DoNotStrip

@DoNotStrip
public object YogaNative {
  init {
    System.loadLibrary("yoga")
  }
KOTLIN_EOF

# Append everything after the init block from the original file (the external fun declarations)
sed -n '/^  \/\/ JNI methods/,$ p' "$JAVA_SRC_DIR/YogaNative.kt" >> "$PATCHED_DIR/com/facebook/yoga/YogaNative.kt"

# Build classpath: jsr305 annotations
JSR305_JAR="$REPO_ROOT/lib/jsr-305/jsr305.jar"
if [ ! -f "$JSR305_JAR" ]; then
    echo "Error: jsr305.jar not found at $JSR305_JAR" >&2
    exit 1
fi

# Collect source files, excluding the original YogaNative.kt (we use the patched version)
KT_SOURCES=()
JAVA_SOURCES=()
while IFS= read -r -d '' f; do
    if [ "$f" = "$JAVA_SRC_DIR/YogaNative.kt" ]; then
        continue
    fi
    case "$f" in
        *.kt) KT_SOURCES+=("$f") ;;
        *.java) JAVA_SOURCES+=("$f") ;;
    esac
done < <(find "$JAVA_SRC_DIR" "$REPO_ROOT/java/com/facebook/yoga/annotations" -type f \( -name '*.kt' -o -name '*.java' \) -print0)

# Add the patched YogaNative.kt
KT_SOURCES+=("$PATCHED_DIR/com/facebook/yoga/YogaNative.kt")

# Step 2a: Compile Kotlin sources (kotlinc uses .java files for type resolution but
# does not emit .class files for them, so we compile Java separately after)
kotlinc \
    -classpath "$JSR305_JAR" \
    -d "$CLASSES_DIR" \
    -jvm-target 1.8 \
    -nowarn \
    "${KT_SOURCES[@]}" "${JAVA_SOURCES[@]}"

# Step 2b: Compile Java sources against the Kotlin classes
javac \
    -classpath "$CLASSES_DIR:$JSR305_JAR" \
    -d "$CLASSES_DIR" \
    "${JAVA_SOURCES[@]}"

# Package into yoga.jar
jar cf "$BUILD_DIR/yoga.jar" -C "$CLASSES_DIR" .
echo "    -> $BUILD_DIR/yoga.jar"

# ============================================================
# Done
# ============================================================
echo ""
echo "Build complete! Outputs in $BUILD_DIR:"
echo "  $LIB_NAME  — native shared library"
echo "  yoga.jar    — Java/Kotlin classes"
echo ""
if [ "$CROSS_COMPILE" = true ]; then
    echo "Test on Windows with:"
    echo "  java -Djava.library.path=build\\desktop -cp \"build\\desktop\\yoga.jar;.\" YourTest"
else
    echo "Test with:"
    echo "  java -Djava.library.path=$BUILD_DIR -cp $BUILD_DIR/yoga.jar:. YourTest"
fi
