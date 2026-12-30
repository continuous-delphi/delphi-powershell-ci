<#
delphi-dccbuild.ps1

Build a Delphi project using the standalone DCC compiler.

Sources the Delphi build environment from rsvars.bat (found under <RootDir>\bin\)
then invokes the appropriate DCC compiler (dcc32.exe, dcc64.exe, etc.) directly.
Sourcing rsvars.bat ensures that $(BDS), $(BDSCOMMONDIR), and related environment
variables are set, which is required for projects that reference those variables in
search paths and for cross-platform targets that rely on SDK paths set by the installer.

Designed to accept piped output from delphi-inspect.ps1 -DetectLatest -BuildSystem DCC.

ASCII-only.

USAGE
  # Auto-discover latest Delphi and build
  delphi-inspect.ps1 -DetectLatest -Platform Win32 -BuildSystem DCC |
      delphi-dccbuild.ps1 -ProjectFile MyApp.dpr

  # Explicit root dir
  delphi-dccbuild.ps1 -ProjectFile MyApp.dpr -RootDir "C:\RAD\Studio\23.0"

  # Override platform / config
  delphi-inspect.ps1 -DetectLatest -Platform Win64 -BuildSystem DCC |
      delphi-dccbuild.ps1 -ProjectFile MyApp.dpr -Platform Win64 -Config Release

  # Stream output and rebuild all units
  delphi-inspect.ps1 -DetectLatest -Platform Win32 -BuildSystem DCC |
      delphi-dccbuild.ps1 -ProjectFile MyApp.dpr -Target Rebuild -ShowOutput

NOTES
  -RootDir is the Delphi installation root (e.g. C:\RAD\Studio\23.0).
  rsvars.bat is expected at <RootDir>\bin\rsvars.bat.
  The compiler executable is FOUND BY PROBING, not by a fixed per-platform path:
    32-bit target compilers      <RootDir>\bin\<compiler>.exe
    64-bit target compilers      <RootDir>\bin64\ if present, else <RootDir>\bin\
  bin64 is the 64-bit HOSTED toolset -- only 12 Athens and later ship compilers
  there, while XE2..11 keep every compiler in bin (see Get-CompilerBinFolders).
  Where both hold the executable, the copy whose <compiler>.cfg sits beside it
  wins, because DCC reads its config from the directory it runs from; failing
  that, the first copy found wins.  The chosen paths are reported as
  compilerPath and compilerConfigPath on the result object.

  When piped a delphi-inspect result object, RootDir is taken from the
  object's .rootDir property.  An explicit -RootDir parameter takes precedence.

  Both delphi-msbuild.ps1 and delphi-dccbuild.ps1 use -RootDir / .rootDir so
  they accept the same piped objects from delphi-inspect.

  -Config is passed to DCC as a conditional define (-D<CONFIG>).  Common
  values are Debug and Release; the define is uppercased automatically.
  Existing defines from the project's .cfg file are not affected.

  -NoConfig passes --no-config so DCC does not auto-load <RootDir>\bin\dcc32.cfg.
  Use it on portable/trimmed toolchains whose cfg carries stale library paths;
  units and includes then resolve only from the paths this script supplies.

  -ResourcePath adds resource compiler search paths (-R).  -BplOutputDir,
  -DcpOutputDir, and -BpiOutputDir set the package output directories (-LE,
  -LN, -NB).  -LinkPackage links runtime packages (-LU) and is strictly opt-in:
  it makes the output depend on rtlNNN.bpl / vclNNN.bpl at load time, so the
  default remains statically linked so standalone exes keep working.

  -Linker, -LibraryPath, -LinkerOption, -AllowUndefined, and -TargetTriple drive
  the LLVM back-end and the external linker on the targets that use one -- Linux64
  in particular, whose dcclinux64 advertises them as --linker, --libpath,
  --linker-option, --allow-undefined, and --target.  Delphi 13 Update 2 ships
  bin64\dcc-ld.lld.exe (LLD 20.1.8) alongside the older bin64\ld.lld.exe, and
  dcclinux64 selects the new one automatically, so these switches are needed only
  to pin a specific linker, point at a Linux sysroot, or pass a raw
  linker/back-end option.  -Linker and -LibraryPath are PATHS and are resolved
  against the caller's original CWD like the other path params (dcclinux64 would
  otherwise resolve them against the compiler's working directory, i.e. the
  project folder).  -LinkerOption and -TargetTriple are passed through verbatim.
  None of them are gated on -Platform: the script does not validate
  switch/platform pairings anywhere else, and other LLVM-backed targets may
  accept them.

  -ExtraArgs is an escape hatch: each element is appended verbatim after all
  modeled switches (no splitting or re-escaping) for dcc32 options this script
  does not model (e.g. -$D0, -$L-, -JL, -V*).

  -SkipRsvars bypasses the rsvars.bat requirement and sourcing.  The compiler
  then runs against the current process environment (pre-set by the caller and
  left untouched).  Use it for toolchains that predate rsvars.bat (Delphi
  2/7/2005) or when the caller manages BDS/PATH itself.  rsvarsPath is null in
  the result object when this switch is set.

  -WorkingDirectory sets the directory the compiler runs in.  It defaults to the
  resolved project file's folder so relative references the project author wrote
  -- a uses clause like SomeUnit in '..\..\shared\SomeUnit.pas', {$I ..\defs.inc}
  includes, and {$R ..\app.res} resources -- resolve as intended, matching the
  legacy DelphiBuild.bat which cd's into the .dpr folder.  Pass an explicit path
  to override, or pass your own current directory to reproduce the old
  no-change behavior.  Relative -ExeOutputDir / -DcuOutputDir / -UnitSearchPath /
  -IncludePath / -ResourcePath and the package output dirs are resolved to
  absolute against the caller's original CWD before the change, so they land
  where they did before.  The directory used is reported as workingDir in the
  result object.

  -Target Build   compiles only changed units.
  -Target Rebuild adds -B to force recompilation of all units.

  -Verbosity quiet adds -Q to suppress hints and warnings.
  -Verbosity normal (default) produces standard DCC output.

  DCC output is always captured and returned in the result object's .output
  property.  -ShowOutput additionally streams each line to the host in real
  time (a tee, matching delphi-msbuild.ps1); it does not suppress capture, so
  .output and the hint/warning/error tally are populated either way.

  -OutputFile writes the full result object as compressed JSON to the given
  path.  -Format json emits the result object as a single compressed JSON line
  to the pipeline; -Format object (the default) emits the PSCustomObject
  unchanged.  Both match delphi-msbuild.ps1 so delphi-powershell-ci can marshal
  either engine's result uniformly.  Omitting both preserves the current
  default (object to the pipeline).

  The result object carries integer .hints, .warnings and .errors counts
  (.warnings/.errors matching delphi-msbuild.ps1; .hints has no msbuild
  counterpart, see below).  dcc32 emits no MSBuild-style summary block, so these
  are counted from the compiler's diagnostic codes: .hints from H#### lines,
  .warnings from W#### lines, and .errors from E#### plus F#### (fatal) lines.
  The three are DISJOINT -- a hint is counted as a hint only, never folded into
  .warnings -- so a caller that wants the msbuild-style "hints are warnings too"
  reading adds the two.  Codes are counted rather than the localized severity
  words so the tally holds under non-English toolchains.  All three patterns
  match a bare code on word boundaries, so a token that merely looks like one --
  a file named W1035.pas, or an H code quoted inside another diagnostic's text --
  is counted too; for the "equals zero" gates these counts exist to feed, that
  direction can fail a clean build but can never pass a dirty one.  Because
  output is always captured (even under -ShowOutput, which tees rather than
  suppresses), the counts are populated on every code path.  -Verbosity quiet
  (-Q) suppresses hints and warnings (so .hints and .warnings both drop toward
  0) but not errors, which are still counted.

  Why .hints exists at all: delphi-msbuild.ps1 reads msbuild's "N Warning(s)"
  summary, and for a Delphi project that total INCLUDES hints -- an unused local
  reported as "Hint: H2164" is in it.  This script's .warnings, by design, is
  not.  Without a hint count a caller gating "zero diagnostics" therefore holds
  the same code to different standards depending on the engine, and has to
  re-implement this counting to close the gap.

  Any supplied output directory (-ExeOutputDir, -DcuOutputDir, -BplOutputDir,
  -DcpOutputDir, -BpiOutputDir) is created before the compiler runs if it does
  not already exist.  dcc32, invoked directly, does not create a missing output
  directory -- it fails with an I/O error -- unlike MSBuild's DCC targets, which
  run a MakeDir task.  Creation is idempotent (an existing directory is left
  untouched) and anchors relative dirs to the caller's original CWD.  If a
  directory cannot be created (invalid path, permission denied, a file already
  occupies the path) the build fails fast with exit code 6 before dcc32 runs.

  Exit codes:
    0  success
    1  unexpected error
    2  reserved (invalid arguments)
    3  rootDir missing/empty, directory not found, rsvars.bat absent (unless -SkipRsvars), or compiler exe not found
    4  project file not found
    5  DCC compiler failed (non-zero exit code)
    6  an output directory could not be created
#>

[CmdletBinding()]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', 'ExitInvalidArguments',
  Justification='Reserved exit code constant; not yet referenced in code paths')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseProcessBlockForPipelineCommand', '',
  Justification='Script accepts at most one piped installation object; end-block semantics are correct.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', 'Get-RsvarsEnvLines',
  Justification='Function returns multiple KEY=VALUE lines from cmd.exe set; plural noun is accurate.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', 'Resolve-DccPaths',
  Justification='Function resolves an array of paths; plural noun is accurate.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', 'Get-CompilerBinFolders',
  Justification='Function returns the ordered list of bin subdirectories to probe; plural noun is accurate.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', 'Get-CompilerPathCandidates',
  Justification='Function returns the ordered list of compiler paths to probe; plural noun is accurate.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
  Justification='Write-Host is intentional: -ShowOutput tees build text directly to the console host.')]
param(
  [Parameter(ValueFromPipeline=$true)]
  [psobject]$DelphiInstallation,

  [Parameter(Position=0)]
  [string]$ProjectFile,

  [string]$RootDir,

  [ValidateSet('Win32','Win64','WinARM64EC','macOS32','macOS64','macOSARM64','Linux64',
               'iOS32','iOSSimulator32','iOS64','iOSSimulator64','Android32','Android64')]
  [string]$Platform = 'Win32',

  [string]$Config = 'Debug',

  [ValidateSet('Build','Rebuild')]
  [string]$Target = 'Build',

  [ValidateSet('quiet','normal')]
  [string]$Verbosity = 'normal',

  # Output directory for the compiled executable or DLL (-E flag).
  [string]$ExeOutputDir,

  # Output directory for compiled DCU files (-N0 flag).
  [string]$DcuOutputDir,

  # Additional unit search paths (-U flag).  Multiple paths are joined with
  # semicolons and passed as a single -U argument, appending to the paths
  # already set in the project .cfg file.
  [string[]]$UnitSearchPath = @(),

  # Additional include file search paths (-I flag).  Multiple paths are
  # joined with semicolons.
  [string[]]$IncludePath = @(),

  # Unit scope names searched when resolving unqualified unit names (-NS flag).
  # Multiple names are joined with semicolons and passed as a single -NS argument.
  # Required for modern Delphi projects that use namespaced RTL units (e.g. System.SysUtils)
  # when building outside the IDE without a project .cfg file.
  [string[]]$Namespace = @(),

  # Additional conditional defines (-D flag).  Multiple defines are joined
  # with semicolons and passed as a single -D argument.
  [string[]]$Define = @(),

  # Additional resource search paths (-R flag).  Multiple paths are joined
  # with semicolons and passed as a single -R argument.
  [string[]]$ResourcePath = @(),

  # Output directory for compiled runtime packages, .bpl (-LE flag).
  [string]$BplOutputDir,

  # Output directory for package .dcp files (-LN flag).
  [string]$DcpOutputDir,

  # Output directory for package .bpi files (-NB flag).
  [string]$BpiOutputDir,

  # Runtime packages to link against (-LU flag).  Multiple entries are joined
  # with semicolons and passed as a single -LU argument.  STRICTLY OPT-IN:
  # linking runtime packages makes the output depend on rtlNNN.bpl / vclNNN.bpl
  # at load time.  Omit (the default) to statically link so standalone exes keep
  # working -- an exe built with -LUrtl fails to load (0xC0000135) when
  # rtlNNN.bpl is absent on the target.
  [string[]]$LinkPackage = @(),

  # Linker executable to use instead of the compiler's default (--linker:<file>).
  # Relevant to the targets that invoke an external linker -- Linux64 above all.
  # Delphi 13 Update 2 ships bin64\dcc-ld.lld.exe (LLD 20.1.8) next to the older
  # bin64\ld.lld.exe, and dcclinux64 picks dcc-ld.lld.exe on its own, so this is
  # only needed to pin a specific linker.  A PATH: resolved to absolute against
  # the caller's CWD before the working-directory change, because dcclinux64
  # would otherwise resolve a relative value against the project folder.
  [string]$Linker,

  # Linker library search paths (--libpath:<paths>).  Multiple paths are joined
  # with semicolons into a single switch -- matching how dcclinux64 parses it
  # (verified: --libpath:C:\a;C:\b emits -L C:\a -L C:\b) and how -U / -I behave
  # here.  PATHS: each entry is resolved to absolute against the caller's CWD.
  [string[]]$LibraryPath = @(),

  # Raw options appended to the linker command line (--linker-option:<string>).
  # Repeatable: one --linker-option switch is emitted per array element, and each
  # value is passed through verbatim (not a path, never resolved or re-escaped).
  [string[]]$LinkerOption = @(),

  # Do not pass --no-undefined to the linker (--allow-undefined), permitting
  # unresolved symbols at link time.  Visible on shared-library (.so) targets,
  # where --no-undefined is on by default; a console exe's link line does not
  # carry it either way.
  [switch]$AllowUndefined,

  # Target triple handed to the LLVM back-end (--target:<triple>), e.g.
  # x86_64-unknown-linux-gnu.  Passed through verbatim (not a path).
  [string]$TargetTriple,

  # Skip loading dcc32.cfg (--no-config).  By default DCC auto-loads
  # <RootDir>\bin\dcc32.cfg, which on portable/trimmed toolchains can carry
  # stale absolute or $(BDS)-relative library paths that silently inject wrong
  # or duplicate -U/-I entries.  With -NoConfig, unit and include paths resolve
  # only from what this script and its params supply.  Opt-in; omitting it
  # preserves the current default (cfg auto-loaded).
  [switch]$NoConfig,

  # Extra arguments appended verbatim to the dcc32 command line after all the
  # modeled switches.  Each array element is passed through as-is -- no
  # splitting, re-escaping, or reordering -- so array boundaries are preserved.
  # An escape hatch for switches this script does not model, e.g. the code-gen
  # switches -$D0 / -$L- / -$C- / -$Y-, map-file options, -JL, or -V*.
  # NOTE: this script places the project file first on the command line, so
  # "after the modeled switches" means at the end of the argument list.
  [string[]]$ExtraArgs = @(),

  # Skip the rsvars.bat requirement and sourcing.  By default the script
  # requires <RootDir>\bin\rsvars.bat and sources it to set BDS / PATH and
  # related variables.  With -SkipRsvars, rsvars is neither required nor
  # called: the compiler is run directly against the current process
  # environment, which the caller is expected to have pre-set.  Enables the
  # oldest toolchains (Delphi 2 / 7 / 2005) that predate rsvars.bat, and
  # caller-managed environments.  Combine with -NoConfig and explicit -U/-I
  # paths for a fully self-contained, reproducible build.
  [switch]$SkipRsvars,

  # Working directory the compiler runs in.  Defaults to the folder of the
  # resolved -ProjectFile so relative references the project author wrote --
  # a uses clause like SomeUnit in '..\..\shared\SomeUnit.pas', {$I ..\defs.inc}
  # includes, and {$R ..\app.res} resources -- resolve as intended (matching
  # the legacy DelphiBuild.bat, which cd's into the .dpr folder).  Pass an
  # explicit path to override; pass the caller's own CWD to reproduce the old
  # no-change behavior.  Relative output/search paths (-ExeOutputDir,
  # -DcuOutputDir, -UnitSearchPath, -IncludePath, -ResourcePath, and the
  # package output dirs) are resolved to absolute against the caller's original
  # CWD before the change, so existing callers see no change in where those
  # outputs land.
  [string]$WorkingDirectory,

  [switch]$ShowOutput,

  # When set, the result object is written as compressed JSON to this file path.
  # Used by delphi-powershell-ci's Invoke-BuildPipeline to capture structured
  # results from the subprocess while still streaming build output to the
  # console.  Matches delphi-msbuild.ps1's -OutputFile contract so the CI module
  # can read either engine's result uniformly.
  [string]$OutputFile,

  # Output format for the result object.
  # object (default) -- emits a PSCustomObject to the pipeline (current behavior).
  # json             -- emits a single compressed JSON line; used by
  #                     Invoke-BuildPipeline to capture structured results from
  #                     the subprocess.  Matches delphi-msbuild.ps1.
  [ValidateSet('object', 'json')]
  [string]$Format = 'object'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ExitSuccess          = 0
$ExitUnexpectedError  = 1
$ExitInvalidArguments = 2
$ExitRootDirError     = 3
$ExitProjectNotFound  = 4
$ExitBuildFailed      = 5
$ExitOutputDirError   = 6

$script:Version = '0.4.19'

# Platform -> DCC compiler base-name map.
# Mirrors the CompilerMap in delphi-inspect.ps1; kept local so this script
# has no dependency on delphi-inspect.ps1 being present.
$script:CompilerMap = @{
  'Win32'          = 'dcc32'
  'Win64'          = 'dcc64'
  'WinARM64EC'     = 'dccarm64ec'
  'macOS32'        = 'dccosx'
  'macOS64'        = 'dccosx64'
  'macOSARM64'     = 'dccosxarm64'
  'Linux64'        = 'dcclinux64'
  'iOS32'          = 'dcciosarm'
  'iOSSimulator32' = 'dccios32'
  'iOS64'          = 'dcciosarm64'
  'iOSSimulator64' = 'dcciossimarm64'
  'Android32'      = 'dccaarm'
  'Android64'      = 'dccaarm64'
}

# Resolve the Delphi root dir from the explicit -RootDir parameter or from a
# piped delphi-inspect result object (.rootDir property).
# Returns $null when neither source provides a value.
function Resolve-RootDir {
  param(
    [string]$ExplicitRootDir,
    [psobject]$Installation
  )

  if (-not [string]::IsNullOrWhiteSpace($ExplicitRootDir)) {
    return $ExplicitRootDir
  }

  if ($null -ne $Installation) {
    $prop = $Installation.PSObject.Properties['rootDir']
    if ($null -ne $prop -and -not [string]::IsNullOrWhiteSpace([string]$prop.Value)) {
      return [string]$prop.Value
    }
  }

  return $null
}

# Derive the expected rsvars.bat path from the Delphi root dir.
function Get-RsvarsPath {
  param([string]$RootDir)
  return Join-Path (Join-Path $RootDir 'bin') 'rsvars.bat'
}

# Invoke cmd.exe to source rsvars.bat and capture the resulting environment.
# Returns the raw KEY=VALUE lines from `set`.
# Separated into its own function so tests can mock it.
function Get-RsvarsEnvLines {
  param([string]$RsvarsPath)
  $lines = @(& cmd.exe /c "call `"$RsvarsPath`" > nul 2>&1 && set")
  if ($LASTEXITCODE -ne 0) {
    throw "rsvars.bat exited with code $LASTEXITCODE : $RsvarsPath"
  }
  return $lines
}

# Source rsvars.bat into the current process environment.
# Sets BDS, BDSBIN, BDSCOMMONDIR, FrameworkDir, FrameworkVersion, and PATH,
# which DCC and project .cfg files may reference via $(BDS) and related variables.
# Calls Get-RsvarsEnvLines (mockable) and applies each KEY=VALUE pair.
function Invoke-RsvarsEnvironment {
  param([string]$RsvarsPath)

  $lines = Get-RsvarsEnvLines -RsvarsPath $RsvarsPath
  $count = 0
  foreach ($line in $lines) {
    if ($line -match '^([^=]+)=(.*)$') {
      [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process')
      $count++
    }
  }

  if ($count -eq 0) {
    throw "rsvars.bat produced no environment variables -- check that rsvars.bat is valid: $RsvarsPath"
  }
}

# Return the DCC compiler base name (without .exe) for the given platform.
function Get-CompilerName {
  param([string]$Platform)
  return $script:CompilerMap[$Platform]
}

# Return the bin subdirectory names to search, in preference order, for the
# given compiler base name.
#
# bin64 encodes the HOST architecture of the toolset, NOT the target platform
# of the compilers inside it.  Only Delphi 12 Athens and later ship a bin64 at
# all, and there it holds a 64-bit hosted build of BOTH dcc32.exe and dcc64.exe
# -- distinct binaries from their bin\ counterparts, not copies.  XE2 through
# 11 Alexandria have no bin64 and keep every compiler in bin\, including dcc64
# and the other 64-bit target compilers (dccosx64, dcclinux64, dccaarm64,
# dcciosarm64, ...).
#
# So a 64-bit target compiler is searched for in bin64 first -- preferring the
# 64-bit hosted build where one exists, as on 12 and 13 -- and in bin second,
# where XE2..11 keep it.  Every other compiler resolves from bin on all
# versions.  Which candidate wins is decided by probing the filesystem in
# Get-CompilerPath, never by a version number: -RootDir may point at an
# arbitrary trimmed toolchain tree that carries no reliable version marker.
function Get-CompilerBinFolders {
  param([string]$CompilerName)
  if ($CompilerName.EndsWith('64') -or $CompilerName -eq 'dccarm64ec') { return @('bin64', 'bin') }
  return @('bin')
}

# Build the full paths to the DCC compiler executable for the given platform,
# in the order they should be probed.  Exposed separately from Get-CompilerPath
# so a failed resolution can report every path it tried.
function Get-CompilerPathCandidates {
  param([string]$RootDir, [string]$Platform)
  $name    = Get-CompilerName -Platform $Platform
  $folders = @(Get-CompilerBinFolders -CompilerName $name)
  return @($folders | ForEach-Object { Join-Path (Join-Path $RootDir $_) "$name.exe" })
}

# Return the path of the .cfg DCC auto-loads for a given compiler executable:
# <name>.cfg in the SAME directory.  DCC reads the config sitting beside the
# executable it is running, so a .cfg next to a different copy of the compiler is
# never consulted -- which is the whole reason the pairing below matters.
function Get-CompilerConfigPath {
  param([string]$CompilerPath)
  return [System.IO.Path]::ChangeExtension($CompilerPath, '.cfg')
}

# Resolve the DCC compiler executable by probing the candidate paths in order.
# Returns the chosen candidate, or $null when none of them exist.
#
# A candidate whose .cfg sits beside it WINS over an earlier candidate that has
# the executable alone (#24).  Measured on the installed 13 Florence:
#
#     bin\dcclinux64.exe   AND  bin\dcclinux64.cfg
#     bin64\dcclinux64.exe  --  no bin64\dcclinux64.cfg at all
#
# so probing for the executable alone picked the one copy that cannot read a
# config, and the build died with F1027 Unit not found: 'System.pas' while the
# bin\ copy would have built.  Win64 is unaffected on that installation (bin64
# carries dcc64.exe and dcc64.cfg together), so this is specific to the
# cross-target compilers.
#
# The exe-only pass is a FALLBACK, not a requirement: a missing .cfg must never
# be fatal.  -NoConfig exists to build without one, and the trimmed portable 12
# Athens tree carries bin\dccosx64.exe with no .cfg anywhere.
#
# -NoConfig deliberately does NOT change this order.  It suppresses READING the
# config, not the question of which compiler binary to run, and leaving the
# resolution a pure function of the filesystem keeps one resolved path for every
# caller -- including delphi-inspect, which reports the same folder from the same
# rule.  The cost is that a -NoConfig build may run bin\ where bin64\ also exists;
# that is a host-architecture difference, not a build-output one.
function Get-CompilerPath {
  param([string]$RootDir, [string]$Platform)

  $candidates = @(Get-CompilerPathCandidates -RootDir $RootDir -Platform $Platform)

  foreach ($candidate in $candidates) {
    if (-not (Test-Path -LiteralPath $candidate -PathType Leaf)) { continue }
    if (Test-Path -LiteralPath (Get-CompilerConfigPath -CompilerPath $candidate) -PathType Leaf) { return $candidate }
  }
  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
  }
  return $null
}

# Resolve the working directory the compiler will run in.
# An explicit -WorkingDirectory (relative or absolute) is resolved to a full
# path against the current process CWD.  When omitted, defaults to the folder
# of the already-resolved (absolute) project file so relative in / {$I} / {$R}
# references resolve as the project author intended.
function Resolve-WorkingDirectory {
  param(
    [string]$WorkingDirectory,
    [string]$ProjectFile
  )
  if (-not [string]::IsNullOrWhiteSpace($WorkingDirectory)) {
    return [System.IO.Path]::GetFullPath($WorkingDirectory)
  }
  return [System.IO.Path]::GetDirectoryName($ProjectFile)
}

# Resolve a single possibly-relative path to an absolute path against the
# current process CWD.  Null/empty/whitespace passes through unchanged so the
# corresponding switch is simply omitted downstream.  Must be called before the
# compiler's working directory is changed so relative paths anchor to the
# caller's original CWD (preserving pre-cd behavior).
function Resolve-DccPath {
  param([string]$Path)
  if ([string]::IsNullOrWhiteSpace($Path)) { return $Path }
  return [System.IO.Path]::GetFullPath($Path)
}

# Resolve each entry of a path array to absolute (see Resolve-DccPath).
# Entries that are empty/whitespace pass through unchanged.  Always returns an
# array so the .Count checks in Invoke-DccProject behave.
function Resolve-DccPaths {
  param([string[]]$Paths)
  if ($null -eq $Paths -or $Paths.Count -eq 0) { return @() }
  return @($Paths | ForEach-Object { Resolve-DccPath -Path $_ })
}

# Ensure the supplied output directories exist, creating any that are missing.
# dcc32 does not create a missing output directory (it fails with an I/O error),
# unlike MSBuild's DCC targets which run a MakeDir task; so this fills that gap.
# Each path is expected already resolved to absolute (Resolve-DccPath) against
# the caller's original CWD, and must be created BEFORE Invoke-DccExe changes the
# compiler's working directory so a relative dir lands where the caller expects.
# Empty/whitespace entries are skipped (their switch was not supplied).  An
# existing directory is left untouched (idempotent).  On failure (invalid path,
# permission denied, or a file already occupying the path) this throws so the
# caller can fail fast with the dedicated output-dir exit code.  Separated into
# its own function so tests can mock it and exercise the fail-fast contract.
function New-DccOutputDirectory {
  [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
    Justification='Internal helper that idempotently creates build output dirs (New-Item -Force); a non-interactive build tool has no use for -WhatIf/-Confirm here.')]
  param([string[]]$Directories)
  foreach ($dir in $Directories) {
    if ([string]::IsNullOrWhiteSpace($dir)) { continue }
    if (Test-Path -LiteralPath $dir -PathType Container) { continue }
    # A file occupying the path is not reliably rejected by New-Item -Force
    # across hosts, so detect it explicitly and fail with a clear message.
    if (Test-Path -LiteralPath $dir -PathType Leaf) {
      throw "Failed to create output directory: $dir -- a file already exists at that path"
    }
    try {
      $null = New-Item -ItemType Directory -Path $dir -Force -ErrorAction Stop
    } catch {
      throw "Failed to create output directory: $dir -- $($_.Exception.Message)"
    }
  }
}

# Invoke the DCC compiler with the given arguments.
# Returns [pscustomobject]@{ ExitCode; Output }.  Output is ALWAYS the captured
# compiler text (never null): each line is accumulated, and additionally written
# to the host when -ShowOutput is set.  This tee mirrors delphi-msbuild.ps1's
# Invoke-MsbuildExe so the diagnostic tally (Get-DccBuildCount) works even
# when the caller streams -- notably delphi-powershell-ci's Invoke-BuildPipeline,
# which always passes -ShowOutput.  Separated into its own function so tests can
# mock it.
#
# When -WorkingDirectory is supplied the compiler runs with that directory as
# its current directory, restored afterward even on failure.  IMPORTANT: a
# native child process inherits [System.Environment]::CurrentDirectory (the
# .NET process CWD), which on Windows PowerShell 5.1 does NOT track
# Set-Location / $PWD.  Both are set here so the compiler's working directory
# is correct on every host, and both are restored in the finally block.
function Invoke-DccExe {
  param(
    [string]$CompilerPath,
    [string[]]$Arguments,
    [string]$WorkingDirectory,
    [switch]$ShowOutput
  )

  $changeDir      = -not [string]::IsNullOrWhiteSpace($WorkingDirectory)
  $originalEnvCwd = [System.Environment]::CurrentDirectory
  $pushed         = $false

  try {
    if ($changeDir) {
      # Push-Location first so a bad directory fails before we mutate the
      # process CWD; $pushed guards the matching Pop-Location in finally.
      Push-Location -LiteralPath $WorkingDirectory -ErrorAction Stop
      $pushed = $true
      [System.Environment]::CurrentDirectory = $WorkingDirectory
    }

    # Tee: always capture every line; also echo to the host under -ShowOutput.
    $outputLines = New-Object System.Collections.Generic.List[string]
    & $CompilerPath @Arguments 2>&1 | ForEach-Object {
      $line = [string]$_
      [void]$outputLines.Add($line)
      if ($ShowOutput) { Write-Host $line }
    }
    $exitCode = $LASTEXITCODE

    $output = $outputLines -join [Environment]::NewLine
    if ($outputLines.Count -gt 0) { $output += [Environment]::NewLine }

    return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
  }
  finally {
    if ($changeDir) {
      [System.Environment]::CurrentDirectory = $originalEnvCwd
      if ($pushed) { Pop-Location }
    }
  }
}

# Assemble DCC arguments and invoke the compiler.
# Returns the result object from Invoke-DccExe.
function Invoke-DccProject {
  param(
    [string]$CompilerPath,
    [string]$ProjectFile,
    [string]$Config,
    [string]$Target,
    [string]$Verbosity,
    [string]$ExeOutputDir,
    [string]$DcuOutputDir,
    [string[]]$UnitSearchPath = @(),
    [string[]]$IncludePath    = @(),
    [string[]]$Namespace      = @(),
    [string[]]$Define         = @(),
    [string[]]$ResourcePath   = @(),
    [string]$BplOutputDir,
    [string]$DcpOutputDir,
    [string]$BpiOutputDir,
    [string[]]$LinkPackage    = @(),
    [string]$Linker,
    [string[]]$LibraryPath    = @(),
    [string[]]$LinkerOption   = @(),
    [switch]$AllowUndefined,
    [string]$TargetTriple,
    [switch]$NoConfig,
    [string[]]$ExtraArgs      = @(),
    [string]$WorkingDirectory,
    [switch]$ShowOutput
  )

  # Resolve relative output/search paths to absolute against the CURRENT CWD
  # before Invoke-DccExe changes the compiler's working directory.  This keeps
  # these outputs anchored to the caller's CWD (pre-cd behavior) rather than
  # having them silently follow the compiler into the project folder.  The
  # project file, defines, namespaces, link packages, linker options, the target
  # triple, and -ExtraArgs are left untouched (already absolute, or not paths, or
  # a verbatim escape hatch).
  $ExeOutputDir   = Resolve-DccPath  -Path  $ExeOutputDir
  $DcuOutputDir   = Resolve-DccPath  -Path  $DcuOutputDir
  $BplOutputDir   = Resolve-DccPath  -Path  $BplOutputDir
  $DcpOutputDir   = Resolve-DccPath  -Path  $DcpOutputDir
  $BpiOutputDir   = Resolve-DccPath  -Path  $BpiOutputDir
  $Linker         = Resolve-DccPath  -Path  $Linker
  $UnitSearchPath = @(Resolve-DccPaths -Paths $UnitSearchPath)
  $IncludePath    = @(Resolve-DccPaths -Paths $IncludePath)
  $ResourcePath   = @(Resolve-DccPaths -Paths $ResourcePath)
  $LibraryPath    = @(Resolve-DccPaths -Paths $LibraryPath)

  $dccArgs = @($ProjectFile)

  # Skip dcc32.cfg so only explicitly supplied paths are used (--no-config)
  if ($NoConfig) { $dccArgs += '--no-config' }

  # Rebuild: force recompilation of all units
  if ($Target -eq 'Rebuild') { $dccArgs += '-B' }

  # Config as a conditional define (uppercased); adds to any existing defines
  # in the project .cfg -- does not replace them
  $dccArgs += "-D$($Config.ToUpper())"

  # Quiet: suppress hints and warnings
  if ($Verbosity -eq 'quiet') { $dccArgs += '-Q' }

  # Output directories
  if (-not [string]::IsNullOrWhiteSpace($ExeOutputDir)) { $dccArgs += "-E$ExeOutputDir" }
  if (-not [string]::IsNullOrWhiteSpace($DcuOutputDir)) { $dccArgs += "-N0$DcuOutputDir" }

  # Package output directories: .bpl (-LE), .dcp (-LN), .bpi (-NB)
  if (-not [string]::IsNullOrWhiteSpace($BplOutputDir)) { $dccArgs += "-LE$BplOutputDir" }
  if (-not [string]::IsNullOrWhiteSpace($DcpOutputDir)) { $dccArgs += "-LN$DcpOutputDir" }
  if (-not [string]::IsNullOrWhiteSpace($BpiOutputDir)) { $dccArgs += "-NB$BpiOutputDir" }

  # Search paths: multiple entries joined with semicolons into a single flag
  if ($UnitSearchPath.Count -gt 0) { $dccArgs += "-U$($UnitSearchPath -join ';')" }
  if ($IncludePath.Count -gt 0)    { $dccArgs += "-I$($IncludePath -join ';')" }
  if ($ResourcePath.Count -gt 0)   { $dccArgs += "-R$($ResourcePath -join ';')" }

  # Unit scope names: multiple entries joined with semicolons into a single -NS flag
  if ($Namespace.Count -gt 0) { $dccArgs += "-NS$($Namespace -join ';')" }

  # Additional defines: multiple entries joined with semicolons into a single -D flag
  if ($Define.Count -gt 0) { $dccArgs += "-D$($Define -join ';')" }

  # Runtime packages to link (opt-in): joined with semicolons into a single -LU flag
  if ($LinkPackage.Count -gt 0) { $dccArgs += "-LU$($LinkPackage -join ';')" }

  # LLVM back-end / external-linker switches (Linux64 and other LLVM-backed
  # targets).  Not gated on platform -- the script validates no other
  # switch/platform pairing either.
  if (-not [string]::IsNullOrWhiteSpace($TargetTriple)) { $dccArgs += "--target:$TargetTriple" }
  if (-not [string]::IsNullOrWhiteSpace($Linker))       { $dccArgs += "--linker:$Linker" }

  # Library search paths: semicolon-joined into ONE --libpath switch (dcclinux64
  # splits it into a -L per entry), not one switch per path.
  if ($LibraryPath.Count -gt 0) { $dccArgs += "--libpath:$($LibraryPath -join ';')" }

  if ($AllowUndefined) { $dccArgs += '--allow-undefined' }

  # Raw linker options: one --linker-option switch per element, value verbatim.
  foreach ($opt in $LinkerOption) {
    if (-not [string]::IsNullOrWhiteSpace($opt)) { $dccArgs += "--linker-option:$opt" }
  }

  # Extra pass-through args appended verbatim after all modeled switches.
  # Adding the array with += preserves each element as a distinct argument.
  if ($ExtraArgs.Count -gt 0) { $dccArgs += $ExtraArgs }

  return Invoke-DccExe -CompilerPath $CompilerPath -Arguments $dccArgs -WorkingDirectory $WorkingDirectory -ShowOutput:$ShowOutput
}

# Emit the build result object.
# When OutputFile is a non-empty path, the result is written there as a single
# compressed JSON line (UTF-8).  When Format is 'json' the result is emitted to
# the pipeline as compressed JSON; otherwise (the 'object' default) the
# PSCustomObject is emitted unchanged.  These mirror delphi-msbuild.ps1 so
# delphi-powershell-ci can marshal either engine's result uniformly.  Separated
# into its own function so tests can exercise the file/format contract without
# invoking a compiler.
# Count hints, warnings and errors from captured dcc32 output.
# Returns [pscustomobject]@{ Hints; Warnings; Errors }.
#
# Unlike MSBuild, dcc32 emits no "N Warning(s) / N Error(s)" summary block; it
# emits per-diagnostic lines carrying stable message codes: H#### (hint),
# W#### (warning), E#### (error), F#### (fatal).  Counting the CODES is
# locale-robust -- the codes are invariant while the severity words
# ("Warning:", "Fatal:") are localized.  FATAL (F####) is folded into Errors
# for parity with MSBuild's error tally.  HINTS ARE THEIR OWN COUNT and are
# folded into neither of the others: a hint is not a warning, which is what the
# warnings/errors field pair means, but a caller that wants to GATE hints needs
# a number to read -- without one it re-implements this pattern, which is the
# duplication issue #21 was filed for.  Adding .hints to .warnings reproduces
# msbuild's reading, where a Delphi hint IS part of the "N Warning(s)" total.
#
# Output is always captured by Invoke-DccExe (it tees under -ShowOutput rather
# than streaming without capture), so these counts are populated on every code
# path.  When output is empty -- e.g. -Verbosity quiet (-Q) told dcc32 not to
# emit hints/warnings -- all three counts are 0.
#
# Heuristic caveat, and it applies to all three patterns equally: the codes
# match on word boundaries, so a token that is literally a code (e.g. a file
# named W1035.pas, or an H-code quoted inside another diagnostic's text) would
# be counted.  Harmless in practice -- dcc32 does not echo such names -- and far
# simpler than anchoring to the full "File.pas(line): Wnnnn " diagnostic shape.
# The direction is also the safe one for the "equals zero" gate these counts
# exist to feed: it can fail a clean build, never pass a dirty one.
function Get-DccBuildCount {
  param([string]$Output)

  $hints    = 0
  $warnings = 0
  $errors   = 0
  if (-not [string]::IsNullOrWhiteSpace($Output)) {
    $hints    = [regex]::Matches($Output, '\bH\d{4}\b').Count
    $warnings = [regex]::Matches($Output, '\bW\d{4}\b').Count
    $errors   = [regex]::Matches($Output, '\b[EF]\d{4}\b').Count
  }
  return [pscustomobject]@{ Hints = $hints; Warnings = $warnings; Errors = $errors }
}

function Write-DccResult {
  param(
    [psobject]$ResultObject,
    [string]$OutputFile,
    [string]$Format = 'object'
  )

  if (-not [string]::IsNullOrWhiteSpace($OutputFile)) {
    Set-Content -LiteralPath $OutputFile -Value ($ResultObject | ConvertTo-Json -Depth 5 -Compress) -Encoding UTF8
  }

  if ($Format -eq 'json') {
    Write-Output ($ResultObject | ConvertTo-Json -Depth 5 -Compress)
  } else {
    Write-Output $ResultObject
  }
}

# Guard: skip top-level execution when the script is dot-sourced for testing.
if ($MyInvocation.InvocationName -eq '.') { return }

try {
  if ([string]::IsNullOrWhiteSpace($ProjectFile)) {
    Write-Error '-ProjectFile is required.' -ErrorAction Continue
    exit $ExitInvalidArguments
  }

  $resolvedRootDir = Resolve-RootDir -ExplicitRootDir $RootDir -Installation $DelphiInstallation

  if ([string]::IsNullOrWhiteSpace($resolvedRootDir)) {
    Write-Error 'No Delphi root dir supplied. Provide -RootDir or pipe a delphi-inspect result object.' -ErrorAction Continue
    exit $ExitRootDirError
  }

  if (-not (Test-Path -LiteralPath $resolvedRootDir)) {
    Write-Error "Delphi root dir not found on disk: $resolvedRootDir" -ErrorAction Continue
    exit $ExitRootDirError
  }

  # rsvars.bat is required and sourced unless -SkipRsvars bypasses it.
  if ($SkipRsvars) {
    $rsvarsPath = $null
  }
  else {
    $rsvarsPath = Get-RsvarsPath -RootDir $resolvedRootDir
    if (-not (Test-Path -LiteralPath $rsvarsPath)) {
      Write-Error "rsvars.bat not found: $rsvarsPath" -ErrorAction Continue
      exit $ExitRootDirError
    }
  }

  # Get-CompilerPath probes bin64 then bin (see Get-CompilerBinFolders), so a
  # null result means the compiler was absent from every candidate location --
  # report them all rather than only the preferred one.
  $compilerPath = Get-CompilerPath -RootDir $resolvedRootDir -Platform $Platform
  if ($null -eq $compilerPath) {
    $triedPaths = @(Get-CompilerPathCandidates -RootDir $resolvedRootDir -Platform $Platform) -join '; '
    Write-Error "DCC compiler not found for platform ${Platform}. Tried: $triedPaths" -ErrorAction Continue
    exit $ExitRootDirError
  }

  # A BUILD THAT RUNS WITHOUT A CONFIG MUST NOT DO SO SILENTLY (#24).
  # Get-CompilerPath prefers a compiler whose .cfg sits beside it, so a null here
  # means no candidate had one: the compiler starts with no default unit search
  # paths, and the resulting F1027 names a missing UNIT rather than the missing
  # config, which is what makes it hard to attribute.
  #
  # Published on the result object rather than as a warning.  Write-Warning lands
  # on STDOUT in a redirected child process -- measured, not assumed -- which
  # would staple warning text onto the single JSON line that -Format json writes
  # there, and that is the shape every automated caller uses.  A missing .cfg is
  # not an error either: -NoConfig builds without one on purpose, and the trimmed
  # portable toolchains ship without one.
  $compilerConfigPath = Get-CompilerConfigPath -CompilerPath $compilerPath
  if (-not (Test-Path -LiteralPath $compilerConfigPath -PathType Leaf)) { $compilerConfigPath = $null }

  $resolvedProjectFile = [System.IO.Path]::GetFullPath($ProjectFile)
  if (-not (Test-Path -LiteralPath $resolvedProjectFile)) {
    Write-Error "Project file not found: $resolvedProjectFile" -ErrorAction Continue
    exit $ExitProjectNotFound
  }

  # Working directory the compiler runs in: explicit -WorkingDirectory, else the
  # resolved project file's folder.  Computed while CWD is still the caller's so
  # a relative -WorkingDirectory anchors there.
  $resolvedWorkingDir = Resolve-WorkingDirectory -WorkingDirectory $WorkingDirectory -ProjectFile $resolvedProjectFile

  # Create any supplied output directories before invoking the compiler.  dcc32
  # does not create a missing output dir (it fails with an I/O error), unlike
  # MSBuild's DCC targets.  Resolve to absolute against the caller's CWD here --
  # while it is still the caller's, before Invoke-DccExe cd's into the working
  # dir -- so a relative dir lands where the caller expects (matching how
  # Invoke-DccProject resolves the same paths for the compiler switches).  A
  # creation failure fails fast with a dedicated exit code, before dcc32 runs.
  try {
    New-DccOutputDirectory -Directories @(
      (Resolve-DccPath -Path $ExeOutputDir),
      (Resolve-DccPath -Path $DcuOutputDir),
      (Resolve-DccPath -Path $BplOutputDir),
      (Resolve-DccPath -Path $DcpOutputDir),
      (Resolve-DccPath -Path $BpiOutputDir)
    )
  } catch {
    Write-Error $_.Exception.Message -ErrorAction Continue
    exit $ExitOutputDirError
  }

  # Source rsvars into the process environment unless the caller opted out.
  # With -SkipRsvars the current environment (pre-set by the caller) is used
  # as-is and left untouched.
  if (-not $SkipRsvars) {
    Invoke-RsvarsEnvironment -RsvarsPath $rsvarsPath
  }

  $buildResult = Invoke-DccProject `
    -CompilerPath      $compilerPath `
    -ProjectFile       $resolvedProjectFile `
    -Config            $Config `
    -Target            $Target `
    -Verbosity         $Verbosity `
    -ExeOutputDir      $ExeOutputDir `
    -DcuOutputDir      $DcuOutputDir `
    -UnitSearchPath    $UnitSearchPath `
    -IncludePath       $IncludePath `
    -Namespace         $Namespace `
    -Define            $Define `
    -ResourcePath      $ResourcePath `
    -BplOutputDir      $BplOutputDir `
    -DcpOutputDir      $DcpOutputDir `
    -BpiOutputDir      $BpiOutputDir `
    -LinkPackage       $LinkPackage `
    -Linker            $Linker `
    -LibraryPath       $LibraryPath `
    -LinkerOption      $LinkerOption `
    -AllowUndefined:$AllowUndefined `
    -TargetTriple      $TargetTriple `
    -NoConfig:$NoConfig `
    -ExtraArgs         $ExtraArgs `
    -WorkingDirectory  $resolvedWorkingDir `
    -ShowOutput:$ShowOutput

  # Diagnostic tally parsed from the captured compiler output.  warnings/errors
  # match delphi-msbuild's fields so delphi-powershell-ci reads either engine's
  # result uniformly; hints is this engine's own (msbuild publishes no separate
  # hint total, it folds them into "N Warning(s)").
  $counts = Get-DccBuildCount -Output $buildResult.Output

  $resultObj = [pscustomobject]@{
    scriptVersion  = $script:Version
    projectFile    = $resolvedProjectFile
    platform       = $Platform
    config         = $Config
    target         = $Target
    define         = $Define
    rootDir        = $resolvedRootDir
    rsvarsPath     = $rsvarsPath
    compilerPath   = $compilerPath
    # The .cfg DCC auto-loads: <compilerPath> with a .cfg extension, when that
    # file exists.  Null means the resolved compiler has none beside it, so the
    # build runs with no default unit search paths -- see noConfig below for
    # whether that was asked for.
    compilerConfigPath = $compilerConfigPath
    exeOutputDir   = if ([string]::IsNullOrWhiteSpace($ExeOutputDir))  { $null } else { $ExeOutputDir }
    dcuOutputDir   = if ([string]::IsNullOrWhiteSpace($DcuOutputDir))  { $null } else { $DcuOutputDir }
    unitSearchPath = if ($UnitSearchPath.Count -eq 0) { $null } else { $UnitSearchPath }
    includePath    = if ($IncludePath.Count    -eq 0) { $null } else { $IncludePath }
    namespace      = if ($Namespace.Count      -eq 0) { $null } else { $Namespace }
    resourcePath   = if ($ResourcePath.Count   -eq 0) { $null } else { $ResourcePath }
    bplOutputDir   = if ([string]::IsNullOrWhiteSpace($BplOutputDir)) { $null } else { $BplOutputDir }
    dcpOutputDir   = if ([string]::IsNullOrWhiteSpace($DcpOutputDir)) { $null } else { $DcpOutputDir }
    bpiOutputDir   = if ([string]::IsNullOrWhiteSpace($BpiOutputDir)) { $null } else { $BpiOutputDir }
    linkPackage    = if ($LinkPackage.Count    -eq 0) { $null } else { $LinkPackage }
    linker         = if ([string]::IsNullOrWhiteSpace($Linker)) { $null } else { $Linker }
    libraryPath    = if ($LibraryPath.Count    -eq 0) { $null } else { $LibraryPath }
    linkerOption   = if ($LinkerOption.Count   -eq 0) { $null } else { $LinkerOption }
    allowUndefined = [bool]$AllowUndefined
    targetTriple   = if ([string]::IsNullOrWhiteSpace($TargetTriple)) { $null } else { $TargetTriple }
    noConfig       = [bool]$NoConfig
    extraArgs      = if ($ExtraArgs.Count      -eq 0) { $null } else { $ExtraArgs }
    skipRsvars     = [bool]$SkipRsvars
    workingDir     = $resolvedWorkingDir
    exitCode       = $buildResult.ExitCode
    success        = ($buildResult.ExitCode -eq 0)
    hints          = $counts.Hints
    warnings       = $counts.Warnings
    errors         = $counts.Errors
    output         = $buildResult.Output
  }

  Write-DccResult -ResultObject $resultObj -OutputFile $OutputFile -Format $Format

  if ($buildResult.ExitCode -ne 0) {
    if ($ShowOutput) {
      Write-Error "DCC compiler failed with exit code $($buildResult.ExitCode)" -ErrorAction Continue
    }
    exit $ExitBuildFailed
  }

  exit $ExitSuccess

} catch {
  Write-Error $_.Exception.Message -ErrorAction Continue
  exit $ExitUnexpectedError
}
