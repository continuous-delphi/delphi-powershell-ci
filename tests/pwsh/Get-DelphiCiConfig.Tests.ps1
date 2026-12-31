#Requires -Version 7.0
#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.7.0' }

BeforeAll {
    $modulePath = Join-Path $PSScriptRoot '..\..' 'source' 'Delphi.PowerShell.CI.psm1'
    Import-Module ([System.IO.Path]::GetFullPath($modulePath)) -Force
}

# -----------------------------------------------------------------------------
# #31: the CLI layer is the TOP layer. One case per action that builds a CLI
# layer, each setting the SAME key at BOTH the action level and the job level so
# the CLI value has to beat both -- the old order lost to either one.
#
# Declared at script scope because -ForEach data is consumed at DISCOVERY time;
# the config files themselves are written inside each It, at run time.
# -----------------------------------------------------------------------------
$cliTopLayerCases = @(
    @{ Case = '-CleanCheck';              Action = 'Clean';     Key = 'check';          Expected = $true
       Props = @{ check = $false };       JobProps = @{ name = 'clean job'; check = $false }
       Cli   = @{ CleanCheck = $true } }

    @{ Case = '-BuildVerbosity';          Action = 'Build';     Key = 'verbosity';      Expected = 'detailed'
       Props = @{ verbosity = 'quiet' };  JobProps = @{ name = 'build job'; projectFile = 'a.dproj'; verbosity = 'quiet' }
       Cli   = @{ BuildVerbosity = 'detailed' } }

    @{ Case = '-RunTimeoutSeconds';       Action = 'Run';       Key = 'timeoutSeconds'; Expected = 42
       Props = @{ timeoutSeconds = 5 };   JobProps = @{ name = 'run job'; execute = 'app.exe'; timeoutSeconds = 5 }
       Cli   = @{ RunTimeoutSeconds = 42 } }

    @{ Case = '-IncVerPart';              Action = 'IncVer';    Key = 'part';           Expected = 'minor'
       Props = @{ part = 'patch' };       JobProps = @{ name = 'incver job'; file = 'version.rc'; part = 'patch' }
       Cli   = @{ IncVerPart = 'minor' } }

    @{ Case = '-CopyFlatten';             Action = 'Copy';      Key = 'flatten';        Expected = $true
       Props = @{ flatten = $false };     JobProps = @{ name = 'copy job'; source = 'bin'; destination = 'dist'; flatten = $false }
       Cli   = @{ CopyFlatten = $true } }

    @{ Case = '-CompressChecksum';        Action = 'Compress';  Key = 'checksum';       Expected = $true
       Props = @{ checksum = $false };    JobProps = @{ name = 'zip job'; source = 'dist'; destination = 'out.zip'; checksum = $false }
       Cli   = @{ CompressChecksum = $true } }

    @{ Case = '-CoverageThreshold';       Action = 'Coverage';  Key = 'threshold';      Expected = 85
       Props = @{ threshold = 10 };       JobProps = @{ name = 'cov job'; execute = 't.exe'; mapFile = 't.map'; threshold = 10 }
       Cli   = @{ CoverageThreshold = 85 } }

    @{ Case = '-CallGraphEngine';         Action = 'CallGraph'; Key = 'engine';         Expected = 'PasDoc'
       Props = @{ engine = 'radCallGraph' }
       JobProps = @{ name = 'cg job'; projectFile = 'a.dproj'; engine = 'radCallGraph' }
       Cli   = @{ CallGraphEngine = 'PasDoc' } }

    # Codesign is asserted through signToolPath rather than the -CodesignEngine the
    # ticket named: AzureTrustedSigning is the only value Assert-CodesignConfig
    # accepts, so there is no second VALID engine for a config to lose with.
    @{ Case = '-CodesignSignToolPath';    Action = 'Codesign';  Key = 'signToolPath';   Expected = 'C:\new\signtool.exe'
       Props = @{ signToolPath = 'C:\old\signtool.exe' }
       JobProps = @{ name = 'sign job'; signToolPath = 'C:\old\signtool.exe' }
       Cli   = @{ CodesignSignToolPath = 'C:\new\signtool.exe' } }

    @{ Case = '-TestTimeoutSeconds';      Action = 'Test';      Key = 'timeoutSeconds'; Expected = 900
       Props = @{ timeoutSeconds = 30 };  JobProps = @{ name = 'test job'; execute = 't.exe'; timeoutSeconds = 30 }
       Cli   = @{ TestTimeoutSeconds = 900 } }

    @{ Case = '-FormatCheck';             Action = 'Format';    Key = 'check';          Expected = $true
       Props = @{ check = $false };       JobProps = @{ name = 'format job'; check = $false }
       Cli   = @{ FormatCheck = $true } }
)

Describe 'Get-DelphiCiConfig' {

    Context 'defaults when no arguments are supplied' {

        It 'returns a default pipeline with Clean and Build' {
            $config = Get-DelphiCiConfig
            $config.Pipeline.Count | Should -Be 2
            $config.Pipeline[0].Action | Should -Be 'Clean'
            $config.Pipeline[1].Action | Should -Be 'Build'
        }

        It 'returns Win32 as the default build platform' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['platform'] | Should -Be 'Win32'
        }

        It 'returns Debug as the default build configuration' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['configuration'] | Should -Be 'Debug'
        }

        It 'returns MSBuild as the default engine' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['engine'] | Should -Be 'MSBuild'
        }

        It 'returns Latest as the default toolchain version' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['toolchain']['version'] | Should -Be 'Latest'
        }

        It 'returns basic as the default clean level' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[0].Defaults['level'] | Should -Be 'basic'
        }

        It 'returns empty includeFilePattern array by default' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[0].Defaults['includeFilePattern'] | Should -BeNullOrEmpty
        }

        It 'returns empty excludeDirectoryPattern array by default' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[0].Defaults['excludeDirectoryPattern'] | Should -BeNullOrEmpty
        }

        It 'returns empty configFile by default' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[0].Defaults['configFile'] | Should -BeNullOrEmpty
        }

        It 'returns empty defines array by default' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['defines'] | Should -BeNullOrEmpty
        }

        It 'returns empty build jobs array by default' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Jobs.Count | Should -Be 0
        }

        It 'returns normal as default build verbosity' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['verbosity'] | Should -Be 'normal'
        }

        It 'returns Build as default build target' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['target'] | Should -Be 'Build'
        }

        It 'returns false as default build noConfig' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['noConfig'] | Should -Be $false
        }

        It 'sets build noConfig true when -NoConfig is supplied' {
            $config = Get-DelphiCiConfig -NoConfig
            $config.Pipeline[1].Defaults['noConfig'] | Should -Be $true
        }

        # Issue #24. Both gates default OFF, which is the half that matters for every existing
        # pipeline: turning them on by default would fail runs that are green today.
        It 'returns false as default build failOnWarning' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['failOnWarning'] | Should -Be $false
        }

        It 'returns false as default build failOnHint' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['failOnHint'] | Should -Be $false
        }

        It 'sets build failOnWarning true when -BuildFailOnWarning is supplied' {
            $config = Get-DelphiCiConfig -BuildFailOnWarning
            $config.Pipeline[1].Defaults['failOnWarning'] | Should -Be $true
        }

        It 'sets build failOnHint true when -BuildFailOnHint is supplied' {
            $config = Get-DelphiCiConfig -BuildFailOnHint
            $config.Pipeline[1].Defaults['failOnHint'] | Should -Be $true
        }

        It 'leaves the other gate alone when only one is supplied' {
            $config = Get-DelphiCiConfig -BuildFailOnWarning
            $config.Pipeline[1].Defaults['failOnHint'] | Should -Be $false
        }

        It 'sets root to the current working directory' {
            $config = Get-DelphiCiConfig
            $expected = [System.IO.Path]::GetFullPath((Get-Location).Path)
            $config.Root | Should -Be $expected
        }

    }

    Context 'defaults with Run in pipeline' {

        It 'returns 10 as default run timeout' {
            $config = Get-DelphiCiConfig -Steps 'Run' -Execute 'test.exe'
            $config.Pipeline[0].Defaults['timeoutSeconds'] | Should -Be 10
        }

        It 'returns empty run jobs when only defaults override is given' {
            $config = Get-DelphiCiConfig -Steps 'Run'
            $config.Pipeline[0].Jobs.Count | Should -Be 0
        }

    }

    Context 'new pipeline format JSON config' {

        It 'loads pipeline from config file' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                pipeline = @(
                    @{ action = 'Clean'; level = 'deep' }
                    @{ action = 'Build'; jobs = @(
                        @{ name = 'App'; projectFile = 'src/App.dproj' }
                    )}
                )
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline.Count | Should -Be 2
            $config.Pipeline[0].Action | Should -Be 'Clean'
            $config.Pipeline[0].Defaults['level'] | Should -Be 'deep'
            $config.Pipeline[1].Jobs[0]['projectFile'] | Should -Be 'src/App.dproj'
        }

        It 'merges defaults section into pipeline action defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                defaults = @{
                    build = @{ platform = 'Win64'; configuration = 'Release' }
                }
                pipeline = @(
                    @{ action = 'Build'; jobs = @(
                        @{ projectFile = 'src/App.dproj' }
                    )}
                )
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['platform'] | Should -Be @('Win64')
            $config.Pipeline[0].Jobs[0]['configuration'] | Should -Be @('Release')
        }

        It 'action-level properties override defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                defaults = @{ build = @{ platform = 'Win32' } }
                pipeline = @(
                    @{ action = 'Build'; platform = 'Win64'; jobs = @(
                        @{ projectFile = 'src/App.dproj' }
                    )}
                )
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['platform'] | Should -Be @('Win64')
        }

        It 'job-level properties override action-level' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                pipeline = @(
                    @{ action = 'Build'; platform = 'Win64'; jobs = @(
                        @{ projectFile = 'src/App.dproj'; platform = 'Win32' }
                    )}
                )
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['platform'] | Should -Be @('Win32')
        }

        It 'arrays append across merge levels' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                defaults = @{ build = @{ defines = @('DEFAULT') } }
                pipeline = @(
                    @{ action = 'Build'; defines = @('ACTION'); jobs = @(
                        @{ projectFile = 'src/App.dproj'; defines = @('JOB') }
                    )}
                )
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['defines'] | Should -Be @('DEFAULT', 'ACTION', 'JOB')
        }

        It 'key! suffix replaces array instead of appending' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "defaults": { "build": { "defines": ["DEFAULT"] } },
                "pipeline": [
                    { "action": "Build", "defines": ["ACTION"], "jobs": [
                        { "projectFile": "src/App.dproj", "defines!": ["ONLY"] }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['defines'] | Should -Be @('ONLY')
        }

        It 'resolves a job-level noConfig true from a config file' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                pipeline = @(
                    @{ action = 'Build'; engine = 'DCCBuild'; jobs = @(
                        @{ projectFile = 'src/App.dpr'; noConfig = $true }
                    )}
                )
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['noConfig'] | Should -Be $true
        }

        # Issue #24. Both scopes are tested because a job value overrides the action's, so a gate
        # resolved correctly at one scope says nothing about the other.
        It 'resolves an action-level failOnWarning down to the job' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "failOnWarning": true, "jobs": [
                        { "projectFile": "src/App.dproj" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['failOnWarning'] | Should -Be $true
            $config.Pipeline[0].Jobs[0]['failOnHint']    | Should -Be $false
        }

        It 'lets a job-level failOnWarning false override an action-level true' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "failOnWarning": true, "jobs": [
                        { "projectFile": "src/App.dproj", "failOnWarning": false }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['failOnWarning'] | Should -Be $false
        }

        It 'resolves a job-level failOnHint true from a config file' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "engine": "DCCBuild", "jobs": [
                        { "projectFile": "src/App.dpr", "failOnHint": true }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['failOnHint'] | Should -Be $true
        }

    }

    Context 'diagnostic gate validation' {

        # A QUOTED boolean is the arrangement worth refusing: PowerShell's [bool] cast makes any
        # non-empty string true, so "false" would read as off while gating every build in the
        # pipeline. Both scopes are covered, since validating only the action defaults left a job
        # able to carry anything.
        It 'throws when an action-level failOnWarning is a string' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "failOnWarning": "false", "jobs": [
                        { "projectFile": "src/App.dproj" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Expected a boolean*'
        }

        It 'throws when a job-level failOnHint is a string' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "jobs": [
                        { "projectFile": "src/App.dproj", "failOnHint": "true" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Expected a boolean*'
        }

        It 'names the offending key so the error points at the right line' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "failOnHint": "yes", "jobs": [
                        { "projectFile": "src/App.dproj" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*failOnHint*'
        }

        # A gate paired with a verbosity that hides what it counts is refused, because the pair
        # produces a gate that cannot fire -- measured: MSBuild reports Warnings=0 at 'minimal'
        # with the warning sitting in the log, since the "N Warning(s)" summary it parses is only
        # printed at 'normal' and above.
        It 'throws when failOnWarning is combined with minimal verbosity' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "verbosity": "minimal", "failOnWarning": true, "jobs": [
                        { "projectFile": "src/App.dproj" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*cannot be used with verbosity*'
        }

        It 'throws when failOnHint is combined with quiet verbosity' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "engine": "DCCBuild", "verbosity": "quiet", "failOnHint": true, "jobs": [
                        { "projectFile": "src/App.dpr" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*cannot be used with verbosity*'
        }

        It 'catches the pair when the verbosity comes from the action and the gate from the job' {
            # The two halves can arrive at different scopes, which is why the check runs on the
            # RESOLVED job rather than on either layer alone.
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "verbosity": "minimal", "jobs": [
                        { "projectFile": "src/App.dproj", "failOnWarning": true }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*cannot be used with verbosity*'
        }

        It 'allows a quiet build when no gate is set' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "verbosity": "minimal", "jobs": [
                        { "projectFile": "src/App.dproj" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Not -Throw
        }

        It 'allows a gate at normal verbosity' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "verbosity": "normal", "failOnWarning": true, "jobs": [
                        { "projectFile": "src/App.dproj" }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Not -Throw
        }

        It 'accepts real JSON booleans at both scopes' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = '{
                "pipeline": [
                    { "action": "Build", "failOnWarning": true, "jobs": [
                        { "projectFile": "src/App.dproj", "failOnHint": false }
                    ]}
                ]
            }'
            Set-Content -LiteralPath $cfgFile -Value $json

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Not -Throw
        }

    }

    Context 'unsupported legacy JSON config' {

        It 'throws when a config file defines steps without pipeline' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ steps = @('Clean') } | ConvertTo-Json)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw "*must define a 'pipeline' array*"
        }

        It 'throws when a config file uses named sections without pipeline' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ build = @{ platform = 'Win64' } } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw "*must define a 'pipeline' array*"
        }

    }

    Context 'root resolution' {

        It 'uses the config file directory as root when root is absent from JSON' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Clean' }) } | ConvertTo-Json -Depth 5)

            $config   = Get-DelphiCiConfig -ConfigFile $cfgFile
            $expected = [System.IO.Path]::GetFullPath($TestDrive)
            $config.Root | Should -Be $expected
        }

        It 'uses the config file directory as root when root is "."' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ root = '.'; pipeline = @(@{ action = 'Clean' }) } | ConvertTo-Json -Depth 5)

            $config   = Get-DelphiCiConfig -ConfigFile $cfgFile
            $expected = [System.IO.Path]::GetFullPath($TestDrive)
            $config.Root | Should -Be $expected
        }

        It 'resolves root relative to the config file directory' {
            $subDir  = Join-Path $TestDrive 'ci'
            $null    = New-Item -ItemType Directory -Path $subDir
            $cfgFile = Join-Path $subDir 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ root = '..'; pipeline = @(@{ action = 'Clean' }) } | ConvertTo-Json -Depth 5)

            $config   = Get-DelphiCiConfig -ConfigFile $cfgFile
            $expected = [System.IO.Path]::GetFullPath((Join-Path $subDir '..'))
            $config.Root | Should -Be $expected
        }

        It 'preserves an absolute root from the config file' {
            $subDir  = Join-Path $TestDrive 'ci'
            $rootDir = Join-Path $TestDrive 'repo-root'
            $null    = New-Item -ItemType Directory -Path $subDir -Force
            $null    = New-Item -ItemType Directory -Path $rootDir -Force
            $cfgFile = Join-Path $subDir 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ root = $rootDir; pipeline = @(@{ action = 'Clean' }) } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Root | Should -Be ([System.IO.Path]::GetFullPath($rootDir))
        }

    }

    Context 'CLI overrides beat config file values' {

        It '-Platform overrides config file platform' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ platform = 'Win32' } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Platform 'Win64'
            $config.Pipeline[0].Defaults['platform'] | Should -Be 'Win64'
        }

        It '-Configuration overrides config file configuration' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ configuration = 'Debug' } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Configuration 'Release'
            $config.Pipeline[0].Defaults['configuration'] | Should -Be 'Release'
        }

        It '-Steps does not override a config file pipeline' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Clean' }) } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Steps 'Build'
            $config.Pipeline.Count | Should -Be 1
            $config.Pipeline[0].Action | Should -Be 'Clean'
        }

        It '-Toolchain overrides config file toolchain version' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ toolchain = @{ version = 'Athens' } } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Toolchain 'Florence'
            $config.Pipeline[0].Defaults['toolchain']['version'] | Should -Be 'Florence'
        }

        It 'carries toolchain.rootDir from the config file through resolution' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ toolchain = @{ rootDir = 'G:\rad\rad-buildfiles-d28' } } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Defaults['toolchain']['rootDir'] | Should -Be 'G:\rad\rad-buildfiles-d28'
            # version default is preserved by the shallow toolchain merge
            $config.Pipeline[0].Defaults['toolchain']['version'] | Should -Be 'Latest'
        }

        It '-ToolchainRootDir overrides config file toolchain rootDir' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ toolchain = @{ rootDir = 'G:\rad\old' } } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -ToolchainRootDir 'G:\rad\new'
            $config.Pipeline[0].Defaults['toolchain']['rootDir'] | Should -Be 'G:\rad\new'
        }

        It '-BuildEngine overrides config file engine' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ engine = 'MSBuild' } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -BuildEngine 'DCCBuild'
            $config.Pipeline[0].Defaults['engine'] | Should -Be 'DCCBuild'
        }

        It '-Defines overrides config file defines' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ defines = @('FROM_FILE') } }
                pipeline = @(@{ action = 'Build' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Defines 'CI', 'RELEASE_BUILD'
            $config.Pipeline[0].Defaults['defines'] | Should -Be @('CI', 'RELEASE_BUILD')
        }

        It '-Root overrides root derived from config file location' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Clean' }) } | ConvertTo-Json -Depth 5)

            $override = Join-Path $TestDrive 'custom-root'
            $null     = New-Item -ItemType Directory -Path $override
            $config   = Get-DelphiCiConfig -ConfigFile $cfgFile -Root $override
            $config.Root | Should -Be ([System.IO.Path]::GetFullPath($override))
        }

        It '-ProjectFile creates a single build job' {
            $config = Get-DelphiCiConfig -Steps 'Build' -ProjectFile 'source/App.dproj'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['projectFile'] | Should -Be 'source/App.dproj'
        }

        It '-Execute creates a single run job' {
            $config = Get-DelphiCiConfig -Steps 'Run' -Execute 'test/Win32/Debug/App.Tests.exe'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['execute'] | Should -Be 'test/Win32/Debug/App.Tests.exe'
        }

    }

    Context 'CLI overrides beat action- and job-level pipeline properties (#31)' {

        # The reported case, both directions. Before #31 the CLI layer was merged into
        # the DEFAULTS, so an explicit value anywhere in the pipeline entry outranked
        # it and -FormatCheck was a silent no-op against any config that set 'check'.
        It '-FormatCheck $true beats a false set at both the action and the job level' {
            $cfgFile = Join-Path $TestDrive 'format-check.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; check = $false; jobs = @(@{ name = 'src'; check = $false }) })
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -FormatCheck $true
            $config.Pipeline[0].Jobs[0]['check']  | Should -BeTrue
            $config.Pipeline[0].Defaults['check'] | Should -BeTrue
        }

        It '-FormatCheck $false beats a true set at both the action and the job level' {
            $cfgFile = Join-Path $TestDrive 'format-check-off.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; check = $true; jobs = @(@{ name = 'src'; check = $true }) })
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -FormatCheck $false
            $config.Pipeline[0].Jobs[0]['check']  | Should -BeFalse
            $config.Pipeline[0].Defaults['check'] | Should -BeFalse
        }

        It 'lets <Case> beat the same key set at the action AND job level' -ForEach $cliTopLayerCases {
            $cfgFile = Join-Path $TestDrive 'cli-top-layer.json'
            $entry   = @{ action = $Action } + $Props
            $entry['jobs'] = @($JobProps)
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @($entry) } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile @Cli
            $config.Pipeline[0].Jobs[0][$Key] | Should -Be $Expected
        }

        # Anti-vacuity and drift guard. The table above is hand-written, so an action
        # that gains CLI parameters later would otherwise be silently untested -- and a
        # table that computed to nothing would generate zero Its and still be green.
        #
        # The case list is threaded through -ForEach rather than read from the script
        # variable: -ForEach data is captured at DISCOVERY and injected into the It,
        # whereas a plain script-scope variable set at discovery is $null by the time an
        # It body runs (measured -- it failed with "cannot call a method on a
        # null-valued expression" before this was threaded).
        It 'covers every action that builds a CLI layer' -ForEach @(
            @{ Covered   = @($cliTopLayerCases | ForEach-Object { $_.Action.ToLower() } | Sort-Object -Unique)
               CaseCount = @($cliTopLayerCases).Count }
        ) {
            $resolver = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'source' 'Private' 'Resolve-DelphiCiConfig.ps1'))
            $declared = @([regex]::Matches((Get-Content -LiteralPath $resolver -Raw), "cliLayers\['([a-z]+)'\]") |
                          ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)

            @($declared).Count | Should -BeGreaterThan 5 -Because 'the regex must still find the resolver CLI layers; a collapse here means it stopped matching'
            $CaseCount         | Should -Be @($declared).Count -Because 'one case per action that builds a CLI layer'

            $uncovered = @($declared | Where-Object { $_ -notin $Covered })
            $uncovered | Should -BeNullOrEmpty -Because "these actions build a CLI layer but no case asserts it beats a job-level value: $($uncovered -join ', ')"
        }

        # Arrays: the CLI layer asks for REPLACEMENT (it emits the key! suffix). That
        # was defeated one layer up -- the job layer appends to an array base, so the
        # CLI value and the config value both survived.
        It '-FormatPath replaces a job-level path list instead of appending to it' {
            $cfgFile = Join-Path $TestDrive 'format-path.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; jobs = @(@{ name = 'src'; path = @('lib') }) })
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -FormatPath 'source'
            $config.Pipeline[0].Jobs[0]['path'] | Should -Be @('source')
        }

        It '-Defines replaces a job-level defines list instead of appending to it' {
            $cfgFile = Join-Path $TestDrive 'build-defines.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; jobs = @(@{ name = 'app'; projectFile = 'a.dproj'; defines = @('JSON_DEF') }) })
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Defines 'CLI_DEF'
            $config.Pipeline[0].Jobs[0]['defines'] | Should -Be @('CLI_DEF')
        }

        # The accepted consequence of the new order, asserted so it stays a DECISION.
        It '-Platform collapses a job-level platform matrix to the requested platform' {
            $cfgFile = Join-Path $TestDrive 'matrix.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; jobs = @(@{ name = 'app'; projectFile = 'a.dproj'; platform = @('Win32', 'Win64') }) })
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -Platform 'Win64'
            $config.Pipeline[0].Jobs[0]['platform'] | Should -Be @('Win64')
        }

        It 'leaves a job-level platform matrix intact when -Platform is not supplied' {
            $cfgFile = Join-Path $TestDrive 'matrix-intact.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; jobs = @(@{ name = 'app'; projectFile = 'a.dproj'; platform = @('Win32', 'Win64') }) })
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['platform'] | Should -Be @('Win32', 'Win64')
        }

        # The regression this change could most easily cause: a CLI layer that is
        # applied even when nothing was bound, quietly resetting job values to defaults.
        It 'leaves every job value untouched when no CLI parameter is supplied' {
            $cfgFile = Join-Path $TestDrive 'untouched.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; check = $true
                                jobs = @(@{ name = 'src'; path = @('lib'); encoding = 'utf8'; outputLevel = 'summary'; createBackups = $true }) })
            } | ConvertTo-Json -Depth 6)

            $job = (Get-DelphiCiConfig -ConfigFile $cfgFile).Pipeline[0].Jobs[0]
            $job['check']         | Should -BeTrue
            $job['path']          | Should -Be @('lib')
            $job['encoding']      | Should -Be 'utf8'
            $job['outputLevel']   | Should -Be 'summary'
            $job['createBackups'] | Should -BeTrue
        }

        It 'does not let one action CLI parameter disturb another action job' {
            $cfgFile = Join-Path $TestDrive 'cross-action.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(
                    @{ action = 'Clean';  jobs = @(@{ name = 'clean'; check = $false }) }
                    @{ action = 'Format'; jobs = @(@{ name = 'src';   check = $false }) }
                )
            } | ConvertTo-Json -Depth 6)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -CleanCheck $true
            $config.Pipeline[0].Jobs[0]['check'] | Should -BeTrue
            $config.Pipeline[1].Jobs[0]['check'] | Should -BeFalse -Because 'only the clean action had a CLI override'
        }

        # The CLI value now reaches the job, so the validators have to see it there --
        # otherwise the top layer becomes a way to smuggle in exactly what they refuse.
        It 'refuses a CLI verbosity that would disarm a job-level failOnWarning gate (#24)' {
            $cfgFile = Join-Path $TestDrive 'gate-vs-cli.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; jobs = @(@{ name = 'app'; projectFile = 'a.dproj'; failOnWarning = $true }) })
            } | ConvertTo-Json -Depth 6)

            { Get-DelphiCiConfig -ConfigFile $cfgFile -BuildVerbosity 'minimal' } |
                Should -Throw -ExpectedMessage '*failOnWarning/failOnHint cannot be used with verbosity*'
        }

        It 'refuses a CLI engine value that the action validator rejects' {
            # -CoverageEngine has no ValidateSet on the parameter, so the resolver's
            # validator is the only thing between a typo and the bundled tool.
            $cfgFile = Join-Path $TestDrive 'bad-cli-engine.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Coverage'; jobs = @(@{ name = 'cov'; execute = 't.exe'; mapFile = 't.map' }) })
            } | ConvertTo-Json -Depth 6)

            { Get-DelphiCiConfig -ConfigFile $cfgFile -CoverageEngine 'NoSuchEngine' } |
                Should -Throw -ExpectedMessage '*Invalid coverage engine*'
        }

    }

    Context 'CLI overrides beat built-in defaults' {

        It '-Platform overrides default platform' {
            $config = Get-DelphiCiConfig -Platform 'Win64'
            $config.Pipeline[1].Defaults['platform'] | Should -Be 'Win64'
        }

        It '-Configuration overrides default configuration' {
            $config = Get-DelphiCiConfig -Configuration 'Release'
            $config.Pipeline[1].Defaults['configuration'] | Should -Be 'Release'
        }

        It '-Steps overrides default pipeline' {
            $config = Get-DelphiCiConfig -Steps 'Clean'
            $config.Pipeline.Count | Should -Be 1
            $config.Pipeline[0].Action | Should -Be 'Clean'
        }

        It '-Toolchain overrides default toolchain version' {
            $config = Get-DelphiCiConfig -Toolchain 'VER370'
            $config.Pipeline[1].Defaults['toolchain']['version'] | Should -Be 'VER370'
        }

        It '-BuildEngine overrides default engine' {
            $config = Get-DelphiCiConfig -BuildEngine 'DCCBuild'
            $config.Pipeline[1].Defaults['engine'] | Should -Be 'DCCBuild'
        }

        It '-ToolchainRootDir sets toolchain.rootDir while preserving version default' {
            $config = Get-DelphiCiConfig -ToolchainRootDir 'G:\rad\rad-buildfiles-d28'
            $config.Pipeline[1].Defaults['toolchain']['rootDir'] | Should -Be 'G:\rad\rad-buildfiles-d28'
            $config.Pipeline[1].Defaults['toolchain']['version'] | Should -Be 'Latest'
        }

        It 'leaves toolchain.rootDir unset when -ToolchainRootDir is not supplied' {
            $config = Get-DelphiCiConfig
            $config.Pipeline[1].Defaults['toolchain'].ContainsKey('rootDir') | Should -Be $false
        }

        It '-Defines overrides default empty defines' {
            $config = Get-DelphiCiConfig -Defines 'CI'
            $config.Pipeline[1].Defaults['defines'] | Should -Be @('CI')
        }

        It '-CleanLevel overrides default basic level' {
            $config = Get-DelphiCiConfig -CleanLevel 'deep'
            $config.Pipeline[0].Defaults['level'] | Should -Be 'deep'
        }

        It '-RunTimeoutSeconds overrides default timeout' {
            $config = Get-DelphiCiConfig -Steps 'Run' -RunTimeoutSeconds 5
            $config.Pipeline[0].Defaults['timeoutSeconds'] | Should -Be 5
        }

    }

    Context 'comma-split normalisation (PS 7 -File compat)' {

        It 'splits Steps passed as a single comma-separated string' {
            $config = Get-DelphiCiConfig -Steps 'Clean,Build'
            $config.Pipeline.Count | Should -Be 2
            $config.Pipeline[0].Action | Should -Be 'Clean'
            $config.Pipeline[1].Action | Should -Be 'Build'
        }

        It 'splits Steps and trims surrounding spaces' {
            $config = Get-DelphiCiConfig -Steps 'Clean, Build'
            $config.Pipeline.Count | Should -Be 2
            $config.Pipeline[0].Action | Should -Be 'Clean'
            $config.Pipeline[1].Action | Should -Be 'Build'
        }

        It 'accepts a single step without a comma' {
            $config = Get-DelphiCiConfig -Steps 'Build'
            $config.Pipeline.Count | Should -Be 1
            $config.Pipeline[0].Action | Should -Be 'Build'
        }

        It 'splits Defines passed as a single comma-separated string' {
            $config = Get-DelphiCiConfig -Defines 'CI,RELEASE_BUILD'
            $config.Pipeline[1].Defaults['defines'] | Should -Be @('CI', 'RELEASE_BUILD')
        }

        It 'treats an already-split array of steps as-is' {
            $config = Get-DelphiCiConfig -Steps @('Clean', 'Build')
            $config.Pipeline.Count | Should -Be 2
            $config.Pipeline[0].Action | Should -Be 'Clean'
            $config.Pipeline[1].Action | Should -Be 'Build'
        }

    }

    Context 'incver defaults and pipeline resolution' {

        It 'incver action gets empty defaults for target, style, part, and pattern' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'ver.rc' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['target']  | Should -Be ''
            $job['style']   | Should -Be ''
            $job['part']    | Should -Be ''
            $job['pattern'] | Should -Be ''
        }

        It 'incver defaults dateformat to yyyy.mm.dd' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'ver.rc' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['dateformat'] | Should -Be 'yyyy.mm.dd'
        }

        It 'incver defaults section merges into job' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ incver = @{ target = 'RC'; style = 'WinVer'; part = 'build' } }
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'ver.rc' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['target'] | Should -Be 'RC'
            $job['style']  | Should -Be 'WinVer'
            $job['part']   | Should -Be 'build'
        }

        It 'job-level properties override defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ incver = @{ target = 'RC'; part = 'build' } }
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'tool.ps1'; target = 'Text'; style = 'SemVer'; part = 'minor' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['target'] | Should -Be 'Text'
            $job['style']  | Should -Be 'SemVer'
            $job['part']   | Should -Be 'minor'
        }

    }

    Context 'incver CLI overrides' {

        It '-IncverTarget overrides default' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'ver.rc' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -IncverTarget 'Text'
            $config.Pipeline[0].Jobs[0]['target'] | Should -Be 'Text'
        }

        It '-IncverStyle overrides default' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'ver.txt' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -IncverStyle 'WinVer'
            $config.Pipeline[0].Jobs[0]['style'] | Should -Be 'WinVer'
        }

        It '-IncverPart overrides default' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; jobs = @(@{ file = 'ver.rc' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile -IncverPart 'minor'
            $config.Pipeline[0].Jobs[0]['part'] | Should -Be 'minor'
        }

        It '-IncverFile creates a single incver job' {
            $config = Get-DelphiCiConfig -Steps 'IncVer' -IncverFile 'ver.rc'
            $config.Pipeline[0].Action | Should -Be 'IncVer'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['file'] | Should -Be 'ver.rc'
        }

    }

    Context 'incver validation' {

        It 'throws on an invalid incver target' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; target = 'Binary' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid incver target*'
        }

        It 'throws on an invalid incver style' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; style = 'CalVer' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid incver style*'
        }

        It 'throws on RC target with SemVer style' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; target = 'RC'; style = 'SemVer' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*RC*SemVer*'
        }

        It 'throws on an invalid incver part' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'IncVer'; part = 'revision' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid incver part*'
        }

    }

    Context 'copy defaults and pipeline resolution' {

        It 'copy action gets correct defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Copy'; jobs = @(@{ source = 'src/*.exe'; destination = 'dist/' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['flatten']           | Should -Be $false
            $job['overwrite']         | Should -Be $true
            $job['createDestination'] | Should -Be $true
            $job['checksum']          | Should -Be $false
        }

        It '-CopySource creates a single copy job' {
            $config = Get-DelphiCiConfig -Steps 'Copy' -CopySource 'src/*.exe' -CopyDestination 'dist/'
            $config.Pipeline[0].Action | Should -Be 'Copy'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['source'] | Should -Be 'src/*.exe'
        }

    }

    Context 'compress defaults and pipeline resolution' {

        It 'compress action gets correct defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Compress'; jobs = @(@{ source = 'dist/'; destination = 'out.zip' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['overwrite'] | Should -Be $true
            $job['checksum']  | Should -Be $false
        }

        It '-CompressSource creates a single compress job' {
            $config = Get-DelphiCiConfig -Steps 'Compress' -CompressSource 'dist/' -CompressDestination 'out.zip'
            $config.Pipeline[0].Action | Should -Be 'Compress'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['source'] | Should -Be 'dist/'
        }

    }

    Context 'coverage defaults and pipeline resolution' {

        It 'coverage action gets correct defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Coverage'; jobs = @(@{ execute = 'test.exe'; mapFile = 'test.map' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['engine']    | Should -Be 'DelphiCodeCoverage'
            $job['outputDir'] | Should -Be 'coverage'
            $job['threshold'] | Should -Be 0
            $job['formats']   | Should -Contain 'html'
        }

        It '-CoverageExecute creates a single coverage job' {
            $config = Get-DelphiCiConfig -Steps 'Coverage' -CoverageExecute 'test.exe' -CoverageMapFile 'test.map'
            $config.Pipeline[0].Action | Should -Be 'Coverage'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['execute'] | Should -Be 'test.exe'
        }

    }

    Context 'coverage validation' {

        It 'throws on an invalid coverage engine' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Coverage'; engine = 'FakeEngine' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid coverage engine*'
        }

        It 'throws on an invalid coverage format' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Coverage'; formats = @('pdf') })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid coverage format*'
        }

    }

    Context 'callgraph defaults and pipeline resolution' {

        It 'callgraph action gets correct defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'CallGraph'; jobs = @(@{ path = @('source') }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['engine']      | Should -Be 'radCallGraph'
            $job['outputDir']   | Should -Be 'callgraph'
            $job['annotations'] | Should -Be $true
            $job['deterministic'] | Should -Be $true
            $job['formats']     | Should -Contain 'json'
        }

        It '-CallGraphDeterministic can disable deterministic output' {
            $config = Get-DelphiCiConfig -Steps 'CallGraph' -CallGraphPath 'source' -CallGraphDeterministic $false
            $config.Pipeline[0].Jobs[0]['deterministic'] | Should -Be $false
        }

        It '-CallGraphPath creates a single callgraph job' {
            $config = Get-DelphiCiConfig -Steps 'CallGraph' -CallGraphPath 'source'
            $config.Pipeline[0].Action | Should -Be 'CallGraph'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['path'] | Should -Contain 'source'
        }

        It '-CallGraphProjectFile creates a single callgraph job' {
            $config = Get-DelphiCiConfig -Steps 'CallGraph' -CallGraphProjectFile 'source/App.dpr'
            $config.Pipeline[0].Jobs.Count | Should -Be 1
            $config.Pipeline[0].Jobs[0]['projectFile'] | Should -Be 'source/App.dpr'
        }

    }

    Context 'callgraph validation' {

        It 'throws on an invalid callgraph engine' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'CallGraph'; engine = 'FakeEngine' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid callgraph engine*'
        }

        It 'throws on an invalid callgraph format' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'CallGraph'; formats = @('xml') })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid callgraph format*'
        }

        It 'throws on an invalid callgraph graphKind' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'CallGraph'; graphKind = 'packages' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid callgraph graphKind*'
        }

    }

    Context 'format defaults and pipeline resolution' {

        It 'format action gets correct defaults' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format' })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $defaults = $config.Pipeline[0].Defaults
            $defaults['engine']        | Should -Be 'formatter'
            $defaults['outputLevel']   | Should -Be 'detailed'
            $defaults['createBackups'] | Should -Be $false
            $defaults['check']         | Should -Be $false
        }

        It 'injects the CI root as the format action default root' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Format' }) } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Defaults['root'] | Should -Be ([System.IO.Path]::GetFullPath($TestDrive))
        }

        It 'format defaults section merges into job' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ format = @{ engine = 'radFormatter'; check = $true } }
                pipeline = @(@{ action = 'Format'; jobs = @(@{ name = 'src' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $job = $config.Pipeline[0].Jobs[0]
            $job['engine'] | Should -Be 'radFormatter'
            $job['check']  | Should -Be $true
        }

        It 'job-level format properties override action-level' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; engine = 'formatter'; jobs = @(@{ engine = 'radFormatter' }) })
            } | ConvertTo-Json -Depth 5)

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['engine'] | Should -Be 'radFormatter'
        }

        It 'format includeFilePattern arrays append across merge levels' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            $json = @{
                defaults = @{ format = @{ includeFilePattern = @('*.pas') } }
                pipeline = @(@{ action = 'Format'; includeFilePattern = @('*.inc'); jobs = @(@{ includeFilePattern = @('*.dpr') }) })
            } | ConvertTo-Json -Depth 5
            Set-Content -LiteralPath $cfgFile -Value $json

            $config = Get-DelphiCiConfig -ConfigFile $cfgFile
            $config.Pipeline[0].Jobs[0]['includeFilePattern'] | Should -Be @('*.pas', '*.inc', '*.dpr')
        }

    }

    Context 'format CLI overrides' {

        It '-FormatEngine overrides default engine' {
            $config = Get-DelphiCiConfig -Steps 'Format' -FormatEngine 'radFormatter'
            $config.Pipeline[0].Defaults['engine'] | Should -Be 'radFormatter'
        }

        It '-FormatCheck sets the check flag' {
            $config = Get-DelphiCiConfig -Steps 'Format' -FormatCheck $true
            $config.Pipeline[0].Defaults['check'] | Should -Be $true
        }

        It '-FormatOutputLevel overrides default output level' {
            $config = Get-DelphiCiConfig -Steps 'Format' -FormatOutputLevel 'quiet'
            $config.Pipeline[0].Defaults['outputLevel'] | Should -Be 'quiet'
        }

        It '-FormatPath replaces the path list' {
            $config = Get-DelphiCiConfig -Steps 'Format' -FormatPath 'source', 'tests'
            $config.Pipeline[0].Defaults['path'] | Should -Be @('source', 'tests')
        }

    }

    Context 'format validation' {

        It 'throws on an invalid format engine' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; engine = 'astyle' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid format engine*'
        }

        It 'throws on an invalid format output level' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Format'; outputLevel = 'verbose' })
            } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw '*Invalid format output level*'
        }

    }

    Context 'validation' {

        It 'throws on an invalid clean level in config file' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Clean'; level = 'nuclear' }) } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw
        }

        It 'throws on an invalid build engine in config file' {
            $cfgFile = Join-Path $TestDrive 'test.json'
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Build'; engine = 'Turbo' }) } | ConvertTo-Json -Depth 5)

            { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw
        }

        It 'throws when the config file does not exist' {
            { Get-DelphiCiConfig -ConfigFile (Join-Path $TestDrive 'nonexistent.json') } | Should -Throw
        }

    }

    Context 'build validation errors name the scope they came from (#33)' {

        # Build is validated TWICE -- action defaults, then each resolved job (#24) -- and
        # the messages used to be identical for both. Fixing one of several offending
        # scopes therefore produced byte-identical output, so a partial fix was
        # indistinguishable from no fix, and with two build jobs nothing said which.

        BeforeAll {
            # A gate at the action level, inherited by a job that sets its own bad
            # verbosity: the shape that makes the action-level fix insufficient.
            $script:GateShape = @{
                pipeline = @(@{
                    action        = 'Build'
                    verbosity     = 'minimal'
                    failOnWarning = $true
                    jobs          = @(@{ name = 'Main App'; projectFile = 'a.dproj'; verbosity = 'minimal' })
                })
            }
        }

        It 'names the action defaults when the action level is at fault' {
            $cfgFile = Join-Path $TestDrive 'scope-action.json'
            Set-Content -LiteralPath $cfgFile -Value ($script:GateShape | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike '*in the Build action defaults*'
        }

        It 'names the job when only the job is at fault' {
            # Action corrected, job still carrying 'minimal' -- step 2 of the #33 sequence.
            $shape = $script:GateShape | ConvertTo-Json -Depth 6 | ConvertFrom-Json
            $shape.pipeline[0].verbosity = 'normal'
            $cfgFile = Join-Path $TestDrive 'scope-job.json'
            Set-Content -LiteralPath $cfgFile -Value ($shape | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike "*in Build job 'Main App'*"
        }

        It 'produces a DIFFERENT message once the action-level fault is fixed' {
            # The actual defect: these two were byte-identical, so re-running after a
            # partial fix told the user nothing had changed when 3 faults had become 1.
            $before = Join-Path $TestDrive 'diff-before.json'
            Set-Content -LiteralPath $before -Value ($script:GateShape | ConvertTo-Json -Depth 6)

            $shape = $script:GateShape | ConvertTo-Json -Depth 6 | ConvertFrom-Json
            $shape.pipeline[0].verbosity = 'normal'
            $after = Join-Path $TestDrive 'diff-after.json'
            Set-Content -LiteralPath $after -Value ($shape | ConvertTo-Json -Depth 6)

            $m1 = ({ Get-DelphiCiConfig -ConfigFile $before } | Should -Throw -PassThru).Exception.Message
            $m2 = ({ Get-DelphiCiConfig -ConfigFile $after  } | Should -Throw -PassThru).Exception.Message

            $m2 | Should -Not -Be $m1 -Because 'a partial fix must be visible in the error, or it reads as no fix at all'
        }

        It 'reproduces the #33 sequence against the real example file' {
            # The criterion asks for the #32 example's pre-fix content specifically, since
            # that is the exact sequence that misled a reviewer on the ticket.
            $example = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'examples' 'delphi-ci.json'))
            $shipped = Get-Content -LiteralPath $example -Raw

            # Re-break it the way #32 found it. A perturbation that silently no-ops would
            # leave this test asserting against a VALID file, so prove it changed.
            $broken = $shipped -replace '"verbosity": "normal"', '"verbosity": "minimal"'
            $broken | Should -Not -Be $shipped -Because 'the perturbation must actually re-break the example, or this test proves nothing'

            $brokenFile = Join-Path $TestDrive 'example-broken.json'
            Set-Content -LiteralPath $brokenFile -Value $broken -NoNewline
            $m1 = ({ Get-DelphiCiConfig -ConfigFile $brokenFile } | Should -Throw -PassThru).Exception.Message
            $m1 | Should -BeLike '*in the Build action defaults*'

            # Now fix ONLY the action level, exactly as the first fix attempt did.
            $actionOnly = $broken -replace '("defines": \["RELEASE_MODE"\],\r?\n\s*"verbosity": )"minimal"', '$1"normal"'
            $actionOnly | Should -Not -Be $broken -Because 'the action-level correction must actually apply'

            $actionOnlyFile = Join-Path $TestDrive 'example-action-only.json'
            Set-Content -LiteralPath $actionOnlyFile -Value $actionOnly -NoNewline
            $m2 = ({ Get-DelphiCiConfig -ConfigFile $actionOnlyFile } | Should -Throw -PassThru).Exception.Message
            $m2 | Should -BeLike "*in Build job 'Main App'*" -Because 'the remaining fault is the job, and the message must say so'
        }

        It 'falls back to the job position when a job has no name' {
            # 'name' is optional, so the label must not degrade to empty quotes -- which
            # would name nothing while looking like it had named something.
            $cfgFile = Join-Path $TestDrive 'scope-unnamed.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; failOnWarning = $true
                                jobs = @(@{ projectFile = 'a.dproj' }, @{ projectFile = 'b.dproj'; verbosity = 'minimal' }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike '*in Build job #2 (unnamed)*' -Because 'the second job is the offender and its position identifies it'
            $err.Exception.Message | Should -Not -BeLike "*job ''*" -Because 'an empty quoted name names nothing'
        }

        It 'carries the scope on the <Case> message too, not just the gate pairing' -ForEach @(
            @{ Case = 'engine';        Job = @{ name = 'Tests';    projectFile = 'a.dproj'; engine = 'Turbo' };         Expect = "*Invalid build engine 'Turbo' in Build job 'Tests'*" }
            @{ Case = 'target';        Job = @{ name = 'Tests';    projectFile = 'a.dproj'; target = 'Publish' };       Expect = "*Invalid build target 'Publish' in Build job 'Tests'*" }
            @{ Case = 'quoted gate';   Job = @{ name = 'Main App'; projectFile = 'a.dproj'; failOnWarning = 'false' };  Expect = "*Invalid build failOnWarning 'false' in Build job 'Main App'*" }
        ) {
            $cfgFile = Join-Path $TestDrive "scope-$($Case -replace '\s', '-').json"
            Set-Content -LiteralPath $cfgFile -Value (@{ pipeline = @(@{ action = 'Build'; jobs = @($Job) }) } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike $Expect
        }

    }

    Context 'build validation errors name the layer each value came from (#34)' {

        # Naming the scope (#33) is not enough when the offending key is INHERITED: the
        # reader opens the block the error names, finds neither key, and has nothing to
        # act on. Provenance is tracked as a by-product of the real merge rather than
        # re-derived afterwards, so it cannot drift from the precedence rules (#31
        # changed those once already).

        It 'names the action entry when the job inherits the offending verbosity' {
            # The canonical case: the job block states only failOnWarning. verbosity
            # reaches it from the action entry, so the action scope itself is valid and
            # the fault only forms at the job -- where the key is nowhere to be seen.
            $cfgFile = Join-Path $TestDrive 'prov-inherited.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; verbosity = 'minimal'
                                jobs = @(@{ name = 'Tests'; projectFile = 'a.dproj'; failOnWarning = $true }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike "*in Build job 'Tests'*"
            $err.Exception.Message | Should -BeLike '*verbosity*<- the Build action entry*' -Because 'the job block does not contain verbosity at all, so the error must say where it came from'
        }

        It 'says "set here" when the value originates in the scope being validated' {
            $cfgFile = Join-Path $TestDrive 'prov-sethere.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; failOnWarning = $true
                                jobs = @(@{ name = 'Main App'; projectFile = 'a.dproj'; verbosity = 'minimal' }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike '*verbosity*<- set here*' -Because 'the job sets verbosity itself; pointing elsewhere would be wrong'
            $err.Exception.Message | Should -BeLike '*failOnWarning*<- the Build action entry*' -Because 'the other half of the pair IS inherited'
        }

        It 'names the config file defaults section' {
            $cfgFile = Join-Path $TestDrive 'prov-defaults.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = @{ verbosity = 'minimal' } }
                pipeline = @(@{ action = 'Build'; failOnWarning = $true
                                jobs = @(@{ name = 'Tests'; projectFile = 'a.dproj' }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike '*verbosity*<- the config file defaults.build section*'
        }

        It 'reports a command-line value as coming from the command line, not the file' {
            # Since #31 the CLI layer outranks the file, so a resolved value may have no
            # corresponding line in the JSON at all. Pointing at the file would send the
            # reader hunting for something that is not there.
            $cfgFile = Join-Path $TestDrive 'prov-cli.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; jobs = @(@{ name = 'Tests'; projectFile = 'a.dproj'; failOnWarning = $true }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile -BuildVerbosity 'minimal' } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike '*verbosity*<- a command-line parameter*'
            $err.Exception.Message | Should -Not -BeLike '*verbosity*<- the config file*' -Because 'the value is not in the file'
        }

        It 'reports both halves of the gate pairing, not just the verbosity' {
            $cfgFile = Join-Path $TestDrive 'prov-both.json'
            Set-Content -LiteralPath $cfgFile -Value (@{
                pipeline = @(@{ action = 'Build'; verbosity = 'quiet'; failOnHint = $true
                                jobs = @(@{ name = 'Tests'; projectFile = 'a.dproj' }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike '*verbosity*<-*'
            $err.Exception.Message | Should -BeLike '*failOnHint*<-*' -Because 'the PAIRING is the fault, so naming one half leaves the other to guess at'
            $err.Exception.Message | Should -Not -BeLike '*failOnWarning *<-*' -Because 'failOnWarning is off here and is not part of this fault'
        }

        It 'names the origin on the <Case> fault too' -ForEach @(
            @{ Case = 'engine'; Defaults = @{ engine = 'Turbo' };        Expect = '*engine*<- the config file defaults.build section*' }
            @{ Case = 'target'; Defaults = @{ target = 'Publish' };      Expect = '*target*<- the config file defaults.build section*' }
        ) {
            $cfgFile = Join-Path $TestDrive "prov-$Case.json"
            Set-Content -LiteralPath $cfgFile -Value (@{
                defaults = @{ build = $Defaults }
                pipeline = @(@{ action = 'Build'; jobs = @(@{ name = 'Tests'; projectFile = 'a.dproj' }) })
            } | ConvertTo-Json -Depth 6)

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike $Expect
        }

        It 'reproduces the inherited half against the real example file' {
            # Criterion fidelity, with a caveat recorded in the ticket: the example's
            # PRE-FIX content cannot reach its Tests job, because the action scope fails
            # first and aborts resolution. Correcting the action only -- the exact step
            # the reviewer took -- reaches the Main App job, where failOnWarning is
            # inherited while verbosity is set locally. That is the real inherited case
            # the shipped file can produce.
            $example = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'examples' 'delphi-ci.json'))
            $shipped = Get-Content -LiteralPath $example -Raw

            $broken = $shipped -replace '"verbosity": "normal"', '"verbosity": "minimal"'
            $broken | Should -Not -Be $shipped -Because 'the perturbation must actually re-break the example'
            $actionOnly = $broken -replace '("defines": \["RELEASE_MODE"\],\r?\n\s*"verbosity": )"minimal"', '$1"normal"'
            $actionOnly | Should -Not -Be $broken -Because 'the action-level correction must actually apply'

            $cfgFile = Join-Path $TestDrive 'example-action-only-prov.json'
            Set-Content -LiteralPath $cfgFile -Value $actionOnly -NoNewline

            $err = { Get-DelphiCiConfig -ConfigFile $cfgFile } | Should -Throw -PassThru
            $err.Exception.Message | Should -BeLike "*in Build job 'Main App'*"
            $err.Exception.Message | Should -BeLike '*failOnWarning*<- the Build action entry*' -Because "the Main App block does not contain failOnWarning; it is inherited"
            $err.Exception.Message | Should -BeLike '*verbosity*<- set here*' -Because 'Main App does set its own verbosity'
        }

        It 'appends nothing when no provenance is supplied' {
            # -Provenance is optional so the validator stays usable standalone. Called
            # without it the message must be exactly what it was before #34.
            $msg = & (Get-Module Delphi.PowerShell.CI) {
                try { Assert-BuildConfig @{ engine = 'Turbo' } -Scope 'the Build action defaults'; '' }
                catch { $_.Exception.Message }
            }
            $msg | Should -Be "Invalid build engine 'Turbo' in the Build action defaults. Valid values: MSBuild, DCCBuild"
            $msg | Should -Not -BeLike '*<-*'
        }

    }

    Context 'the shipped example configs actually resolve (#32)' {

        # SCHEMA-VALID IS NOT RESOLVABLE, and examples/delphi-ci.json proved it: it passed
        # Schema.Tests.ps1's 'validates the annotated example config that ships beside it'
        # for its whole life while `Invoke-DelphiCi -ConfigFile ./examples/delphi-ci.json`
        # -- the command in CLAUDE.md -- threw before running a single step. #24 taught
        # Assert-BuildConfig to refuse failOnWarning beside verbosity 'minimal' (a gate
        # that cannot fire) and the example was not updated with it, so the file handed to
        # config authors as the reference was itself invalid.
        #
        # Test-Json cannot catch this class of defect at all: the schema constrains KEYS
        # and value sets, while what broke here is a relationship BETWEEN two valid values.
        # Only the resolver knows those rules, so only the resolver can check the example.

        It 'resolves every example config under examples/ without throwing' {
            $examplesDir = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'examples'))

            # Keyed on the resolver's own contract -- a config file is one that declares a
            # 'pipeline' -- rather than on a filename, so an example added later is covered
            # automatically and a non-config .json under examples/ is not swept in.
            $configs = @(Get-ChildItem -LiteralPath $examplesDir -Filter '*.json' -Recurse -File |
                Where-Object {
                    try { $null -ne ((Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json).PSObject.Properties['pipeline']) }
                    catch { $false }
                })

            # A glob that matched nothing passes every assertion below it, which is the
            # failure shape this whole file keeps running into. Name the count.
            @($configs).Count | Should -BeGreaterThan 0 -Because "no example config with a 'pipeline' was found under $examplesDir -- the glob matched nothing, so nothing was checked"

            $failures = foreach ($c in $configs) {
                try { $null = Get-DelphiCiConfig -ConfigFile $c.FullName }
                catch { "$($c.Name): $($_.Exception.Message)" }
            }
            @($failures) | Should -BeNullOrEmpty -Because "an example config that the resolver rejects is handed to users as the reference: $(@($failures) -join ' | ')"
        }

        It 'checks an example that exercises a real pipeline, not an empty one' {
            # Anti-vacuity for the test above: `{"pipeline":[]}` resolves perfectly and
            # would sail through it. Assert the annotated example still demonstrates a
            # substantial pipeline, so trimming it cannot quietly weaken the gate.
            $example = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'examples' 'delphi-ci.json'))
            $config  = Get-DelphiCiConfig -ConfigFile $example

            @($config.Pipeline).Count | Should -BeGreaterThan 5 -Because "the annotated example should demonstrate a real pipeline; it resolved $(@($config.Pipeline).Count) actions"
            @($config.Pipeline | Where-Object { $_.Action -eq 'Build' } | ForEach-Object { $_.Jobs }).Count |
                Should -BeGreaterThan 0 -Because 'a reference config with no build job demonstrates nothing about the engine that resolves it'
        }

        It 'still demonstrates failOnWarning on a job whose verbosity the gate can read' {
            # The fix for #32 could have been to delete failOnWarning from the example,
            # which would resolve and teach nothing -- the feature is documented and copied
            # from here. So assert the DEMONSTRATION survives, not merely the resolution:
            # at least one build job with the gate on AND a verbosity #24 permits.
            $example = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..' 'examples' 'delphi-ci.json'))
            $jobs    = @(Get-DelphiCiConfig -ConfigFile $example |
                         ForEach-Object { $_.Pipeline } |
                         Where-Object { $_.Action -eq 'Build' } |
                         ForEach-Object { $_.Jobs })

            $gated = @($jobs | Where-Object { [bool]$_['failOnWarning'] -and $_['verbosity'] -notin @('quiet', 'minimal') })
            @($gated).Count | Should -BeGreaterThan 0 -Because "the example must keep showing a usable failOnWarning gate; its build jobs resolved to $(($jobs | ForEach-Object { "$($_['name'])=failOnWarning:$($_['failOnWarning']),verbosity:$($_['verbosity'])" }) -join '; ')"
        }

    }

}
