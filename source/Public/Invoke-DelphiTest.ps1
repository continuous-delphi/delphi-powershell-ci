function Invoke-DelphiTest {
    <#
    .SYNOPSIS
        Runs a DUnitX test executable as a CI step.

    .DESCRIPTION
        Invokes the delphi-test bundled tool to run a DUnitX test executable,
        parse the XML results it writes, and publish a badge, a Markdown report
        and a structured result. Returns a structured step result with the
        counts, the pass rate and the failed tests.

        The tool decides the outcome from the PARSED results rather than the
        test executable's exit code, and encodes that verdict in its own exit
        code, which is what Success reports here. A test executable that
        rejects its command line prints a usage error and exits 0 without
        running anything, which by exit code alone is indistinguishable from a
        clean pass -- the same failure mode recorded for the bundled build
        tools in #26. Success additionally requires a readable result file, so
        a run that produced no evidence is never reported as a pass.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$Execute,

        # XML results path. Defaults to dunitx-results.xml beside the
        # executable, which is DUnitX's own default.
        [string]$TestResultsFile = '',

        # Raw command line for the test executable, e.g.
        # '--hidebanner --consolemode:Quiet'. A single string rather than an
        # array, matching the tool's own -Arguments: two partial command lines
        # merged together produce something neither layer asked for.
        [string]$TestArguments = '',

        [int]$TestTimeoutSeconds = 300,
        [string]$TestBadge = '',
        [string]$TestBadgeLabel = 'DUnitX',
        [string]$TestReadme = '',
        [string]$TestSummary = '',
        [string]$TestSummaryLevel = 'detailed',
        [string]$TestSummaryTitle = '',
        [bool]$TestIncludeTimes = $false,
        [bool]$TestFailOnIgnored = $false,
        [bool]$TestAllowFailure = $false
    )

    $tool      = 'delphi-test.ps1'
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    Write-DelphiCiMessage -Level 'STEP' -Message "Test -- $Execute"

    $toolArgs = [System.Collections.Generic.List[string]]::new()
    $toolArgs.Add('-Execute')
    $toolArgs.Add($Execute)
    $toolArgs.Add('-TimeoutSeconds')
    $toolArgs.Add($TestTimeoutSeconds.ToString())
    $toolArgs.Add('-SummaryLevel')
    $toolArgs.Add($TestSummaryLevel)
    $toolArgs.Add('-BadgeLabel')
    $toolArgs.Add($TestBadgeLabel)

    if (-not [string]::IsNullOrWhiteSpace($TestResultsFile))  { $toolArgs.Add('-ResultsFile');  $toolArgs.Add($TestResultsFile) }
    if (-not [string]::IsNullOrWhiteSpace($TestBadge))        { $toolArgs.Add('-Badge');        $toolArgs.Add($TestBadge) }
    if (-not [string]::IsNullOrWhiteSpace($TestReadme))       { $toolArgs.Add('-Readme');       $toolArgs.Add($TestReadme) }
    if (-not [string]::IsNullOrWhiteSpace($TestSummary))      { $toolArgs.Add('-Summary');      $toolArgs.Add($TestSummary) }
    if (-not [string]::IsNullOrWhiteSpace($TestSummaryTitle)) { $toolArgs.Add('-SummaryTitle'); $toolArgs.Add($TestSummaryTitle) }
    if ($TestIncludeTimes)  { $toolArgs.Add('-IncludeTimes') }
    if ($TestFailOnIgnored) { $toolArgs.Add('-FailOnIgnored') }
    if ($TestAllowFailure)  { $toolArgs.Add('-AllowFailure') }

    $resultFile = [System.IO.Path]::GetTempFileName()
    $toolArgs.Add('-OutputFile')
    $toolArgs.Add($resultFile)

    # Test arguments go through an environment variable, NOT -Arguments.
    # Invoke-BundledTool launches the tool with `pwsh -File`, and under -File
    # PowerShell reads an argument that starts with '-' as a parameter name.
    # Every DUnitX option starts with '-', so passing them positionally fails
    # to bind -- and a binding failure exits 0, so the parent reads it as a
    # pass. Same reasoning and same mechanism as DELPHI_COVERAGE_ARGS in
    # Invoke-DelphiCoverage.ps1, whose comment spells it out.
    $env:DELPHI_TEST_ARGS = $TestArguments

    # Every property the caller may dereference is initialised here. The module
    # runs under Set-StrictMode -Version Latest, where a missing property throws
    # where it is READ rather than where it was forgotten -- and the -WhatIf
    # path below never runs the tool, so these are the values it returns (#23).
    $toolResult = [PSCustomObject]@{ ExitCode = 0; Success = $true }
    $status     = 'whatif'
    $format     = $null
    $total      = 0
    $passed     = 0
    $failed     = 0
    $errors     = 0
    $ignored    = 0
    $executed   = 0
    $passRate   = 0.0
    $duration   = 0.0
    $fixtures   = 0
    $failures   = @()
    $message    = 'Completed (test skipped)'
    $confirmed  = $true

    try {
        if ($PSCmdlet.ShouldProcess($Execute, "Test")) {
            Write-Verbose "Tool: $tool"
            Write-Verbose "Args: $($toolArgs.ToArray() -join ' ')"
            $toolResult = Invoke-BundledTool -ToolName $tool -Arguments $toolArgs.ToArray()

            try {
                $raw    = Get-Content -LiteralPath $resultFile -Raw -ErrorAction Stop
                $parsed = $raw | ConvertFrom-Json
                # Read defensively: the tool emits every key on every path, but
                # a truncated or absent file must not throw here instead of
                # reporting the step failure that caused it.
                if ($null -ne $parsed.status)          { $status   = $parsed.status }
                if ($null -ne $parsed.format)          { $format   = $parsed.format }
                if ($null -ne $parsed.total)           { $total    = $parsed.total }
                if ($null -ne $parsed.passed)          { $passed   = $parsed.passed }
                if ($null -ne $parsed.failed)          { $failed   = $parsed.failed }
                if ($null -ne $parsed.errors)          { $errors   = $parsed.errors }
                if ($null -ne $parsed.ignored)         { $ignored  = $parsed.ignored }
                if ($null -ne $parsed.executed)        { $executed = $parsed.executed }
                if ($null -ne $parsed.passRate)        { $passRate = $parsed.passRate }
                if ($null -ne $parsed.durationSeconds) { $duration = $parsed.durationSeconds }
                if ($null -ne $parsed.fixtureCount)    { $fixtures = $parsed.fixtureCount }
                if ($null -ne $parsed.failures)        { $failures = @($parsed.failures) }
                if ($null -ne $parsed.message)         { $message  = $parsed.message }
            }
            catch {
                # The tool writes its result file on EVERY path, including each
                # error exit. An unreadable one therefore means the run cannot be
                # confirmed at all, so the step fails regardless of the exit code
                # -- the alternative is reporting a pass for a run that produced
                # no evidence, which is the exact hazard this step exists to
                # close (#26).
                Write-Verbose "Could not read the test result file: $($_.Exception.Message)"
                $status    = 'error'
                $message   = "No readable result file from $tool (exit code $($toolResult.ExitCode))"
                $confirmed = $false
            }
        }
    }
    finally {
        Remove-Item -LiteralPath $resultFile -Force -ErrorAction SilentlyContinue
        $env:DELPHI_TEST_ARGS = ''
    }

    $stopwatch.Stop()

    $success = ($toolResult.Success -and $confirmed)

    if ($success) {
        Write-DelphiCiMessage -Level 'OK' -Message "Test completed: $message"
    }
    else {
        Write-DelphiCiMessage -Level 'ERROR' -Message "Test failed -- $message (exit code $($toolResult.ExitCode))"
    }

    return [PSCustomObject]@{
        StepName        = 'Test'
        Success         = $success
        Duration        = $stopwatch.Elapsed
        ExitCode        = $toolResult.ExitCode
        Tool            = $tool
        Message         = $message
        Execute         = $Execute
        Status          = $status
        Format          = $format
        Total           = $total
        Passed          = $passed
        Failed          = $failed
        Errors          = $errors
        Ignored         = $ignored
        Executed        = $executed
        PassRate        = $passRate
        DurationSeconds = $duration
        FixtureCount    = $fixtures
        Failures        = $failures
        Badge           = if ([string]::IsNullOrEmpty($TestBadge))   { $null } else { $TestBadge }
        Readme          = if ([string]::IsNullOrEmpty($TestReadme))  { $null } else { $TestReadme }
        Summary         = if ([string]::IsNullOrEmpty($TestSummary)) { $null } else { $TestSummary }
    }
}
