# Resolve a pinned -Toolchain value (anything other than 'Latest') to an
# installation root, gating on delphi-inspect's readiness assessment the same way
# the -DetectLatest path does.
#
# WHY TWO INSPECT CALLS AND NOT ONE -Locate (#30).  -Locate takes a name and
# returns the registry RootDir, but it accepts neither -Platform nor -BuildSystem
# (they belong to inspect's ListInstalled/DetectLatest parameter sets) and it
# performs no readiness assessment at all.  Pinning through it would return a
# root for an installation that cannot build the requested platform -- and under
# MSBuild that surfaces as the F1026 / "Expected configuration file missing"
# class of failure that readiness gating exists to pre-empt.  So:
#
#   1. -Resolve  canonicalises the caller's value to a verDefine.  This is what
#      keeps aliases working ('Florence', '13 Florence', 'Delphi 13 Florence',
#      'VER370'); the alias table lives in the dataset, not in this module.
#   2. -ListInstalled -Readiness all  reports every dataset entry's readiness for
#      the requested platform and build system.  The entry matching the verDefine
#      from step 1 decides the outcome.
#
# Returns a result object; the caller reports .Message and fails.  Never throws
# for a resolution failure -- an unknown alias and an unready install are normal
# outcomes, not exceptions.
function Resolve-PinnedToolchain {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Toolchain,

        [Parameter(Mandatory)]
        [string]$Platform,

        [Parameter(Mandatory)]
        [ValidateSet('DCC', 'MSBuild')]
        [string]$BuildSystem
    )

    $inspectPath = Join-Path $script:BundledToolsDir 'delphi-inspect.ps1'

    $newFailure = {
        param([string]$Text)
        [PSCustomObject]@{ Success = $false; RootDir = $null; VerDefine = $null; ProductName = $null; Readiness = $null; Message = $Text }
    }

    # Read a property that a given inspect result shape may not carry at all.
    # Under Set-StrictMode -Version Latest a direct dereference of an absent
    # property throws, and the DCC and MSBuild readiness shapes differ.
    $getProp = {
        param($Obj, [string]$Name, $Default)
        if ($null -ne $Obj -and $null -ne $Obj.PSObject.Properties[$Name]) { $Obj.PSObject.Properties[$Name].Value } else { $Default }
    }

    $invokeInspect = {
        param([string[]]$InspectArgs)
        $raw = & $script:PowerShellExe -NoProfile -NonInteractive -File $inspectPath @InspectArgs 2>&1
        try { return ($raw -join '') | ConvertFrom-Json }
        catch { return $null }
    }

    # --- 1. Canonicalise the caller's value to a verDefine -------------------
    $resolved = & $invokeInspect @('-Resolve', '-Name', $Toolchain, '-Format', 'json')
    if ($null -eq $resolved) {
        return & $newFailure "delphi-inspect could not resolve toolchain '$Toolchain' -- its output was not valid JSON."
    }
    if (-not (& $getProp $resolved 'ok' $false)) {
        $detail = & $getProp (& $getProp $resolved 'error' $null) 'message' "Alias not found: $Toolchain"
        return & $newFailure "Unknown Delphi version '$Toolchain' ($detail). Use a VER string (VER370), a product name (Delphi 13 Florence), a dataset alias (Florence), or 'Latest'."
    }
    $verDefine   = & $getProp $resolved.result 'verDefine'   $null
    $productName = & $getProp $resolved.result 'productName' $verDefine
    if ([string]::IsNullOrWhiteSpace($verDefine)) {
        return & $newFailure "delphi-inspect resolved toolchain '$Toolchain' but reported no verDefine for it."
    }

    # --- 2. Assess that version's readiness for this platform/build system ---
    $listed = & $invokeInspect @('-ListInstalled', '-Platform', $Platform, '-BuildSystem', $BuildSystem, '-Readiness', 'all', '-Format', 'json')
    if ($null -eq $listed -or -not (& $getProp $listed 'ok' $false)) {
        return & $newFailure "delphi-inspect could not assess installed toolchains for $Platform with $BuildSystem."
    }

    $entry = @($listed.result.installations | Where-Object { $_.verDefine -eq $verDefine })
    if ($entry.Count -eq 0) {
        return & $newFailure "delphi-inspect resolved '$Toolchain' to $verDefine, but reported no installation entry for it. The dataset the two commands read may disagree."
    }
    $install   = $entry[0]
    $readiness = & $getProp $install 'readiness' 'notFound'
    $label     = "$productName ($verDefine)"

    switch ($readiness) {
        'ready' {
            $rootDir = & $getProp $install 'rootDir' $null
            if ([string]::IsNullOrWhiteSpace($rootDir)) {
                return & $newFailure "$label reports readiness 'ready' for $Platform with $BuildSystem but returned an empty rootDir."
            }
            return [PSCustomObject]@{
                Success     = $true
                RootDir     = $rootDir
                VerDefine   = $verDefine
                ProductName = $productName
                Readiness   = $readiness
                Message     = $null
            }
        }
        'notApplicable' {
            return & $newFailure "$label does not support $Platform with $BuildSystem."
        }
        'notFound' {
            return & $newFailure "$label is not installed -- the registry reports no entry for it. Use -Toolchain Latest for the newest ready installation, or -ToolchainRootDir for an installation that has no registry entry."
        }
        default {
            # partialInstall: name what is actually missing. The component fields
            # differ per build system, so probe rather than assume, and treat only
            # an explicit $false as missing ($null means not assessed).
            $missing = [System.Collections.Generic.List[string]]::new()
            $checks = @(
                @{ Prop = 'rootDirExists';            Text = 'its rootDir does not exist' }
                @{ Prop = 'rsvarsFound';              Text = 'rsvars.bat is missing' }
                @{ Prop = 'compilerFound';            Text = 'the compiler is missing' }
                @{ Prop = 'cfgFound';                 Text = 'the compiler .cfg is missing' }
                @{ Prop = 'envOptionsFound';          Text = 'EnvOptions.proj is missing' }
                @{ Prop = 'envOptionsHasLibraryPath'; Text = 'EnvOptions.proj carries no DelphiLibraryPath' }
            )
            foreach ($check in $checks) {
                if ((& $getProp $install $check.Prop $null) -eq $false) { $missing.Add($check.Text) }
            }

            # The paths make it actionable: inspect reports where it looked.
            $where = [System.Collections.Generic.List[string]]::new()
            if ((& $getProp $install 'compilerFound' $null) -eq $false) {
                $compilerPath = & $getProp $install 'compilerPath' $null
                if (-not [string]::IsNullOrWhiteSpace($compilerPath)) { $where.Add("looked for the compiler at $compilerPath") }
            }
            if ((& $getProp $install 'rsvarsFound' $null) -eq $false) {
                $rsvarsPath = & $getProp $install 'rsvarsPath' $null
                if (-not [string]::IsNullOrWhiteSpace($rsvarsPath)) { $where.Add("looked for rsvars.bat at $rsvarsPath") }
            }

            $detail = if ($missing.Count -gt 0) { $missing -join '; ' } else { "readiness is '$readiness'" }
            $suffix = if ($where.Count -gt 0) { ' (' + ($where -join '; ') + ')' } else { '' }
            return & $newFailure "$label is installed but not ready for $Platform with ${BuildSystem}: $detail$suffix. Pass -ToolchainRootDir to build against it anyway, bypassing readiness validation."
        }
    }
}
