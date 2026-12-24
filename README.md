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

The language scripts are invoked inside the current PowerShell process, so program input/output stays in the existing terminal; no extra shell or terminal window is launched. Keep `run-profile.ps1` and the `run-languages/` directory beside the PowerShell profile so it can load the dispatcher and runners.
