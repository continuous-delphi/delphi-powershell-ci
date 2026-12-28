#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.7.0' }

Import-Module ([System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'source' 'Delphi.PowerShell.CI.psm1'))) -Force

InModuleScope 'Delphi.PowerShell.CI' {

    # The JSON delphi-test.ps1 writes to -OutputFile. Only the keys the wrapper
    # reads are listed; it reads every one of them defensively, so a shape that
    # drifts must surface as a changed RESULT here rather than as a throw.
    function script:New-TestToolJson {
        param(
            [string]$Status   = 'passing',
            [int]$Total       = 12,
            [int]$Passed      = 12,
            [int]$Failed      = 0,
            [int]$Errors      = 0,
            [int]$Ignored     = 0,
            [int]$Executed    = 12,
            [double]$PassRate = 100.0,
            [string]$Message  = '12 passed'
        )
        $payload = [ordered]@{
            ok              = ($Failed -eq 0 -and $Errors -eq 0)
            status          = $Status
            format          = 'NUnit2'
            total           = $Total
            passed          = $Passed
            failed          = $Failed
            errors          = $Errors
            ignored         = $Ignored
            executed        = $Executed
            passRate        = $PassRate
            durationSeconds = 0.211
            fixtureCount    = 3
            failures        = @(
                foreach ($i in 1..$Failed) {
                    [ordered]@{ fixture = 'TMyFixture'; name = "Test$i"; result = 'Failure'; message = 'assertion failed'; stackTrace = '' }
                }
            )
            message         = $Message
        }
        return ($payload | ConvertTo-Json -Depth 6)
    }

    Describe 'Invoke-DelphiTest -- unit' {

        BeforeAll {
            Mock Invoke-BundledTool    { [PSCustomObject]@{ ExitCode = 0; Success = $true } }
            Mock Write-DelphiCiMessage {}
            Mock Get-Content           { script:New-TestToolJson }
            Mock Remove-Item           {}
        }

        Context 'step result shape' {

            It 'StepName is Test' {
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').StepName | Should -Be 'Test'
            }

            It 'Tool is delphi-test.ps1' {
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').Tool | Should -Be 'delphi-test.ps1'
            }

            It 'Duration is a TimeSpan' {
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').Duration | Should -BeOfType [timespan]
            }

            It 'Execute is echoed back in the result' {
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').Execute | Should -Be 'C:\Fake\App.Tests.exe'
            }

            It 'carries every property a caller may dereference' {
                # Set-StrictMode -Version Latest makes a missing property throw
                # where it is READ, in Invoke-DelphiCi's reporting or in a
                # caller's script, not here. So the property set is asserted
                # explicitly rather than left to whichever test happens to touch
                # one of them (#23).
                $expected = @(
                    'StepName', 'Success', 'Duration', 'ExitCode', 'Tool', 'Message', 'Execute',
                    'Status', 'Format', 'Total', 'Passed', 'Failed', 'Errors', 'Ignored',
                    'Executed', 'PassRate', 'DurationSeconds', 'FixtureCount', 'Failures',
                    'Badge', 'Readme', 'Summary'
                )
                $actual  = @((Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').PSObject.Properties.Name)
                $missing = @($expected | Where-Object { $_ -notin $actual })
                @($missing) | Should -BeNullOrEmpty -Because "a caller dereferencing these under StrictMode would throw: $(@($missing) -join ', ')"
            }

            It 'reports the counts read back from the tool' {
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                $result.Status          | Should -Be 'passing'
                $result.Format          | Should -Be 'NUnit2'
                $result.Total           | Should -Be 12
                $result.Passed          | Should -Be 12
                $result.Executed        | Should -Be 12
                $result.PassRate        | Should -Be 100.0
                $result.FixtureCount    | Should -Be 3
                $result.DurationSeconds | Should -Be 0.211
            }

            It 'reports the failed tests read back from the tool' {
                Mock Get-Content { script:New-TestToolJson -Status 'failing' -Passed 10 -Failed 2 -Message '2 failed' }
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                $result.Failed            | Should -Be 2
                @($result.Failures).Count | Should -Be 2
                $result.Failures[0].name  | Should -Be 'Test1'
            }

            It 'leaves Badge, Readme and Summary null when not requested' {
                # Null rather than '' so a report generator can test them with a
                # plain truthiness check without an empty path reading as "set".
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                $result.Badge   | Should -BeNullOrEmpty
                $result.Readme  | Should -BeNullOrEmpty
                $result.Summary | Should -BeNullOrEmpty
            }

            It 'echoes the published artefact paths back when they were requested' {
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' `
                    -TestBadge   'C:\Fake\docs\tests.svg' `
                    -TestReadme  'C:\Fake\README.md' `
                    -TestSummary 'C:\Fake\docs\test-summary.md'
                $result.Badge   | Should -Be 'C:\Fake\docs\tests.svg'
                $result.Readme  | Should -Be 'C:\Fake\README.md'
                $result.Summary | Should -Be 'C:\Fake\docs\test-summary.md'
            }

        }

        Context 'success and failure' {

            It 'Success is true when the tool exits 0' {
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').Success | Should -Be $true
            }

            It 'Success is false when the tool reports failing tests' {
                Mock Invoke-BundledTool { [PSCustomObject]@{ ExitCode = 1; Success = $false } }
                Mock Get-Content { script:New-TestToolJson -Status 'failing' -Passed 10 -Failed 2 -Message '2 failed' }
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').Success | Should -Be $false
            }

            It 'ExitCode reflects the tool exit code on failure' {
                Mock Invoke-BundledTool { [PSCustomObject]@{ ExitCode = 3; Success = $false } }
                (Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe').ExitCode | Should -Be 3
            }

            It 'Success is false when no result file came back, even on exit 0' {
                # THE CASE THIS STEP EXISTS FOR. delphi-test writes its result
                # file on every path including each error exit, so an absent one
                # means nothing about the run can be confirmed. Taking the exit
                # code alone would report a green step for a run that produced no
                # evidence -- #26's failure mode, one layer up.
                Mock Invoke-BundledTool { [PSCustomObject]@{ ExitCode = 0; Success = $true } }
                Mock Get-Content { throw 'file not found' }
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                $result.Success | Should -Be $false
                $result.Status  | Should -Be 'error'
                $result.Message | Should -BeLike '*No readable result file*'
            }

            It 'Success is true when the tool exits 0 under -TestAllowFailure' {
                # allowFailure is the tool's own gate: it publishes the badge and
                # the report, records the failures, and exits 0 on purpose. The
                # counts must still show the failures.
                Mock Invoke-BundledTool { [PSCustomObject]@{ ExitCode = 0; Success = $true } }
                Mock Get-Content { script:New-TestToolJson -Status 'failing' -Passed 10 -Failed 2 -Message '2 failed' }
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestAllowFailure $true
                $result.Success | Should -Be $true
                $result.Failed  | Should -Be 2
                $result.Status  | Should -Be 'failing'
            }

        }

        Context 'WhatIf' {

            It 'does not invoke the tool when -WhatIf is set' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -WhatIf
                Should -Invoke Invoke-BundledTool -Times 0
            }

            It 'still returns the full property set when -WhatIf is set' {
                $result = Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -WhatIf
                $result.StepName | Should -Be 'Test'
                $result.Success  | Should -Be $true
                $result.Status   | Should -Be 'whatif'
                $result.Total    | Should -Be 0
            }

        }

        Context 'argument passing' {

            It 'invokes delphi-test.ps1' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                Should -Invoke Invoke-BundledTool -ParameterFilter { $ToolName -eq 'delphi-test.ps1' }
            }

            It 'passes -Execute and its value' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $i = [array]::IndexOf($Arguments, '-Execute')
                    $i -ge 0 -and $Arguments[$i + 1] -eq 'C:\Fake\App.Tests.exe'
                }
            }

            It 'always passes -OutputFile so the result can be read back' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                Should -Invoke Invoke-BundledTool -ParameterFilter { $Arguments -contains '-OutputFile' }
            }

            It 'passes -TimeoutSeconds, -SummaryLevel and -BadgeLabel on every call' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestTimeoutSeconds 60
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $t = [array]::IndexOf($Arguments, '-TimeoutSeconds')
                    $s = [array]::IndexOf($Arguments, '-SummaryLevel')
                    $b = [array]::IndexOf($Arguments, '-BadgeLabel')
                    $t -ge 0 -and $Arguments[$t + 1] -eq '60' -and
                    $s -ge 0 -and $Arguments[$s + 1] -eq 'detailed' -and
                    $b -ge 0 -and $Arguments[$b + 1] -eq 'DUnitX'
                }
            }

            It 'passes the output paths through' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' `
                    -TestResultsFile  'C:\Fake\out\results.xml' `
                    -TestBadge        'C:\Fake\docs\tests.svg' `
                    -TestReadme       'C:\Fake\README.md' `
                    -TestSummary      'C:\Fake\docs\test-summary.md' `
                    -TestSummaryTitle 'MyApp'
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $Arguments -contains '-ResultsFile'  -and $Arguments -contains 'C:\Fake\out\results.xml' -and
                    $Arguments -contains '-Badge'        -and $Arguments -contains 'C:\Fake\docs\tests.svg' -and
                    $Arguments -contains '-Readme'       -and $Arguments -contains 'C:\Fake\README.md' -and
                    $Arguments -contains '-Summary'      -and $Arguments -contains 'C:\Fake\docs\test-summary.md' -and
                    $Arguments -contains '-SummaryTitle' -and $Arguments -contains 'MyApp'
                }
            }

            It 'omits the optional path switches entirely when they are empty' {
                # An empty string handed to `pwsh -File` arrives as a '' VALUE,
                # which the tool would then try to resolve as a path. The switch
                # has to be absent, not present-and-blank.
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $Arguments -notcontains '-ResultsFile'  -and
                    $Arguments -notcontains '-Badge'        -and
                    $Arguments -notcontains '-Readme'       -and
                    $Arguments -notcontains '-Summary'      -and
                    $Arguments -notcontains '-SummaryTitle' -and
                    $Arguments -notcontains ''
                }
            }

            It 'passes the boolean gates as bare switches only when set' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe'
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $Arguments -notcontains '-IncludeTimes' -and
                    $Arguments -notcontains '-FailOnIgnored' -and
                    $Arguments -notcontains '-AllowFailure'
                }

                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestIncludeTimes $true -TestFailOnIgnored $true -TestAllowFailure $true
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $Arguments -contains '-IncludeTimes' -and
                    $Arguments -contains '-FailOnIgnored' -and
                    $Arguments -contains '-AllowFailure'
                }
            }

        }

        Context 'test-executable arguments cross the process boundary as an environment variable' {

            # THE TRAP. Invoke-BundledTool launches the tool with `pwsh -File`,
            # and under -File PowerShell reads any argument starting with '-' as
            # a PARAMETER NAME. Every DUnitX option starts with '-', so passing
            # them on the command line fails to bind -- and a binding failure
            # exits 0, which the parent reads as a clean pass. Measured, with
            # '--hidebanner' reported as "Missing an argument for parameter
            # 'Arguments'". Same mechanism and same fix as
            # DELPHI_COVERAGE_ARGS in Invoke-DelphiCoverage.ps1.

            It 'sets DELPHI_TEST_ARGS for the child' {
                # Captured INSIDE the mock, not in a -ParameterFilter: the filter
                # runs when Should -Invoke does, by which point the step's
                # finally block has already cleared the variable -- so a filter
                # reading it would assert on the cleanup, not on what the child
                # saw, and would fail for the wrong reason.
                $script:SeenArgs = '<never called>'
                Mock Invoke-BundledTool {
                    $script:SeenArgs = $env:DELPHI_TEST_ARGS
                    [PSCustomObject]@{ ExitCode = 0; Success = $true }
                }

                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestArguments '--hidebanner --consolemode:Quiet'

                $script:SeenArgs | Should -Be '--hidebanner --consolemode:Quiet'
            }

            It 'keeps them off the command line' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestArguments '--hidebanner --consolemode:Quiet'
                Should -Invoke Invoke-BundledTool -ParameterFilter {
                    $Arguments -notcontains '-Arguments' -and
                    -not @($Arguments | Where-Object { $_ -like '--*' })
                }
            }

            It 'clears DELPHI_TEST_ARGS afterwards so it cannot leak into the next step' {
                Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestArguments '--hidebanner'
                $env:DELPHI_TEST_ARGS | Should -BeNullOrEmpty
            }

            It 'clears DELPHI_TEST_ARGS even when the tool throws' {
                Mock Invoke-BundledTool { throw 'tool blew up' }
                { Invoke-DelphiTest -Execute 'C:\Fake\App.Tests.exe' -TestArguments '--hidebanner' } | Should -Throw
                $env:DELPHI_TEST_ARGS | Should -BeNullOrEmpty
            }

        }

    }

}
