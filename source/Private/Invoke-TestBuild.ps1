function Invoke-TestBuild {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$TestProjectFile,

        [string]$Platform = 'Win32',

        [string]$Configuration = 'Debug',

        [string]$Toolchain = 'Latest',

        [ValidateSet('MSBuild', 'DCCBuild')]
        [string]$BuildEngine = 'MSBuild',

        [string[]]$Defines = @()
    )

    # Normalise extension to match the engine.
    $expectedExt = if ($BuildEngine -eq 'DCCBuild') { '.dpr' } else { '.dproj' }
    if ([System.IO.Path]::GetExtension($TestProjectFile) -ne $expectedExt) {
        $TestProjectFile = [System.IO.Path]::ChangeExtension($TestProjectFile, $expectedExt)
    }

    # Toolchain resolution is Invoke-BuildPipeline's job; this function used to
    # carry its own copy of the inspect argument list, and both copies were wrong
    # for a pinned version (#30).
    $buildArgs = [System.Collections.Generic.List[string]]@(
        '-ProjectFile', $TestProjectFile,
        '-Platform',    $Platform,
        '-Config',      $Configuration,
        '-Verbosity',   'quiet',
        '-ShowOutput'
    )
    foreach ($d in $Defines) {
        $buildArgs.Add('-Define')
        $buildArgs.Add($d)
    }

    return Invoke-BuildPipeline -Toolchain $Toolchain -Platform $Platform -BuildArgs $buildArgs.ToArray() -Engine $BuildEngine
}
