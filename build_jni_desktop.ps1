# Copyright (c) Meta Platforms, Inc. and affiliates.
#
# This source code is licensed under the MIT license found in the
# LICENSE file in the root directory of this source tree.

# Build Yoga Java/JNI bindings for desktop (Windows).
# Produces build/desktop/yoga.jar and build/desktop/yoga.dll
#
# Requirements:
#   - JAVA_HOME set to a JDK with JNI headers
#   - CMake
#   - kotlinc (Kotlin compiler)
#   - A C++ compiler (Visual Studio / Build Tools)

$ErrorActionPreference = "Stop"

$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Definition
$BuildDir = Join-Path $RepoRoot "build\desktop"

# ---------- Validate prerequisites ----------
if (-not $env:JAVA_HOME) {
    # Try to auto-detect from registry
    $jdkKey = Get-ItemProperty -Path "HKLM:\SOFTWARE\JavaSoft\JDK" -ErrorAction SilentlyContinue
    if ($jdkKey -and $jdkKey.CurrentVersion) {
        $verKey = Get-ItemProperty -Path "HKLM:\SOFTWARE\JavaSoft\JDK\$($jdkKey.CurrentVersion)" -ErrorAction SilentlyContinue
        if ($verKey -and $verKey.JavaHome) {
            $env:JAVA_HOME = $verKey.JavaHome
        }
    }
    if (-not $env:JAVA_HOME) {
        Write-Error "JAVA_HOME is not set and could not be auto-detected."
        exit 1
    }
    Write-Host "Auto-detected JAVA_HOME=$env:JAVA_HOME"
}

if (-not (Test-Path (Join-Path $env:JAVA_HOME "include"))) {
    Write-Error "JAVA_HOME ($env:JAVA_HOME) does not contain an include\ directory."
    exit 1
}

if (-not (Get-Command cmake -ErrorAction SilentlyContinue)) {
    Write-Error "cmake not found in PATH."
    exit 1
}

if (-not (Get-Command kotlinc -ErrorAction SilentlyContinue)) {
    Write-Error "kotlinc not found in PATH. Install the Kotlin compiler."
    exit 1
}

New-Item -ItemType Directory -Force -Path $BuildDir | Out-Null

# ============================================================
# Step 1: Build native shared library via CMake
# ============================================================
Write-Host "==> Building native library (yoga.dll)..."

$CmakeBuildDir = Join-Path $BuildDir "cmake-build"
New-Item -ItemType Directory -Force -Path $CmakeBuildDir | Out-Null

cmake `
    -S (Join-Path $RepoRoot "java\desktop") `
    -B $CmakeBuildDir `
    -DCMAKE_BUILD_TYPE=Release `
    -DJAVA_HOME="$env:JAVA_HOME"

if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

cmake --build $CmakeBuildDir --config Release --parallel

if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# Find and copy the DLL (MSVC puts it under Release/ subfolder)
$NativeLib = Get-ChildItem -Path $CmakeBuildDir -Recurse -Filter "yoga.dll" | Select-Object -First 1
if (-not $NativeLib) {
    Write-Error "yoga.dll not found after build."
    exit 1
}
Copy-Item $NativeLib.FullName (Join-Path $BuildDir "yoga.dll")
Write-Host "    -> $BuildDir\yoga.dll"

# ============================================================
# Step 2: Compile Java/Kotlin sources into yoga.jar
# ============================================================
Write-Host "==> Compiling Java/Kotlin sources..."

$JavaSrcDir = Join-Path $RepoRoot "java\com\facebook\yoga"
$AnnotationsDir = Join-Path $RepoRoot "java\com\facebook\yoga\annotations"
$ClassesDir = Join-Path $BuildDir "classes"
$PatchedDir = Join-Path $BuildDir "patched-sources\com\facebook\yoga"

if (Test-Path $ClassesDir) { Remove-Item -Recurse -Force $ClassesDir }
if (Test-Path (Join-Path $BuildDir "patched-sources")) { Remove-Item -Recurse -Force (Join-Path $BuildDir "patched-sources") }
New-Item -ItemType Directory -Force -Path $ClassesDir | Out-Null
New-Item -ItemType Directory -Force -Path $PatchedDir | Out-Null

# Create a patched YogaNative.kt that uses System.loadLibrary instead of SoLoader
$OrigNative = Get-Content (Join-Path $JavaSrcDir "YogaNative.kt") -Raw
$JniMethodsStart = $OrigNative.IndexOf("  // JNI methods")
if ($JniMethodsStart -lt 0) {
    Write-Error "Could not find '// JNI methods' marker in YogaNative.kt"
    exit 1
}
$JniMethodsBlock = $OrigNative.Substring($JniMethodsStart)

$PatchedContent = @"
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
$JniMethodsBlock
"@

Set-Content -Path (Join-Path $PatchedDir "YogaNative.kt") -Value $PatchedContent -Encoding UTF8

# Build classpath: jsr305 annotations
$Jsr305Jar = Join-Path $RepoRoot "lib\jsr-305\jsr305.jar"
if (-not (Test-Path $Jsr305Jar)) {
    Write-Error "jsr305.jar not found at $Jsr305Jar"
    exit 1
}

# Collect source files
$KtSources = @()
$JavaSources = @()

$AllSources = Get-ChildItem -Path $JavaSrcDir, $AnnotationsDir -Include "*.kt","*.java" -Recurse -File
foreach ($f in $AllSources) {
    if ($f.Name -eq "YogaNative.kt") { continue }
    if ($f.Extension -eq ".kt") { $KtSources += $f.FullName }
    else { $JavaSources += $f.FullName }
}

# Add the patched YogaNative.kt
$KtSources += Join-Path $PatchedDir "YogaNative.kt"

# Step 2a: Compile Kotlin sources (kotlinc uses .java files for type resolution but
# does not emit .class files for them, so we compile Java separately after)
$AllCompileSources = $KtSources + $JavaSources
kotlinc `
    -classpath $Jsr305Jar `
    -d $ClassesDir `
    -jvm-target 1.8 `
    -nowarn `
    @AllCompileSources

if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# Step 2b: Compile Java sources against the Kotlin classes
javac `
    -classpath "$ClassesDir;$Jsr305Jar" `
    -d $ClassesDir `
    @JavaSources

if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

# Package into yoga.jar
jar cf (Join-Path $BuildDir "yoga.jar") -C $ClassesDir .

if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "    -> $BuildDir\yoga.jar"

# ============================================================
# Done
# ============================================================
Write-Host ""
Write-Host "Build complete! Outputs in $BuildDir`:"
Write-Host "  yoga.dll  — native shared library"
Write-Host "  yoga.jar  — Java/Kotlin classes"
Write-Host ""
Write-Host "Test with:"
Write-Host "  java -Djava.library.path=$BuildDir -cp `"$BuildDir\yoga.jar;.`" YourTest"
