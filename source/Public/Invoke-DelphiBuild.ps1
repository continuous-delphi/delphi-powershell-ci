function Invoke-DelphiBuild {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$ProjectFile,

        [string]$Platform = 'Win32',

        # ENGINE ASYMMETRY, and the reason this one is NOT rejected the way IncludePath /
        # Namespace / NoConfig are below: both engines accept it, they just do not mean the
        # same thing by it, so there is nothing to refuse -- only something to know.
        #
        #   MSBuild  -> /p:Config=<value>, which SELECTS the matching configuration
        #               PropertyGroup in the .dproj and brings every codegen switch it
        #               carries (DCC_Optimize, DCC_DebugInformation, DCC_GenerateStackFrames,
        #               symbol/assertion settings, and whatever else that group defines).
        #   DCCBuild -> one conditional define, `-D<CONFIGURATION>` uppercased
        #               (delphi-dccbuild.ps1 line ~700). Nothing else changes. A .dpr has no
        #               configuration groups to select, so optimization and debug info stay
        #               at dcc32's defaults plus whatever dcc32.cfg supplies.
        #
        # So `-Configuration Release -BuildEngine DCCBuild` does NOT produce an optimized
        # release build -- it produces a default build that can see {$IFDEF RELEASE}. To get
        # release CODEGEN out of DCCBuild, pass the switches yourself; the two engines agree
        # on the configuration NAME and on nothing that follows from it.
        [string]$Configuration = 'Debug',

        [string]$Toolchain = 'Latest',

        # Explicit Delphi installation root. When supplied, registry detection
        # (delphi-inspect) is skipped entirely and this path is passed straight
        # to the build tool's -RootDir. Takes precedence over -Toolchain and
        # opts out of inspect's readiness validation -- the caller is trusted to
        # supply a usable root (bin/lib layout with a sourceable rsvars.bat).
        [string]$ToolchainRootDir,

        [ValidateSet('MSBuild', 'DCCBuild')]
        [string]$BuildEngine = 'MSBuild',

        [string[]]$Defines = @(),

        [string]$ExeOutputDir,

        [string]$DcuOutputDir,

        # Additional unit search paths (/p:DCC_UnitSearchPath for MSBuild,
        # -U for DCCBuild). Each entry is forwarded as -UnitSearchPath to the
        # bundled tool, which appends them to whatever the project already sets.
        [string[]]$UnitSearchPath = @(),

        # Additional include file search paths (DCC -I flag). DCCBuild-only --
        # MSBuild handles these via project PropertyGroups, not CLI flags.
        [string[]]$IncludePath = @(),

        # Unit scope (namespace) names searched when resolving unqualified
        # unit names (DCC -NS flag). Required for modern Delphi projects that
        # use namespaced RTL units (e.g. System.SysUtils) when building
        # outside the IDE without a project .cfg file. DCCBuild-only.
        [string[]]$Namespace = @(),

        # Skip loading the toolchain's dcc32.cfg (DCC --no-config). DCCBuild-only.
        # Use when the cfg carries actively wrong entries -- stale or incorrect
        # -U/-I library paths or options (not merely a nonexistent dir). With it,
        # units and includes resolve only from the paths supplied here. MSBuild
        # has no dcc32.cfg, so it is rejected for that engine.
        [switch]$NoConfig,

        # Accepts msbuild's five levels for BOTH engines so one config can drive either.
        # dcc32 has no five-level verbosity, so the value is MAPPED for DCCBuild rather
        # than forwarded -- see $toolVerbosity below.
        [ValidateSet('quiet', 'minimal', 'normal', 'detailed', 'diagnostic')]
        [string]$BuildVerbosity = 'normal',

        # MSBuild target to run. 'Clean' is MSBuild-only -- the DCCBuild engine
        # accepts only 'Build' and 'Rebuild'. The CI 'Clean' step (delphi-clean)
        # is unrelated to MSBuild's clean target.
        [ValidateSet('Build', 'Clean', 'Rebuild')]
        [string]$BuildTarget = 'Build'
    )

    if ($BuildEngine -eq 'DCCBuild' -and $BuildTarget -eq 'Clean') {
        throw "BuildTarget 'Clean' is not supported by the DCCBuild engine. Use 'Build' or 'Rebuild', or run the CI 'Clean' step (delphi-clean) instead."
    }
    if ($BuildEngine -eq 'MSBuild' -and $IncludePath.Count -gt 0) {
        throw "IncludePath is supported only by the DCCBuild engine. With MSBuild, configure include paths via the project's PropertyGroups."
    }
    if ($BuildEngine -eq 'MSBuild' -and $Namespace.Count -gt 0) {
        throw "Namespace is supported only by the DCCBuild engine. With MSBuild, configure unit scope names via the project's PropertyGroups."
    }
    if ($BuildEngine -eq 'MSBuild' -and $NoConfig) {
        throw "NoConfig is supported only by the DCCBuild engine. MSBuild does not use dcc32.cfg."
    }

    # Normalise project file extension to what the engine expects.
    $expectedExt = if ($BuildEngine -eq 'DCCBuild') { '.dpr' } else { '.dproj' }
    if ([System.IO.Path]::GetExtension($ProjectFile) -ne $expectedExt) {
        $ProjectFile = [System.IO.Path]::ChangeExtension($ProjectFile, $expectedExt)
    }

    # VERBOSITY IS MAPPED PER ENGINE, NOT FORWARDED VERBATIM (#26).
    # -BuildVerbosity takes msbuild's five levels for every engine so a single config can
    # drive both, but delphi-dccbuild.ps1 accepts only quiet/normal -- dcc32 has no
    # five-level verbosity. Passing 'minimal', 'detailed' or 'diagnostic' straight through
    # failed the child process's parameter binding, and a PowerShell script that exits
    # without setting a code exits 0, so the module reported Success with no output, no
    # counts and no compiler run at all. Mapping keeps every value in the ValidateSet
    # meaningful for both engines and changes no caller:
    #   minimal             -> quiet   (dcc -Q; both mean "say as little as possible")
    #   detailed/diagnostic -> normal  (dcc has nothing more verbose than its default)
    #   quiet/normal        -> unchanged (accepted by both tools as-is)
    # A mapped 'minimal' inherits dcc -Q, which is DOCUMENTED to suppress hints and warnings.
    # Measured on Delphi 13 (compiler 37.0) it did not -- a project with one W1036 and two
    # H2164s still reported Hints=2 Warnings=1 under -Q -- so the suppression is
    # version-dependent and must not be relied on either way. That is why Assert-BuildConfig
    # still refuses failOnWarning/failOnHint with quiet or minimal (#24): a gate may not
    # depend on a toolchain-version-specific behaviour.
    $toolVerbosity = $BuildVerbosity
    if ($BuildEngine -eq 'DCCBuild') {
        $toolVerbosity = switch ($BuildVerbosity) {
            'minimal'    { 'quiet' }
            'detailed'   { 'normal' }
            'diagnostic' { 'normal' }
            default      { $BuildVerbosity }
        }
        if ($toolVerbosity -ne $BuildVerbosity) {
            Write-Verbose "BuildVerbosity '$BuildVerbosity' mapped to dcc verbosity '$toolVerbosity' (the DCCBuild engine supports only quiet and normal)."
        }
    }

    $tool      = if ($BuildEngine -eq 'DCCBuild') { 'delphi-dccbuild.ps1' } else { 'delphi-msbuild.ps1' }
    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()

    Write-DelphiCiMessage -Level 'STEP' -Message "Build ($Platform|$Configuration) -- $ProjectFile"

    # An explicit rootDir bypasses registry-based toolchain detection entirely.
    $useExplicitRoot = -not [string]::IsNullOrWhiteSpace($ToolchainRootDir)

    if ($useExplicitRoot -and $Toolchain -ne 'Latest') {
        Write-DelphiCiMessage -Level 'WARN' -Message "Both -ToolchainRootDir and -Toolchain '$Toolchain' supplied; rootDir takes precedence and registry detection is skipped."
    }

    # Toolchain resolution (which inspect command, which arguments, which result
    # property) belongs to Invoke-BuildPipeline -- see #30, where this function
    # and Invoke-TestBuild each built the same impossible -Locate argument list.
    $buildArgs = [System.Collections.Generic.List[string]]@(
        '-ProjectFile', $ProjectFile,
        '-Platform',    $Platform,
        '-Config',      $Configuration,
        '-Target',      $BuildTarget,
        '-Verbosity',   $toolVerbosity,
        '-ShowOutput'
    )
    if (-not [string]::IsNullOrWhiteSpace($ExeOutputDir)) {
        $buildArgs.Add('-ExeOutputDir')
        $buildArgs.Add($ExeOutputDir)
    }
    if (-not [string]::IsNullOrWhiteSpace($DcuOutputDir)) {
        $buildArgs.Add('-DcuOutputDir')
        $buildArgs.Add($DcuOutputDir)
    }
    foreach ($p in $UnitSearchPath) {
        $buildArgs.Add('-UnitSearchPath')
        $buildArgs.Add($p)
    }
    foreach ($p in $IncludePath) {
        $buildArgs.Add('-IncludePath')
        $buildArgs.Add($p)
    }
    foreach ($n in $Namespace) {
        $buildArgs.Add('-Namespace')
        $buildArgs.Add($n)
    }
    foreach ($d in $Defines) {
        $buildArgs.Add('-Define')
        $buildArgs.Add($d)
    }
    if ($NoConfig) {
        $buildArgs.Add('-NoConfig')
    }

    # The -WhatIf / declined-ShouldProcess stand-in. It carries the same property
    # set Invoke-BuildPipeline returns, Hints included: the module runs under
    # Set-StrictMode -Version Latest, so a property missing here throws at the
    # return statement below rather than where it was forgotten.
    $toolResult = [PSCustomObject]@{ ExitCode = 0; Success = $true; Hints = 0; Warnings = 0; Errors = 0; ExeOutputDir = $null; Output = $null }

    if ($PSCmdlet.ShouldProcess($ProjectFile, "Build ($Platform|$Configuration)")) {
        $pipelineParams = @{
            BuildArgs = $buildArgs.ToArray()
            Engine    = $BuildEngine
        }
        if ($useExplicitRoot) {
            $pipelineParams['ExplicitRootDir'] = $ToolchainRootDir
        }
        else {
            $pipelineParams['Toolchain'] = $Toolchain
            $pipelineParams['Platform']  = $Platform
        }
        $toolResult = Invoke-BuildPipeline @pipelineParams
    }

    $stopwatch.Stop()

    if ($toolResult.Success) {
        Write-DelphiCiMessage -Level 'OK' -Message 'Build completed'
    }
    else {
        Write-DelphiCiMessage -Level 'ERROR' -Message "Build failed (exit code $($toolResult.ExitCode))"
    }

    return [PSCustomObject]@{
        StepName     = 'Build'
        Output       = $toolResult.Output
        Success      = $toolResult.Success
        Duration     = $stopwatch.Elapsed
        ExitCode     = $toolResult.ExitCode
        Tool         = $tool
        Message      = if ($toolResult.Success) { 'Build completed' } else { "Exit code $($toolResult.ExitCode)" }
        ProjectFile  = $ProjectFile
        # Hints is the DCCBuild engine's own count and is 0 under MSBuild, which
        # publishes no separate hint total -- its "N Warning(s)" summary already
        # includes Delphi hints. So "zero diagnostics" is Warnings -eq 0 -and
        # Hints -eq 0 under either engine; reading Hints alone as "there were no
        # hints" is wrong for MSBuild. See the note in Invoke-BuildPipeline.
        Hints        = $toolResult.Hints
        Warnings     = $toolResult.Warnings
        Errors       = $toolResult.Errors
        ExeOutputDir = $toolResult.ExeOutputDir
    }
}
