# delphi-powershell-ci

![delphi-powershell-ci logo](https://continuous-delphi.github.io/assets/logos/delphi-powershell-ci-480x270.png)

[![Delphi](https://img.shields.io/badge/delphi-red)](https://www.embarcadero.com/products/delphi)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/continuous-delphi/delphi-powershell-ci)
[![Continuous Delphi](https://img.shields.io/badge/org-continuous--delphi-red)](https://github.com/continuous-delphi)

Bundled PowerShell CI orchestration layer for Delphi projects. Packages
compatible versions of the standalone Continuous-Delphi tools and exposes
a single opinionated command surface for local and CI use.

---

## What this repo is

`delphi-powershell-ci` wraps and orchestrates these standalone tools:

| Tool | Role |
|---|---|
| [delphi-compiler-versions](https://github.com/continuous-delphi/delphi-compiler-versions) | Canonical version mapping | 
| [delphi-inspect](https://github.com/continuous-delphi/delphi-inspect) | Detects installed Delphi toolchains |
| [delphi-clean](https://github.com/continuous-delphi/delphi-clean) | Removes Delphi build artifacts |
| [delphi-msbuild](https://github.com/continuous-delphi/delphi-msbuild) | Drives MSBuild for Delphi projects |
| [delphi-dccbuild](https://github.com/continuous-delphi/delphi-dccbuild) | Drives DCC builds for Delphi projects |
| [delphi-incver](https://github.com/continuous-delphi/delphi-incver) | Increments version numbers in RC and text files |
| [delphi-coverage](https://github.com/continuous-delphi/delphi-coverage) | Code coverage orchestrator for Delphi projects |
| [delphi-callgraph](https://github.com/continuous-delphi/delphi-callgraph) | Call graph and dependency graph analyzer |
| [delphi-format](https://github.com/continuous-delphi/delphi-format) | Formats Delphi source with a pluggable engine (formatter.exe / radFormatter) |
| [delphi-test](https://github.com/continuous-delphi/delphi-test) | Runs a DUnitX test executable, parses its XML, and publishes a badge and a Markdown report |

The standalone tools remain individually usable and separately versioned.
This repo packages compatible versions together and provides a simpler
public interface for day-to-day CI workflows.

Additional functionality includes `Invoke-DelphiRun` for executing DUnitX
test projects or other utilities as needed, and `Invoke-DelphiTest` for
running a DUnitX suite as a reported CI step.


---

## v1 scope

v1 supports **Clean**, **Format**, **IncVer**, **Build**, **Run**, **Test**, **Coverage**, **CallGraph**, **Copy**, **Compress**, and **Codesign** steps.

---

## Requirements

Runs on the widely available Windows PowerShell 5.1 (`powershell.exe`)
and the newer PowerShell 7+ (`pwsh`).

Note: the test suite requires `pwsh`.

No additional modules are required at runtime. The bundled tools are
included in this repository under `source/bundled-tools/`.

The module detects which executable is available at load time, preferring
`pwsh` when both are present.

---

## Quick start

Import the module, then call `Invoke-DelphiCi`.

```powershell
Import-Module .\source\Delphi.PowerShell.CI.psd1
```

### Example project

Clean + Build ConsoleProject:

```powershell
Invoke-DelphiCi -ProjectFile .\examples\ConsoleProjectGroup\Source\ConsoleProject.dproj
```

### Clean only (no project file needed)

```powershell
Invoke-DelphiCi -Steps Clean -Root C:\MyRepo
```

### Build only

```powershell
Invoke-DelphiCi -Steps Build -ProjectFile .\source\MyApp.dproj
```

### Format check as a CI gate

```powershell
Invoke-DelphiCi -Steps Format -FormatCheck $true -Root C:\MyRepo
```

Runs the formatter in audit-only mode and fails the run when any source file
needs formatting. Drop `-FormatCheck` to format in place. Select the engine with
`-FormatEngine formatter|radFormatter`.

### Pin the Delphi version

```powershell
Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj -Toolchain VER370
```

`-Toolchain Latest` (the default) detects the highest ready installation.
Any other value pins the build to one specific version, named as a `VER`
string, a product name, or any alias the dataset carries for it:

```powershell
-Toolchain VER370
-Toolchain 'Delphi 13 Florence'
-Toolchain Florence
```

**A pinned version is readiness-gated, exactly like `Latest`.** The named
version has to be installed *and* report `ready` for the requested platform
and build system, or the step fails before the build tool runs, naming the
version and what was wrong with it:

```
Delphi 10.4 Sydney (VER340) is not installed -- the registry reports no
entry for it. Use -Toolchain Latest for the newest ready installation, or
-ToolchainRootDir for an installation that has no registry entry.

Delphi 7 (VER150) does not support Win32 with MSBuild.

Delphi 13 Florence (VER370) is installed but not ready for Linux64 with DCC:
the compiler is missing (looked for C:\...\bin\dcclinux64.exe). Pass
-ToolchainRootDir to build against it anyway, bypassing readiness validation.
```

Gating matters most under MSBuild, where a missing `EnvOptions.proj` or an
empty `DelphiLibraryPath` does not stop the build -- it produces `F1026 File
not found` errors much later, from a build that looked like it started
correctly. That is the failure the readiness check exists to pre-empt, and a
pinned build gets the same protection as a detected one.

To build against an installation that has no registry entry at all (an xcopy
or portable toolchain), use `-ToolchainRootDir`, which skips detection and
readiness validation entirely:

```powershell
Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj `
    -ToolchainRootDir 'G:\toolchains\11-Alexandria'
```

### Release build

```powershell
Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj `
    -Configuration Release -Platform Win64
```

### Config-file-driven run

```powershell
Invoke-DelphiCi -ConfigFile .\delphi-ci.json
```

See `Examples\delphi-ci.json` for a fully annotated config file.

### Version information

```powershell
Invoke-DelphiCi -VersionInfo
```

Displays the module version and the version of each bundled tool.

---

## Example use as a module function (scripted use)

Import the module and call `Invoke-DelphiCi` directly. The function always
returns a structured result object; your script decides what to do with it:

```powershell
Import-Module .\source\Delphi.PowerShell.CI.psd1

$run = Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj
if (-not $run.Success) { exit 1 }
```

---

## Configuration

### Precedence (highest to lowest)

1. **CLI parameters** -- anything explicitly passed on the command line
2. Job-level properties in the pipeline
3. Action-level properties in the pipeline
4. JSON config file `defaults` section
5. Built-in defaults

A CLI parameter wins over everything the config file says, including a value
set directly on the pipeline entry or on one of its jobs. Only parameters the
caller actually passed take part -- an unspecified parameter contributes
nothing and leaves the config value alone.

A CLI parameter also **replaces** an array rather than appending to it, so
`-FormatPath source` against a job carrying `"path": ["lib"]` formats `source`
only. Append semantics apply between the config's own layers (see below), where
extending a parent list is the point.

> **Changed in 0.4.38.** CLI parameters used to sit *below* the action- and
> job-level properties, so `-FormatCheck $true` against a config that set
> `"check": false` anywhere in its Format entry was a silent no-op (#31). If a
> pipeline relied on a job value outranking the command line, it now does not.
> The visible consequence is matrix builds: `-Platform Win32` against a job
> declaring `"platform": ["Win32","Win64"]` now builds Win32 only instead of
> both. Leave `-Platform` off to run the full matrix.

### Config file format (pipeline)

The config file defines an ordered **pipeline** of actions. A `defaults`
section provides base values keyed by action type. Each pipeline entry can
override defaults at the action level, and each job can override further.

Configuration merges through three levels per job:

    defaults.{action} > action-level properties > job-level properties

- **Scalars** override (last writer wins).
- **Arrays** append (child values concatenated after parent).
- **`key!` suffix** forces array replacement instead of append.

Build jobs support **matrix expansion**: `platform` and `configuration` can
be string or array, producing a cross product of builds.

```json
{
  "root": ".",
  "defaults": {
    "clean": { "level": "standard" },
    "build": {
      "engine": "MSBuild",
      "toolchain": { "version": "Latest" },
      "platform": "Win64",
      "configuration": "Release",
      "verbosity": "minimal"
    },
    "run": { "timeoutSeconds": 10 },
    "test": { "timeoutSeconds": 300, "summaryLevel": "detailed" },
    "incver": { "target": "", "style": "", "part": "" },
    "callgraph": {
      "engine": "radCallGraph",
      "formats": ["json"],
      "deterministic": true
    }
  },
  "pipeline": [
    { "action": "Clean", "level": "deep" },
    { "action": "Format", "engine": "radFormatter", "check": true },
    { "action": "IncVer",
      "jobs": [
        { "name": "Bump RC version",
          "file": "source/versioninfo.rc" }
      ]
    },
    { "action": "Build",
      "jobs": [
        { "name": "Main App",
          "projectFile": "source/MyApp.dproj" },
        { "name": "Test project",
          "projectFile": "tests/MyApp.Tests.dproj",
          "platform": ["Win32", "Win64"],
          "configuration": ["Debug", "Release"],
          "defines": ["CI"] }
      ]
    },
    { "action": "Run",
      "jobs": [
        { "name": "Tests Win32 Debug",
          "execute": "tests/Win32/Debug/MyApp.Tests.exe" },
        { "name": "Tests Win64 Release",
          "execute": "tests/Win64/Release/MyApp.Tests.exe" }
      ]
    },
    { "action": "Test",
      "jobs": [
        { "name": "DUnitX suite",
          "execute": "tests/Win32/Debug/MyApp.Tests.exe",
          "badge": "docs/tests.svg",
          "readme": "README.md",
          "summary": "docs/test-summary.md" }
      ]
    }
  ]
}
```

`includePath`, `namespace`, and `noConfig` are DCCBuild-only. When `engine` is
`MSBuild`, the build step rejects those fields with a clear error; configure
equivalent settings in the project's MSBuild property groups instead. `noConfig`
skips loading the toolchain's `dcc32.cfg` (dcc32 `--no-config`) -- use it when
that cfg carries actively wrong `-U`/`-I` paths or options.

`failOnWarning` and `failOnHint` (both default `false`) fail the pipeline when a
build reports warnings or hints. **Neither engine fails a build on a warning by
itself** -- msbuild certainly does not -- so a repo whose standard is "zero
warnings as well as zero errors" has to ask for it here. When a gate trips, that
step's own `Success` becomes `$false` and its `Message` names the counts, while
`ExitCode` stays as the tool returned it (the compiler succeeded; the gate is
what failed). Which key you want depends on the engine: under MSBuild the
`N Warning(s)` total already includes Delphi hints, so `failOnWarning` gates
both and `failOnHint` can never fire; under DCCBuild the two counts are disjoint
and "no diagnostics" needs both. Setting both is harmless under either.
A gate cannot be combined with `verbosity` `quiet` or `minimal` -- that config is
refused, because those levels suppress what the counts are read from (msbuild
omits its `N Warning(s)` summary below `normal`; dcc gets `-Q`), so the gate
would read 0 while the diagnostics sat in the build log.

`verbosity` takes msbuild's five levels under **both** engines, but the DCCBuild
engine has only two, so values are mapped for it rather than forwarded:
`minimal` -> `quiet`, `detailed` and `diagnostic` -> `normal`, `quiet` and
`normal` unchanged. MSBuild receives whatever was asked for verbatim.

When `-ConfigFile` is used, the JSON file must define a `pipeline` array.
Without a config file, `Invoke-DelphiCi` generates a pipeline from `-Steps`
or the default `Clean, Build` steps. Absent action and job fields fall back
to built-in defaults and the `defaults` section.

`root` is resolved relative to the config file's directory when it is a
relative path or `.`.

### JSON Schema

For VS Code completion and validation, add a `$schema` property to your
config file:

```json
{
  "$schema": "./schemas/delphi-ci.schema.json",
  "root": ".",
  "pipeline": []
}
```

The repo-local schema is available at `schemas/delphi-ci.schema.json`.

### Clean levels

| Level | What is removed |
|---|---|
| `basic` | Compiler caches, IDE state (`.dcu`, `.identcache`, `__history`, etc.) |
| `standard` | Everything in `basic`, plus build outputs (`.exe`, `.dll`, `.bpl`, platform output folders, etc.) |
| `deep` | Everything in `standard`, plus user-local IDE files (`.~*`, FireDAC project cache, etc.) |

Default level is `basic`.

### Test action (DUnitX)

`Run` and `Test` both take an `execute`, and the difference matters: **Run checks
an exit code, Test reads the results.** A DUnitX executable that rejects its
command line prints a usage error and exits 0 without running a single test,
which under Run is indistinguishable from a clean pass. Test takes its verdict
from the XML the suite wrote -- and fails the step when no readable result came
back at all -- so a green Test step means tests were counted, not merely that a
process returned.

The step wraps `delphi-test.ps1`, which parses all three DUnitX XML loggers
(NUnit 2, NUnit 3, and JUnit), and optionally publishes a badge and a Markdown
report.

| Key / parameter | Default | Purpose |
|---|---|---|
| `execute` / `-Execute` | -- | The DUnitX test executable (required) |
| `resultsFile` / `-TestResultsFile` | `dunitx-results.xml` beside the exe | Where the suite writes its XML |
| `arguments` / `-TestArguments` | (none) | Raw command line for the test exe, e.g. `--hidebanner --consolemode:Quiet` |
| `timeoutSeconds` / `-TestTimeoutSeconds` | `300` | Kill the suite after this long |
| `badge` / `-TestBadge` | (none) | `.svg` writes a self-contained badge; `.json` a Shields.io endpoint document |
| `badgeLabel` / `-TestBadgeLabel` | `DUnitX` | Left-hand badge text, and the README alt text `readme` looks for |
| `readme` / `-TestReadme` | (none) | Markdown file whose badge image should be repointed |
| `summary` / `-TestSummary` | (none) | Markdown report output path |
| `summaryLevel` / `-TestSummaryLevel` | `detailed` | `compact` (totals), `summary` (totals + failures), `detailed` (adds the fixture rollup) |
| `summaryTitle` / `-TestSummaryTitle` | the exe name | Heading for the report |
| `includeTimes` / `-TestIncludeTimes` | `false` | Include durations in the report. Off by default so a committed report does not differ between two identical runs |
| `failOnIgnored` / `-TestFailOnIgnored` | `false` | Treat ignored tests as failures |
| `allowFailure` / `-TestAllowFailure` | `false` | Publish the badge and report, record the failures, and still report the step as successful |

Under `allowFailure` the step's `Success` stays `$true` -- that is what keeps the
pipeline running, which is the whole point of the key -- while `Status` is
`failing` and `Failed`/`Errors` carry the counts. A summary should read `Status`,
not `Success`, to report what the tests actually did. The badge and the report
say `failing` either way.

`arguments` is a **raw command line string**, not an array -- the same shape the
tool itself takes. Merging two partial command lines produces something neither
layer asked for, so a job's value replaces the action's rather than extending it.

`summaryLevel` takes the tool's own vocabulary (`compact`, `summary`,
`detailed`). It overlaps by two words with the unrelated `outputLevel` set used
by Clean and Format; a value from the wrong set is rejected during config
resolution, naming the job, rather than failing the child tool's parameter
binding -- which exits 0 and would read as a pass.

`badge`, `readme`, `summary` and `resultsFile` all resolve relative to the
action `root`, like every other path in a config file.

```powershell
Invoke-DelphiCi -Steps Test -TestExecute .\tests\Win32\Debug\MyApp.Tests.exe `
    -TestBadge .\docs\tests.svg -TestSummary .\docs\test-summary.md
```

---

## Step commands

The step commands can also be called directly.

```powershell
# Clean only -- basic level against the current directory
Invoke-DelphiClean

# Clean with standard level
Invoke-DelphiClean -CleanLevel standard -CleanRoot .\source

# Format source in place with the default engine (formatter.exe)
Invoke-DelphiFormat -FormatRoot .\source

# CI gate -- audit only, non-zero exit when any file needs formatting
Invoke-DelphiFormat -FormatRoot .\source -FormatEngine radFormatter -FormatCheck

# Build only -- latest Delphi, Win32 Debug
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj

# Build with explicit options
Invoke-DelphiBuild -ProjectFile .\source\MyApp.dproj `
    -Platform Win64 -Configuration Release -Toolchain VER370

# Increment a version number in an RC file (bumps last component)
Invoke-DelphiIncVer -File .\source\versioninfo.rc

# Increment a SemVer version in a PowerShell script
Invoke-DelphiIncVer -File .\source\mytool.ps1 `
    -IncverPattern '\$script:ToolVersion\s*=\s*''([^'']+)'''

# Run a pre-built DUnitX test executable
Invoke-DelphiRun -Execute .\tests\Win32\Debug\MyApp.Tests.exe

# Run a DUnitX suite as a reported test step -- counts, badge, and Markdown report
Invoke-DelphiTest -Execute .\tests\Win32\Debug\MyApp.Tests.exe `
    -TestArguments '--hidebanner --consolemode:Quiet' `
    -TestBadge .\docs\tests.svg -TestReadme .\README.md `
    -TestSummary .\docs\test-summary.md

# Run code coverage analysis with threshold
Invoke-DelphiCoverage -Execute .\test\Win32\Debug\MyApp.Tests.exe `
    -MapFile .\test\Win32\Debug\MyApp.Tests.map `
    -CoverageSourceDir .\source -CoverageThreshold 60

# Generate a call graph with radCallGraph
# Deterministic output is enabled by default; use -CallGraphDeterministic $false to keep timestamps
Invoke-DelphiCallGraph -CallGraphPath .\source `
    -CallGraphFormats json,dot,txt `
    -CallGraphOutputDir .\artifacts\callgraph

# Copy build outputs into a staging directory (flatten matrix outputs)
Invoke-DelphiCopy -Source .\source\*\Release\*.exe -Destination .\dist -Flatten $true

# Copy with SHA256 checksum manifest
Invoke-DelphiCopy -Source .\source\*\Release\*.exe -Destination .\dist `
    -Flatten $true -Checksum $true

# Compress a directory into a release archive with checksum sidecar
Invoke-DelphiCompress -Source .\dist -Destination .\release\app.zip -Checksum $true
```

---

## Capturing results

`Invoke-DelphiCi` always returns a structured result object.

```powershell
$run = Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj

if (-not $run.Success) {
    $failed = $run.Steps | Where-Object { -not $_.Success }
    Write-Error "Failed steps: $($failed.StepName -join ', ')"
}

Write-Host "Total time: $($run.Duration.TotalSeconds.ToString('F2'))s"
```

### CI wrapper scripts

Because the result is always returned, a CI wrapper script can map it to
a process exit code directly:

```powershell
$run = Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj
exit [int](-not $run.Success)
```

Or use the included wrapper, which does this automatically:

```powershell
.\tools\delphi-ci.ps1 -ProjectFile .\source\MyApp.dproj
```

The wrapper exposes shorthand parameters for the common steps -- Clean, Build
(including `-ToolchainRootDir` and `-NoConfig`), Run, Test, and Format. The data-heavy
actions (IncVer, Copy, Compress, Coverage, CallGraph, Codesign) are intentionally
**not** exposed as wrapper shorthands; drive them through a pipeline config with
`-ConfigFile .\delphi-ci.json`. A format-check gate that fails the build when
source is unformatted is a one-liner:

```powershell
.\tools\delphi-ci.ps1 -Steps Format -FormatCheck $true -Root C:\MyRepo
```

Result shape:

| Field | Type | Notes |
|---|---|---|
| `Success` | Boolean | `$true` when every job succeeded |
| `Duration` | TimeSpan | Wall-clock time for the run |
| `Steps` | Object[] | One result per job that ran |

Clean and Format step results have `StepName`, `Success`, `Duration`,
`ExitCode`, `Tool`, and `Message`. Build results add `ProjectFile`, `Hints`,
`Warnings`, `Errors`, `ExeOutputDir`, and `Output`. IncVer results add `File`,
`OldVersion`, and `NewVersion`. Run results have `Execute` instead of
`ProjectFile`. Test results have `Execute` plus `Status`, `Format`, `Total`,
`Passed`, `Failed`, `Errors`, `Ignored`, `Executed`, `PassRate`,
`DurationSeconds`, `FixtureCount`, `Failures`, `Badge`, `Readme`, and
`Summary`. Coverage results add `Execute`, `CoveragePercent`,
`LinesCovered`, `LinesTotal`, `ThresholdMet`, `OutputDir`, and `Badge`.
CallGraph results add `Engine`, `Inputs`, `OutputDir`, `Formats`, `Files`,
and `Summary`. Copy results add `Source`, `Destination`, `FileCount`,
and `BytesCopied`. Compress results add `Source`, `Destination`,
`ArchiveSize`, and `Checksum`.

A build result's `Hints` counts Delphi `H####` diagnostics and is **0 under the
MSBuild engine** -- which does not mean there were none. `delphi-msbuild.ps1`
reads msbuild's `N Warning(s)` summary, and for a Delphi project that figure
already includes hints (an unused local reported as `Hint: H2164` is counted
there as a warning), so there is no separate tally to report. `delphi-dccbuild.ps1`
keeps the two disjoint and reports `hints` of its own. A caller gating "no
diagnostics" therefore wants `Warnings -eq 0 -and Hints -eq 0`, which is correct
under both engines; reading `Hints` alone as an absence of hints is not.

A build step fails when the build tool reported **no result at all**, even if
that tool exited 0, and the child process's stderr is surfaced in the error
message. The bundled tools always write a structured result file before
returning, so a missing one means the tool never reached its end -- most often
because an argument failed to bind, which in PowerShell skips the script body
without setting an exit code. Previously that surfaced as `Success = $true` with
`$null` `Output` and zero counts: identical to a clean build, and enough to pass
a diagnostic gate on a project nobody compiled. (An *empty* `Output` on an
otherwise valid result is not a failure -- `quiet` legitimately produces none.)

---

## Repository structure

```
tools (included, no install needed)
  delphi-clean.ps1
  delphi-inspect.ps1
  delphi-msbuild.ps1
  delphi-dccbuild.ps1
  delphi-incver.ps1
  delphi-coverage.ps1
  delphi-callgraph.ps1
  delphi-format.ps1
  delphi-test.ps1
source/                 PowerShell module source
  Delphi.PowerShell.CI.psm1
  bundled-tools/        Packaged standalone
  Private/              Internal helpers (not exported)
  Public/               Exported commands
Examples/               Integration test projects and example config
  ConsoleProjectGroup/  Simple Delphi console app and DUnitX test project
docs/                   Per-command reference documentation
  Get-DelphiCiConfig.md
  Invoke-DelphiClean.md
  Invoke-DelphiBuild.md
  Invoke-DelphiCi.md
  Invoke-DelphiCompress.md
  Invoke-DelphiCopy.md
  Invoke-DelphiCoverage.md
  Invoke-DelphiCallGraph.md
  Invoke-DelphiCodesign.md
  Invoke-DelphiFormat.md
  Invoke-DelphiIncVer.md
  Invoke-DelphiRun.md
tests/                  Pester test suite
  run-tests.ps1
  pwsh/
PSScriptAnalyzerSettings.psd1   Lint rules (used by the suite and by VS Code)
```

---

## Reference documentation

| Command | Description |
|---|---|
| `Invoke-DelphiCi` | Primary orchestration command |
| `Invoke-DelphiClean` | Clean step |
| `Invoke-DelphiBuild` | Build step |
| `Invoke-DelphiCompress` | Compress step (create .zip archives with optional SHA256 sidecar) |
| `Invoke-DelphiCopy` | Copy step (collect build outputs with glob, flatten, and checksum) |
| `Invoke-DelphiCoverage` | Coverage step (code coverage with threshold and badge generation) |
| `Invoke-DelphiFormat` | Format step (format Delphi source, or audit-only with `-FormatCheck`) |
| `Invoke-DelphiCallGraph` | CallGraph step (call graph and dependency graph analysis) |
| `Invoke-DelphiCodesign` | Codesign step (sign or verify binaries via Azure Trusted Signing) |
| `Invoke-DelphiIncVer` | IncVer step (increment version numbers in RC, DProj, or text files) |
| `Invoke-DelphiRun` | Run step (execute a command and check exit code) |
| `Invoke-DelphiTest` | Test step (run a DUnitX suite, parse its XML, publish a badge and a Markdown report) |
| `Get-DelphiCiConfig` | Inspect resolved configuration |

Full parameter reference and examples for each command are in `docs/`.
`Invoke-DelphiTest`'s reference is the **Test action (DUnitX)** section above.

---

## Continuous-Delphi

This tool is part of the [Continuous-Delphi](https://github.com/continuous-delphi)
ecosystem, focused on strengthening Delphi's continued success

![continuous-delphi logo](https://continuous-delphi.github.io/assets/logos/continuous-delphi-480x270.png)
