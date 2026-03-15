# Building Yoga JNI for Desktop

Build `yoga.jar` and the native shared library (`libyoga.dylib` / `libyoga.so` / `yoga.dll`) from a clean checkout — no Android SDK or Gradle required.

## Prerequisites

| Tool | macOS | Linux | Windows |
|------|-------|-------|---------|
| **JDK** (17+) with `JAVA_HOME` set | `brew install openjdk` | `apt install openjdk-17-jdk` | [Adoptium](https://adoptium.net/) |
| **CMake** (3.13+) | `brew install cmake` | `apt install cmake` | [cmake.org](https://cmake.org/download/) |
| **Kotlin compiler** (`kotlinc`) | `brew install kotlin` | `snap install kotlin` | [kotlinlang.org](https://kotlinlang.org/docs/command-line.html) |
| **C++ compiler** | Xcode Command Line Tools | `apt install build-essential` | Visual Studio Build Tools (MSVC) |

Make sure `JAVA_HOME` points to your JDK installation. On macOS this is usually auto-detected; on Linux/Windows set it explicitly:

```bash
# Linux
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64

# Windows (PowerShell)
$env:JAVA_HOME = "C:\Program Files\Eclipse Adoptium\jdk-17"
```

## Build

### macOS / Linux

```bash
./build_jni_desktop.sh
```

### Windows (PowerShell)

```powershell
.\build_jni_desktop.ps1
```

### Cross-compile Windows DLL from macOS/Linux

```bash
# Requires mingw-w64: brew install mingw-w64  (macOS)
#                     apt install mingw-w64    (Linux)
./build_jni_desktop.sh --target windows
```

## Output

Both scripts produce two files in `build/desktop/`:

| File | Description |
|------|-------------|
| `yoga.jar` | Java/Kotlin classes (cross-platform) |
| `libyoga.dylib` | Native library (macOS) |
| `libyoga.so` | Native library (Linux) |
| `yoga.dll` | Native library (Windows) |

## Verify

```bash
cat > Test.java << 'EOF'
import com.facebook.yoga.*;
public class Test {
  public static void main(String[] args) {
    YogaNode node = YogaNodeFactory.create();
    node.setWidth(100);
    node.setHeight(100);
    node.calculateLayout(Float.NaN, Float.NaN);
    System.out.println("width=" + node.getLayoutWidth() + " height=" + node.getLayoutHeight());
  }
}
EOF

javac -cp build/desktop/yoga.jar Test.java
java -Djava.library.path=build/desktop -cp build/desktop/yoga.jar:. Test
# Expected output: width=100.0 height=100.0
```

On Windows, use `;` instead of `:` as the classpath separator.
