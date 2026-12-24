# PowerShell Code Runner

`Microsoft.PowerShell_profile.ps1` loads `run-profile.ps1`, which defines the `run` command and dispatches each source file to its language-group runner under `run-languages/`.

## Language groups

- `c-cpp.ps1` — C and C++
- `jvm.ps1` — Java and Kotlin (`.java`, `.kt`)
- `go.ps1` — Go
- `rust.ps1` — Rust
- `csharp.ps1` — single-file C#
- `interpreted.ps1` — Python, JavaScript, and Lua
- `common.ps1` — shared build-cache helpers

Use `run <file>` as before. Add `--force-compile` to rebuild a compiled source. Compiled artifacts and the cache remain in `.out` under the current working directory.

C/C++ compiler selection is configured in `run-config.json`:

- `defaultCompiler`: `auto`, `mingw`, or `msvc`. Auto-detection uses the only available toolchain, and prefers MSVC when both are available.
- `portableMsvcSetup`: optional path to a portable MSVC setup `.bat`. Leave it empty to detect MinGW and standard Visual Studio installations automatically; portable MSVC must be configured here if it is not already on `PATH`.

Override the default for one run with `run hello.cpp --compiler msvc` or `run hello.c --compiler mingw`. Add `--force-compile` to force a rebuild, e.g. `run hello.cpp --compiler msvc --force-compile`.

MSVC builds use `/O1`, `/MD`, `/Gy`, `/Gw`, `/GL`, `/LTCG`, `/OPT:REF`, and `/OPT:ICF` to favor small executables. They require the MSVC linker and Windows SDK environment.

The language scripts are invoked inside the current PowerShell process, so program input/output stays in the existing terminal; no extra shell or terminal window is launched. Keep `run-profile.ps1`, `run-config.json`, and the `run-languages/` directory beside the PowerShell profile so it can load the dispatcher, settings, and runners.
