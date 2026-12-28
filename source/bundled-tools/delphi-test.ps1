#requires -Version 5.1
# -----------------------------------------------------------------------------
# delphi-test
#
# Runs a DUnitX test executable, reports the counts from its XML results, and
# publishes them as a README badge and a Markdown report. Can also read a
# results file that already exists.
#
# Part of Continuous-Delphi: Focused on strengthening Delphi's continued success
# https://github.com/continuous-delphi
#
# Project repository:
# https://github.com/continuous-delphi/delphi-test
#
# Also included in the Continuous-Delphi PowerShell CI module:
# https://github.com/continuous-delphi/delphi-powershell-ci
#
# Copyright (c) 2026 Darian Miller
# Licensed under the MIT License.
# https://opensource.org/licenses/MIT
# SPDX-License-Identifier: MIT
# -----------------------------------------------------------------------------

<#
.SYNOPSIS
Runs DUnitX tests, counts the results, and publishes a badge and a report.

.DESCRIPTION
Reads DUnitX XML results from any of its three loggers -- NUnit 2
(<test-results>, the default), NUnit 3 (<test-run>, opt-in) and JUnit
(<testsuites>) -- reports the counts, and fails when any test failed. The format
that was read is reported as `format` in the JSON result.

Two input modes:
  -Execute      run the test executable, then read the results it wrote.
                Results default to dunitx-results.xml beside the executable;
                -ResultsFile overrides that location.
  -ResultsFile  read a results file that already exists, running nothing.

Outputs, all optional and combinable:
  -Badge        write a badge file: .svg (self-contained) or .json
                (Shields.io endpoint format)
  -Readme       update a Shields.io static badge in a Markdown file. The badge
                is found by its image alt text, which must equal -BadgeLabel:
                ![DUnitX](anything)
  -Summary      write a Markdown report at -SummaryLevel compact, summary, or
                detailed
  -OutputFile   write the structured JSON result for delphi-powershell-ci

The outcome is taken from the PARSED results, not from the process exit code. A
test executable that rejects its command line, or crashes before its logger
flushes, can exit 0 having run nothing -- which is byte-identical to a clean
pass if only the exit code is checked. The badge therefore never stays green on
a run that could not be confirmed: a crash, a timeout, a stale or unreadable
results file, a results file whose header does not reconcile with its contents,
or a non-zero exit code with no recorded failure all publish "error"; a missing
results file publishes "no results".

Exit codes:
  0  success (tests passed, or -AllowFailure was given)
  1  unexpected error
  2  invalid arguments
  3  test executable not found
  4  no usable test results
  5  one or more tests failed
  6  no tests were executed
  7  README badge not found, or found more than once

.EXAMPLE
./delphi-test.ps1 -Execute test\Win64\Release\MyApp.Tests.exe -Badge assets/tests-badge.svg

.EXAMPLE
pwsh -File delphi-test.ps1 -Execute MyApp.Tests.exe "-Arguments:--hidebanner --consolemode:Quiet"

Under -File, PowerShell reads a value that starts with '-' as a parameter name.
Join it to -Arguments with a colon, as shown, or pass it through the
DELPHI_TEST_ARGS environment variable.

.EXAMPLE
./delphi-test.ps1 -ResultsFile dunitx-results.xml -Readme README.md

.EXAMPLE
./delphi-test.ps1 -ResultsFile win64.xml -Summary docs/test-summary.md -SummaryLevel detailed

.EXAMPLE
./delphi-test.ps1 -ResultsFile win64.xml -Summary docs/test-summary.md -IncludeTimes

Durations are omitted from the report by default, because they differ between
two identical runs and would make a committed report diff on every CI run.

.EXAMPLE
./delphi-test.ps1 -Version -Format json
#>

[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Main')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '',
  Justification='Write-Host is intentional: standalone CLI tool streams status to the console host.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'OutputLevel',
  Justification='Consumed by Write-Detail/Write-Summary/Write-Section helper functions via script scope.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
  Justification='New-Badge*/New-TestSummaryMarkdown build strings; Update-ReadmeBadge and the file writes are gated by the script-level -WhatIf, which is where the user-facing decision belongs.')]
param(
    [Parameter(ParameterSetName = 'Version', Mandatory)]
    [switch]$Version,

    [Parameter(ParameterSetName = 'Version')]
    [ValidateSet('text', 'json')]
    [string]$Format = 'text',

    # Path to the DUnitX test executable. Omit it to report on an existing
    # -ResultsFile without running anything.
    [Parameter(ParameterSetName = 'Main', Position = 0)]
    [string]$Execute,

    # XML results file. With -Execute this is where DUnitX is told to write it
    # (default: dunitx-results.xml beside the executable, which is DUnitX's own
    # default). Without -Execute it is the existing file to read.
    [Parameter(ParameterSetName = 'Main')]
    [string]$ResultsFile,

    # Raw command line passed to the test executable, exactly as typed -- NOT an
    # array. Under `pwsh -File` an array value whose elements start with '-' is
    # read as parameter names, so this is a single string, matching the
    # DELPHI_COVERAGE_ARGS convention already used by delphi-powershell-ci. Can
    # also be supplied through the DELPHI_TEST_ARGS environment variable.
    [Parameter(ParameterSetName = 'Main')]
    [string]$Arguments = '',

    # Maximum seconds the test executable may run before it is killed.
    [Parameter(ParameterSetName = 'Main')]
    [ValidateRange(1, 2147483)]
    [int]$TimeoutSeconds = 300,

    # Badge output path. The extension selects the format: .svg writes a
    # self-contained badge, .json a Shields.io endpoint document.
    [Parameter(ParameterSetName = 'Main')]
    [string]$Badge,

    # Markdown file holding a Shields.io static badge to repoint. The badge is
    # located by image alt text equal to -BadgeLabel.
    [Parameter(ParameterSetName = 'Main')]
    [string]$Readme,

    [Parameter(ParameterSetName = 'Main')]
    [ValidateNotNullOrEmpty()]
    [string]$BadgeLabel = 'DUnitX',

    # Markdown report output path.
    [Parameter(ParameterSetName = 'Main')]
    [string]$Summary,

    # How much the Markdown report contains:
    #   compact   totals table only
    #   summary   totals table + failed tests
    #   detailed  totals table + failed tests + per-fixture rollup + ignored tests
    [Parameter(ParameterSetName = 'Main')]
    [ValidateSet('compact', 'summary', 'detailed')]
    [string]$SummaryLevel = 'detailed',

    # Heading for the Markdown report. Defaults to the executable or results file name.
    [Parameter(ParameterSetName = 'Main')]
    [string]$SummaryTitle,

    # Include measured durations in the Markdown report. Off by default: a
    # committed report should not diff on every CI run, and a duration near a
    # rounding boundary flips between two renderings of the same result.
    [Parameter(ParameterSetName = 'Main')]
    [switch]$IncludeTimes,

    # Treat ignored tests as failures.
    [Parameter(ParameterSetName = 'Main')]
    [switch]$FailOnIgnored,

    # Exit 0 when tests failed, once the badge and report are published. Only
    # covers RECORDED test failures: a crash, a timeout, or missing results
    # still exits non-zero.
    [Parameter(ParameterSetName = 'Main')]
    [switch]$AllowFailure,

    [Parameter(ParameterSetName = 'Main')]
    [string]$RootPath,

    [Parameter(ParameterSetName = 'Main')]
    [ValidateSet('detailed', 'summary', 'quiet')]
    [string]$OutputLevel = 'detailed',

    [Parameter(ParameterSetName = 'Main')]
    [switch]$Json,

    [Parameter(ParameterSetName = 'Main')]
    [switch]$ShowConfig,

    [Parameter(ParameterSetName = 'Main')]
    [string]$ConfigFile,

    # Structured JSON result file for delphi-powershell-ci to read back.
    [Parameter(ParameterSetName = 'Main')]
    [string]$OutputFile
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Exit code constants
$ExitSuccess            = 0
$ExitUnexpectedError    = 1
$ExitInvalidArguments   = 2
$ExitExecutableNotFound = 3
$ExitNoUsableResults    = 4
$ExitTestsFailed        = 5
$ExitNoTestsExecuted    = 6
$ExitReadmeBadge        = 7

# NOT $script:Version: `Version` is already a [switch] PARAMETER of this
# script, so assigning a version string to it throws
# "Cannot convert value System.String to type SwitchParameter" before the
# body runs -- every invocation fails. The pre-commit incver hook matches
# this name, so keep the two in step.
$script:ToolVersion = '0.1.5'
$script:ToolName    = 'delphi-test'

# DUnitX's own default when no -xml: argument is given (see
# TDUnitXXMLNUnitFileLogger.Create in DUnitX.Loggers.XML.NUnit.pas).
$script:DefaultResultsFileName = 'dunitx-results.xml'

# =============================================================================
# Version info
# =============================================================================

if ($Version) {
    $info = @{
        ok      = $true
        command = 'version'
        tool    = @{
            name    = $script:ToolName
            version = $script:ToolVersion
        }
    }
    if ($Format -eq 'json') {
        Write-Output ($info | ConvertTo-Json -Depth 5 -Compress)
    }
    else {
        Write-Output "$($script:ToolName) $($script:ToolVersion)"
    }
    exit $ExitSuccess
}

# =============================================================================
# Output helpers
# =============================================================================

$script:SuppressOutput = $Json.IsPresent

# Under -Json, stdout carries one machine-readable document and nothing else.
# In a redirected child process the host's warning output lands on the same
# handle as stdout, so a warning would arrive stapled to the front of the JSON.
# Warnings are diagnostics, so they are redirected to stderr rather than dropped.
if ($script:SuppressOutput) { $WarningPreference = 'SilentlyContinue' }

function Write-Diagnostic([string]$Message) {
    <#
    .SYNOPSIS
        Emits a warning where the caller will see it without polluting stdout.
    #>
    if ($script:SuppressOutput) {
        [Console]::Error.WriteLine("WARNING: $Message")
    }
    else {
        Write-Warning $Message
    }
}

function Write-Detail([string]$Message) {
    if ($script:SuppressOutput) { return }
    if ($OutputLevel -eq 'detailed') {
        Write-Host $Message
    }
}

function Write-Summary([string]$Message) {
    if ($script:SuppressOutput) { return }
    if ($OutputLevel -in 'detailed', 'summary') {
        Write-Host $Message
    }
}

function Write-Section([string]$Message) {
    if ($script:SuppressOutput) { return }
    if ($OutputLevel -eq 'detailed') {
        Write-Host ""
        Write-Host $Message -ForegroundColor Cyan
    }
}

function Write-SummarySection([string]$Message) {
    if ($script:SuppressOutput) { return }
    if ($OutputLevel -in 'detailed', 'summary') {
        Write-Host ""
        Write-Host $Message -ForegroundColor Cyan
    }
}

# =============================================================================
# Utility helpers
# =============================================================================

function Format-Duration([double]$Milliseconds) {
    if ($Milliseconds -lt 1000) { return "$([math]::Round($Milliseconds, 0)) ms" }
    return "$([math]::Round($Milliseconds / 1000, 1)) s"
}

function Resolve-ToolRoot([string]$Path) {
    if ([string]::IsNullOrEmpty($Path)) {
        return (Get-Location -PSProvider FileSystem).ProviderPath
    }
    $resolved = Resolve-Path -LiteralPath $Path -ErrorAction SilentlyContinue
    if ($null -eq $resolved) {
        # Thrown rather than exited: the outer catch maps an ArgumentException to
        # exit 2 AND publishes the result document, where exiting here skipped
        # it -- leaving -Json with nothing on stdout for a consumer to read.
        throw [System.ArgumentException]::new("Root path does not exist: $Path")
    }
    return $resolved.ProviderPath
}

function Resolve-FullPath([string]$Path) {
    <#
    .SYNOPSIS
        Resolves a path against the PowerShell location.

    .DESCRIPTION
        The .NET file APIs resolve a relative path against the PROCESS working
        directory, which PowerShell does not keep in step with the session's
        location. Every path that crosses into .NET, or onto the test
        executable's command line, goes through here first so a relative path
        means the same thing to all of them.
    #>
    if ([string]::IsNullOrEmpty($Path)) { return $Path }
    return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
}

function Write-TextFile {
    <#
    .SYNOPSIS
        Writes UTF-8 text without a BOM, only when the content changed.
        Returns $true when the file was written.

    .DESCRIPTION
        Set-Content -Encoding UTF8 emits a BOM on Windows PowerShell 5.1 and
        none on PowerShell 7+, so the encoding is pinned here rather than left
        to the host. Skipping an unchanged write keeps a committed badge or
        report from showing up as a diff on every CI run.
    #>
    param([string]$Path, [string]$Content)

    $encoding = [System.Text.UTF8Encoding]::new($false)
    if ([System.IO.File]::Exists($Path) -and
        [System.IO.File]::ReadAllText($Path, $encoding) -ceq $Content) {
        return $false
    }
    $parentDir = [System.IO.Path]::GetDirectoryName($Path)
    if (-not [string]::IsNullOrEmpty($parentDir)) {
        [void][System.IO.Directory]::CreateDirectory($parentDir)
    }
    [System.IO.File]::WriteAllText($Path, $Content, $encoding)
    return $true
}

function ConvertTo-InvariantNumber([string]$Value) {
    <#
    .SYNOPSIS
        Parses a DUnitX time attribute into seconds.

    .DESCRIPTION
        DUnitX formats durations with Delphi's Format('%.3f'), which uses the
        machine's FormatSettings -- so a run on a locale with a comma decimal
        separator writes time="0,217". Invariant parsing is tried first, then
        the comma form, so the same XML reads the same wherever it is parsed.
    #>
    if ([string]::IsNullOrWhiteSpace($Value)) { return 0.0 }
    $parsed    = 0.0
    $styles    = [System.Globalization.NumberStyles]::Float
    $invariant = [System.Globalization.CultureInfo]::InvariantCulture
    if ([double]::TryParse($Value, $styles, $invariant, [ref]$parsed)) { return $parsed }
    if ([double]::TryParse(($Value -replace ',', '.'), $styles, $invariant, [ref]$parsed)) { return $parsed }
    return 0.0
}

function Get-QualifiedTestName([hashtable]$Test) {
    <#
    .SYNOPSIS
        Fixture-qualified name of a test, using the disambiguated fixture name.
    #>
    $fixture = if ($Test.ContainsKey('FixtureDisplay') -and -not [string]::IsNullOrEmpty($Test.FixtureDisplay)) {
        $Test.FixtureDisplay
    }
    else {
        $Test.Fixture
    }
    if ([string]::IsNullOrEmpty($fixture)) { return $Test.Name }
    return "$fixture.$($Test.Name)"
}

function ConvertTo-MarkdownText([string]$Value) {
    <#
    .SYNOPSIS
        Escapes text that goes into Markdown prose, headings or table cells.

    .DESCRIPTION
        A Delphi generic fixture is named `TListTest<System.Integer>`, and
        GitHub treats `<System.Integer>` as an unknown HTML tag and drops it --
        so the fixture silently loses half its name wherever it is printed.
        Angle brackets and ampersands are escaped; a backslash-escaped pipe is
        left to ConvertTo-MarkdownCell, which knows it is in a table.
    #>
    if ([string]::IsNullOrEmpty($Value)) { return '' }
    return $Value.Replace('&', '&amp;').Replace('<', '&lt;').Replace('>', '&gt;')
}

function ConvertTo-MarkdownCell([string]$Value) {
    if ([string]::IsNullOrEmpty($Value)) { return '' }
    $escaped = ConvertTo-MarkdownText $Value
    return ($escaped -replace '\|', '\|') -replace '[\r\n]+', ' '
}

function Get-CodeFence([string]$Value) {
    <#
    .SYNOPSIS
        Returns a backtick fence longer than any run of backticks in the text.

    .DESCRIPTION
        An assertion message that itself contains ``` closes the report's fence
        early, and everything after it renders as prose. CommonMark allows any
        fence of three or more backticks, so the fence grows to outrun the
        content.
    #>
    $longest = 0
    if (-not [string]::IsNullOrEmpty($Value)) {
        foreach ($run in [regex]::Matches($Value, '`+')) {
            if ($run.Length -gt $longest) { $longest = $run.Length }
        }
    }
    $width = [math]::Max(3, $longest + 1)
    return ('`' * $width)
}

function Format-SecondsValue([double]$Seconds) {
    <#
    .SYNOPSIS
        Formats a duration with a fixed 3 decimal places, invariant culture.

    .DESCRIPTION
        Plain interpolation renders 0.0 as "0" and 0.001 as "0.001", so a
        column of fast fixtures reads as ragged integers and a Duration cell of
        "0 s" looks like missing data rather than "fast". Invariant, because a
        comma decimal separator in a report is noise.
    #>
    return $Seconds.ToString('F3', [System.Globalization.CultureInfo]::InvariantCulture) + ' s'
}

# =============================================================================
# Configuration
# =============================================================================

function Get-ConfigValue([object]$Config, [string]$Key) {
    if ($null -eq $Config) { return $null }
    $props = $Config.PSObject.Properties
    if ($null -eq $props) { return $null }
    $match = $props.Match($Key)
    if ($match.Count -gt 0) {
        return $match[0].Value
    }
    return $null
}

function Assert-BooleanConfigValue {
    <#
    .SYNOPSIS
        Throws unless a config value is absent or a real boolean.

    .DESCRIPTION
        `'yes' -eq $true` is False in PowerShell, so a non-boolean compared with
        -eq silently behaves as false -- switching a setting OFF on a run whose
        author believes it is on. Every boolean config key goes through here so
        the documented "a non-boolean exits 2" holds everywhere, not just for
        the keys that happen to back a switch parameter.
    #>
    param([string]$Key, [object]$Value)

    if ($null -eq $Value) { return }
    if ($Value -isnot [bool]) {
        throw [System.ArgumentException]::new("Config $Key must be true or false, not '$Value'.")
    }
}

function Read-ConfigFile([string]$Path) {
    <#
    .SYNOPSIS
        Reads one config layer. Absent returns $null; present but unparseable throws.

    .DESCRIPTION
        A malformed config file used to warn and return $null, which meant every
        setting in it silently vanished -- including a `failOnIgnored` gate, so
        one misplaced comma could turn a red run green. A file that exists is
        meant to be honoured, so failing to read it is an error, not a warning.
    #>
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        return ($raw | ConvertFrom-Json)
    }
    catch {
        throw "Config file exists but could not be parsed: $Path -- $($_.Exception.Message)"
    }
}

function Merge-ToolConfig([object]$Base, [object]$Layer) {
    if ($null -eq $Layer) { return $Base }
    if ($null -eq $Base)  { return $Layer }

    # Deep-copy base properties into a fresh object
    $merged = [PSCustomObject]@{}
    foreach ($p in $Base.PSObject.Properties) {
        $merged | Add-Member -MemberType NoteProperty -Name $p.Name -Value $p.Value
    }

    foreach ($prop in $Layer.PSObject.Properties) {
        $key   = $prop.Name
        $value = $prop.Value

        if ($value -is [System.Array]) {
            # Arrays: append + deduplicate
            $existing = Get-ConfigValue $merged $key
            if ($null -ne $existing -and $existing -is [System.Array]) {
                $combined = [System.Collections.Generic.List[string]]::new()
                $seen     = [System.Collections.Generic.HashSet[string]]::new(
                    [StringComparer]::OrdinalIgnoreCase)
                foreach ($item in $existing) {
                    if ($seen.Add($item)) { $combined.Add($item) }
                }
                foreach ($item in $value) {
                    if ($seen.Add($item)) { $combined.Add($item) }
                }
                $merged | Add-Member -MemberType NoteProperty -Name $key -Value $combined.ToArray() -Force
            }
            else {
                $merged | Add-Member -MemberType NoteProperty -Name $key -Value $value -Force
            }
        }
        else {
            # Scalars: last writer wins
            $merged | Add-Member -MemberType NoteProperty -Name $key -Value $value -Force
        }
    }

    return $merged
}

function Resolve-EffectiveConfig([string]$Root, [string]$ExplicitConfigFile) {
    # Start with empty config
    $config = [PSCustomObject]@{}

    # Layer 1: $HOME/delphi-test.json
    $homeDir = if ($env:DELPHI_TEST_HOME_OVERRIDE) {
        $env:DELPHI_TEST_HOME_OVERRIDE
    } else {
        $HOME
    }
    $homeConfig = Read-ConfigFile (Join-Path $homeDir 'delphi-test.json')
    $config = Merge-ToolConfig $config $homeConfig

    # Layer 2: upward traversal (if searchParentFolders enabled).
    # The nearest layer that states a preference wins, so a project opting OUT
    # is not overruled by the user's home config opting in. Read in increasing
    # distance from the project: local, project, then home.
    $projectConfig = Read-ConfigFile (Join-Path $Root 'delphi-test.json')
    $localConfig   = Read-ConfigFile (Join-Path $Root 'delphi-test.local.json')
    $searchParents = Get-ConfigValue $localConfig 'searchParentFolders'
    if ($null -eq $searchParents) {
        $searchParents = Get-ConfigValue $projectConfig 'searchParentFolders'
    }
    if ($null -eq $searchParents) {
        $searchParents = Get-ConfigValue $config 'searchParentFolders'
    }
    # Validated here, not in the boolean loop further down: this key is read
    # during config RESOLUTION, before that loop exists. Comparing it with
    # `-eq $true` meant a non-boolean quietly disabled traversal and dropped
    # every setting the ancestors would have contributed -- including a gate the
    # author believes is active. MEASURED: "yes" gave exit 0 where true gave 5.
    Assert-BooleanConfigValue -Key 'searchParentFolders' -Value $searchParents

    if ($searchParents -eq $true) {
        $parentConfigs = [System.Collections.Generic.List[object]]::new()
        $current = [System.IO.Directory]::GetParent($Root)
        while ($null -ne $current) {
            $parentFile = Join-Path $current.FullName 'delphi-test.json'
            $parentCfg  = Read-ConfigFile $parentFile
            if ($null -ne $parentCfg) {
                $parentConfigs.Add($parentCfg)
                # The stop flag gets the same treatment. Validating only the
                # nearest value would leave the setting half-checked: a typo in
                # an ANCESTOR would silently fail to stop the walk.
                $stop = Get-ConfigValue $parentCfg 'searchParentFolders'
                Assert-BooleanConfigValue -Key "searchParentFolders in $parentFile" -Value $stop
                if ($stop -eq $false) { break }
            }
            $current = $current.Parent
        }
        # Apply from outermost to innermost (innermost wins)
        $parentConfigs.Reverse()
        foreach ($pc in $parentConfigs) {
            $config = Merge-ToolConfig $config $pc
        }
    }

    # Layer 3: project-level config
    $config = Merge-ToolConfig $config $projectConfig

    # Layer 4: local override config
    $config = Merge-ToolConfig $config $localConfig

    # Layer 5: explicit -ConfigFile
    if (-not [string]::IsNullOrEmpty($ExplicitConfigFile)) {
        $explicitCfg = Read-ConfigFile $ExplicitConfigFile
        if ($null -eq $explicitCfg) {
            throw "Config file not found: $ExplicitConfigFile"
        }
        $config = Merge-ToolConfig $config $explicitCfg
    }

    return $config
}

function Resolve-ConfiguredPath([string]$Value, [string]$Root) {
    <#
    .SYNOPSIS
        Resolves a path that came from a config file, against the config's root.

    .DESCRIPTION
        A path on the COMMAND LINE is relative to where the user is standing, so
        it resolves against the current directory. A path in a CONFIG FILE is
        relative to the project that config describes, so it resolves against
        -RootPath. Treating the two the same made `-RootPath other/project` find
        the config and then look for its `execute` under the caller's directory,
        which fails as "executable not found".
    #>
    if ([string]::IsNullOrWhiteSpace($Value)) { return $Value }
    if ([System.IO.Path]::IsPathRooted($Value)) { return Resolve-FullPath $Value }
    return Resolve-FullPath (Join-Path $Root $Value)
}

# =============================================================================
# Test executable invocation
# =============================================================================

function Get-XmlArgumentPath([string]$ArgumentLine) {
    <#
    .SYNOPSIS
        Returns the path from an -xml:/-xmlfile: argument, or $null.

    .DESCRIPTION
        An existing pipeline may already pass DUnitX's own -xml: argument
        through -Arguments. Appending a second one would be ambiguous, so that
        argument wins and the results path is taken from it instead.
    #>
    if ([string]::IsNullOrWhiteSpace($ArgumentLine)) { return $null }
    # Three shapes are all in the wild, and a path containing a space forces one
    # of the quoted ones. They need separate alternatives: a bare-token match
    # stops at the first space, so "-xml:the path" would yield "the" and a
    # second -xml: would be appended beside it.
    #   "-xml:the path"   whole argument quoted
    #   -xml:"the path"   value quoted
    #   -xml:plain        unquoted
    $flag = '-{1,2}(?:xml|xmlfile)[:=]'
    $pattern = '(?:^|\s)(?:"' + $flag + '(?<whole>[^"]*)"|' + $flag + '"(?<quoted>[^"]*)"|' + $flag + '(?<bare>[^"\s]+))'
    if ($ArgumentLine -match $pattern) {
        foreach ($group in 'whole', 'quoted', 'bare') {
            if ($Matches.ContainsKey($group)) { return $Matches[$group] }
        }
    }
    return $null
}

function Invoke-TestExecutable {
    <#
    .SYNOPSIS
        Runs the test executable. Returns ExitCode, TimedOut, StdErr, ElapsedSeconds.

    .DESCRIPTION
        Standard input is redirected and immediately closed. A DUnitX project
        built WITHOUT the CI define runs
        `System.Write('Done.. press <Enter> key to quit.'); System.Readln;`
        under -exit:Pause, which otherwise blocks until the timeout expires. An
        empty stdin lets that Readln return at once.

        Standard output is captured only when the caller needs stdout clean
        (JSON mode); otherwise the test console streams live, which is what you
        want to watch during a long run.
    #>
    param(
        [string]$Path,
        [string]$ArgumentLine,
        [int]$Timeout,
        [switch]$Capture
    )

    $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName         = $Path
    $startInfo.Arguments        = $ArgumentLine
    $startInfo.UseShellExecute  = $false
    $startInfo.WorkingDirectory = (Get-Location -PSProvider FileSystem).ProviderPath
    $startInfo.RedirectStandardInput = $true
    if ($Capture) {
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError  = $true
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    $process   = [System.Diagnostics.Process]::Start($startInfo)
    try {
        $process.StandardInput.Close()

        # Read both streams asynchronously when capturing: a child that fills
        # one pipe's buffer while the parent blocks on the other deadlocks until
        # the timeout, and a verbose DUnitX console run produces plenty.
        $stdoutTask = $null
        $stderrTask = $null
        if ($Capture) {
            $stdoutTask = $process.StandardOutput.ReadToEndAsync()
            $stderrTask = $process.StandardError.ReadToEndAsync()
        }

        if (-not $process.WaitForExit($Timeout * 1000)) {
            # The process can exit between the timeout and Kill; that is benign.
            try { $process.Kill() } catch { Write-Verbose "Could not kill the timed-out process: $($_.Exception.Message)" }
            [void]$process.WaitForExit(5000)
            $stopwatch.Stop()
            return @{ ExitCode = -1; TimedOut = $true; StdOut = ''; StdErr = ''; ElapsedSeconds = $stopwatch.Elapsed.TotalSeconds }
        }

        $stdout = if ($null -ne $stdoutTask) { $stdoutTask.GetAwaiter().GetResult() } else { '' }
        $stderr = if ($null -ne $stderrTask) { $stderrTask.GetAwaiter().GetResult() } else { '' }
        $stopwatch.Stop()

        return @{
            ExitCode       = $process.ExitCode
            TimedOut       = $false
            StdOut         = $stdout
            StdErr         = $stderr
            ElapsedSeconds = $stopwatch.Elapsed.TotalSeconds
        }
    }
    finally {
        $process.Dispose()
    }
}

function Get-FileStamp([string]$Path) {
    <#
    .SYNOPSIS
        Returns the last write time of a file, or $null when it does not exist.
        Compared before and after a run to detect a stale results file.
    #>
    if (-not [System.IO.File]::Exists($Path)) { return $null }
    return [System.IO.File]::GetLastWriteTimeUtc($Path)
}

# =============================================================================
# Results parsing
# =============================================================================

function Get-IntAttribute {
    param([System.Xml.XmlElement]$Element, [string]$Name)
    $value = 0
    [void][int]::TryParse($Element.GetAttribute($Name), [ref]$value)
    return $value
}

function Get-FixtureName {
    <#
    .SYNOPSIS
        Returns the fixture a <test-case> belongs to, short name and qualified.

    .DESCRIPTION
        DUnitX writes the bare test name on the <test-case> and keeps the class
        name on the enclosing <test-suite type="Fixture">, so the association
        has to be rebuilt by walking up. The joined Namespace suites are the
        fallback for a test that is not inside a fixture suite.

        Both forms are returned because they serve different jobs: the class
        name alone reads better in a report, but two fixtures with the SAME
        class name in different units would then merge into one row. Grouping
        uses Key (namespace-qualified) and display uses Name, with the caller
        falling back to Key when a short name is not unique.

    .OUTPUTS
        Hashtable with Name (short) and Key (qualified).
    #>
    param([System.Xml.XmlNode]$TestCase)

    $namespaceParts = [System.Collections.Generic.List[string]]::new()
    $fixture = ''
    $node = $TestCase.ParentNode
    while ($null -ne $node -and $node.NodeType -eq [System.Xml.XmlNodeType]::Element) {
        # LocalName, not Name -- a `name` attribute shadows .Name on an adapted
        # XML node, and every <test-suite> here has one.
        if ($node.LocalName -eq 'test-suite') {
            $type = $node.GetAttribute('type')
            $name = $node.GetAttribute('name')
            # 'Fixture' is NUnit 2's spelling, 'TestFixture' is NUnit 3's.
            if ($type -in 'Fixture', 'TestFixture' -and $fixture -eq '') { $fixture = $name }
            elseif ($type -eq 'Namespace' -and -not [string]::IsNullOrEmpty($name)) {
                $namespaceParts.Insert(0, $name)
            }
        }
        $node = $node.ParentNode
    }

    if ($fixture -ne '') {
        $key = if ($namespaceParts.Count -gt 0) { ($namespaceParts -join '.') + '.' + $fixture } else { $fixture }
        return @{ Name = $fixture; Key = $key }
    }
    if ($namespaceParts.Count -gt 0) {
        $joined = $namespaceParts -join '.'
        return @{ Name = $joined; Key = $joined }
    }
    return @{ Name = ''; Key = '' }
}

function Get-SuiteKey {
    <#
    .SYNOPSIS
        Returns the namespace-qualified key for a <test-suite type="Fixture">.

    .DESCRIPTION
        Must agree with the Key that Get-FixtureName builds for the test cases
        inside this suite, or the recorded suite time will not be found and the
        fixture will fall back to summing its test cases.
    #>
    param([System.Xml.XmlNode]$Suite)

    $namespaceParts = [System.Collections.Generic.List[string]]::new()
    $node = $Suite.ParentNode
    while ($null -ne $node -and $node.NodeType -eq [System.Xml.XmlNodeType]::Element) {
        if ($node.LocalName -eq 'test-suite' -and $node.GetAttribute('type') -eq 'Namespace') {
            $name = $node.GetAttribute('name')
            if (-not [string]::IsNullOrEmpty($name)) { $namespaceParts.Insert(0, $name) }
        }
        $node = $node.ParentNode
    }
    $own = $Suite.GetAttribute('name')
    if ($namespaceParts.Count -gt 0) { return ($namespaceParts -join '.') + '.' + $own }
    return $own
}

function Get-SecondsSum {
    <#
    .SYNOPSIS
        Sums the Seconds entry of a list of hashtables.

    .DESCRIPTION
        NOT `Measure-Object -Property Seconds`. Hashtable input for that
        parameter only works from PowerShell 6 -- MEASURED on Windows
        PowerShell 5.1 it raises "the value of argument Property is not valid",
        which the caller turned into "could not read the results file". The
        script declares #requires -Version 5.1 and the README shows a
        powershell.exe example, so the tool was entirely non-functional there
        for every NUnit 2 file.
    #>
    param([object]$Items)

    $sum = 0.0
    foreach ($item in $Items) { $sum += [double]$item.Seconds }
    return $sum
}

function Measure-ResultCount {
    <#
    .SYNOPSIS
        Counts a list of test hashtables by result bucket.

    .DESCRIPTION
        One pass instead of four `Where-Object` sweeps, and no pipeline
        property access -- see Get-SecondsSum for why that matters on 5.1.
        Anything DUnitX did not map to one of the three known strings counts as
        an error rather than being dropped: an unrecognised result must not be
        able to turn a red run green.
    #>
    param([object]$Items)

    $counts = @{ Total = 0; Passed = 0; Failed = 0; Ignored = 0; Errors = 0 }
    foreach ($item in $Items) {
        $counts.Total++
        switch ($item.Result) {
            'Success' { $counts.Passed++ }
            'Failure' { $counts.Failed++ }
            'Ignored' { $counts.Ignored++ }
            default   { $counts.Errors++ }
        }
    }
    return $counts
}

function Get-NodeText {
    param(
        [System.Xml.XmlNode]$Node,
        [string]$XPath
    )
    if ($null -eq $Node) { return '' }
    $found = $Node.SelectSingleNode($XPath)
    if ($null -eq $found) { return '' }
    return $found.InnerText.Trim()
}

function Read-DUnitXResultFile {
    <#
    .SYNOPSIS
        Parses a DUnitX XML results file into counts, timings, and per-test detail.

    .DESCRIPTION
        Supports all three root elements DUnitX emits: NUnit 2 (test-results,
        the default), NUnit 3 (test-run, opt-in since DUnitX 0b19b50 on
        2026-12-11) and JUnit (testsuites). Anything neither passed nor ignored
        counts as a failure or an error, which is how DUnitX itself computes
        AllPassed: errors, memory leaks and warnings are all failures.

        Counts are derived from the test-case nodes themselves rather than read
        off the header, because a truncated or partially written file keeps a
        plausible-looking header. The header is then used as a CROSS-CHECK, and
        the two must reconcile exactly; the caller fails the run when they do
        not, rather than averaging over the disagreement. The reconciliation
        differs by format -- NUnit 2 reports a total that EXCLUDES ignored tests
        (TestCount - IgnoredCount) while NUnit 3 and JUnit include them.

        The document is loaded with DTD processing prohibited and no resolver:
        these files come out of a build, and an external entity reference in one
        must not reach the filesystem or the network.

    .OUTPUTS
        Hashtable with the counts, timing, per-fixture rollup, and test list.
    #>
    param([string]$Path)

    $settings = [System.Xml.XmlReaderSettings]::new()
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver   = $null
    $document = [System.Xml.XmlDocument]::new()
    $document.XmlResolver = $null
    $reader = [System.Xml.XmlReader]::Create($Path, $settings)
    try { $document.Load($reader) } finally { $reader.Dispose() }

    # LocalName, not Name: PowerShell's XML adapter surfaces attributes as
    # properties, so a `name` attribute SHADOWS the element's own .Name. Every
    # element in these documents has one, which makes .Name return the test or
    # suite name and never the tag name.
    $root = $document.DocumentElement
    if ($null -eq $root) {
        throw "Not a DUnitX results file (the document has no root element): $Path"
    }

    $tests          = [System.Collections.Generic.List[hashtable]]::new()
    $fixtureSeconds = @{}

    switch ($root.LocalName) {

        'test-results' {
            $resultFormat = 'NUnit2'

            foreach ($node in $root.SelectNodes('//test-case')) {
                $testResult  = $node.GetAttribute('result')
                $failureNode = $node.SelectSingleNode('failure')

                $message   = ''
                $traceText = ''
                if ($null -ne $failureNode) {
                    $message   = Get-NodeText -Node $failureNode -XPath 'message'
                    $traceText = Get-NodeText -Node $failureNode -XPath 'stack-trace'
                }
                elseif ($testResult -eq 'Ignored') {
                    $message = Get-NodeText -Node $node -XPath 'reason/message'
                }

                $fixtureRef = Get-FixtureName -TestCase $node
                $tests.Add(@{
                    Fixture    = $fixtureRef.Name
                    FixtureKey = $fixtureRef.Key
                    Name       = $node.GetAttribute('name')
                    Result     = $testResult
                    Seconds    = ConvertTo-InvariantNumber $node.GetAttribute('time')
                    Message    = $message
                    StackTrace = $traceText
                })
            }

            # Fixture timings come from the <test-suite type="Fixture"> nodes
            # rather than from summing their test cases. Per-test times are
            # formatted to 3 decimal places, so a suite of fast tests reads as a
            # column of 0.000 and sums to almost nothing -- MEASURED on a real
            # 293-test run, the test-case sum came to 0.013s against the 0.211s
            # the fixture nodes recorded.
            foreach ($suite in $root.SelectNodes("//test-suite[@type='Fixture']")) {
                $suiteKey     = (Get-SuiteKey -Suite $suite)
                $suiteSeconds = ConvertTo-InvariantNumber $suite.GetAttribute('time')
                if ($fixtureSeconds.ContainsKey($suiteKey)) { $fixtureSeconds[$suiteKey] += $suiteSeconds }
                else { $fixtureSeconds[$suiteKey] = $suiteSeconds }
            }

            $headerTotal   = Get-IntAttribute $root 'total'
            $headerIgnored = Get-IntAttribute $root 'ignored'
            # NUnit 2 total EXCLUDES the ignored tests, so the node count has to
            # be checked against total + ignored.
            $expectedNodes = $headerTotal + $headerIgnored
            # NOT the assembly-level <test-suite> time: that attribute holds a
            # TIME OF DAY, not a duration (FormatDateTime('hh:nn:ss')).
            $headerSeconds = $null
        }

        'test-run' {
            # NUnit 3, opt-in via TDUnitXNUnitFormat.NUnit3. Different result
            # vocabulary from NUnit 2 (Passed/Failed/Warning/Skipped rather than
            # Success/Failure/Error/Ignored), `duration` rather than `time`, and
            # a `Warning` type with no NUnit 2 equivalent -- DUnitX's own
            # NUnit3SuiteResult treats warnings as not-passed, so they count as
            # errors here.
            $resultFormat = 'NUnit3'

            foreach ($node in $root.SelectNodes('//test-case')) {
                $nativeResult = $node.GetAttribute('result')
                # DUnitX distinguishes a failure from an error by a LABEL, not
                # by the result: TTestResultType.Error emits
                # result="Failed" label="Error", while a plain assertion failure
                # emits result="Failed" with no label. Reading only the result
                # buckets every error as a failure, so the same run reports a
                # different failed/errors split per logger.
                $testResult = switch ($nativeResult) {
                    'Passed'  { 'Success' }
                    'Skipped' { 'Ignored' }
                    'Warning' { 'Error' }
                    'Failed'  { if ($node.GetAttribute('label') -eq 'Error') { 'Error' } else { 'Failure' } }
                    default   { 'Error' }
                }

                $message   = ''
                $traceText = ''
                $failureNode = $node.SelectSingleNode('failure')
                if ($null -ne $failureNode) {
                    $message   = Get-NodeText -Node $failureNode -XPath 'message'
                    $traceText = Get-NodeText -Node $failureNode -XPath 'stack-trace'
                }
                elseif ($testResult -eq 'Ignored') {
                    $message = Get-NodeText -Node $node -XPath 'reason/message'
                }

                # The short name comes from the enclosing fixture SUITE, never
                # from splitting `classname` on its last dot: a Delphi generic
                # carries dots inside its type arguments, so
                # MyUnit.TListTest<System.Integer> truncated to "Integer>".
                # `classname` is still the grouping key, because it is the
                # qualified form.
                $fixtureRef = Get-FixtureName -TestCase $node
                $className  = $node.GetAttribute('classname')
                if (-not [string]::IsNullOrEmpty($className)) {
                    $shortName = if (-not [string]::IsNullOrEmpty($fixtureRef.Name)) { $fixtureRef.Name } else { $className }
                    $fixtureRef = @{ Name = $shortName; Key = $className }
                }

                $tests.Add(@{
                    Fixture    = $fixtureRef.Name
                    FixtureKey = $fixtureRef.Key
                    Name       = $node.GetAttribute('name')
                    Result     = $testResult
                    Seconds    = ConvertTo-InvariantNumber $node.GetAttribute('duration')
                    Message    = $message
                    StackTrace = $traceText
                })
            }

            foreach ($suite in $root.SelectNodes("//test-suite[@type='TestFixture' or @type='Fixture']")) {
                $suiteKey = $suite.GetAttribute('classname')
                if ([string]::IsNullOrEmpty($suiteKey)) { $suiteKey = $suite.GetAttribute('fullname') }
                if ([string]::IsNullOrEmpty($suiteKey)) { $suiteKey = $suite.GetAttribute('name') }
                $suiteSeconds = ConvertTo-InvariantNumber $suite.GetAttribute('duration')
                if ($fixtureSeconds.ContainsKey($suiteKey)) { $fixtureSeconds[$suiteKey] += $suiteSeconds }
                else { $fixtureSeconds[$suiteKey] = $suiteSeconds }
            }

            # NUnit 3 counts everything in `total`, including skipped.
            $headerTotal   = Get-IntAttribute $root 'total'
            $headerIgnored = Get-IntAttribute $root 'skipped'
            $expectedNodes = $headerTotal
            $headerSeconds = ConvertTo-InvariantNumber $root.GetAttribute('duration')
        }

        'testsuites' {
            $resultFormat = 'JUnit'

            foreach ($node in $root.SelectNodes('//testcase')) {
                $failureNode = $node.SelectSingleNode('failure')
                $errorNode   = $node.SelectSingleNode('error')
                $skippedNode = $node.SelectSingleNode('skipped')

                $testResult = 'Success'
                $message    = ''
                $traceText  = ''
                if ($null -ne $failureNode) {
                    $testResult = 'Failure'
                    # The message is on the attribute and repeated in the CDATA.
                    $message = $failureNode.GetAttribute('message')
                    if ([string]::IsNullOrWhiteSpace($message)) { $message = $failureNode.InnerText.Trim() }
                }
                elseif ($null -ne $errorNode) {
                    $testResult = 'Error'
                    # For an error DUnitX puts the message on the attribute and
                    # the STACK TRACE in the CDATA, unlike <failure>.
                    $message   = $errorNode.GetAttribute('message')
                    $traceText = $errorNode.InnerText.Trim()
                }
                elseif ($null -ne $skippedNode) {
                    # <skipped/> is empty: JUnit carries no reason text.
                    $testResult = 'Ignored'
                }

                # The key is namespace-qualified so two fixtures sharing a
                # class name in different units do not merge into one row. A
                # JUnit <testsuite> is named for the namespace (DUnitX writes
                # FullName minus the fixture name there), which is the only
                # place that information appears.
                $className = $node.GetAttribute('classname')
                $suiteName = ''
                $parent = $node.ParentNode
                while ($null -ne $parent -and $parent.NodeType -eq [System.Xml.XmlNodeType]::Element) {
                    if ($parent.LocalName -eq 'testsuite') { $suiteName = $parent.GetAttribute('name'); break }
                    $parent = $parent.ParentNode
                }
                $fixtureKey = if ([string]::IsNullOrEmpty($suiteName)) { $className } else { "$suiteName.$className" }
                $tests.Add(@{
                    Fixture    = $className
                    FixtureKey = $fixtureKey
                    Name       = $node.GetAttribute('name')
                    Result     = $testResult
                    Seconds    = ConvertTo-InvariantNumber $node.GetAttribute('time')
                    Message    = $message
                    StackTrace = $traceText
                })
            }

            # A JUnit <testsuite> is named for the NAMESPACE (FullName minus the
            # fixture name) while <testcase classname> holds the class, so the
            # suite nodes cannot be matched to the groups below. Per-fixture
            # time therefore falls back to summing test cases; the run total
            # comes from the root, which unlike NUnit 2 is a real duration.
            $headerTotal   = Get-IntAttribute $root 'tests'
            $headerIgnored = Get-IntAttribute $root 'disabled'
            # JUnit reports TestCount directly, which INCLUDES ignored tests.
            $expectedNodes = $headerTotal
            $headerSeconds = ConvertTo-InvariantNumber $root.GetAttribute('time')
        }

        default {
            throw "Not a DUnitX results file: unexpected root element <$($root.LocalName)>. Expected <test-results> (NUnit 2), <test-run> (NUnit 3) or <testsuites> (JUnit)."
        }
    }

    $overall = Measure-ResultCount -Items $tests
    $passed  = $overall.Passed
    $failed  = $overall.Failed
    $ignored = $overall.Ignored
    $errors  = $overall.Errors

    # Group on the qualified key so two fixtures with the same class name in
    # different units stay separate, then display the short name -- unless the
    # short name is itself ambiguous, in which case the key is shown instead.
    $grouped   = @{}
    $groupOrder = [System.Collections.Generic.List[string]]::new()
    $shortNameUses = @{}
    foreach ($test in $tests) {
        $key = [string]$test.FixtureKey
        if (-not $grouped.ContainsKey($key)) {
            $grouped[$key] = [System.Collections.Generic.List[hashtable]]::new()
            $groupOrder.Add($key)
            $short = [string]$test.Fixture
            if ($shortNameUses.ContainsKey($short)) { $shortNameUses[$short]++ } else { $shortNameUses[$short] = 1 }
        }
        $grouped[$key].Add($test)
    }

    $fixtures = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($key in ($groupOrder | Sort-Object)) {
        $items = $grouped[$key]
        # A test outside any fixture suite, or a JUnit run, has no matching
        # recorded suite time, so its group falls back to its test-case sum.
        $groupSeconds = if ($fixtureSeconds.ContainsKey($key)) {
            $fixtureSeconds[$key]
        }
        else {
            Get-SecondsSum -Items $items
        }
        $short = [string]$items[0].Fixture
        $displayName = if ($shortNameUses[$short] -gt 1) { $key } else { $short }
        $groupCounts = Measure-ResultCount -Items $items
        # Stamp the resolved display name onto the tests themselves, so the
        # failure headings, the console summary and the JSON failures[] use the
        # same disambiguated name the table does. Qualifying only the table told
        # the reader two fixtures existed without saying which one failed.
        foreach ($item in $items) { $item.FixtureDisplay = $displayName }
        $fixtures.Add(@{
            Name    = $displayName
            Key     = $key
            Total   = $groupCounts.Total
            Passed  = $groupCounts.Passed
            Failed  = $groupCounts.Failed
            Errors  = $groupCounts.Errors
            Ignored = $groupCounts.Ignored
            Seconds = [math]::Round($groupSeconds, 3)
        })
    }

    $durationSeconds = 0.0
    if ($null -ne $headerSeconds) {
        $durationSeconds = [math]::Round($headerSeconds, 3)
    }
    elseif ($fixtures.Count -gt 0) {
        $durationSeconds = [math]::Round((Get-SecondsSum -Items $fixtures), 3)
    }

    return @{
        Format          = $resultFormat
        SuiteName       = $root.GetAttribute('name')
        Total           = $tests.Count
        Passed          = $passed
        Failed          = $failed
        Errors          = $errors
        Ignored         = $ignored
        Executed        = $tests.Count - $ignored
        DurationSeconds = $durationSeconds
        Tests           = $tests
        Fixtures        = $fixtures
        HeaderTotal     = $headerTotal
        HeaderIgnored   = $headerIgnored
        ExpectedNodes   = $expectedNodes
        HeaderMismatch  = ($tests.Count -ne $expectedNodes)
    }
}

# =============================================================================
# Badge generation
# =============================================================================

function Get-BadgeMessage {
    <#
    .SYNOPSIS
        Builds the right-hand badge text for a status and its counts.
    #>
    param(
        [string]$Status,
        [hashtable]$Counts,
        [bool]$TreatIgnoredAsFailure
    )

    switch ($Status) {
        'error'     { return 'error' }
        'noresults' { return 'no results' }
    }
    $parts = @()
    if ($Counts.Failed -gt 0)  { $parts += "$($Counts.Failed) failed" }
    if ($Counts.Errors -gt 0)  { $parts += "$($Counts.Errors) errored" }
    if ($Counts.Passed -gt 0)  { $parts += "$($Counts.Passed) passed" }
    if ($Counts.Ignored -gt 0) {
        # Under -FailOnIgnored a skipped test IS the failure, so it must not be
        # reported in the same neutral breath as the passes -- a red badge
        # reading "6 passed, 1 ignored" explains nothing.
        $parts += if ($TreatIgnoredAsFailure) { "$($Counts.Ignored) ignored (failed)" } else { "$($Counts.Ignored) ignored" }
    }
    if ($parts.Count -eq 0) { return 'no tests' }
    return $parts -join ', '
}

function Get-BadgeColor {
    param([string]$Status, [hashtable]$Counts)

    switch ($Status) {
        'passing' {
            # Green means "nothing to look at". A skipped test is something to
            # look at, so it is called out rather than hidden behind green.
            if ($Counts.Ignored -gt 0) { return @{ Name = 'yellow'; Hex = '#dfb317' } }
            return @{ Name = 'brightgreen'; Hex = '#4c1' }
        }
        'failing' { return @{ Name = 'red';       Hex = '#e05d44' } }
        'error'   { return @{ Name = 'red';       Hex = '#e05d44' } }
        default   { return @{ Name = 'lightgrey'; Hex = '#9f9f9f' } }
    }
}

function Get-TextWidth {
    <#
    .SYNOPSIS
        Approximates the width in pixels of 11px Verdana text. The SVG also sets
        textLength, so the text always fits the box this sizes.
    #>
    param([string]$Text)

    $width = 0.0
    foreach ($char in $Text.ToCharArray()) {
        if     ("ijl|!'".IndexOf($char) -ge 0)            { $width += 3.2 }
        elseif (" ,.:;frtI()[]-/".IndexOf($char) -ge 0)   { $width += 4.4 }
        elseif ('mwMW%@'.IndexOf($char) -ge 0)            { $width += 10.2 }
        elseif ([char]::IsUpper($char))                   { $width += 7.9 }
        elseif ([int]$char -gt 0x2E7F)                    { $width += 11.0 }
        else                                              { $width += 6.5 }
    }
    return [int][math]::Ceiling($width)
}

function New-BadgeSvg {
    <#
    .SYNOPSIS
        Returns a self-contained SVG badge, matching the delphi-coverage style.
    #>
    param([string]$BadgeLabel, [string]$Message, [string]$Color)

    $labelText    = Get-TextWidth $BadgeLabel
    $messageText  = Get-TextWidth $Message
    $labelWidth   = $labelText + 10
    $messageWidth = $messageText + 10
    $totalWidth   = $labelWidth + $messageWidth
    $invariant    = [System.Globalization.CultureInfo]::InvariantCulture
    $labelX       = ($labelWidth / 2).ToString($invariant)
    $messageX     = ($labelWidth + $messageWidth / 2).ToString($invariant)
    $safeLabel    = [System.Security.SecurityElement]::Escape($BadgeLabel)
    $safeMessage  = [System.Security.SecurityElement]::Escape($Message)

    $svg = @"
<svg xmlns="http://www.w3.org/2000/svg" width="$totalWidth" height="20" role="img" aria-label="${safeLabel}: $safeMessage">
  <title>${safeLabel}: $safeMessage</title>
  <linearGradient id="b" x2="0" y2="100%">
    <stop offset="0" stop-color="#bbb" stop-opacity=".1"/>
    <stop offset="1" stop-opacity=".1"/>
  </linearGradient>
  <clipPath id="a">
    <rect width="$totalWidth" height="20" rx="3" fill="#fff"/>
  </clipPath>
  <g clip-path="url(#a)">
    <rect width="$labelWidth" height="20" fill="#555"/>
    <rect x="$labelWidth" width="$messageWidth" height="20" fill="$Color"/>
    <rect width="$totalWidth" height="20" fill="url(#b)"/>
  </g>
  <g fill="#fff" text-anchor="middle" font-family="DejaVu Sans,Verdana,Geneva,sans-serif" font-size="11">
    <text x="$labelX" y="15" fill="#010101" fill-opacity=".3" textLength="$labelText">$safeLabel</text>
    <text x="$labelX" y="14" textLength="$labelText">$safeLabel</text>
    <text x="$messageX" y="15" fill="#010101" fill-opacity=".3" textLength="$messageText">$safeMessage</text>
    <text x="$messageX" y="14" textLength="$messageText">$safeMessage</text>
  </g>
</svg>
"@
    # The here-string carries this script's own line endings; badges use LF.
    return ($svg -replace "`r`n", "`n") + "`n"
}

function New-BadgeJson {
    <#
    .SYNOPSIS
        Returns a badge in Shields.io endpoint format.
    #>
    param([string]$BadgeLabel, [string]$Message, [string]$ColorName)

    $endpoint = [ordered]@{
        schemaVersion = 1
        label         = $BadgeLabel
        message       = $Message
        color         = $ColorName
    }
    return ($endpoint | ConvertTo-Json -Compress) + "`n"
}

function New-BadgeUrl {
    <#
    .SYNOPSIS
        Returns a Shields.io static badge URL.
    #>
    param([string]$BadgeLabel, [string]$Message, [string]$ColorName)

    $segments = foreach ($text in @($BadgeLabel, $Message)) {
        # Shields.io uses - and _ as separators, so literal ones are doubled.
        $escaped = [uri]::EscapeDataString($text.Replace('-', '--').Replace('_', '__'))
        # Windows PowerShell can leave parentheses, which would end a Markdown link.
        $escaped.Replace('(', '%28').Replace(')', '%29')
    }
    return "https://img.shields.io/badge/$($segments[0])-$($segments[1])-$ColorName"
}

function Update-ReadmeBadge {
    <#
    .SYNOPSIS
        Points the one image whose alt text is the label at a new URL. Returns
        'updated', 'unchanged', or an error message.

    .DESCRIPTION
        Only the URL is replaced, so an enclosing link, an image title, the BOM,
        and the line endings are all preserved.
    #>
    param([string]$Path, [string]$BadgeLabel, [string]$Url)

    if (-not [System.IO.File]::Exists($Path)) { return "README file not found: $Path" }

    $bytes  = [System.IO.File]::ReadAllBytes($Path)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $offset = if ($hasBom) { 3 } else { 0 }
    # Strict decoding: refuse a file that is not UTF-8 rather than corrupt it.
    # Returned as a message, not thrown, so it reports as a README problem
    # (exit 7) instead of an unexpected error (exit 1) -- the caller can act on
    # the first and can only shrug at the second.
    $strict = [System.Text.UTF8Encoding]::new($false, $true)
    try {
        $content = $strict.GetString($bytes, $offset, $bytes.Length - $offset)
    }
    catch {
        return "README file is not valid UTF-8, refusing to rewrite it: $Path"
    }

    $pattern = '(?<=!\[' + [regex]::Escape($BadgeLabel).Replace(']', '\]') + '\]\()[^\s)]*'
    $found   = [regex]::Matches($content, $pattern)
    if ($found.Count -eq 0) {
        return "No badge with alt text '$BadgeLabel' in $Path. Add this line once, then re-run: ![$BadgeLabel]($Url)"
    }
    if ($found.Count -gt 1) {
        return "Found $($found.Count) badges with alt text '$BadgeLabel' in $Path; expected exactly one."
    }
    if ($found[0].Value -ceq $Url) { return 'unchanged' }

    $content = $content.Remove($found[0].Index, $found[0].Length).Insert($found[0].Index, $Url)
    [System.IO.File]::WriteAllText($Path, $content, [System.Text.UTF8Encoding]::new($hasBom))
    return 'updated'
}

# =============================================================================
# Markdown report
# =============================================================================

function New-StatusOnlyMarkdown {
    <#
    .SYNOPSIS
        Builds a report for a run whose results could not be trusted.

    .DESCRIPTION
        Replaces, rather than leaves, a previous report. Detail taken from a
        file that did not reconcile would be misleading, but leaving the last
        good report in place next to a red badge is worse: it keeps asserting a
        verdict that no longer holds.
    #>
    param(
        [string]$Title,
        [string]$Status,
        [string]$Reason
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# $(ConvertTo-MarkdownText $Title)")
    $lines.Add('')
    $verdict = switch ($Status) {
        'noresults' { 'NO RESULTS' }
        'notests'   { 'NO TESTS' }
        default     { 'ERROR' }
    }
    $lines.Add("**$verdict** -- this run produced no trustworthy results, so no test detail is reported.")
    $lines.Add('')
    if (-not [string]::IsNullOrWhiteSpace($Reason)) {
        $fence = Get-CodeFence $Reason
        $lines.Add("${fence}text")
        $lines.Add($Reason)
        $lines.Add($fence)
        $lines.Add('')
    }
    $lines.Add('---')
    $lines.Add('')
    $lines.Add("Generated by ``$($script:ToolName) $($script:ToolVersion)``.")
    $lines.Add('')
    return (($lines -join "`n") + "`n")
}

function New-TestSummaryMarkdown {
    <#
    .SYNOPSIS
        Builds the Markdown report body at the requested detail level.

    .DESCRIPTION
        compact   totals table only
        summary   totals table + failed tests
        detailed  totals table + failed tests (with stack traces) + per-fixture
                  rollup + ignored tests

        The footer carries no timestamp and, by default, the report carries no
        durations either. The report is meant to be committed, and anything that
        changes between two identical runs makes every CI run a diff -- a
        generation time always does, and measured times do whenever they land
        near a rounding boundary. -IncludeTimes puts them back.

        The verdict comes from the CALLER's status, not from recomputing it
        here: -FailOnIgnored can make a run with zero failures a failing run,
        and a report headed PASSED beside a red badge and exit code 5 is worse
        than no report.
    #>
    param(
        [string]$Title,
        [hashtable]$Results,
        [string]$Level,
        [string]$Status = '',
        [switch]$IncludeTimes
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# $(ConvertTo-MarkdownText $Title)")
    $lines.Add('')

    $verdict = switch ($Status) {
        'passing' { 'PASSED' }
        'failing' { 'FAILED' }
        'notests' { 'NO TESTS' }
        ''        { if (($Results.Failed + $Results.Errors) -gt 0) { 'FAILED' } else { 'PASSED' } }
        default   { $Status.ToUpperInvariant() }
    }
    $lines.Add("**$verdict** -- $($Results.Passed) of $($Results.Executed) executed tests passed.")
    $lines.Add('')
    if ($IncludeTimes) {
        $lines.Add('| Total | Passed | Failed | Errors | Ignored | Duration |')
        $lines.Add('|------:|-------:|-------:|-------:|--------:|---------:|')
        $lines.Add("| $($Results.Total) | $($Results.Passed) | $($Results.Failed) | $($Results.Errors) | $($Results.Ignored) | $(Format-SecondsValue $Results.DurationSeconds) |")
    }
    else {
        $lines.Add('| Total | Passed | Failed | Errors | Ignored |')
        $lines.Add('|------:|-------:|-------:|-------:|--------:|')
        $lines.Add("| $($Results.Total) | $($Results.Passed) | $($Results.Failed) | $($Results.Errors) | $($Results.Ignored) |")
    }
    $lines.Add('')

    if ($Level -in 'summary', 'detailed') {
        $failing = @($Results.Tests | Where-Object { $_.Result -notin 'Success', 'Ignored' })
        if ($failing.Count -gt 0) {
            $lines.Add("## Failures ($($failing.Count))")
            $lines.Add('')
            foreach ($test in $failing) {
                $lines.Add("### $(ConvertTo-MarkdownText (Get-QualifiedTestName $test))")
                $lines.Add('')
                $lines.Add("Result: ``$($test.Result)``")
                $lines.Add('')
                if (-not [string]::IsNullOrWhiteSpace($test.Message)) {
                    $fence = Get-CodeFence $test.Message
                    $lines.Add("${fence}text")
                    $lines.Add($test.Message)
                    $lines.Add($fence)
                    $lines.Add('')
                }
                if ($Level -eq 'detailed' -and -not [string]::IsNullOrWhiteSpace($test.StackTrace)) {
                    $fence = Get-CodeFence $test.StackTrace
                    $lines.Add('<details><summary>Stack trace</summary>')
                    $lines.Add('')
                    $lines.Add("${fence}text")
                    $lines.Add($test.StackTrace)
                    $lines.Add($fence)
                    $lines.Add('')
                    $lines.Add('</details>')
                    $lines.Add('')
                }
            }
        }
    }

    if ($Level -eq 'detailed') {
        if ($Results.Fixtures.Count -gt 0) {
            $lines.Add("<details><summary>Per-fixture results ($($Results.Fixtures.Count))</summary>")
            $lines.Add('')
            if ($IncludeTimes) {
                $lines.Add('| Fixture | Tests | Passed | Failed | Errors | Ignored | Time |')
                $lines.Add('|---------|------:|-------:|-------:|-------:|--------:|-----:|')
            }
            else {
                $lines.Add('| Fixture | Tests | Passed | Failed | Errors | Ignored |')
                $lines.Add('|---------|------:|-------:|-------:|-------:|--------:|')
            }
            foreach ($fixture in $Results.Fixtures) {
                $row = "| $(ConvertTo-MarkdownCell $fixture.Name) | $($fixture.Total) | $($fixture.Passed) | $($fixture.Failed) | $($fixture.Errors) | $($fixture.Ignored) |"
                if ($IncludeTimes) { $row += " $(Format-SecondsValue $fixture.Seconds) |" }
                $lines.Add($row)
            }
            $lines.Add('')
            $lines.Add('</details>')
            $lines.Add('')
        }

        $ignoredTests = @($Results.Tests | Where-Object { $_.Result -eq 'Ignored' })
        if ($ignoredTests.Count -gt 0) {
            $lines.Add("<details><summary>Ignored tests ($($ignoredTests.Count))</summary>")
            $lines.Add('')
            $lines.Add('| Test | Reason |')
            $lines.Add('|------|--------|')
            foreach ($test in $ignoredTests) {
                $lines.Add("| $(ConvertTo-MarkdownCell (Get-QualifiedTestName $test)) | $(ConvertTo-MarkdownCell $test.Message) |")
            }
            $lines.Add('')
            $lines.Add('</details>')
            $lines.Add('')
        }
    }

    $lines.Add('---')
    $lines.Add('')
    $lines.Add("Generated from $($Results.Format) results by ``$($script:ToolName) $($script:ToolVersion)``.")
    $lines.Add('')

    return (($lines -join "`n") + "`n")
}

# =============================================================================
# Main execution
# =============================================================================

# Dot-source guard: when the script is dot-sourced (. ./script.ps1), load
# functions into the caller's scope but skip the main execution block.
# This allows Pester tests to unit-test individual functions directly.
if ($MyInvocation.InvocationName -eq '.') { return }

$result = [ordered]@{
    ok              = $false
    tool            = [ordered]@{ name = $script:ToolName; version = $script:ToolVersion }
    status          = 'error'
    mode            = 'Execute'
    format          = $null
    execute         = ''
    resultsFile     = ''
    exitCode        = 0
    total           = 0
    passed          = 0
    failed          = 0
    errors          = 0
    ignored         = 0
    executed        = 0
    passRate        = 0.0
    durationSeconds = 0.0
    elapsedSeconds  = 0.0
    fixtureCount    = 0
    failures        = @()
    badge           = ''
    readme          = ''
    summary         = ''
    message         = ''
    error           = $null
}

function Write-ResultFile {
    param([System.Collections.Specialized.OrderedDictionary]$Payload, [string]$Path)
    if (-not [string]::IsNullOrEmpty($Path)) {
        [void](Write-TextFile -Path $Path -Content (($Payload | ConvertTo-Json -Depth 6) + "`n"))
    }
}

function Exit-WithError {
    <#
    .SYNOPSIS
        Reports a terminal problem on every configured channel, then exits.

    .DESCRIPTION
        The early-exit paths used to skip the JSON document, so `-Json` emitted
        nothing at all for a bad argument and a consumer had only an exit code
        to go on. The document is the contract; it is published here too.
    #>
    param([string]$Message, [int]$Code)

    $result.error = $Message
    Write-Error $Message -ErrorAction Continue
    Write-ResultFile $result (Resolve-FullPath $OutputFile)
    if ($Json) { Write-Output ($result | ConvertTo-Json -Depth 6) }
    exit $Code
}

try {

    $root = Resolve-ToolRoot $RootPath
    $effectiveConfig = Resolve-EffectiveConfig -Root $root -ExplicitConfigFile $ConfigFile

    # -------------------------------------------------------------------------
    # Apply the config layers under the CLI
    # -------------------------------------------------------------------------
    #
    # -WhatIf:$false on every Set-Variable. Set-Variable supports ShouldProcess,
    # so under -WhatIf it would otherwise print "What if: Performing the
    # operation Set variable" and NOT set the value -- which both broke config
    # under -WhatIf entirely and put a prose line on stdout ahead of the JSON,
    # the exact thing the ShouldProcess bypass further down exists to prevent.
    function Set-FromConfig([string]$Name, [object]$Value) {
        Set-Variable -Name $Name -Value $Value -Scope 1 -WhatIf:$false -Confirm:$false
    }

    # INPUTS are special. `execute` and `resultsFile` do not merely configure a
    # run, they decide WHICH run happens -- so a config `execute` must not turn
    # an explicit `-ResultsFile` (documented as running nothing) into a run that
    # deletes and overwrites that very file. Once the caller has named an input
    # on the command line, the config supplies no input at all.
    $cliNamedExecute = $PSBoundParameters.ContainsKey('Execute') -and -not [string]::IsNullOrWhiteSpace($Execute)
    $cliNamedResults = $PSBoundParameters.ContainsKey('ResultsFile') -and -not [string]::IsNullOrWhiteSpace($ResultsFile)
    $cliNamedInput   = $cliNamedExecute -or $cliNamedResults

    foreach ($mapping in @(
            @{ Param = 'Execute';      Key = 'execute';      Kind = 'input' }
            @{ Param = 'ResultsFile';  Key = 'resultsFile';  Kind = 'input' }
            @{ Param = 'Badge';        Key = 'badge';         Kind = 'path' }
            @{ Param = 'BadgeLabel';   Key = 'badgeLabel';    Kind = 'plain' }
            @{ Param = 'Readme';       Key = 'readme';        Kind = 'path' }
            @{ Param = 'Summary';      Key = 'summary';       Kind = 'path' }
            @{ Param = 'SummaryLevel'; Key = 'summaryLevel';  Kind = 'plain'; Allowed = @('compact', 'summary', 'detailed') }
            @{ Param = 'SummaryTitle'; Key = 'summaryTitle';  Kind = 'plain' }
            @{ Param = 'OutputLevel';  Key = 'outputLevel';   Kind = 'plain'; Allowed = @('detailed', 'summary', 'quiet') }
        )) {
        if ($PSBoundParameters.ContainsKey($mapping.Param)) { continue }
        if ($mapping.Kind -eq 'input' -and $cliNamedInput) { continue }

        $configured = Get-ConfigValue $effectiveConfig $mapping.Key
        if ($null -eq $configured -or [string]::IsNullOrEmpty([string]$configured)) { continue }

        # Validated BEFORE the assignment, not after. A parameter carrying
        # [ValidateSet] re-runs that validation when the variable is assigned
        # and throws a ValidationMetadataException, which is NOT an
        # ArgumentException -- so a bad config value surfaced as an unexpected
        # error (exit 1) instead of the bad input it is (exit 2).
        if ($mapping.ContainsKey('Allowed') -and ([string]$configured) -notin $mapping.Allowed) {
            throw [System.ArgumentException]::new("Config $($mapping.Key) must be one of: $($mapping.Allowed -join ', '). Got '$configured'.")
        }

        # A path from a config file is relative to the project that config
        # describes, not to wherever the caller happens to be standing.
        $value = if ($mapping.Kind -in 'input', 'path') {
            Resolve-ConfiguredPath ([string]$configured) $root
        }
        else {
            [string]$configured
        }
        Set-FromConfig $mapping.Param $value
    }

    if (-not $PSBoundParameters.ContainsKey('TimeoutSeconds')) {
        $configuredTimeout = Get-ConfigValue $effectiveConfig 'timeoutSeconds'
        if ($null -ne $configuredTimeout) {
            # Validated here rather than left to the assignment: a parameter
            # carrying [ValidateRange] throws on assignment, and an unhandled
            # throw exits 1 (unexpected) when the honest answer is 2 (bad input).
            $parsedTimeout = 0
            if (-not [int]::TryParse([string]$configuredTimeout, [ref]$parsedTimeout) -or
                $parsedTimeout -lt 1 -or $parsedTimeout -gt 2147483) {
                throw [System.ArgumentException]::new("Config timeoutSeconds must be a whole number between 1 and 2147483, got '$configuredTimeout'.")
            }
            Set-FromConfig 'TimeoutSeconds' $parsedTimeout
        }
    }
    foreach ($flag in @(
            @{ Param = 'FailOnIgnored'; Key = 'failOnIgnored' }
            @{ Param = 'AllowFailure';  Key = 'allowFailure' }
            @{ Param = 'IncludeTimes';  Key = 'includeTimes' }
        )) {
        if ($PSBoundParameters.ContainsKey($flag.Param)) { continue }
        $configured = Get-ConfigValue $effectiveConfig $flag.Key
        if ($null -eq $configured) { continue }
        # A non-boolean used to compare unequal to $true and be dropped in
        # silence, so `"failOnIgnored": "yes"` left the gate OFF on a run its
        # author believed was gated. That is the same failure an unparseable
        # config is already rejected for.
        if ($configured -isnot [bool]) {
            throw [System.ArgumentException]::new("Config $($flag.Key) must be true or false, not '$configured'.")
        }
        if ($configured) { Set-FromConfig $flag.Param ([switch]$true) }
    }

    # An unrecognised key is a warning, not an error: an older tool reading a
    # newer config should still run. But it must SAY so -- a misspelling like
    # `failOnIgnore` is indistinguishable from an absent gate otherwise.
    $knownConfigKeys = @(
        'execute', 'resultsFile', 'arguments', 'timeoutSeconds',
        'badge', 'badgeLabel', 'readme',
        'summary', 'summaryLevel', 'summaryTitle', 'includeTimes',
        'failOnIgnored', 'allowFailure', 'outputLevel', 'searchParentFolders'
    )
    foreach ($property in $effectiveConfig.PSObject.Properties) {
        if ($property.Name -notin $knownConfigKeys) {
            Write-Diagnostic "Unrecognised config key '$($property.Name)' was ignored. Known keys: $($knownConfigKeys -join ', ')."
        }
    }

    # -ShowConfig: display merged config and exit
    if ($ShowConfig) {
        if ($Json) {
            Write-Output ($effectiveConfig | ConvertTo-Json -Depth 5)
        }
        else {
            Write-Host "Effective configuration for: $root"
            Write-Host ($effectiveConfig | ConvertTo-Json -Depth 5)
        }
        exit $ExitSuccess
    }

    # -------------------------------------------------------------------------
    # Validate the inputs
    # -------------------------------------------------------------------------

    $runTests   = -not [string]::IsNullOrWhiteSpace($Execute)
    $hasResults = -not [string]::IsNullOrWhiteSpace($ResultsFile)
    if (-not $runTests -and -not $hasResults) {
        Exit-WithError 'Specify -Execute <test.exe> to run a test executable, or -ResultsFile <results.xml> to report on an existing results file.' $ExitInvalidArguments
    }

    $badgeExtension = ''
    if (-not [string]::IsNullOrWhiteSpace($Badge)) {
        $badgeExtension = [System.IO.Path]::GetExtension($Badge).ToLowerInvariant()
        if ($badgeExtension -notin @('.svg', '.json')) {
            Exit-WithError "Badge file must end in .svg or .json: $Badge" $ExitInvalidArguments
        }
    }

    # -------------------------------------------------------------------------
    # Work out where the results live
    # -------------------------------------------------------------------------

    $executePath = if ($runTests) { Resolve-FullPath $Execute } else { '' }

    # Arguments precedence is CLI > DELPHI_TEST_ARGS > config, and is resolved
    # here rather than in the config loop above so the order is explicit. The
    # environment variable has to outrank the config: it is how a CI wrapper
    # hands pipeline arguments to the tool (matching DELPHI_COVERAGE_ARGS in
    # delphi-powershell-ci), so a delphi-test.json sitting in the repo must not
    # silently replace what the pipeline asked for.
    $argumentLine = if ($PSBoundParameters.ContainsKey('Arguments') -and -not [string]::IsNullOrEmpty($Arguments)) {
        $Arguments
    }
    elseif (-not [string]::IsNullOrEmpty($env:DELPHI_TEST_ARGS)) {
        $env:DELPHI_TEST_ARGS
    }
    else {
        [string](Get-ConfigValue $effectiveConfig 'arguments')
    }
    # Only consulted when a test executable is actually being run. An -xml:
    # argument tells the CHILD where to write; in report-only mode there is no
    # child, so acting on it let a config `arguments` or DELPHI_TEST_ARGS
    # silently redirect which file -ResultsFile reads -- and a decoy that
    # happened to be green reported a red run as passing. Same door as the
    # config `execute` case, different handle.
    $xmlFromArgument = $null
    if ($runTests) {
        $xmlFromArgument = Get-XmlArgumentPath $argumentLine
    }
    elseif ($null -ne (Get-XmlArgumentPath $argumentLine)) {
        Write-Diagnostic "Ignoring the -xml: argument in -Arguments: nothing is being executed, so -ResultsFile decides which file is read."
    }

    if ($null -ne $xmlFromArgument) {
        # An -xml: in -Arguments is authoritative; appending a second one would
        # be ambiguous, so -ResultsFile is reported as ignored rather than merged.
        if ($hasResults) {
            Write-Diagnostic "-ResultsFile is ignored because -Arguments already supplies an -xml: argument ($xmlFromArgument)."
        }
        $resultsPath = Resolve-FullPath $xmlFromArgument
    }
    elseif ($hasResults) {
        $resultsPath = Resolve-FullPath $ResultsFile
        if ($runTests) { $argumentLine = "$argumentLine -xml:`"$resultsPath`"".Trim() }
    }
    else {
        # DUnitX's own default: beside the executable.
        $resultsPath  = Join-Path ([System.IO.Path]::GetDirectoryName($executePath)) $script:DefaultResultsFileName
        $argumentLine = "$argumentLine -xml:`"$resultsPath`"".Trim()
    }

    $badgePath   = Resolve-FullPath $Badge
    $readmePath  = Resolve-FullPath $Readme
    $summaryPath = Resolve-FullPath $Summary
    $outputPath  = Resolve-FullPath $OutputFile

    $result.mode        = if ($runTests) { 'Execute' } else { 'Report (no run)' }
    $result.execute     = $executePath
    $result.resultsFile = $resultsPath
    $result.badge       = $badgePath
    $result.readme      = $readmePath
    $result.summary     = $summaryPath

    # -------------------------------------------------------------------------
    # -WhatIf: describe the work and stop before anything runs or is written
    # -------------------------------------------------------------------------

    $shouldProcessTarget = if ($runTests) { $executePath } else { $resultsPath }
    $shouldProcessAction = if ($runTests) { 'Run DUnitX tests' } else { 'Report on DUnitX results' }

    # ShouldProcess writes its own "What if:" line through the host, which lands
    # on stdout in a redirected child process and leaves -Json emitting a
    # document with a prose line stapled to the front. Under -Json the
    # preference variable is read directly instead, so the JSON stays the only
    # thing on stdout. -Confirm does not apply there: -Json is a non-interactive
    # mode by definition.
    $skipWork = if ($script:SuppressOutput) {
        [bool]$WhatIfPreference
    }
    else {
        -not $PSCmdlet.ShouldProcess($shouldProcessTarget, $shouldProcessAction)
    }

    if ($skipWork) {
        $result.ok      = $true
        $result.status  = 'whatif'
        $result.mode    = 'WhatIf (no changes)'
        $result.message = 'WhatIf: no tests were run and no files were written.'
        if ($Json) { Write-Output ($result | ConvertTo-Json -Depth 6) }
        exit $ExitSuccess
    }

    # -------------------------------------------------------------------------
    # Run
    # -------------------------------------------------------------------------

    $status    = $null
    $exitCode  = $ExitSuccess
    $problem   = $null
    $counts    = @{ Format = $null; Total = 0; Passed = 0; Failed = 0; Errors = 0; Ignored = 0
                    Executed = 0; DurationSeconds = 0.0; Tests = @(); Fixtures = @()
                    HeaderTotal = 0; HeaderIgnored = 0; ExpectedNodes = 0; HeaderMismatch = $false
                    SuiteName = '' }
    $runResult = $null
    $stale     = $false

    if ($runTests) {
        if (-not [System.IO.File]::Exists($executePath)) {
            $status   = 'error'
            $exitCode = $ExitExecutableNotFound
            $problem  = "Test executable not found: $Execute"
        }
        else {
            # Remove the previous results FIRST. A run that dies before writing
            # results otherwise reports the last run's numbers, and a stale pass
            # is indistinguishable from a fresh one. Deletion can fail on a
            # locked or read-only file, so the pre-run timestamp is kept as a
            # fallback and compared after the run.
            $before = Get-FileStamp $resultsPath
            try { Remove-Item -LiteralPath $resultsPath -Force -ErrorAction Stop }
            catch { Write-Verbose "Could not remove the previous results file: $($_.Exception.Message)" }

            Write-Section "Running tests: $Execute"
            Write-Detail  "Arguments: $argumentLine"

            try {
                $runResult = Invoke-TestExecutable -Path $executePath -ArgumentLine $argumentLine `
                    -Timeout $TimeoutSeconds -Capture:$script:SuppressOutput
            }
            catch {
                $status   = 'error'
                $exitCode = $ExitNoUsableResults
                $problem  = "Could not run ${Execute}: $($_.Exception.GetBaseException().Message)"
            }

            if ($null -ne $runResult) {
                $result.exitCode       = $runResult.ExitCode
                $result.elapsedSeconds = [math]::Round($runResult.ElapsedSeconds, 3)
                $after = Get-FileStamp $resultsPath
                $stale = $null -ne $before -and $before -eq $after

                if ($runResult.TimedOut) {
                    $status   = 'error'
                    $exitCode = $ExitNoUsableResults
                    $problem  = "Test executable timed out after ${TimeoutSeconds}s"
                }
            }
        }
    }

    # -------------------------------------------------------------------------
    # Read the results -- the file, not the exit code, decides the outcome
    # -------------------------------------------------------------------------

    if ($null -eq $status) {
        if (-not [System.IO.File]::Exists($resultsPath)) {
            $status   = if ($runTests) { 'error' } else { 'noresults' }
            $exitCode = $ExitNoUsableResults
            $problem  = "Results file not found: $resultsPath"
        }
        elseif ($stale) {
            $status   = 'error'
            $exitCode = $ExitNoUsableResults
            $problem  = "Results file was not updated by this run: $resultsPath"
        }
        else {
            try {
                $counts = Read-DUnitXResultFile -Path $resultsPath
            }
            catch {
                $status   = 'error'
                $exitCode = $ExitNoUsableResults
                $problem  = "Could not read ${resultsPath}: $($_.Exception.GetBaseException().Message)"
            }
        }

        # The header and the test-case nodes must reconcile exactly. A file that
        # records fewer tests than its own header accounts for did not finish
        # being written, and its counts are not a record of the run.
        if ($null -eq $status -and $counts.HeaderMismatch) {
            $status   = 'error'
            $exitCode = $ExitNoUsableResults
            $problem  = "Results file is incomplete: it holds $($counts.Total) test cases but its header accounts for $($counts.ExpectedNodes) (total=$($counts.HeaderTotal), ignored=$($counts.HeaderIgnored)). The run most likely did not finish writing it."
        }

        if ($runTests -and $null -ne $problem -and $null -ne $runResult) {
            # An executable that rejects its command line writes a usage error
            # and exits 0 without running anything, so the exit code is reported
            # beside the real diagnostic rather than in place of it.
            $problem += " (test executable exit code $($runResult.ExitCode))"
            if (-not [string]::IsNullOrWhiteSpace($runResult.StdErr)) {
                $problem += "`nstderr: $($runResult.StdErr.TrimEnd())"
            }
        }
    }

    # -------------------------------------------------------------------------
    # Classify
    # -------------------------------------------------------------------------

    $failingCount = $counts.Failed + $counts.Errors
    if ($FailOnIgnored) { $failingCount += $counts.Ignored }

    if ($null -eq $status) {
        if ($failingCount -gt 0) {
            $status  = 'failing'
            $problem = "$failingCount of $($counts.Total) tests failed"
            if (-not $AllowFailure) { $exitCode = $ExitTestsFailed }
        }
        elseif ($runTests -and $runResult.ExitCode -ne 0) {
            $status   = 'error'
            $exitCode = $ExitNoUsableResults
            $problem  = "Test executable exited with code $($runResult.ExitCode), but its results record no failure"
        }
        elseif ($counts.Executed -eq 0) {
            # A suite that ran nothing is not a pass. An empty result set is
            # exactly as green as a clean one if it is only checked for failures.
            $status   = 'notests'
            $exitCode = $ExitNoTestsExecuted
            $problem  = 'No tests were executed'
        }
        else {
            $status = 'passing'
        }
    }

    # -------------------------------------------------------------------------
    # Publish
    # -------------------------------------------------------------------------

    $message = Get-BadgeMessage -Status $status -Counts $counts -TreatIgnoredAsFailure ([bool]$FailOnIgnored)
    $color   = Get-BadgeColor   -Status $status -Counts $counts
    $url     = New-BadgeUrl -BadgeLabel $BadgeLabel -Message $message -ColorName $color.Name

    Write-Summary "${BadgeLabel}: $message"

    if ($badgeExtension -ne '') {
        $content = if ($badgeExtension -eq '.svg') {
            New-BadgeSvg -BadgeLabel $BadgeLabel -Message $message -Color $color.Hex
        }
        else {
            New-BadgeJson -BadgeLabel $BadgeLabel -Message $message -ColorName $color.Name
        }
        $written = Write-TextFile -Path $badgePath -Content $content
        Write-Detail "Badge $(if ($written) { 'written' } else { 'unchanged' }): $Badge"
    }

    if (-not [string]::IsNullOrWhiteSpace($Readme)) {
        $readmeResult = Update-ReadmeBadge -Path $readmePath -BadgeLabel $BadgeLabel -Url $url
        if ($readmeResult -in @('updated', 'unchanged')) {
            Write-Detail "README ${readmeResult}: $Readme"
        }
        else {
            Write-Error $readmeResult -ErrorAction Continue
            # A test problem is the more important exit code; keep it if set.
            if ($exitCode -eq $ExitSuccess) {
                $exitCode = $ExitReadmeBadge
                $problem  = $readmeResult
            }
        }
    }

    # The badge is published for EVERY outcome, including the bad ones, so that
    # a previous green badge cannot survive a run that failed to confirm itself.
    # The report gets the same treatment, for the same reason: leaving
    # yesterday's report saying PASSED next to today's red badge is the stale
    # green problem wearing a different hat. What changes is the CONTENT --
    # per-test detail read out of a file that did not reconcile is worse than
    # none, so an untrusted run writes a short report that states the status and
    # the reason and nothing else. Note a truncated file still populates
    # $counts, so trust cannot be inferred from a count.
    $resultsTrusted = $status -in 'passing', 'failing'
    if (-not [string]::IsNullOrWhiteSpace($Summary)) {
        $summaryHeading = if (-not [string]::IsNullOrWhiteSpace($SummaryTitle)) {
            $SummaryTitle
        }
        elseif ($runTests) {
            "Test Results -- $([System.IO.Path]::GetFileName($executePath))"
        }
        else {
            "Test Results -- $([System.IO.Path]::GetFileName($resultsPath))"
        }

        $markdown = if ($resultsTrusted -and $counts.Total -gt 0) {
            New-TestSummaryMarkdown -Title $summaryHeading -Results $counts -Level $SummaryLevel `
                -Status $status -IncludeTimes:$IncludeTimes
        }
        else {
            New-StatusOnlyMarkdown -Title $summaryHeading -Status $status -Reason $problem
        }
        $written = Write-TextFile -Path $summaryPath -Content $markdown
        Write-Detail "Summary $(if ($written) { 'written' } else { 'unchanged' }): $Summary"
    }

    if ($badgeExtension -eq '' -and [string]::IsNullOrWhiteSpace($Readme) -and -not $script:SuppressOutput) {
        Write-Detail "![$BadgeLabel]($url)"
    }

    # -------------------------------------------------------------------------
    # Report
    # -------------------------------------------------------------------------

    $failures = @(
        $counts.Tests |
            Where-Object { $_.Result -notin 'Success', 'Ignored' } |
            ForEach-Object {
                [ordered]@{
                    fixture    = $(if ($_.ContainsKey('FixtureDisplay')) { $_.FixtureDisplay } else { $_.Fixture })
                    fixtureKey = $(if ($_.ContainsKey('FixtureKey')) { $_.FixtureKey } else { $_.Fixture })
                    name       = $_.Name
                    result     = $_.Result
                    message    = $_.Message
                    stackTrace = $_.StackTrace
                }
            }
    )

    $result.ok              = ($exitCode -eq $ExitSuccess)
    $result.status          = $status
    $result.format          = $counts.Format
    $result.total           = $counts.Total
    $result.passed          = $counts.Passed
    $result.failed          = $counts.Failed
    $result.errors          = $counts.Errors
    $result.ignored         = $counts.Ignored
    $result.executed        = $counts.Executed
    $result.passRate        = if ($counts.Executed -gt 0) { [math]::Round(($counts.Passed / $counts.Executed) * 100, 2) } else { 0.0 }
    $result.durationSeconds = $counts.DurationSeconds
    $result.fixtureCount    = @($counts.Fixtures).Count
    $result.failures        = $failures
    $result.message         = $message
    $result.error           = $problem

    Write-ResultFile $result $outputPath

    if ($Json) {
        Write-Output ($result | ConvertTo-Json -Depth 6)
    }
    elseif ($counts.Total -gt 0) {
        Write-SummarySection "Test results -- $($counts.Total) tests in $(@($counts.Fixtures).Count) fixtures ($($counts.Format))"
        Write-Summary "  Passed   : $($counts.Passed)"
        Write-Summary "  Failed   : $($counts.Failed)"
        Write-Summary "  Errors   : $($counts.Errors)"
        Write-Summary "  Ignored  : $($counts.Ignored)"
        Write-Summary "  Pass rate: $($result.passRate)%"
        Write-Summary "  Duration : $(Format-Duration ($counts.DurationSeconds * 1000))"

        if ($failures.Count -gt 0) {
            Write-SummarySection "Failures ($($failures.Count))"
            foreach ($failure in $failures) {
                $qualified = if ([string]::IsNullOrEmpty($failure.fixture)) { $failure.name } else { "$($failure.fixture).$($failure.name)" }
                Write-Summary "  [$($failure.result)] $qualified"
                if (-not [string]::IsNullOrWhiteSpace($failure.message)) {
                    Write-Detail "      $($failure.message)"
                }
            }
        }
    }

    if ($null -ne $problem -and $exitCode -ne $ExitReadmeBadge) {
        if ($exitCode -eq $ExitSuccess) { Write-Summary "$problem (allowed)" }
        else { Write-Error $problem -ErrorAction Continue }
    }
    exit $exitCode

}
catch {
    # Bad input is the caller's to fix and gets exit 2; anything else is ours
    # and gets exit 1. Config problems arrive here because they are detected
    # inside Resolve-EffectiveConfig, before there is anything to report on.
    $message = $_.Exception.Message
    $isBadInput = $_.Exception -is [System.ArgumentException] -or
                  $message -like 'Config file*'
    $code = if ($isBadInput) { $ExitInvalidArguments } else { $ExitUnexpectedError }

    Write-Error $message -ErrorAction Continue
    $result.ok    = $false
    $result.error = $message
    Write-ResultFile $result (Resolve-FullPath $OutputFile)
    if ($Json) { Write-Output ($result | ConvertTo-Json -Depth 6) }
    exit $code
}
