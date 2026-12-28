# Invoke-DelphiCi

Primary orchestration command. Loads configuration, then runs the pipeline
of actions (Clean, Build, Run, Test, Coverage, CallGraph, Copy, Compress, and
other action types) in order. Each action can have multiple jobs. Always
returns a structured result object.

---

## Syntax

Run mode (default):

```powershell
Invoke-DelphiCi
    [-ConfigFile <String>]
    [-Root <String>]
    [-Steps <String[]>]
    [-ProjectFile <String>]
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
    [-BuildFailOnWarning]
    [-BuildFailOnHint]
    [-CleanLevel <String>]
    [-CleanOutputLevel <String>]
    [-CleanIncludeFilePattern <String[]>]
    [-CleanExcludeDirectoryPattern <String[]>]
    [-CleanConfigFile <String>]
    [-CleanRecycleBin <Bool>]
    [-CleanCheck <Bool>]
    [-Execute <String>]
    [-RunArguments <String[]>]
    [-RunTimeoutSeconds <Int>]
    [-TestExecute <String>]
    [-TestResultsFile <String>]
    [-TestArguments <String>]
    [-TestTimeoutSeconds <Int>]
    [-TestBadge <String>]
    [-TestBadgeLabel <String>]
    [-TestReadme <String>]
    [-TestSummary <String>]
    [-TestSummaryLevel <String>]
    [-TestSummaryTitle <String>]
    [-TestIncludeTimes]
    [-TestFailOnIgnored]
    [-TestAllowFailure]
    [<CommonParameters>]
```

Version info mode:

```powershell
Invoke-DelphiCi -VersionInfo
```

---

## Pipeline model

The configuration defines an ordered **pipeline** of actions. Each action
supports multiple **jobs** that run sequentially. Build jobs support
**matrix expansion** -- `platform` and `configuration` can be arrays,
producing a cross product of builds.

When no jobs are defined for an action:
- **Clean** creates a default job from the action defaults + root.
- **Build** throws an error (a project file is required).
- **Run** throws an error (an execute target is required).
- **Test** throws an error (an execute target is required).
- **Coverage** throws an error (an executable/map file or dproj is required).
- **CallGraph** throws an error (a path or project file is required).

When no config file is supplied, CLI shorthand can generate jobs:
`-ProjectFile` creates a single build job, `-Execute` creates a single
run job, and `-TestExecute` creates a single test job. `-CallGraphPath` or `-CallGraphProjectFile` creates a single
CallGraph job when `-Steps CallGraph` is used.
CallGraph jobs use deterministic radCallGraph output by default; set
`-CallGraphDeterministic $false` or `"deterministic": false` to keep
engine timestamps.

---

## Configuration

### Pipeline format

```json
{
  "root": ".",
  "defaults": {
    "clean": { "level": "standard" },
    "build": {
      "engine": "MSBuild",
      "toolchain": { "version": "Latest" },
      "platform": "Win32",
      "configuration": "Debug"
    },
    "run": { "timeoutSeconds": 10 }
  },
  "pipeline": [
    { "action": "Clean", "level": "deep" },
    { "action": "Build",
      "platform": "Win64",
      "jobs": [
        { "name": "Main App", "projectFile": "source/MyApp.dproj" },
        { "name": "Tests", "projectFile": "test/MyApp.Tests.dproj",
          "platform": "Win32", "defines": ["CI"] }
      ]
    },
    { "action": "Run",
      "jobs": [
        { "name": "Unit tests",
          "execute": "test/Win32/Debug/MyApp.Tests.exe" }
      ]
    }
  ]
}
```

### Merge semantics

Configuration resolves through three levels per job:

    defaults.{action} > action-level properties > job-level properties

- **Scalars**: child overrides parent (last writer wins).
- **Arrays**: child appends to parent.
- **`key!` suffix**: forces array replacement instead of append.
- **Nested objects** (e.g., `toolchain`): shallow merge.

CLI parameters override the defaults layer and always win over config file
defaults.

When `-ConfigFile` is used, the JSON file must define a `pipeline` array.
The older unreleased `"steps"` and named-section JSON format is not supported.
Without a config file, `-Steps` still generates an in-memory pipeline.

---

## Parameters

### -ConfigFile

Path to a JSON configuration file.

### -Root

Root directory used as the resolved absolute working directory and as the default clean root.

### -Steps

Action types to include in the pipeline. Valid values: `Clean`, `Build`,
`Run`, `Test`, `IncVer`, `Copy`, `Compress`, `Coverage`, and `CallGraph`. Default:
`Clean, Build`. Used when no config file is supplied.

### -ProjectFile

CLI shorthand: creates a single build job with this project file.

### -Platform, -Configuration, -Toolchain, -BuildEngine, -Defines, -BuildVerbosity, -BuildTarget, -ExeOutputDir, -DcuOutputDir, -UnitSearchPath, -IncludePath, -Namespace, -NoConfig, -BuildFailOnWarning, -BuildFailOnHint

Build defaults. Apply to all build jobs through the merge chain.
See `Invoke-DelphiBuild` for descriptions. `-NoConfig` (DCCBuild-only) skips
loading the toolchain's `dcc32.cfg`.

`-BuildFailOnWarning` and `-BuildFailOnHint` fail the run when a build reports
warnings or hints. Neither engine does that by itself, which is why the gate is
here. When one trips, that step's own `Success` becomes `$false` and its
`Message` names the counts, while `ExitCode` stays as the tool returned it. Note
which key to use: under MSBuild the warning total already includes Delphi hints,
so `-BuildFailOnWarning` gates both and `-BuildFailOnHint` can never fire; under
DCCBuild the two counts are disjoint and "no diagnostics" needs both. See
`docs/Invoke-DelphiBuild.md` for the table.

### -CleanLevel, -CleanOutputLevel, -CleanIncludeFilePattern, -CleanExcludeDirectoryPattern, -CleanConfigFile, -CleanRecycleBin, -CleanCheck

Clean defaults. Apply to all clean jobs through the merge chain.
See `Invoke-DelphiClean` for descriptions.

### -Execute

CLI shorthand: creates a single run job with this command path.

### -RunArguments, -RunTimeoutSeconds

Run defaults. Apply to all run jobs through the merge chain.
See `Invoke-DelphiRun` for descriptions.

### -TestExecute

CLI shorthand: creates a single test job with this DUnitX test executable.

### -TestResultsFile, -TestArguments, -TestTimeoutSeconds, -TestBadge, -TestBadgeLabel, -TestReadme, -TestSummary, -TestSummaryLevel, -TestSummaryTitle, -TestIncludeTimes, -TestFailOnIgnored, -TestAllowFailure

Test defaults. Apply to all test jobs through the merge chain. The full table
is the **Test action (DUnitX)** section of `README.md`.

Two of these differ from their look-alikes elsewhere on this command.
`-TestArguments` is a single raw command line (`'--hidebanner --consolemode:Quiet'`),
not an array like `-RunArguments`. `-TestSummaryLevel` takes
`compact|summary|detailed`, which is the bundled tool's vocabulary and NOT the
`detailed|summary|quiet` set used by `-CleanOutputLevel` and
`-FormatOutputLevel`; a value from the wrong set is rejected during config
resolution.

---

## Return value

### Run mode

| Field      | Type       | Notes |
|-----------|------------|-------|
| `Success` | Boolean    | `$true` when every job succeeded |
| `Duration`| TimeSpan   | Wall-clock time for the entire run |
| `Steps`   | Object[]   | One result per job that ran |

Execution stops at the first failing job. Jobs that did not run are not
included in the `Steps` array.

### VersionInfo mode

| Field    | Type           | Notes |
|---------|----------------|-------|
| `Module`| PSCustomObject | `Name` and `Version` of the module |
| `Tools` | Object[]       | One entry per bundled tool |

---

## Examples

### Simple single-project build

```powershell
Invoke-DelphiCi -ProjectFile .\source\MyApp.dproj
```

### Clean only (no project needed)

```powershell
Invoke-DelphiCi -Steps Clean -Root C:\MyRepo
```

### Config-file-driven pipeline

```powershell
Invoke-DelphiCi -ConfigFile .\delphi-ci.json
```

### Build and run a test

```powershell
Invoke-DelphiCi -Steps Build,Run -ProjectFile .\test\MyApp.Tests.dproj -Execute .\test\Win32\Debug\MyApp.Tests.exe
```

### Build and report a DUnitX suite

```powershell
Invoke-DelphiCi -Steps Build,Test -ProjectFile .\test\MyApp.Tests.dproj `
    -TestExecute .\test\Win32\Debug\MyApp.Tests.exe `
    -TestBadge .\docs\tests.svg -TestSummary .\docs\test-summary.md
```

### Version info

```powershell
Invoke-DelphiCi -VersionInfo
```

---

## Notes

- Actions run in pipeline order. All jobs within an action complete before
  the next action begins.
- Execution halts on the first failing job in any action.
- Clean-only runs work without a project file on disk.
- `-CleanRecycleBin` and `-CleanCheck` are `[Bool]` (not `[Switch]`) so a
  CLI value of `$false` can override a config file that set them to `true`.
- The pipeline can contain the same action type multiple times (e.g.,
  Build > Run > Build > Run).
