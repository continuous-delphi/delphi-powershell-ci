#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.7.0' }

Import-Module ([System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'source' 'Delphi.PowerShell.CI.psm1'))) -Force

InModuleScope 'Delphi.PowerShell.CI' {

    # ---------------------------------------------------------------------------
    # Shared helpers
    # ---------------------------------------------------------------------------

    function script:New-MockConfig {
        param(
            [object[]]$Pipeline = @()
        )
        if ($Pipeline.Count -eq 0) {
            $Pipeline = @(
                (script:New-PipelineEntry -Action 'Clean'),
                (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
            )
        }
        [PSCustomObject]@{
            Root     = 'C:\Fake'
            Pipeline = $Pipeline
        }
    }

    function script:New-PipelineEntry {
        param(
            [string]$Action,
            [object[]]$Jobs = @(),
            [hashtable]$Defaults = $null
        )
        if ($null -eq $Defaults) {
            $Defaults = switch ($Action.ToLower()) {
                'clean' {
                    @{
                        root                    = 'C:\Fake'
                        level                   = 'basic'
                        outputLevel             = 'detailed'
                        includeFilePattern      = @()
                        excludeDirectoryPattern = @()
                        configFile              = ''
                        recycleBin              = $false
                        check                   = $false
                    }
                }
                'build' {
                    @{
                        engine         = 'MSBuild'
                        toolchain      = @{ version = 'Latest' }
                        platform       = 'Win32'
                        configuration  = 'Debug'
                        defines        = @()
                        verbosity      = 'normal'
                        target         = 'Build'
                        exeOutputDir   = ''
                        dcuOutputDir   = ''
                        unitSearchPath = @()
                        includePath    = @()
                        namespace      = @()
                    }
                }
                'run' {
                    @{
                        timeoutSeconds = 10
                        arguments      = @()
                    }
                }
                'test' {
                    # Matches the resolver's built-in test defaults. Note
                    # arguments is a STRING here and an array under 'run':
                    # delphi-test takes a raw command line, because merging two
                    # partial ones produces something neither layer asked for.
                    @{
                        resultsFile    = ''
                        arguments      = ''
                        timeoutSeconds = 300
                        badge          = ''
                        badgeLabel     = 'DUnitX'
                        readme         = ''
                        summary        = ''
                        summaryLevel   = 'detailed'
                        summaryTitle   = ''
                        includeTimes   = $false
                        failOnIgnored  = $false
                        allowFailure   = $false
                    }
                }
                'callgraph' {
                    @{
                        path              = @()
                        engine            = 'radCallGraph'
                        enginePath        = ''
                        outputDir         = 'callgraph'
                        formats           = @('json')
                        jsonFile          = ''
                        dotFile           = ''
                        summaryFile       = ''
                        class             = ''
                        annotations       = $true
                        deterministic     = $true
                        graphKind         = ''
                        graphVizUses      = $false
                        graphVizClasses   = $false
                        pasDocOptions     = @()
                        projectFile       = ''
                        graphVizExclude   = @()
                        engineArguments   = @()
                        timeoutSeconds    = 300
                    }
                }
                'format' {
                    @{
                        root                    = 'C:\Fake'
                        engine                  = 'formatter'
                        enginePath              = ''
                        engineConfigFile        = ''
                        path                    = @()
                        includeFilePattern      = @()
                        excludeDirectoryPattern = @()
                        encoding                = ''
                        createBackups           = $false
                        outputLevel             = 'detailed'
                        configFile              = ''
                        check                   = $false
                    }
                }
                default { @{} }
            }
        }
        [PSCustomObject]@{
            Action   = $Action
            Defaults = $Defaults
            Jobs     = $Jobs
        }
    }

    function script:New-BuildJob {
        param(
            [string]$Name = 'App build',
            [string]$ProjectFile = 'C:\Fake\Source\App.dproj',
            [string[]]$Platform = @('Win32'),
            [string[]]$Configuration = @('Debug'),
            [bool]$NoConfig = $false,
            # Both off by default, matching the resolver's built-in defaults (#24).
            [bool]$FailOnWarning = $false,
            [bool]$FailOnHint = $false
        )
        @{
            name           = $Name
            projectFile    = $ProjectFile
            engine         = 'MSBuild'
            toolchain      = @{ version = 'Latest' }
            platform       = $Platform
            configuration  = $Configuration
            defines        = @()
            verbosity      = 'normal'
            target         = 'Build'
            exeOutputDir   = ''
            dcuOutputDir   = ''
            unitSearchPath = @()
            includePath    = @()
            namespace      = @()
            noConfig       = $NoConfig
            failOnWarning  = $FailOnWarning
            failOnHint     = $FailOnHint
        }
    }

    function script:New-RunJob {
        param(
            [string]$Name = 'Unit tests',
            [string]$Execute = 'C:\Fake\Tests\Win32\Debug\App.Tests.exe'
        )
        @{
            name           = $Name
            execute        = $Execute
            arguments      = @()
            timeoutSeconds = 10
        }
    }

    function script:New-CleanResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName    = 'Clean'
            Success     = $Success
            Duration    = [timespan]::Zero
            ExitCode    = if ($Success) { 0 } else { 1 }
            Tool        = 'delphi-clean.ps1'
            Message     = if ($Success) { 'Clean completed' } else { 'Exit code 1' }
            ProjectFile = $null
        }
    }

    function script:New-BuildResult {
        param(
            [bool]$Success = $true,
            # The counts the #24 diagnostic gates read. Defaulted to 0, so every existing caller of
            # this helper keeps producing a clean result and keeps the gates quiet.
            [int]$Warnings = 0,
            [int]$Hints = 0
        )
        [PSCustomObject]@{
            StepName     = 'Build'
            Success      = $Success
            Duration     = [timespan]::Zero
            ExitCode     = if ($Success) { 0 } else { 5 }
            Tool         = 'delphi-msbuild.ps1'
            Message      = if ($Success) { 'Build completed' } else { 'Exit code 5' }
            ProjectFile  = 'C:\Fake\Source\App.dproj'
            # Hints is part of the build result shape as of issue #23. Invoke-DelphiCi reads
            # .Success, and since #24 also .Warnings and .Hints -- and the module runs under
            # Set-StrictMode -Version Latest, so a fixture missing a real field throws from
            # whichever call site reads it, in tests whose names mention neither the field nor
            # StrictMode. Keep this literal matching Invoke-DelphiBuild's returned shape.
            Hints        = $Hints
            Warnings     = $Warnings
            Errors       = 0
            ExeOutputDir = $null
            Output       = $null
        }
    }

    function script:New-RunResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName    = 'Run'
            Success     = $Success
            Duration    = [timespan]::Zero
            ExitCode    = if ($Success) { 0 } else { 1 }
            Tool        = 'runner'
            Message     = if ($Success) { 'Run completed' } else { 'Exit code 1' }
            Execute     = 'C:\Fake\Tests\Win32\Debug\App.Tests.exe'
        }
    }

    function script:New-TestJob {
        param(
            [string]$Name = 'DUnitX suite',
            [string]$Execute = 'C:\Fake\Tests\Win32\Debug\App.Tests.exe',
            [string]$ResultsFile = '',
            [string]$Badge = '',
            [string]$Readme = '',
            [string]$Summary = '',
            [string]$Arguments = ''
        )
        @{
            name           = $Name
            execute        = $Execute
            resultsFile    = $ResultsFile
            arguments      = $Arguments
            timeoutSeconds = 300
            badge          = $Badge
            badgeLabel     = 'DUnitX'
            readme         = $Readme
            summary        = $Summary
            summaryLevel   = 'detailed'
            summaryTitle   = ''
            includeTimes   = $false
            failOnIgnored  = $false
            allowFailure   = $false
        }
    }

    function script:New-TestResult {
        param([bool]$Success = $true)
        # Keep this literal matching Invoke-DelphiTest's returned shape. The
        # module runs under Set-StrictMode -Version Latest, so a fixture missing
        # a real field throws from whichever call site reads it, in a test whose
        # name mentions neither the field nor StrictMode.
        [PSCustomObject]@{
            StepName        = 'Test'
            Success         = $Success
            Duration        = [timespan]::Zero
            ExitCode        = if ($Success) { 0 } else { 1 }
            Tool            = 'delphi-test.ps1'
            Message         = if ($Success) { '12 passed' } else { '2 failed' }
            Execute         = 'C:\Fake\Tests\Win32\Debug\App.Tests.exe'
            Status          = if ($Success) { 'passing' } else { 'failing' }
            Format          = 'NUnit2'
            Total           = 12
            Passed          = if ($Success) { 12 } else { 10 }
            Failed          = if ($Success) { 0 } else { 2 }
            Errors          = 0
            Ignored         = 0
            Executed        = 12
            PassRate        = if ($Success) { 100.0 } else { 83.33 }
            DurationSeconds = 0.211
            FixtureCount    = 3
            Failures        = @()
            Badge           = $null
            Readme          = $null
            Summary         = $null
        }
    }

    function script:New-IncVerJob {
        param(
            [string]$Name = 'Bump version',
            [string]$File = 'C:\Fake\versioninfo.rc'
        )
        @{
            name       = $Name
            file       = $File
            target     = ''
            style      = ''
            part       = ''
            pattern    = ''
            dateformat = 'yyyy.mm.dd'
        }
    }

    function script:New-IncVerResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName   = 'IncVer'
            Success    = $Success
            Duration   = [timespan]::Zero
            ExitCode   = if ($Success) { 0 } else { 4 }
            Tool       = 'delphi-incver.ps1'
            Message    = if ($Success) { '1.0.0.0 -> 1.0.0.1' } else { 'Exit code 4' }
            File       = 'C:\Fake\versioninfo.rc'
            OldVersion = if ($Success) { '1.0.0.0' } else { $null }
            NewVersion = if ($Success) { '1.0.0.1' } else { $null }
        }
    }

    function script:New-CopyJob {
        param(
            [string]$Name = 'Collect binaries',
            [string]$Source = 'C:\Fake\src\*.exe',
            [string]$Destination = 'C:\Fake\dist'
        )
        @{
            name              = $Name
            source            = $Source
            destination       = $Destination
            flatten           = $false
            overwrite         = $true
            createDestination = $true
            checksum          = $false
        }
    }

    function script:New-CompressJob {
        param(
            [string]$Name = 'Package release',
            [string]$Source = 'C:\Fake\dist',
            [string]$Destination = 'C:\Fake\release.zip'
        )
        @{
            name        = $Name
            source      = $Source
            destination = $Destination
            overwrite   = $true
            checksum    = $false
        }
    }

    function script:New-CopyResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName    = 'Copy'
            Success     = $Success
            Duration    = [timespan]::Zero
            ExitCode    = if ($Success) { 0 } else { 1 }
            Tool        = 'copy'
            Message     = if ($Success) { 'Copied 3 file(s)' } else { 'No files matched' }
            Source      = 'C:\Fake\src\*.exe'
            Destination = 'C:\Fake\dist'
            FileCount   = if ($Success) { 3 } else { 0 }
            BytesCopied = if ($Success) { [long]1024 } else { [long]0 }
        }
    }

    function script:New-CompressResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName    = 'Compress'
            Success     = $Success
            Duration    = [timespan]::Zero
            ExitCode    = if ($Success) { 0 } else { 1 }
            Tool        = 'compress'
            Message     = if ($Success) { 'Archive created (2048 bytes)' } else { 'Source not found' }
            Source      = 'C:\Fake\dist'
            Destination = 'C:\Fake\release.zip'
            ArchiveSize = if ($Success) { [long]2048 } else { [long]0 }
            Checksum    = $null
        }
    }

    function script:New-CoverageJob {
        param(
            [string]$Name = 'Unit test coverage',
            [string]$Execute = 'C:\Fake\test\Win32\Debug\MyApp.Tests.exe',
            [string]$MapFile = 'C:\Fake\test\Win32\Debug\MyApp.Tests.map'
        )
        @{
            name           = $Name
            execute        = $Execute
            mapFile        = $MapFile
            engine         = 'DelphiCodeCoverage'
            enginePath     = ''
            sourceDir      = ''
            units          = @()
            excludeUnits   = @()
            outputDir      = 'coverage'
            formats        = @('html')
            threshold      = 0
            arguments      = @()
            timeoutSeconds = 300
            badge          = ''
        }
    }

    function script:New-CoverageResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName        = 'Coverage'
            Success         = $Success
            Duration        = [timespan]::Zero
            ExitCode        = if ($Success) { 0 } else { 5 }
            Tool            = 'delphi-coverage.ps1'
            Message         = if ($Success) { '73.4% (1842/2510 lines)' } else { 'Exit code 5' }
            Execute         = 'C:\Fake\test\Win32\Debug\MyApp.Tests.exe'
            CoveragePercent = if ($Success) { 73.4 } else { 0 }
            LinesCovered    = if ($Success) { 1842 } else { 0 }
            LinesTotal      = if ($Success) { 2510 } else { 0 }
            ThresholdMet    = $Success
            OutputDir       = 'coverage'
            Badge           = $null
        }
    }

    function script:New-CallGraphJob {
        param(
            [string]$Name = 'Source call graph',
            [string[]]$Path = @('C:\Fake\source')
        )
        @{
            name             = $Name
            path             = $Path
            engine           = 'radCallGraph'
            enginePath       = ''
            outputDir        = 'callgraph'
            formats          = @('json')
            jsonFile         = ''
            dotFile          = ''
            summaryFile      = ''
            class            = ''
            annotations      = $true
            deterministic    = $true
            graphKind        = ''
            graphVizUses     = $false
            graphVizClasses  = $false
            pasDocOptions    = @()
            projectFile      = ''
            graphVizExclude  = @()
            engineArguments  = @()
            timeoutSeconds   = 300
        }
    }

    function script:New-CallGraphResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName  = 'CallGraph'
            Success   = $Success
            Duration  = [timespan]::Zero
            ExitCode  = if ($Success) { 0 } else { 5 }
            Tool      = 'delphi-callgraph.ps1'
            Message   = if ($Success) { 'CallGraph completed: callgraph' } else { 'Exit code 5' }
            Engine    = 'radCallGraph'
            Inputs    = @('C:\Fake\source')
            OutputDir = 'callgraph'
            Formats   = @('json')
            Files     = $null
        }
    }

    function script:New-FormatJob {
        param(
            [string]$Name  = 'Format source',
            [string]$Root  = '',
            [bool]$Check   = $false,
            [string]$Engine = 'formatter'
        )
        @{
            name                    = $Name
            root                    = $Root
            engine                  = $Engine
            enginePath              = ''
            engineConfigFile        = ''
            path                    = @()
            includeFilePattern      = @()
            excludeDirectoryPattern = @()
            encoding                = ''
            createBackups           = $false
            outputLevel             = 'detailed'
            configFile              = ''
            check                   = $Check
        }
    }

    function script:New-FormatResult {
        param([bool]$Success = $true)
        [PSCustomObject]@{
            StepName    = 'Format'
            Success     = $Success
            Duration    = [timespan]::Zero
            ExitCode    = if ($Success) { 0 } else { 1 }
            Tool        = 'delphi-format.ps1'
            Message     = if ($Success) { 'Format completed' } else { 'Exit code 1' }
            ProjectFile = $null
        }
    }

    # ---------------------------------------------------------------------------

    Describe 'Invoke-DelphiCi -- unit' {

        BeforeAll {
            Mock Resolve-DelphiCiConfig  {
                script:New-MockConfig
            }
            Mock Invoke-DelphiClean      { script:New-CleanResult }
            Mock Invoke-DelphiBuild      { script:New-BuildResult }
            Mock Invoke-DelphiRun        { script:New-RunResult }
            Mock Invoke-DelphiTest       { script:New-TestResult }
            Mock Invoke-DelphiIncVer     { script:New-IncVerResult }
            Mock Invoke-DelphiCopy       { script:New-CopyResult }
            Mock Invoke-DelphiCompress   { script:New-CompressResult }
            Mock Invoke-DelphiCoverage   { script:New-CoverageResult }
            Mock Invoke-DelphiCallGraph  { script:New-CallGraphResult }
            Mock Invoke-DelphiFormat     { script:New-FormatResult }
            Mock Write-DelphiCiMessage   {}
        }

        Context 'action routing' {

            It 'runs Invoke-DelphiClean when pipeline contains Clean' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Clean'
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiClean -Times 1
            }

            It 'runs Invoke-DelphiBuild when pipeline contains Build' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 1
            }

            It 'runs Invoke-DelphiRun when pipeline contains Run' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Run' -Jobs @(script:New-RunJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -Times 1
            }

            It 'runs all three actions when pipeline is Clean,Build,Test' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob)),
                        (script:New-PipelineEntry -Action 'Run'  -Jobs @(script:New-RunJob))
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiClean -Times 1
                Should -Invoke Invoke-DelphiBuild -Times 1
                Should -Invoke Invoke-DelphiRun   -Times 1
            }

            It 'runs Invoke-DelphiTest when pipeline contains Test' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(script:New-TestJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -Times 1
            }

            It 'does not confuse Test with Run' {
                # Both actions take an `execute`, and Test was added years after
                # Run. A dispatch case that fell through to Run would still look
                # green: the executable runs, the step passes, and nothing is
                # parsed, badged or reported.
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(script:New-TestJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -Times 1
                Should -Invoke Invoke-DelphiRun  -Times 0
            }

            It 'runs Invoke-DelphiIncVer when pipeline contains IncVer' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'IncVer' -Jobs @(script:New-IncVerJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiIncVer -Times 1
            }

            It 'resolves incver file path relative to root' {
                $job = script:New-IncverJob -File 'src\versioninfo.rc'
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'IncVer' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiIncVer -ParameterFilter {
                    $File -like '*C:\Fake*versioninfo.rc*'
                }
            }

            It 'does not run Build when pipeline is only Clean' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Clean'
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 0
            }

            It 'runs Invoke-DelphiCopy when pipeline contains Copy' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Copy' -Jobs @(script:New-CopyJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiCopy -Times 1
            }

            It 'runs Invoke-DelphiCompress when pipeline contains Compress' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Compress' -Jobs @(script:New-CompressJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiCompress -Times 1
            }

            It 'runs Invoke-DelphiCoverage when pipeline contains Coverage' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Coverage' -Jobs @(script:New-CoverageJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiCoverage -Times 1
            }

            It 'runs Invoke-DelphiCallGraph when pipeline contains CallGraph' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'CallGraph' -Jobs @(script:New-CallGraphJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiCallGraph -Times 1
            }

            It 'runs Invoke-DelphiFormat when pipeline contains Format' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Format' -Jobs @(script:New-FormatJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiFormat -Times 1
            }

            It 'runs Invoke-DelphiFormat with a default job when Format has no jobs' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Format'
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiFormat -Times 1
            }

            It 'forwards -FormatRoot from the resolved CI root for a default Format job' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Format'
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiFormat -ParameterFilter {
                    $FormatRoot -eq 'C:\Fake'
                }
            }

            It 'forwards -FormatCheck when the Format job is in check mode' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Format' -Jobs @(script:New-FormatJob -Check $true)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiFormat -ParameterFilter {
                    $FormatCheck -eq $true
                }
            }

            It 'resolves a relative Format job root against the CI root' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Format' -Jobs @(script:New-FormatJob -Root 'source')
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiFormat -ParameterFilter {
                    $FormatRoot -like '*C:\Fake*source*'
                }
            }

            It 'does not run Clean when pipeline is only Build' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiClean -Times 0
            }

        }

        Context 'halt on failure' {

            It 'does not run Build when Clean fails' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                Mock Invoke-DelphiClean { script:New-CleanResult -Success $false }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 0
            }

            It 'returns Success false when an action fails' {
                Mock Invoke-DelphiClean { script:New-CleanResult -Success $false }
                $result = Invoke-DelphiCi
                $result.Success | Should -Be $false
            }

            It 'does not run Compress when Copy fails' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Copy' -Jobs @(script:New-CopyJob)),
                        (script:New-PipelineEntry -Action 'Compress' -Jobs @(script:New-CompressJob))
                    )
                }
                Mock Invoke-DelphiCopy { script:New-CopyResult -Success $false }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiCompress -Times 0
            }

            It 'does not run Build when IncVer fails' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'IncVer' -Jobs @(script:New-IncVerJob)),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                Mock Invoke-DelphiIncver { script:New-IncVerResult -Success $false }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 0
            }

            It 'does not run Build when a Format check fails' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Format' -Jobs @(script:New-FormatJob -Check $true)),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                Mock Invoke-DelphiFormat { script:New-FormatResult -Success $false }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 0
            }

            It 'does not run later actions when Build fails' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob)),
                        (script:New-PipelineEntry -Action 'Run' -Jobs @(script:New-RunJob))
                    )
                }
                Mock Invoke-DelphiBuild { script:New-BuildResult -Success $false }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -Times 0
            }

        }

        Context 'result shape' {

            It 'always returns a result object' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                $result = Invoke-DelphiCi
                $result | Should -Not -BeNullOrEmpty
            }

            It 'result Success is true when all actions succeed' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                $result = Invoke-DelphiCi
                $result.Success | Should -Be $true
            }

            It 'result Duration is a TimeSpan' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                $result = Invoke-DelphiCi
                $result.Duration | Should -BeOfType [timespan]
            }

            It 'result Steps array contains one entry per job run' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                $result = Invoke-DelphiCi
                $result.Steps.Count | Should -Be 2
            }

            It 'result Steps entries carry the step names' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Clean'),
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(script:New-BuildJob))
                    )
                }
                $result = Invoke-DelphiCi
                $result.Steps[0].StepName | Should -Be 'Clean'
                $result.Steps[1].StepName | Should -Be 'Build'
            }

        }

        Context 'clean-only without project file' {

            It 'does not require a project file when pipeline is Clean only' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Clean'
                    )
                }
                $result = Invoke-DelphiCi
                $result.Success | Should -Be $true
            }

        }

        Context 'build matrix expansion' {

            It 'expands platform x configuration matrix for a single build job' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob -Platform @('Win32', 'Win64') -Configuration @('Debug', 'Release')
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 4
            }

            It 'passes each platform/config combination to Invoke-DelphiBuild' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob -Platform @('Win32', 'Win64') -Configuration @('Debug', 'Release')
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $Platform -eq 'Win32' -and $Configuration -eq 'Debug' }
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $Platform -eq 'Win32' -and $Configuration -eq 'Release' }
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $Platform -eq 'Win64' -and $Configuration -eq 'Debug' }
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $Platform -eq 'Win64' -and $Configuration -eq 'Release' }
            }

            It 'propagates a job noConfig=true to Invoke-DelphiBuild' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob -NoConfig $true
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $NoConfig -eq $true }
            }

            It 'passes NoConfig false when the job does not set it' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { -not $NoConfig }
            }

            It 'runs multiple build jobs in sequence' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            (script:New-BuildJob -Name 'App' -ProjectFile 'C:\Fake\App.dproj'),
                            (script:New-BuildJob -Name 'Lib' -ProjectFile 'C:\Fake\Lib.dproj')
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -Times 2
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $ProjectFile -eq 'C:\Fake\App.dproj' }
                Should -Invoke Invoke-DelphiBuild -ParameterFilter { $ProjectFile -eq 'C:\Fake\Lib.dproj' }
            }

            It 'halts on first build job failure' {
                Mock Invoke-DelphiBuild { script:New-BuildResult -Success $false }
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            (script:New-BuildJob -Name 'A' -ProjectFile 'C:\Fake\A.dproj'),
                            (script:New-BuildJob -Name 'B' -ProjectFile 'C:\Fake\B.dproj')
                        )
                    )
                }
                $result = Invoke-DelphiCi
                $result.Success | Should -Be $false
                Should -Invoke Invoke-DelphiBuild -Times 1
            }

            It 'resolves relative projectFile paths from the CI root' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob -ProjectFile 'Source\App.dproj'
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter {
                    $ProjectFile -eq 'C:\Fake\Source\App.dproj'
                }
            }

        }

        Context 'diagnostic gates -- failOnWarning / failOnHint' {

            # Issue #24. Neither engine fails a build on a warning, so these keys are the only thing
            # that can enforce a "zero diagnostics" standard through this module. Each test below
            # pairs a count with a gate setting, because the pair is the behaviour -- a test that
            # only ever set the gate ON could not tell a working gate from one that always fails.

            # The settings travel through SCRIPT-SCOPED variables, not through this function's
            # parameters: Pester evaluates a Mock's script block when the mock is INVOKED, by which
            # time a helper's locals are long out of scope ("The variable '$FailOnWarning' cannot be
            # retrieved because it has not been set" -- measured, on the first run of these tests).
            #
            # And each mock builds a FRESH result rather than returning one captured object,
            # deliberately: the gate under test REWRITES .Success and .Message on the result it is
            # given, so a shared instance would carry one test's mutation into the next call.
            function script:New-GatedPipeline {
                param([int]$Warnings = 0, [int]$Hints = 0, [bool]$FailOnWarning = $false, [bool]$FailOnHint = $false)
                $script:gateWarnings      = $Warnings
                $script:gateHints         = $Hints
                $script:gateFailOnWarning = $FailOnWarning
                $script:gateFailOnHint    = $FailOnHint
                Mock Invoke-DelphiBuild { script:New-BuildResult -Warnings $script:gateWarnings -Hints $script:gateHints }
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob -FailOnWarning $script:gateFailOnWarning -FailOnHint $script:gateFailOnHint
                        )),
                        (script:New-PipelineEntry -Action 'Run' -Jobs @(script:New-RunJob))
                    )
                }
            }

            It 'fails the run when failOnWarning is set and the build reported warnings' {
                script:New-GatedPipeline -Warnings 2 -FailOnWarning $true
                (Invoke-DelphiCi).Success | Should -Be $false
            }

            It 'passes when warnings are reported and failOnWarning is not set' {
                script:New-GatedPipeline -Warnings 2 -FailOnWarning $false
                (Invoke-DelphiCi).Success | Should -Be $true
            }

            It 'passes when failOnWarning is set and the build was clean' {
                script:New-GatedPipeline -Warnings 0 -FailOnWarning $true
                (Invoke-DelphiCi).Success | Should -Be $true
            }

            It 'fails the run when failOnHint is set and the build reported hints' {
                script:New-GatedPipeline -Hints 3 -FailOnHint $true
                (Invoke-DelphiCi).Success | Should -Be $false
            }

            It 'does not gate hints when only failOnWarning is set' {
                # The engine asymmetry made executable: under DCCBuild the counts are disjoint, so a
                # hint does NOT reach the warning gate. (Under MSBuild the engine has already folded
                # hints into Warnings before this code sees them, which is why that case needs no
                # separate branch here.)
                script:New-GatedPipeline -Hints 3 -FailOnWarning $true
                (Invoke-DelphiCi).Success | Should -Be $true
            }

            It 'stops the pipeline, so a later action does not run' {
                script:New-GatedPipeline -Warnings 1 -FailOnWarning $true
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -Times 0
            }

            It 'marks the failing STEP as unsuccessful, not just the overall run' {
                # A step reporting Success while the run fails is a reporting defect: tools/delphi-ci.ps1
                # maps the overall result to an exit code, and anything reading Steps would disagree
                # with it.
                script:New-GatedPipeline -Warnings 2 -FailOnWarning $true
                $step = @((Invoke-DelphiCi).Steps | Where-Object { $_.StepName -eq 'Build' })[0]
                $step.Success | Should -Be $false
            }

            It 'names the counts in the failing step message' {
                script:New-GatedPipeline -Warnings 2 -Hints 3 -FailOnWarning $true -FailOnHint $true
                $step = @((Invoke-DelphiCi).Steps | Where-Object { $_.StepName -eq 'Build' })[0]
                $step.Message | Should -BeLike '*2 warning(s)*'
                $step.Message | Should -BeLike '*3 hint(s)*'
            }

            It 'leaves ExitCode as the tool returned it' {
                # The compiler succeeded; the GATE failed. Faking a non-zero exit code would
                # misreport what the tool did, so Success and ExitCode deliberately disagree here.
                script:New-GatedPipeline -Warnings 2 -FailOnWarning $true
                $step = @((Invoke-DelphiCi).Steps | Where-Object { $_.StepName -eq 'Build' })[0]
                $step.ExitCode | Should -Be 0
            }

            It 'does not relabel a genuine build failure as a gate failure' {
                Mock Invoke-DelphiBuild { script:New-BuildResult -Success $false -Warnings 2 }
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @(
                            script:New-BuildJob -FailOnWarning $true
                        )
                    )
                }
                $step = @((Invoke-DelphiCi).Steps | Where-Object { $_.StepName -eq 'Build' })[0]
                $step.Message | Should -Be 'Exit code 5'
            }

        }

        Context 'multiple run jobs' {

            It 'runs multiple run jobs in sequence' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Run' -Jobs @(
                            (script:New-RunJob -Name 'Win32' -Execute 'C:\Fake\Win32\App.Tests.exe'),
                            (script:New-RunJob -Name 'Win64' -Execute 'C:\Fake\Win64\App.Tests.exe')
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -Times 2
            }

            It 'passes execute target to Invoke-DelphiRun for each job' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Run' -Jobs @(
                            (script:New-RunJob -Name 'Win32' -Execute 'C:\Fake\Win32\App.Tests.exe'),
                            (script:New-RunJob -Name 'Win64' -Execute 'C:\Fake\Win64\App.Tests.exe')
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -ParameterFilter { $Execute -eq 'C:\Fake\Win32\App.Tests.exe' }
                Should -Invoke Invoke-DelphiRun -ParameterFilter { $Execute -eq 'C:\Fake\Win64\App.Tests.exe' }
            }

            It 'resolves relative execute paths from the CI root' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Run' -Jobs @(
                            script:New-RunJob -Execute 'Tests\Win32\App.Tests.exe'
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -ParameterFilter {
                    $Execute -eq 'C:\Fake\Tests\Win32\App.Tests.exe'
                }
            }

        }

        Context 'test jobs' {

            It 'runs multiple test jobs in sequence' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(
                            (script:New-TestJob -Name 'Win32' -Execute 'C:\Fake\Win32\App.Tests.exe'),
                            (script:New-TestJob -Name 'Win64' -Execute 'C:\Fake\Win64\App.Tests.exe')
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -Times 2
                Should -Invoke Invoke-DelphiTest -ParameterFilter { $Execute -eq 'C:\Fake\Win32\App.Tests.exe' }
                Should -Invoke Invoke-DelphiTest -ParameterFilter { $Execute -eq 'C:\Fake\Win64\App.Tests.exe' }
            }

            It 'resolves a relative execute path from the CI root' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(
                            script:New-TestJob -Execute 'Tests\Win32\App.Tests.exe'
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -ParameterFilter {
                    $Execute -eq 'C:\Fake\Tests\Win32\App.Tests.exe'
                }
            }

            It 'resolves every relative output path from the CI root' {
                # The badge, README and report are written where the CONFIG
                # says, not where the test executable happens to live. Leaving
                # one of them relative would resolve it against the caller's
                # current directory, so a CI run would publish the badge
                # somewhere nobody looks and still report success.
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(
                            script:New-TestJob `
                                -ResultsFile 'dist\results.xml' `
                                -Badge       'docs\tests.svg' `
                                -Readme      'README.md' `
                                -Summary     'docs\test-summary.md'
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -ParameterFilter {
                    $TestResultsFile -eq 'C:\Fake\dist\results.xml' -and
                    $TestBadge       -eq 'C:\Fake\docs\tests.svg'   -and
                    $TestReadme      -eq 'C:\Fake\README.md'        -and
                    $TestSummary     -eq 'C:\Fake\docs\test-summary.md'
                }
            }

            It 'leaves a rooted output path alone' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(
                            script:New-TestJob -Badge 'D:\artifacts\tests.svg'
                        )
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -ParameterFilter { $TestBadge -eq 'D:\artifacts\tests.svg' }
            }

            It 'forwards an unset output path as empty rather than as the root' {
                # Join-Path 'C:\Fake' '' yields 'C:\Fake\', which the tool would
                # take as a badge path and reject. An absent path must stay
                # absent all the way down.
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(script:New-TestJob)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -ParameterFilter {
                    [string]::IsNullOrEmpty($TestBadge)   -and
                    [string]::IsNullOrEmpty($TestReadme)  -and
                    [string]::IsNullOrEmpty($TestSummary) -and
                    [string]::IsNullOrEmpty($TestResultsFile)
                }
            }

            It 'forwards the test job fields to Invoke-DelphiTest' {
                $job = script:New-TestJob -Arguments '--hidebanner --consolemode:Quiet'
                $job['timeoutSeconds'] = 600
                $job['summaryLevel']   = 'compact'
                $job['summaryTitle']   = 'MyApp'
                $job['badgeLabel']     = 'tests'
                $job['includeTimes']   = $true
                $job['failOnIgnored']  = $true
                $job['allowFailure']   = $true
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiTest -ParameterFilter {
                    $TestArguments      -eq '--hidebanner --consolemode:Quiet' -and
                    $TestTimeoutSeconds -eq 600       -and
                    $TestSummaryLevel   -eq 'compact' -and
                    $TestSummaryTitle   -eq 'MyApp'   -and
                    $TestBadgeLabel     -eq 'tests'   -and
                    $TestIncludeTimes   -eq $true     -and
                    $TestFailOnIgnored  -eq $true     -and
                    $TestAllowFailure   -eq $true
                }
            }

            # Invoke-DelphiCi catches a dispatch throw and turns it into
            # Success=$false plus an ERROR message, so these assert the REPORTED
            # outcome. Asserting Should -Throw would fail here for the wrong
            # reason -- and asserting only Success would pass even if the
            # pipeline had silently skipped the action.

            It 'fails without running the tool when a Test entry has no jobs' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test'
                    )
                }
                (Invoke-DelphiCi).Success | Should -Be $false
                Should -Invoke Invoke-DelphiTest -Times 0
                Should -Invoke Write-DelphiCiMessage -ParameterFilter {
                    $Level -eq 'ERROR' -and $Message -like '*No test jobs defined*'
                }
            }

            It 'fails without running the tool when a Test job has no execute target' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(script:New-TestJob -Execute '')
                    )
                }
                (Invoke-DelphiCi).Success | Should -Be $false
                Should -Invoke Invoke-DelphiTest -Times 0
                Should -Invoke Write-DelphiCiMessage -ParameterFilter {
                    # Named for the TEST action: Run's guard throws the same
                    # sentence, so an unqualified match would pass if the job
                    # had been dispatched to the wrong case.
                    $Level -eq 'ERROR' -and $Message -like "*Test job*has no execute target*"
                }
            }

            It 'halts the pipeline when a test job fails' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        (script:New-PipelineEntry -Action 'Test' -Jobs @(script:New-TestJob)),
                        (script:New-PipelineEntry -Action 'Copy' -Jobs @(script:New-CopyJob))
                    )
                }
                Mock Invoke-DelphiTest { script:New-TestResult -Success $false }
                $result = Invoke-DelphiCi
                $result.Success | Should -Be $false
                Should -Invoke Invoke-DelphiCopy -Times 0
            }

            It 'records the test step in the result with its counts' {
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Test' -Jobs @(script:New-TestJob)
                    )
                }
                $step = @((Invoke-DelphiCi).Steps | Where-Object { $_.StepName -eq 'Test' })[0]
                $step.Success  | Should -Be $true
                $step.Passed   | Should -Be 12
                $step.PassRate | Should -Be 100.0
            }

        }

        Context 'parameter forwarding' {

            It 'passes build job fields to Invoke-DelphiBuild' {
                $job = script:New-BuildJob
                $job['verbosity'] = 'minimal'
                $job['target'] = 'Rebuild'
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter {
                    $BuildVerbosity -eq 'minimal' -and $BuildTarget -eq 'Rebuild'
                }
            }

            It 'forwards toolchain.rootDir to Invoke-DelphiBuild as -ToolchainRootDir' {
                $job = script:New-BuildJob
                $job['toolchain'] = @{ version = 'Latest'; rootDir = 'G:\radprogrammer\rad-buildfiles-d28.11-Alexandria' }
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter {
                    $ToolchainRootDir -eq 'G:\radprogrammer\rad-buildfiles-d28.11-Alexandria'
                }
            }

            It 'forwards a pinned toolchain.version to Invoke-DelphiBuild as -Toolchain (#30)' {
                # This is the documented surface for "Pin the Delphi version", and
                # the value has to arrive intact -- spaces included -- for the
                # pinned resolution path to have anything to resolve.
                $job = script:New-BuildJob
                $job['toolchain'] = @{ version = 'Delphi 13 Florence' }
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter {
                    $Toolchain -eq 'Delphi 13 Florence'
                }
            }

            It 'forwards an empty -ToolchainRootDir when the job has no toolchain.rootDir' {
                $job = script:New-BuildJob
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Build' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiBuild -ParameterFilter {
                    [string]::IsNullOrEmpty($ToolchainRootDir)
                }
            }

            It 'passes run job fields to Invoke-DelphiRun' {
                $job = script:New-RunJob
                $job['timeoutSeconds'] = 30
                $job['arguments'] = @('--verbose')
                Mock Resolve-DelphiCiConfig {
                    script:New-MockConfig -Pipeline @(
                        script:New-PipelineEntry -Action 'Run' -Jobs @($job)
                    )
                }
                Invoke-DelphiCi
                Should -Invoke Invoke-DelphiRun -ParameterFilter {
                    $TimeoutSeconds -eq 30
                }
            }

        }

    }

    Describe 'Invoke-DelphiCi -- integration' {

        It 'cleans and builds ConsoleProject with default steps' {
            $root  = [System.IO.Path]::GetFullPath(
                (Join-Path $PSScriptRoot '..\..' 'Examples\ConsoleProjectGroup')
            )
            $dproj = [System.IO.Path]::GetFullPath(
                (Join-Path $PSScriptRoot '..\..' 'Examples\ConsoleProjectGroup\Source\ConsoleProject.dproj')
            )
            $result = Invoke-DelphiCi -Root $root -ProjectFile $dproj
            $result.Success       | Should -Be $true
            $result.Steps.Count   | Should -Be 2
            $result.Steps[0].StepName | Should -Be 'Clean'
            $result.Steps[1].StepName | Should -Be 'Build'
            $result.Steps[0].Success  | Should -Be $true
            $result.Steps[1].Success  | Should -Be $true
        }

    }

    # -------------------------------------------------------------------------
    # THE TEST STEP, AGAINST A REAL DUNITX EXECUTABLE.
    #
    # Every assertion about argument passing elsewhere in this suite inspects the
    # string the wrapper BUILT. That is not the same claim: `pwsh -File` reads an
    # argument beginning with '-' as a parameter name, so a string that looks
    # right can still fail to bind -- and a binding failure exits 0, which reads
    # as a clean pass. These two cases put a real DUnitX exe on the other end and
    # let it answer, which is the only way to prove the arguments arrived.
    # -------------------------------------------------------------------------

    Describe 'Invoke-DelphiTest -- integration' {

        BeforeAll {
            # The example test project activates the TestInsight runner unless CI
            # is defined, and the TestInsight path writes no XML and exits 0. Any
            # Debug exe left in the tree by the IDE is therefore the wrong subject
            # -- so it is rebuilt here with the define, into the project's own
            # output directory.
            $script:TestsDproj = [System.IO.Path]::GetFullPath(
                (Join-Path $PSScriptRoot '..\..' 'examples\ConsoleProjectGroup\Tests\ConsoleProject.Tests.dproj')
            )
            $script:TestsExe = [System.IO.Path]::GetFullPath(
                (Join-Path $PSScriptRoot '..\..' 'examples\ConsoleProjectGroup\Tests\Win32\Debug\ConsoleProject.Tests.exe')
            )
            $script:BuildResult = Invoke-DelphiBuild -ProjectFile $script:TestsDproj -Defines CI -BuildVerbosity minimal
        }

        It 'built the DUnitX test project these cases run against' {
            # Anti-vacuity. Without this, a toolchain problem would surface as
            # both cases below failing on "results file not found" -- which is
            # also what a genuine argument-passing defect looks like.
            $script:BuildResult.Success | Should -Be $true -Because 'the integration cases need a CI-defined test executable'
            $script:TestsExe | Should -Exist
        }

        It 'runs the suite and reports parsed counts, a badge and a report' {
            $results = Join-Path $TestDrive 'results.xml'
            $badge   = Join-Path $TestDrive 'tests.svg'
            $summary = Join-Path $TestDrive 'test-summary.md'

            $result = Invoke-DelphiTest -Execute $script:TestsExe `
                -TestResultsFile $results -TestArguments '--hidebanner --consolemode:Quiet' `
                -TestBadge $badge -TestSummary $summary

            $result.Success  | Should -Be $true
            $result.ExitCode | Should -Be 0
            $result.Status   | Should -Be 'passing'
            $result.Format   | Should -Be 'NUnit2'
            $result.Total    | Should -BeGreaterThan 0 -Because 'a suite that executed nothing must not report a pass'
            $result.Passed   | Should -Be $result.Total
            $results | Should -Exist
            $badge   | Should -Exist
            $summary | Should -Exist
            (Get-Content -LiteralPath $summary -Raw) | Should -Match '(?m)^\*\*PASSED\*\* --'
        }

        It 'fails the step when the executable rejects an argument, and repoints the badge' {
            # MEASURED: DUnitX answers '--consolemode:NotAMode' with "Error
            # setting option : consolemode to NotAMode", prints its usage and
            # exits 100 -- so the option reached the exe by name. The step must
            # fail, and the badge must stop saying what the previous green run
            # said, or a stale badge outlives the failure that invalidated it.
            $badge = Join-Path $TestDrive 'stale.svg'

            $good = Invoke-DelphiTest -Execute $script:TestsExe `
                -TestResultsFile (Join-Path $TestDrive 'good.xml') `
                -TestArguments '--hidebanner --consolemode:Quiet' -TestBadge $badge
            $good.Success | Should -Be $true
            # The badge MESSAGE is the count, not the status word: a green run
            # reads 'N passed'. Asserting the word 'passing' would also have held
            # for the error badge, which does not contain it either.
            (Get-Content -LiteralPath $badge -Raw) | Should -Match '\d+ passed'

            $bad = Invoke-DelphiTest -Execute $script:TestsExe `
                -TestResultsFile (Join-Path $TestDrive 'bad.xml') `
                -TestArguments '--consolemode:NotAMode' -TestBadge $badge -ErrorAction SilentlyContinue

            $bad.Success | Should -Be $false
            $bad.Status  | Should -Be 'error'
            $bad.Total   | Should -Be 0
            (Join-Path $TestDrive 'bad.xml') | Should -Not -Exist -Because 'the exe never ran a test, so there is nothing to have written'
            (Get-Content -LiteralPath $badge -Raw) | Should -Match 'error'
            (Get-Content -LiteralPath $badge -Raw) | Should -Not -Match '\d+ passed'
        }

    }

}
