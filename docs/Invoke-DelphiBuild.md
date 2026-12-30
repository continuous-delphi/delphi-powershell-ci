# Invoke-DelphiBuild

Resolves the Delphi toolchain with the bundled `delphi-inspect.ps1`, then
builds a project with the appropriate bundled build tool. Returns a
structured step result.

---

## Syntax

```powershell
Invoke-DelphiBuild
    -ProjectFile <String>
    [-Platform <String>]
    [-Configuration <String>]
    [-Toolchain <String>]
    [-BuildEngine <String>]
    [-Defines <String[]>]
    [-BuildVerbosity <String>]
    [-BuildTarget <String>]
    [-ExeOutputDir <String>]
    [-DcuOutputDir <String>]
    [-UnitSearchPath <String[]>]
    [-IncludePath <String[]>]
    [-Namespace <String[]>]
    [-NoConfig]
    [-WhatIf]
    [<CommonParameters>]
```

---

## Parameters

### -ProjectFile

Path to the project file to build.

- MSBuild engine: expects a `.dproj` file.
- DCCBuild engine: expects a `.dpr` file.

(Some normalization is attempted if changing the BuildEngine and forget to
change the project extension.)

```
Type:     String
Required: Yes
```

### -Platform

Target platform passed to both `delphi-inspect.ps1` and the build tool.

```
Type:     String
Required: No
Default:  Win32
```

### -Configuration

Build configuration. Common values: `Debug`, `Release`.

- MSBuild: passed as `/p:Config`.
- DCCBuild: passed as a conditional define (`-D<CONFIG>`).

```
Type:     String
Required: No
Default:  Debug
```

### -Toolchain

Selects the Delphi installation to use.

| Value            | Effect |
|-----------------|--------|
| `Latest`         | Runs `delphi-inspect.ps1 -DetectLatest` for the requested platform and build system and uses the highest-versioned `ready` installation. Default. |
| Any other value  | Pins to one version: `-Resolve` canonicalises the value (VER string, product name, or dataset alias), then `-ListInstalled` assesses that version's readiness for the requested platform and build system. |

A pinned version is readiness-gated exactly like `Latest`: it must be installed
*and* report `ready`, or the step fails before the build tool runs, with a
message naming the version and what was wrong with it -- not installed, not
supported for this platform and build system, or installed with a component
missing. Gating matters most under MSBuild, where a missing `EnvOptions.proj`
does not stop the build but produces `F1026 File not found` errors much later.

To build against an unregistered installation, or to skip readiness validation
deliberately, use `-ToolchainRootDir` instead. It takes precedence over
`-Toolchain` and warns when both are supplied.

```
Type:     String
Required: No
Default:  Latest
```

### -BuildEngine

Selects the build tool.

| Value      | Tool                  | BuildSystem passed to delphi-inspect |
|-----------|-----------------------|---------------------------------------|
| `MSBuild`  | `delphi-msbuild.ps1`  | `MSBuild`                             |
| `DCCBuild` | `delphi-dccbuild.ps1` | `DCC`                                 |

```
Type:     String
Accepted: MSBuild, DCCBuild
Required: No
Default:  MSBuild
```

### -Defines

Additional conditional defines passed to the build tool via its `-Define`
parameter. Each value is appended to the defines already present in the
project -- existing defines are not replaced.

```
Type:     String[]
Required: No
Default:  (empty)
```

### -BuildVerbosity

Controls the verbosity of the build tool output. All five of msbuild's levels are
accepted for **both** engines, so one config can drive either.

- MSBuild: forwarded verbatim as `/v:<level>`.
- DCCBuild: **mapped**, because `dcc32` has no five-level verbosity and
  `delphi-dccbuild.ps1` accepts only `quiet` and `normal`:

  | `-BuildVerbosity`      | reaches DCCBuild as          |
  | ---------------------- | ---------------------------- |
  | `quiet`                | `quiet` (adds `-Q`)          |
  | `minimal`              | `quiet` (adds `-Q`)          |
  | `normal`               | `normal`                     |
  | `detailed`             | `normal`                     |
  | `diagnostic`           | `normal`                     |

  `-Q` is documented to suppress hints and warnings, though measured on Delphi 13
  (compiler 37.0) it did not suppress either -- the behaviour is version-dependent,
  so do not rely on it in either direction.

Note `quiet` and `minimal` cannot be combined with `failOnWarning` / `failOnHint`;
the config is refused, because under MSBuild those levels omit the `N Warning(s)`
summary line the counts are parsed from, and under DCCBuild they pass `-Q`.

```
Type:     String
Accepted: quiet, minimal, normal, detailed, diagnostic
Required: No
Default:  normal
```

### -BuildTarget

MSBuild target to run. The CI `Clean` step (`delphi-clean.ps1`) is
unrelated to MSBuild's `Clean` target.

- MSBuild: accepts `Build`, `Clean`, `Rebuild`.
- DCCBuild: accepts `Build` and `Rebuild` only. `Clean` is rejected with
  a clear error.

```
Type:     String
Accepted: Build, Clean, Rebuild
Required: No
Default:  Build
```

### -ExeOutputDir

Output directory for the compiled executable or DLL.

- MSBuild: passed as `/p:DCC_ExeOutput`.
- DCCBuild: passed as the `-E` flag.

```
Type:     String
Required: No
Default:  (project default)
```

### -DcuOutputDir

Output directory for compiled DCU files.

- MSBuild: passed as `/p:DCC_DcuOutput`.
- DCCBuild: passed as the `-N0` flag.

```
Type:     String
Required: No
Default:  (project default)
```

### -UnitSearchPath

Additional unit search paths appended to whatever the project already sets.

- MSBuild: passed as `/p:DCC_UnitSearchPath`.
- DCCBuild: passed as the `-U` flag.

```
Type:     String[]
Required: No
Default:  (empty)
```

### -IncludePath

Additional include file search paths (DCC `-I` flag). **DCCBuild-only** --
rejected with a clear error when `BuildEngine` is `MSBuild`. With MSBuild,
configure include paths via the project's PropertyGroups.

```
Type:     String[]
Required: No
Default:  (empty)
```

### -Namespace

Unit scope names searched when resolving unqualified unit names (DCC `-NS`
flag). Required for modern Delphi projects that use namespaced RTL units
(e.g. `System.SysUtils`) when building outside the IDE without a project
`.cfg` file. **DCCBuild-only** -- rejected with a clear error when
`BuildEngine` is `MSBuild`.

```
Type:     String[]
Required: No
Default:  (empty)
```

### -NoConfig

Skip loading the toolchain's `dcc32.cfg` (dcc32 `--no-config`). Use when the
cfg carries actively wrong entries -- stale or incorrect `-U`/`-I` library
paths or options (not merely a nonexistent dir); with it, units and includes
resolve only from the paths supplied to this command. **DCCBuild-only** --
rejected with a clear error when `BuildEngine` is `MSBuild` (MSBuild has no
`dcc32.cfg`).

```
Type:     SwitchParameter
Required: No
Default:  (off; dcc32.cfg auto-loaded)
```

### -WhatIf

Shows what would be built without running the toolchain. Toolchain detection
and the build tool are both skipped; the step returns a success result
without executing.

```
Type:     SwitchParameter
Required: No
```

---

## Return value

Returns a `PSCustomObject` with the following fields.

| Field         | Type     | Notes |
|--------------|----------|-------|
| `StepName`   | String   | Always `'Build'` |
| `Success`    | Boolean  | `$true` when the build exits with code 0 **and** the build tool reported a result -- a tool that produced no result file is a failure even if it exited 0, see below. Inside a pipeline, `Invoke-DelphiCi` sets this to `$false` when a diagnostic gate trips -- see below |
| `Duration`   | TimeSpan | Wall-clock time including toolchain detection |
| `ExitCode`   | Int32    | Exit code from the build tool; `3` when the tool reported no result but exited 0 |
| `Tool`       | String   | `'delphi-msbuild.ps1'` or `'delphi-dccbuild.ps1'` |
| `Message`    | String   | `'Build completed'` on success; `'Exit code N'` on failure |
| `ProjectFile`| String   | The path passed via `-ProjectFile` |
| `Hints`      | Int32    | Hint (`H####`) count; DCCBuild only -- always 0 under MSBuild, see below |
| `Warnings`   | Int32    | Warning count parsed from MSBuild/DCC output |
| `Errors`     | Int32    | Error count parsed from MSBuild/DCC output |
| `ExeOutputDir`| String  | Resolved output directory for the compiled executable |
| `Output`     | String   | Full build output text |

`Hints` is **0 under the MSBuild engine, and that does not mean there were
none.** `delphi-msbuild.ps1` reads msbuild's `N Warning(s)` summary, and for a
Delphi project that figure already includes hints (an unused local reported as
`Hint: H2164` is counted there as a warning), so there is no separate tally to
report. `delphi-dccbuild.ps1` keeps the two disjoint and reports a `hints` count
of its own. A caller gating "no diagnostics" therefore wants
`Warnings -eq 0 -and Hints -eq 0`, which is correct under either engine; reading
`Hints` alone as an absence of hints is not.

### A build tool that reported no result is a failure

The bundled build tools are always invoked with an `-OutputFile` and write their
structured result to it before returning. If that result is missing or
unparseable, the step fails -- **even when the tool exited 0** -- with the child
process's stderr included in the error message.

This matters because a `.ps1` whose parameters fail to bind never runs its body
and never sets an exit code, and a PowerShell process that exits without one
exits 0. Without this check the module reported `Success = $true` with `$null`
`Output` and zero `Hints`/`Warnings`/`Errors` -- indistinguishable from a
genuinely clean build, and enough to pass a `failOnWarning` / `failOnHint` gate
on a project that was never compiled.

An **empty** `Output` on an otherwise valid result is *not* a failure: `quiet`
legitimately produces no build output.

---

## JSON config equivalent

Build options are controlled by the `build` section of the JSON config file
used with `Get-DelphiCiConfig` or `Invoke-DelphiCi`.

```json
{
  "build": {
    "engine": "MSBuild",
    "toolchain": { "version": "Latest" },
    "platform": "Win32",
    "configuration": "Debug",
    "defines": ["CI"],
    "verbosity": "normal",
    "target": "Build",
    "exeOutputDir": "",
    "dcuOutputDir": "",
    "unitSearchPath": [],
    "includePath": [],
    "namespace": [],
    "failOnWarning": false,
    "failOnHint": false
  }
}
```

`includePath` and `namespace` apply only when `engine` is `DCCBuild`.

### The diagnostic gates

`failOnWarning` and `failOnHint` are **pipeline** keys, not parameters of this
command. `Invoke-DelphiBuild` always reports the counts and never fails a build
because of them -- a direct caller decides what to do with `.Warnings` and
`.Hints` itself. `Invoke-DelphiCi` honours the two keys in its build branch:
when a gate trips it rewrites that step's `Success` to `$false` and its
`Message` to name the counts, then stops the pipeline the same way a failed
build does.

They exist because **neither engine fails a build on a warning.** MSBuild
certainly does not, so a repo whose standard is "zero warnings as well as zero
errors" had no way to enforce it through this module.

`ExitCode` stays as the build tool returned it -- `0` -- when a gate trips. The
compiler did succeed; the gate is what failed, and faking a non-zero exit code
would misreport the tool. Read `Success` for the outcome, `ExitCode` for what
the tool did.

Pick the keys by engine, because one of them cannot fire under MSBuild:

| Engine | `failOnWarning` | `failOnHint` |
|---|---|---|
| MSBuild | Gates warnings **and hints** -- msbuild's warning total already includes Delphi hints | Never fires: `Hints` is always 0 (no separate tally exists to read) |
| DCCBuild | Gates `W####` only -- the counts are disjoint | Gates `H####` |

So "no diagnostics" is `failOnWarning` alone under MSBuild, and both keys under
DCCBuild. Setting both is harmless under either.

To use DCCBuild, set `"engine": "DCCBuild"` and point `projectFile` at
a `.dpr` file rather than a `.dproj`.

`Invoke-DelphiBuild` is a step command -- it receives resolved values from
the orchestration layer and does not read a config file directly.

---

## Examples

### Convention-based build (latest Delphi, Win32 Debug, MSBuild)

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj
```

### DCCBuild engine

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dpr -BuildEngine DCCBuild
```

### Explicit platform and configuration

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj -Platform Win64 -Configuration Release
```

### Pin to a specific Delphi version

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj -Toolchain VER370
```

### Pass extra compiler defines

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj -Defines @('CI', 'RELEASE_BUILD')
```

### Rebuild with minimal output

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj -BuildTarget Rebuild -BuildVerbosity minimal
```

### Redirect output directories

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj `
    -ExeOutputDir C:\Out\Bin -DcuOutputDir C:\Out\Dcu
```

### Additional unit search paths

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj `
    -UnitSearchPath @('libs\Spring4D', 'libs\DUnitX')
```

### DCCBuild with namespace imports

```powershell
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dpr -BuildEngine DCCBuild `
    -Namespace @('System', 'Vcl', 'Winapi', 'Data')
```

### Capture and inspect the result

```powershell
$build = Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj
if (-not $build.Success) {
    Write-Error "Build failed with exit code $($build.ExitCode)"
}
Write-Host "Hints: $($build.Hints), Warnings: $($build.Warnings), Errors: $($build.Errors)"
Write-Host "Build took $($build.Duration.TotalSeconds)s"

# Gate on "no diagnostics at all". Both counts are needed: under MSBuild the
# hints are already inside Warnings, under DCCBuild they are a separate tally.
if ($build.Warnings -gt 0 -or $build.Hints -gt 0) {
    Write-Error 'Build produced diagnostics'
}
```

---

## Notes

- Toolchain detection (delphi-inspect) and the build tool run as separate
  child `pwsh` processes. The rootDir from inspect is passed directly to the
  build tool via `-RootDir`.
- `Duration` covers toolchain detection plus the full build tool run.
- Build output streams to the console in real time via `-ShowOutput`.
- For DCCBuild, the `-Config` value is added as a conditional define
  (uppercased) alongside any `-Define` values. Existing defines in the
  project's `.cfg` file are not affected.
- `-IncludePath` and `-Namespace` are rejected when `BuildEngine` is
  `MSBuild`. Configure these via the project's PropertyGroups instead.
- `-BuildTarget Clean` is rejected when `BuildEngine` is `DCCBuild`.
  Use the CI `Clean` step (`delphi-clean.ps1`) or `BuildTarget Rebuild`
  instead.
