#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.7.0' }

<#
    Tests for Resolve-PinnedToolchain -- the pinned -Toolchain path (#30).

    Two layers, deliberately:

    1. Against a STUB delphi-inspect in a temp bundled-tools dir, so every
       readiness outcome can be produced on any machine, including ones that
       cannot exist on the dev box (a partialInstall with a specific component
       missing). The stub is a real script run as a real subprocess, so the JSON
       round-trip and argument passing are exercised, not faked. It also records
       the arguments it received, which is how the -ListInstalled call's own
       arguments are asserted.

    2. Against the REAL bundled delphi-inspect for the outcomes that are
       deterministic everywhere -- an unknown alias, and a version whose dataset
       entry makes the request notApplicable (Delphi 7 can never do MSBuild).
       These are what keep the stub honest: a stub that drifted from the real
       envelope shape would pass layer 1 and fail here.

    The 'ready' outcome is covered end to end by the integration test in
    Invoke-DelphiBuild.Tests.ps1, which needs an actual installation.
#>

Import-Module ([System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'source' 'Delphi.PowerShell.CI.psm1'))) -Force

InModuleScope 'Delphi.PowerShell.CI' {

    Describe 'Resolve-PinnedToolchain -- against a stub inspect' {

        BeforeAll {
            # Writes a fake delphi-inspect.ps1 that answers -Resolve with a fixed
            # entry and -ListInstalled with the supplied installation object,
            # then points the module's bundled-tools dir at it. Returns the path
            # of the file the stub appends its received arguments to.
            function New-StubInspect {
                [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '',
                    Justification = 'Test helper; it only writes into $TestDrive, which Pester discards after the run.')]
                [CmdletBinding()]
                param(
                    [Parameter(Mandatory)][string]$Name,
                    [Parameter(Mandatory)][string]$InstallationJson,
                    [string]$ResolveJson = '{"ok":true,"command":"resolve","tool":{"name":"delphi-inspect","version":"stub"},"result":{"verDefine":"VER370","productName":"Delphi 13 Florence","aliases":["Florence"]}}'
                )
                $dir = Join-Path $TestDrive $Name
                $null = New-Item -ItemType Directory -Path $dir -Force
                $argLog = Join-Path $dir 'args.log'

                # Single-quoted here-string: nothing below is expanded by the
                # test, every $ belongs to the stub itself.
                $body = @'
param(
  [switch]$Resolve, [switch]$ListInstalled, [switch]$DetectLatest, [switch]$Locate,
  [string]$Name, [string]$Platform, [string]$BuildSystem, [string[]]$Readiness, [string]$Format
)
# $MyInvocation.Line is EMPTY under `pwsh -File`, so the received arguments are
# recorded from the bound parameters instead.
Add-Content -LiteralPath '__ARGLOG__' -Value ((
  $PSBoundParameters.GetEnumerator() | Sort-Object Key | ForEach-Object { "-$($_.Key) $($_.Value)" }
) -join ' ')
if ($Resolve)       { Write-Output '__RESOLVE__'; exit 0 }
if ($ListInstalled) { Write-Output '__LIST__';    exit 0 }
exit 1
'@
                $list = '{"ok":true,"command":"listInstalled","tool":{"name":"delphi-inspect","version":"stub"},"result":{"platform":"Win32","buildSystem":"MSBuild","installations":[' + $InstallationJson + ']}}'
                $body = $body.Replace('__ARGLOG__', $argLog).Replace('__RESOLVE__', $ResolveJson).Replace('__LIST__', $list)

                Set-Content -LiteralPath (Join-Path $dir 'delphi-inspect.ps1') -Value $body -Encoding UTF8NoBOM
                $script:BundledToolsDir = $dir
                return $argLog
            }

            $script:savedToolsDir = $script:BundledToolsDir
        }

        AfterAll {
            $script:BundledToolsDir = $script:savedToolsDir
        }

        It 'returns the rootDir of a ready installation' {
            $null = New-StubInspect -Name 'ready' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"ready","registryFound":true,
 "rootDir":"C:\\Delphi\\RADStudio37\\","rootDirExists":true,
 "compilerPath":"C:\\Delphi\\RADStudio37\\bin\\dcc32.exe","compilerFound":true,"cfgFound":true}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success     | Should -Be $true
            $result.RootDir     | Should -Be 'C:\Delphi\RADStudio37\'
            $result.VerDefine   | Should -Be 'VER370'
            $result.ProductName | Should -Be 'Delphi 13 Florence'
            $result.Message     | Should -BeNullOrEmpty
        }

        It 'asks -ListInstalled for the requested platform and build system, across all readiness states' {
            # The gate is only as good as the question: assessing readiness for
            # the wrong platform, or filtering to ready-only, would make the
            # specific diagnostics below unreachable.
            $argLog = New-StubInspect -Name 'args' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"ready","rootDir":"C:\\D\\","rootDirExists":true,"compilerFound":true,"cfgFound":true}
'@
            $null = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win64' -BuildSystem 'DCC'

            $lines = @(Get-Content -LiteralPath $argLog)
            $lines.Count | Should -Be 2 -Because 'resolution is one -Resolve call followed by one -ListInstalled call'
            $lines[0] | Should -Match '-Resolve'
            $lines[0] | Should -Match '-Name Florence'
            $lines[1] | Should -Match '-ListInstalled'
            $lines[1] | Should -Match '-Platform Win64'
            $lines[1] | Should -Match '-BuildSystem DCC'
            $lines[1] | Should -Match '-Readiness all'
        }

        It 'reports a notFound version by name instead of an exit code' {
            $null = New-StubInspect -Name 'notfound' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"notFound","registryFound":false,
 "rootDir":null,"rootDirExists":null,"compilerPath":null,"compilerFound":null,"cfgFound":null}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.RootDir | Should -BeNullOrEmpty
            $result.Message | Should -BeLike '*Delphi 13 Florence (VER370)*not installed*'
            $result.Message | Should -BeLike '*-ToolchainRootDir*'
        }

        It 'reports a notApplicable platform/build-system combination' {
            $null = New-StubInspect -Name 'notapplicable' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"notApplicable","registryFound":null,
 "rootDir":null,"rootDirExists":null,"compilerPath":null,"compilerFound":null,"cfgFound":null}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Linux64' -BuildSystem 'DCC'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*does not support Linux64 with DCC*'
        }

        It 'names the missing component, and where it looked, for a partialInstall (DCC shape)' {
            $null = New-StubInspect -Name 'partial-dcc' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"partialInstall","registryFound":true,
 "rootDir":"C:\\Delphi\\RADStudio37\\","rootDirExists":true,
 "compilerPath":"C:\\Delphi\\RADStudio37\\bin\\dcclinux64.exe","compilerFound":false,"cfgFound":true}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Linux64' -BuildSystem 'DCC'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*installed but not ready for Linux64 with DCC*'
            $result.Message | Should -BeLike '*the compiler is missing*'
            $result.Message | Should -BeLike '*dcclinux64.exe*'
            $result.Message | Should -Not -BeLike '*.cfg is missing*' -Because 'cfgFound was true'
        }

        It 'names the MSBuild-only components without tripping over the DCC-only ones' {
            # The two readiness shapes carry different field sets. Under
            # Set-StrictMode -Version Latest, reading an absent property throws,
            # so this case (no cfgFound at all) is what proves the probe is
            # defensive rather than merely untested.
            $null = New-StubInspect -Name 'partial-msbuild' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"partialInstall","registryFound":true,
 "rootDir":"C:\\Delphi\\RADStudio37\\","rsvarsPath":"C:\\Delphi\\RADStudio37\\bin\\rsvars.bat",
 "rootDirExists":true,"rsvarsFound":true,
 "compilerPath":"C:\\Delphi\\RADStudio37\\bin\\dcc32.exe","compilerFound":true,
 "envOptionsFound":false,"envOptionsHasLibraryPath":null}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*EnvOptions.proj is missing*'
            $result.Message | Should -Not -BeLike '*DelphiLibraryPath*' -Because 'envOptionsHasLibraryPath was null -- not assessed, not missing'
            $result.Message | Should -Not -BeLike '*compiler is missing*'
        }

        It 'does not accept a ready entry with an empty rootDir' {
            # Silently returning an empty root would push the failure into the
            # build tool as a confusing -RootDir error.
            $null = New-StubInspect -Name 'ready-norootdir' -InstallationJson @'
{"verDefine":"VER370","productName":"Delphi 13 Florence","readiness":"ready","registryFound":true,
 "rootDir":"","rootDirExists":true,"compilerPath":null,"compilerFound":true,"cfgFound":true}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*empty rootDir*'
        }

        It 'reports a resolved version that -ListInstalled does not list at all' {
            $null = New-StubInspect -Name 'mismatch' -InstallationJson @'
{"verDefine":"VER999","productName":"Some Other Delphi","readiness":"ready","rootDir":"C:\\D\\","rootDirExists":true,"compilerFound":true,"cfgFound":true}
'@
            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*no installation entry*'
        }

        It 'surfaces an unparseable -Resolve response as a resolution failure' {
            $dir = Join-Path $TestDrive 'garbage'
            $null = New-Item -ItemType Directory -Path $dir -Force
            Set-Content -LiteralPath (Join-Path $dir 'delphi-inspect.ps1') -Value 'Write-Output "not json at all"' -Encoding UTF8NoBOM
            $script:BundledToolsDir = $dir

            $result = Resolve-PinnedToolchain -Toolchain 'Florence' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*not valid JSON*'
        }

    }

    Describe 'Invoke-TestBuild -- toolchain selection (#30)' {

        # Invoke-TestBuild carried its own copy of the rejected -Locate argument
        # list, so the Test and Run build paths were broken for a pinned version
        # in exactly the same way Invoke-DelphiBuild was. It now forwards the
        # selection and lets Invoke-BuildPipeline resolve it.

        BeforeAll {
            Mock Invoke-BuildPipeline {
                [PSCustomObject]@{ ExitCode = 0; Success = $true; Hints = 0; Warnings = 0; Errors = 0; ExeOutputDir = $null; Output = $null }
            }
        }

        It 'forwards a pinned version and the platform to the pipeline' {
            $null = Invoke-TestBuild -TestProjectFile 'C:\Fake\Tests.dproj' -Platform 'Win64' -Toolchain 'VER370'
            Should -Invoke Invoke-BuildPipeline -ParameterFilter {
                $Toolchain -eq 'VER370' -and $Platform -eq 'Win64'
            }
        }

        It 'forwards Latest when no version is pinned' {
            $null = Invoke-TestBuild -TestProjectFile 'C:\Fake\Tests.dproj'
            Should -Invoke Invoke-BuildPipeline -ParameterFilter {
                $Toolchain -eq 'Latest'
            }
        }

    }

    Describe 'Resolve-PinnedToolchain -- against the real bundled inspect' {

        It 'rejects an unknown version with a message naming the value and the accepted forms' {
            $result = Resolve-PinnedToolchain -Toolchain 'NoSuchDelphi' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike "*Unknown Delphi version 'NoSuchDelphi'*"
            $result.Message | Should -BeLike '*VER370*'
        }

        It 'rejects a version whose dataset entry cannot do the requested build system' {
            # Delphi 7 predates MSBuild, so this is notApplicable on every
            # machine, installed or not -- a real-envelope assertion that needs
            # no toolchain.
            $result = Resolve-PinnedToolchain -Toolchain 'D7' -Platform 'Win32' -BuildSystem 'MSBuild'
            $result.Success | Should -Be $false
            $result.Message | Should -BeLike '*Delphi 7 (VER150)*does not support Win32 with MSBuild*'
        }

        It 'resolves a product name and an alias to the same verDefine' {
            # Alias handling is the dataset's job, which is exactly why the
            # pinned path canonicalises through -Resolve instead of matching
            # names itself.
            $byAlias   = Resolve-PinnedToolchain -Toolchain 'D7'       -Platform 'Win32' -BuildSystem 'MSBuild'
            $byProduct = Resolve-PinnedToolchain -Toolchain 'Delphi 7'  -Platform 'Win32' -BuildSystem 'MSBuild'
            $byVer     = Resolve-PinnedToolchain -Toolchain 'VER150'    -Platform 'Win32' -BuildSystem 'MSBuild'
            $byAlias.Message   | Should -Be $byProduct.Message
            $byProduct.Message | Should -Be $byVer.Message
        }

    }

}
