function Resolve-DelphiCiConfig {
    [CmdletBinding()]
    param(
        [string]$ConfigFile,
        [hashtable]$Overrides = @{}
    )

    # -------------------------------------------------------------------------
    # Built-in defaults (keyed by action type)
    # -------------------------------------------------------------------------
    $builtInDefaults = @{
        clean = @{
            level                   = 'basic'
            outputLevel             = 'detailed'
            includeFilePattern      = @()
            excludeDirectoryPattern = @()
            configFile              = ''
            recycleBin              = $false
            check                   = $false
        }
        build = @{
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
            noConfig       = $false
            # Diagnostic gates, both OFF by default so no existing pipeline changes behaviour (#24).
            # Neither engine fails a build on a warning -- msbuild certainly does not -- so a repo
            # whose standard is "zero warnings" has to ask for it here.
            failOnWarning  = $false
            failOnHint     = $false
        }
        run = @{
            timeoutSeconds = 10
            arguments      = @()
        }
        incver = @{
            target     = ''
            style      = ''
            part       = ''
            pattern    = ''
            dateformat = 'yyyy.mm.dd'
        }
        copy = @{
            flatten           = $false
            overwrite         = $true
            createDestination = $true
            checksum          = $false
        }
        compress = @{
            overwrite = $true
            checksum  = $false
        }
        coverage = @{
            engine         = 'DelphiCodeCoverage'
            enginePath     = ''
            dproj          = ''
            sourceDir      = @()
            units          = @()
            excludeUnits   = @()
            outputDir      = 'coverage'
            formats        = @('html')
            threshold      = 0
            arguments      = @()
            timeoutSeconds = 300
            badge          = ''
        }
        callgraph = @{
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
        codesign = @{
            action       = 'Sign'
            engine       = 'AzureTrustedSigning'
            signToolPath = ''
            dlibPath     = ''
            metadataPath = ''
            envFile      = ''
        }
        test = @{
            resultsFile    = ''
            arguments      = ''
            timeoutSeconds = 300
            badge          = ''
            badgeLabel     = 'DUnitX'
            readme         = ''
            summary        = ''
            summaryLevel   = 'detailed'
            summaryTitle   = ''
            # Off by default, matching the tool: a report carrying measured
            # durations differs between two identical runs, so a committed
            # report would diff on every CI run.
            includeTimes   = $false
            failOnIgnored  = $false
            allowFailure   = $false
        }
        format = @{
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

    # -------------------------------------------------------------------------
    # Load JSON config file
    # -------------------------------------------------------------------------
    $root      = $null
    $json      = $null
    $configDir = $null

    if ($ConfigFile) {
        $cfgItem   = Get-Item -LiteralPath $ConfigFile -ErrorAction Stop
        $configDir = $cfgItem.DirectoryName
        $json      = Get-Content -LiteralPath $cfgItem.FullName -Raw -ErrorAction Stop |
                     ConvertFrom-Json

        if ($json.PSObject.Properties['root'] -and
            -not [string]::IsNullOrWhiteSpace($json.root)) {
            $root = $json.root
            if (-not [System.IO.Path]::IsPathRooted($root)) {
                $root = Join-Path $configDir $root
            }
        } else {
            $root = $configDir
        }
    }

    # -------------------------------------------------------------------------
    # Merge JSON "defaults" section onto built-in defaults
    # -------------------------------------------------------------------------
    # $defaultsOrigin tracks which LAYER each key's value came from, in parallel with the
    # merge that produced it (#34). Error messages about an INHERITED value are otherwise
    # unactionable: the offending key may not appear anywhere in the block the error names
    # -- see the example's 'Tests' job, which states neither verbosity nor failOnWarning.
    $effectiveDefaults = @{}
    $defaultsOrigin    = @{}
    foreach ($actionType in $builtInDefaults.Keys) {
        $effectiveDefaults[$actionType] = $builtInDefaults[$actionType].Clone()
        $origin = @{}
        foreach ($k in $builtInDefaults[$actionType].Keys) { $origin[$k] = 'the built-in defaults' }
        $defaultsOrigin[$actionType] = $origin
    }

    if ($null -ne $json -and $json.PSObject.Properties['defaults']) {
        $jsonDefaults = $json.defaults
        foreach ($actionType in $builtInDefaults.Keys) {
            if ($jsonDefaults.PSObject.Properties[$actionType]) {
                $layer = ConvertTo-Hashtable $jsonDefaults.$actionType
                $effectiveDefaults[$actionType] = Merge-ActionConfig `
                    -Base  $effectiveDefaults[$actionType] `
                    -Layer $layer `
                    -Provenance $defaultsOrigin[$actionType] `
                    -LayerName "the config file defaults.$actionType section"
            }
        }
    }

    # -------------------------------------------------------------------------
    # Load JSON pipeline
    # -------------------------------------------------------------------------
    $pipeline = $null

    if ($null -ne $json) {
        if ($json.PSObject.Properties['pipeline']) {
            $pipeline = @($json.pipeline)
        }
        else {
            throw "Config file must define a 'pipeline' array. The legacy 'steps' and named-section JSON format has been removed."
        }
    }

    # -------------------------------------------------------------------------
    # Collect CLI overrides into a per-action layer
    #
    # THESE ARE NOT MERGED HERE (#31). The CLI layer is the TOP layer, applied
    # after the action-level and job-level layers further down:
    #
    #     built-in defaults -> json defaults -> action-level -> job-level -> CLI
    #
    # It used to be folded into $effectiveDefaults at this point, which made it
    # the BOTTOM-but-one layer -- so any key the config stated explicitly beat
    # anything typed on the command line, and `-FormatCheck $true` against a
    # config carrying "check": false was a silent no-op. Only parameters actually
    # bound by the caller reach $Overrides, so an unspecified parameter still
    # contributes no key and changes nothing.
    # -------------------------------------------------------------------------
    $cliLayers = @{}

    if ($Overrides.ContainsKey('Root') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['Root'])) {
        $root = $Overrides['Root']
    }

    # Clean CLI overrides
    $cleanCliLayer = @{}
    if ($Overrides.ContainsKey('CleanLevel') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CleanLevel']))             { $cleanCliLayer['level']        = $Overrides['CleanLevel'] }
    if ($Overrides.ContainsKey('CleanOutputLevel') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CleanOutputLevel']))       { $cleanCliLayer['outputLevel']  = $Overrides['CleanOutputLevel'] }
    if ($Overrides.ContainsKey('CleanIncludeFilePattern') -and
        $null -ne $Overrides['CleanIncludeFilePattern'])                         { $cleanCliLayer['includeFilePattern!'] = @($Overrides['CleanIncludeFilePattern']) }
    if ($Overrides.ContainsKey('CleanExcludeDirectoryPattern') -and
        $null -ne $Overrides['CleanExcludeDirectoryPattern'])                    { $cleanCliLayer['excludeDirectoryPattern!'] = @($Overrides['CleanExcludeDirectoryPattern']) }
    if ($Overrides.ContainsKey('CleanConfigFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CleanConfigFile']))        { $cleanCliLayer['configFile']   = $Overrides['CleanConfigFile'] }
    if ($Overrides.ContainsKey('CleanRecycleBin') -and
        $null -ne $Overrides['CleanRecycleBin'])                                 { $cleanCliLayer['recycleBin']   = [bool]$Overrides['CleanRecycleBin'] }
    if ($Overrides.ContainsKey('CleanCheck') -and
        $null -ne $Overrides['CleanCheck'])                                      { $cleanCliLayer['check']        = [bool]$Overrides['CleanCheck'] }
    if ($cleanCliLayer.Count -gt 0) { $cliLayers['clean'] = $cleanCliLayer }

    # Build CLI overrides
    $buildCliLayer = @{}
    if ($Overrides.ContainsKey('BuildEngine') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['BuildEngine']))            { $buildCliLayer['engine']       = $Overrides['BuildEngine'] }
    $toolchainCliLayer = @{}
    if ($Overrides.ContainsKey('Toolchain') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['Toolchain']))              { $toolchainCliLayer['version'] = $Overrides['Toolchain'] }
    if ($Overrides.ContainsKey('ToolchainRootDir') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['ToolchainRootDir']))       { $toolchainCliLayer['rootDir'] = $Overrides['ToolchainRootDir'] }
    if ($toolchainCliLayer.Count -gt 0)                                          { $buildCliLayer['toolchain']    = $toolchainCliLayer }
    if ($Overrides.ContainsKey('Platform') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['Platform']))               { $buildCliLayer['platform']     = $Overrides['Platform'] }
    if ($Overrides.ContainsKey('Configuration') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['Configuration']))          { $buildCliLayer['configuration'] = $Overrides['Configuration'] }
    if ($Overrides.ContainsKey('Defines') -and $null -ne $Overrides['Defines']) {
        $buildCliLayer['defines!'] = @($Overrides['Defines'] | ForEach-Object { $_ -split ',' } |
                                       ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    }
    if ($Overrides.ContainsKey('BuildVerbosity') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['BuildVerbosity']))         { $buildCliLayer['verbosity']    = $Overrides['BuildVerbosity'] }
    if ($Overrides.ContainsKey('BuildTarget') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['BuildTarget']))            { $buildCliLayer['target']       = $Overrides['BuildTarget'] }
    if ($Overrides.ContainsKey('ExeOutputDir') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['ExeOutputDir']))           { $buildCliLayer['exeOutputDir'] = $Overrides['ExeOutputDir'] }
    if ($Overrides.ContainsKey('DcuOutputDir') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['DcuOutputDir']))           { $buildCliLayer['dcuOutputDir'] = $Overrides['DcuOutputDir'] }
    if ($Overrides.ContainsKey('UnitSearchPath') -and
        $null -ne $Overrides['UnitSearchPath'])                                  { $buildCliLayer['unitSearchPath!'] = @($Overrides['UnitSearchPath']) }
    if ($Overrides.ContainsKey('IncludePath') -and
        $null -ne $Overrides['IncludePath'])                                     { $buildCliLayer['includePath!'] = @($Overrides['IncludePath']) }
    if ($Overrides.ContainsKey('Namespace') -and
        $null -ne $Overrides['Namespace'])                                       { $buildCliLayer['namespace!']   = @($Overrides['Namespace']) }
    if ($Overrides.ContainsKey('NoConfig') -and
        $null -ne $Overrides['NoConfig'])                                        { $buildCliLayer['noConfig']     = [bool]$Overrides['NoConfig'] }
    if ($Overrides.ContainsKey('BuildFailOnWarning') -and
        $null -ne $Overrides['BuildFailOnWarning'])                              { $buildCliLayer['failOnWarning'] = [bool]$Overrides['BuildFailOnWarning'] }
    if ($Overrides.ContainsKey('BuildFailOnHint') -and
        $null -ne $Overrides['BuildFailOnHint'])                                 { $buildCliLayer['failOnHint']   = [bool]$Overrides['BuildFailOnHint'] }
    if ($buildCliLayer.Count -gt 0) { $cliLayers['build'] = $buildCliLayer }

    # Run CLI overrides
    $runCliLayer = @{}
    if ($Overrides.ContainsKey('RunTimeoutSeconds') -and
        $null -ne $Overrides['RunTimeoutSeconds'])                               { $runCliLayer['timeoutSeconds'] = [int]$Overrides['RunTimeoutSeconds'] }
    if ($Overrides.ContainsKey('RunArguments') -and
        $null -ne $Overrides['RunArguments'])                                    { $runCliLayer['arguments!']    = @($Overrides['RunArguments']) }
    if ($runCliLayer.Count -gt 0) { $cliLayers['run'] = $runCliLayer }

    # IncVer CLI overrides
    $incverCliLayer = @{}
    if ($Overrides.ContainsKey('IncVerTarget') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['IncVerTarget']))     { $incverCliLayer['target']     = $Overrides['IncVerTarget'] }
    if ($Overrides.ContainsKey('IncVerStyle') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['IncVerStyle']))      { $incverCliLayer['style']      = $Overrides['IncVerStyle'] }
    if ($Overrides.ContainsKey('IncVerPart') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['IncVerPart']))       { $incverCliLayer['part']       = $Overrides['IncVerPart'] }
    if ($Overrides.ContainsKey('IncVerPattern') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['IncVerPattern']))    { $incverCliLayer['pattern']    = $Overrides['IncVerPattern'] }
    if ($Overrides.ContainsKey('IncVerDateformat') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['IncVerDateformat'])) { $incverCliLayer['dateformat'] = $Overrides['IncVerDateformat'] }
    if ($incverCliLayer.Count -gt 0) { $cliLayers['incver'] = $incverCliLayer }

    # Copy CLI overrides
    $copyCliLayer = @{}
    if ($Overrides.ContainsKey('CopyFlatten') -and
        $null -ne $Overrides['CopyFlatten'])                             { $copyCliLayer['flatten']           = [bool]$Overrides['CopyFlatten'] }
    if ($Overrides.ContainsKey('CopyOverwrite') -and
        $null -ne $Overrides['CopyOverwrite'])                           { $copyCliLayer['overwrite']         = [bool]$Overrides['CopyOverwrite'] }
    if ($Overrides.ContainsKey('CopyCreateDestination') -and
        $null -ne $Overrides['CopyCreateDestination'])                   { $copyCliLayer['createDestination'] = [bool]$Overrides['CopyCreateDestination'] }
    if ($Overrides.ContainsKey('CopyChecksum') -and
        $null -ne $Overrides['CopyChecksum'])                            { $copyCliLayer['checksum']          = [bool]$Overrides['CopyChecksum'] }
    if ($copyCliLayer.Count -gt 0) { $cliLayers['copy'] = $copyCliLayer }

    # Compress CLI overrides
    $compressCliLayer = @{}
    if ($Overrides.ContainsKey('CompressOverwrite') -and
        $null -ne $Overrides['CompressOverwrite'])                       { $compressCliLayer['overwrite'] = [bool]$Overrides['CompressOverwrite'] }
    if ($Overrides.ContainsKey('CompressChecksum') -and
        $null -ne $Overrides['CompressChecksum'])                        { $compressCliLayer['checksum']  = [bool]$Overrides['CompressChecksum'] }
    if ($compressCliLayer.Count -gt 0) { $cliLayers['compress'] = $compressCliLayer }

    # Coverage CLI overrides
    $coverageCliLayer = @{}
    if ($Overrides.ContainsKey('CoverageEngine') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CoverageEngine']))           { $coverageCliLayer['engine']         = $Overrides['CoverageEngine'] }
    if ($Overrides.ContainsKey('CoverageEnginePath') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CoverageEnginePath']))       { $coverageCliLayer['enginePath']     = $Overrides['CoverageEnginePath'] }
    if ($Overrides.ContainsKey('CoverageDproj') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CoverageDproj']))            { $coverageCliLayer['dproj']          = $Overrides['CoverageDproj'] }
    if ($Overrides.ContainsKey('CoverageSourceDir') -and
        $null -ne $Overrides['CoverageSourceDir'])                                 { $coverageCliLayer['sourceDir!']     = @($Overrides['CoverageSourceDir']) }
    if ($Overrides.ContainsKey('CoverageUnits') -and
        $null -ne $Overrides['CoverageUnits'])                                     { $coverageCliLayer['units!']         = @($Overrides['CoverageUnits']) }
    if ($Overrides.ContainsKey('CoverageExcludeUnits') -and
        $null -ne $Overrides['CoverageExcludeUnits'])                              { $coverageCliLayer['excludeUnits!']  = @($Overrides['CoverageExcludeUnits']) }
    if ($Overrides.ContainsKey('CoverageOutputDir') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CoverageOutputDir']))        { $coverageCliLayer['outputDir']      = $Overrides['CoverageOutputDir'] }
    if ($Overrides.ContainsKey('CoverageFormats') -and
        $null -ne $Overrides['CoverageFormats'])                                   { $coverageCliLayer['formats!']       = @($Overrides['CoverageFormats']) }
    if ($Overrides.ContainsKey('CoverageThreshold') -and
        $null -ne $Overrides['CoverageThreshold'])                                 { $coverageCliLayer['threshold']      = [int]$Overrides['CoverageThreshold'] }
    if ($Overrides.ContainsKey('CoverageTimeoutSeconds') -and
        $null -ne $Overrides['CoverageTimeoutSeconds'])                            { $coverageCliLayer['timeoutSeconds'] = [int]$Overrides['CoverageTimeoutSeconds'] }
    if ($Overrides.ContainsKey('CoverageBadge') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CoverageBadge']))            { $coverageCliLayer['badge']          = $Overrides['CoverageBadge'] }
    if ($coverageCliLayer.Count -gt 0) { $cliLayers['coverage'] = $coverageCliLayer }

    # Test CLI overrides
    $testCliLayer = @{}
    if ($Overrides.ContainsKey('TestResultsFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestResultsFile']))      { $testCliLayer['resultsFile']    = $Overrides['TestResultsFile'] }
    if ($Overrides.ContainsKey('TestArguments') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestArguments']))        { $testCliLayer['arguments']      = $Overrides['TestArguments'] }
    if ($Overrides.ContainsKey('TestTimeoutSeconds') -and
        $null -ne $Overrides['TestTimeoutSeconds'])                            { $testCliLayer['timeoutSeconds'] = [int]$Overrides['TestTimeoutSeconds'] }
    if ($Overrides.ContainsKey('TestBadge') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestBadge']))            { $testCliLayer['badge']          = $Overrides['TestBadge'] }
    if ($Overrides.ContainsKey('TestBadgeLabel') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestBadgeLabel']))       { $testCliLayer['badgeLabel']     = $Overrides['TestBadgeLabel'] }
    if ($Overrides.ContainsKey('TestReadme') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestReadme']))           { $testCliLayer['readme']         = $Overrides['TestReadme'] }
    if ($Overrides.ContainsKey('TestSummary') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestSummary']))          { $testCliLayer['summary']        = $Overrides['TestSummary'] }
    if ($Overrides.ContainsKey('TestSummaryLevel') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestSummaryLevel']))     { $testCliLayer['summaryLevel']   = $Overrides['TestSummaryLevel'] }
    if ($Overrides.ContainsKey('TestSummaryTitle') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['TestSummaryTitle']))     { $testCliLayer['summaryTitle']   = $Overrides['TestSummaryTitle'] }
    if ($Overrides.ContainsKey('TestIncludeTimes') -and
        $null -ne $Overrides['TestIncludeTimes'])                              { $testCliLayer['includeTimes']   = [bool]$Overrides['TestIncludeTimes'] }
    if ($Overrides.ContainsKey('TestFailOnIgnored') -and
        $null -ne $Overrides['TestFailOnIgnored'])                             { $testCliLayer['failOnIgnored']  = [bool]$Overrides['TestFailOnIgnored'] }
    if ($Overrides.ContainsKey('TestAllowFailure') -and
        $null -ne $Overrides['TestAllowFailure'])                              { $testCliLayer['allowFailure']   = [bool]$Overrides['TestAllowFailure'] }
    if ($testCliLayer.Count -gt 0) { $cliLayers['test'] = $testCliLayer }

    # CallGraph CLI overrides
    $callGraphCliLayer = @{}
    if ($Overrides.ContainsKey('CallGraphPath') -and
        $null -ne $Overrides['CallGraphPath'])                                      { $callGraphCliLayer['path!']            = @($Overrides['CallGraphPath']) }
    if ($Overrides.ContainsKey('CallGraphEngine') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphEngine']))           { $callGraphCliLayer['engine']           = $Overrides['CallGraphEngine'] }
    if ($Overrides.ContainsKey('CallGraphEnginePath') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphEnginePath']))       { $callGraphCliLayer['enginePath']       = $Overrides['CallGraphEnginePath'] }
    if ($Overrides.ContainsKey('CallGraphOutputDir') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphOutputDir']))        { $callGraphCliLayer['outputDir']        = $Overrides['CallGraphOutputDir'] }
    if ($Overrides.ContainsKey('CallGraphFormats') -and
        $null -ne $Overrides['CallGraphFormats'])                                   { $callGraphCliLayer['formats!']         = @($Overrides['CallGraphFormats']) }
    if ($Overrides.ContainsKey('CallGraphJsonFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphJsonFile']))         { $callGraphCliLayer['jsonFile']         = $Overrides['CallGraphJsonFile'] }
    if ($Overrides.ContainsKey('CallGraphDotFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphDotFile']))          { $callGraphCliLayer['dotFile']          = $Overrides['CallGraphDotFile'] }
    if ($Overrides.ContainsKey('CallGraphSummaryFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphSummaryFile']))      { $callGraphCliLayer['summaryFile']      = $Overrides['CallGraphSummaryFile'] }
    if ($Overrides.ContainsKey('CallGraphClass') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphClass']))            { $callGraphCliLayer['class']            = $Overrides['CallGraphClass'] }
    if ($Overrides.ContainsKey('CallGraphAnnotations') -and
        $null -ne $Overrides['CallGraphAnnotations'])                               { $callGraphCliLayer['annotations']      = [bool]$Overrides['CallGraphAnnotations'] }
    if ($Overrides.ContainsKey('CallGraphDeterministic') -and
        $null -ne $Overrides['CallGraphDeterministic'])                              { $callGraphCliLayer['deterministic']    = [bool]$Overrides['CallGraphDeterministic'] }
    if ($Overrides.ContainsKey('CallGraphGraphKind') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphGraphKind']))        { $callGraphCliLayer['graphKind']        = $Overrides['CallGraphGraphKind'] }
    if ($Overrides.ContainsKey('CallGraphGraphVizUses') -and
        $null -ne $Overrides['CallGraphGraphVizUses'])                              { $callGraphCliLayer['graphVizUses']     = [bool]$Overrides['CallGraphGraphVizUses'] }
    if ($Overrides.ContainsKey('CallGraphGraphVizClasses') -and
        $null -ne $Overrides['CallGraphGraphVizClasses'])                           { $callGraphCliLayer['graphVizClasses']  = [bool]$Overrides['CallGraphGraphVizClasses'] }
    if ($Overrides.ContainsKey('CallGraphPasDocOptions') -and
        $null -ne $Overrides['CallGraphPasDocOptions'])                             { $callGraphCliLayer['pasDocOptions!']   = @($Overrides['CallGraphPasDocOptions']) }
    if ($Overrides.ContainsKey('CallGraphProjectFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphProjectFile']))      { $callGraphCliLayer['projectFile']      = $Overrides['CallGraphProjectFile'] }
    if ($Overrides.ContainsKey('CallGraphGraphVizExclude') -and
        $null -ne $Overrides['CallGraphGraphVizExclude'])                           { $callGraphCliLayer['graphVizExclude!'] = @($Overrides['CallGraphGraphVizExclude']) }
    if ($Overrides.ContainsKey('CallGraphEngineArguments') -and
        $null -ne $Overrides['CallGraphEngineArguments'])                           { $callGraphCliLayer['engineArguments!'] = @($Overrides['CallGraphEngineArguments']) }
    if ($Overrides.ContainsKey('CallGraphTimeoutSeconds') -and
        $null -ne $Overrides['CallGraphTimeoutSeconds'])                            { $callGraphCliLayer['timeoutSeconds']   = [int]$Overrides['CallGraphTimeoutSeconds'] }
    if ($callGraphCliLayer.Count -gt 0) { $cliLayers['callgraph'] = $callGraphCliLayer }

    # --- Codesign CLI layer ---
    $codesignCliLayer = @{}
    if ($Overrides.ContainsKey('CodesignAction') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CodesignAction']))              { $codesignCliLayer['action']       = $Overrides['CodesignAction'] }
    if ($Overrides.ContainsKey('CodesignEngine') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CodesignEngine']))              { $codesignCliLayer['engine']       = $Overrides['CodesignEngine'] }
    if ($Overrides.ContainsKey('CodesignSignToolPath') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CodesignSignToolPath']))        { $codesignCliLayer['signToolPath'] = $Overrides['CodesignSignToolPath'] }
    if ($Overrides.ContainsKey('CodesignDlibPath') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CodesignDlibPath']))            { $codesignCliLayer['dlibPath']     = $Overrides['CodesignDlibPath'] }
    if ($Overrides.ContainsKey('CodesignMetadataPath') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CodesignMetadataPath']))        { $codesignCliLayer['metadataPath'] = $Overrides['CodesignMetadataPath'] }
    if ($Overrides.ContainsKey('CodesignEnvFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['CodesignEnvFile']))             { $codesignCliLayer['envFile']      = $Overrides['CodesignEnvFile'] }
    if ($codesignCliLayer.Count -gt 0) { $cliLayers['codesign'] = $codesignCliLayer }

    # --- Format CLI layer ---
    $formatCliLayer = @{}
    if ($Overrides.ContainsKey('FormatEngine') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['FormatEngine']))               { $formatCliLayer['engine']           = $Overrides['FormatEngine'] }
    if ($Overrides.ContainsKey('FormatEnginePath') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['FormatEnginePath']))           { $formatCliLayer['enginePath']       = $Overrides['FormatEnginePath'] }
    if ($Overrides.ContainsKey('FormatEngineConfigFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['FormatEngineConfigFile']))     { $formatCliLayer['engineConfigFile'] = $Overrides['FormatEngineConfigFile'] }
    if ($Overrides.ContainsKey('FormatPath') -and
        $null -ne $Overrides['FormatPath'])                                          { $formatCliLayer['path!']            = @($Overrides['FormatPath']) }
    if ($Overrides.ContainsKey('FormatIncludeFilePattern') -and
        $null -ne $Overrides['FormatIncludeFilePattern'])                            { $formatCliLayer['includeFilePattern!'] = @($Overrides['FormatIncludeFilePattern']) }
    if ($Overrides.ContainsKey('FormatExcludeDirectoryPattern') -and
        $null -ne $Overrides['FormatExcludeDirectoryPattern'])                       { $formatCliLayer['excludeDirectoryPattern!'] = @($Overrides['FormatExcludeDirectoryPattern']) }
    if ($Overrides.ContainsKey('FormatEncoding') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['FormatEncoding']))             { $formatCliLayer['encoding']         = $Overrides['FormatEncoding'] }
    if ($Overrides.ContainsKey('FormatCreateBackups') -and
        $null -ne $Overrides['FormatCreateBackups'])                                 { $formatCliLayer['createBackups']    = [bool]$Overrides['FormatCreateBackups'] }
    if ($Overrides.ContainsKey('FormatOutputLevel') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['FormatOutputLevel']))          { $formatCliLayer['outputLevel']      = $Overrides['FormatOutputLevel'] }
    if ($Overrides.ContainsKey('FormatConfigFile') -and
        -not [string]::IsNullOrWhiteSpace($Overrides['FormatConfigFile']))           { $formatCliLayer['configFile']       = $Overrides['FormatConfigFile'] }
    if ($Overrides.ContainsKey('FormatCheck') -and
        $null -ne $Overrides['FormatCheck'])                                         { $formatCliLayer['check']            = [bool]$Overrides['FormatCheck'] }
    if ($formatCliLayer.Count -gt 0) { $cliLayers['format'] = $formatCliLayer }

    # -------------------------------------------------------------------------
    # Generate pipeline from CLI params when no config file was supplied.
    # -------------------------------------------------------------------------
    if ($null -eq $pipeline) {
        $pipeline = Build-CliPipeline -Overrides $Overrides
    }

    # -------------------------------------------------------------------------
    # Resolve root to an absolute path
    # -------------------------------------------------------------------------
    if ($null -eq $root) {
        $root = (Get-Location).Path
    } elseif (-not [System.IO.Path]::IsPathRooted($root)) {
        $root = Join-Path (Get-Location).Path $root
    }
    $root = [System.IO.Path]::GetFullPath($root)

    # -------------------------------------------------------------------------
    # Resolve each pipeline entry:
    #   defaults -> action-level -> job-level -> CLI
    # -------------------------------------------------------------------------
    $resolvedPipeline = [System.Collections.Generic.List[object]]::new()

    foreach ($entry in $pipeline) {
        $actionName = $entry.action
        if ([string]::IsNullOrWhiteSpace($actionName)) {
            throw "Pipeline entry missing 'action' property."
        }

        $actionType = $actionName.ToLower()
        $base = if ($effectiveDefaults.ContainsKey($actionType)) {
            $effectiveDefaults[$actionType]
        } else {
            @{}
        }

        # Extract action-level properties (everything except 'action' and 'jobs')
        $actionLayer = ConvertTo-ActionLayer $entry

        # Each entry starts from its own COPY of the defaults provenance -- two Build
        # entries in one pipeline diverge from here, so a shared map would have the
        # second overwrite the first's origins.
        $actionOrigin = if ($defaultsOrigin.ContainsKey($actionType)) { $defaultsOrigin[$actionType].Clone() } else { @{} }

        # Merge base + action-level to produce action defaults
        $actionDefaults = Merge-ActionConfig -Base $base -Layer $actionLayer `
            -Provenance $actionOrigin -LayerName "the $actionName action entry"

        # CLI is the top layer (#31). Applied here as well as onto each resolved job
        # because an action with no jobs is dispatched from these defaults (Clean and
        # Format both do), and because the validation below must see the CLI value --
        # otherwise a CLI override could introduce exactly the value the validators
        # exist to refuse and reach the tool unchecked.
        $cliLayer = if ($cliLayers.ContainsKey($actionType)) { $cliLayers[$actionType] } else { $null }
        if ($null -ne $cliLayer) {
            $actionDefaults = Merge-ActionConfig -Base $actionDefaults -Layer $cliLayer -ReplaceArrays `
                -Provenance $actionOrigin -LayerName 'a command-line parameter'
        }

        # Validate action defaults for known action types
        switch ($actionType) {
            'clean'    { Assert-CleanConfig    $actionDefaults }
            'build'    { Assert-BuildConfig    $actionDefaults -Scope "the $actionName action defaults" -Provenance $actionOrigin }
            'incver'   { Assert-IncVerConfig   $actionDefaults }
            'copy'     { Assert-CopyConfig     $actionDefaults }
            'compress' { Assert-CompressConfig $actionDefaults }
            'coverage' { Assert-CoverageConfig $actionDefaults }
            'callgraph' { Assert-CallGraphConfig $actionDefaults }
            'codesign'  { Assert-CodesignConfig  $actionDefaults }
            'format'    { Assert-FormatConfig    $actionDefaults }
            'test'      { Assert-TestConfig      $actionDefaults }
        }

        # Resolve jobs
        $rawJobs = @()
        if ($entry.PSObject.Properties['jobs'] -and $null -ne $entry.jobs) {
            $rawJobs = @($entry.jobs)
        }

        $resolvedJobs = [System.Collections.Generic.List[object]]::new()
        $jobIndex     = 0
        foreach ($rawJob in $rawJobs) {
            $jobIndex++
            $jobLayer = ConvertTo-Hashtable $rawJob
            # Remove 'name' from the merge layer -- it's metadata, not config
            $jobName = ''
            if ($jobLayer.ContainsKey('name')) {
                $jobName = $jobLayer['name']
                $jobLayer.Remove('name')
            }

            # How this job is referred to in a validation error (#33). 'name' is optional,
            # so an unnamed job falls back to its 1-based position rather than printing an
            # empty pair of quotes -- which would name nothing while looking like it had.
            $jobLabel = if ([string]::IsNullOrWhiteSpace($jobName)) {
                "$actionName job #$jobIndex (unnamed)"
            } else {
                "$actionName job '$jobName'"
            }

            $jobOrigin = $actionOrigin.Clone()
            $resolved  = Merge-ActionConfig -Base $actionDefaults -Layer $jobLayer `
                -Provenance $jobOrigin -LayerName $jobLabel

            # Re-apply the CLI layer ON TOP of the job (#31). It is already in
            # $actionDefaults, but the job layer merges over that -- so without this a
            # job-level key would still beat the command line, which is the whole defect.
            # It also restores the `key!` array-replacement the CLI asked for: the job
            # layer APPENDS to an array base, so `-FormatPath source` against a job
            # carrying "path": ["lib"] would otherwise resolve to both.
            if ($null -ne $cliLayer) {
                $resolved = Merge-ActionConfig -Base $resolved -Layer $cliLayer -ReplaceArrays `
                    -Provenance $jobOrigin -LayerName 'a command-line parameter'
            }

            $resolved['name'] = $jobName

            # Normalize platform/configuration to arrays for build jobs (matrix expansion)
            if ($actionType -eq 'build') {
                $resolved['platform']      = @($resolved['platform'])
                $resolved['configuration'] = @($resolved['configuration'])
                # Validate the RESOLVED job, not only the action defaults above (#24). A job-level
                # value overrides the action's, so validating one scope leaves the other able to
                # carry anything -- which for the diagnostic gates means a quoted "false" reading as
                # off while gating every build. engine/verbosity/target gain the same coverage.
                #
                # -Scope is what distinguishes this throw from the action-level one above (#33);
                # without it both scopes produced the same text and a partial fix looked like none.
                Assert-BuildConfig $resolved -Scope $jobLabel -Provenance $jobOrigin
            }

            $resolvedJobs.Add($resolved)
        }

        # Build the action defaults output object (for orchestrator fallback when no jobs)
        $actionDefaultsOutput = $actionDefaults.Clone()
        if (($actionType -eq 'clean' -or $actionType -eq 'format') -and -not $actionDefaultsOutput.ContainsKey('root')) {
            $actionDefaultsOutput['root'] = $root
        }

        $resolvedPipeline.Add([PSCustomObject]@{
            Action   = $actionName
            Defaults = $actionDefaultsOutput
            Jobs     = $resolvedJobs.ToArray()
        })
    }

    # -------------------------------------------------------------------------
    # Return the resolved configuration
    # -------------------------------------------------------------------------
    return [PSCustomObject]@{
        Root     = $root
        Pipeline = $resolvedPipeline.ToArray()
    }
}

# =============================================================================
# Private helpers (scoped to this file, loaded into module scope)
# =============================================================================

function ConvertTo-Hashtable {
    <#
    .SYNOPSIS
        Converts a PSCustomObject (from ConvertFrom-Json) to a hashtable.
    #>
    param([Parameter(Mandatory)] $InputObject)

    if ($InputObject -is [hashtable]) { return $InputObject }

    $ht = @{}
    foreach ($prop in $InputObject.PSObject.Properties) {
        $val = $prop.Value
        if ($null -ne $val -and $val.GetType().Name -eq 'PSCustomObject') {
            $val = ConvertTo-Hashtable $val
        }
        elseif ($null -ne $val -and $val -is [object[]]) {
            # Normalize JSON arrays: convert any nested PSCustomObjects
            $val = @($val | ForEach-Object {
                if ($null -ne $_ -and $_.GetType().Name -eq 'PSCustomObject') {
                    ConvertTo-Hashtable $_
                } else { $_ }
            })
        }
        $ht[$prop.Name] = $val
    }
    return $ht
}

function ConvertTo-ActionLayer {
    <#
    .SYNOPSIS
        Extracts action-level config properties from a pipeline entry,
        excluding 'action' and 'jobs' metadata keys.
    #>
    param([Parameter(Mandatory)] $Entry)

    $ht = @{}
    foreach ($prop in $Entry.PSObject.Properties) {
        if ($prop.Name -eq 'action' -or $prop.Name -eq 'jobs') { continue }
        $val = $prop.Value
        if ($null -ne $val -and $val.GetType().Name -eq 'PSCustomObject') {
            $val = ConvertTo-Hashtable $val
        }
        elseif ($null -ne $val -and $val -is [object[]]) {
            $val = @($val | ForEach-Object {
                if ($null -ne $_ -and $_.GetType().Name -eq 'PSCustomObject') {
                    ConvertTo-Hashtable $_
                } else { $_ }
            })
        }
        $ht[$prop.Name] = $val
    }
    return $ht
}

function Build-CliPipeline {
    <#
    .SYNOPSIS
        Generates a pipeline array from CLI override parameters when no
        config file pipeline is present.
    #>
    param([hashtable]$Overrides)

    $pipeline = [System.Collections.Generic.List[object]]::new()

    # Determine which actions to include
    $steps = @('Clean', 'Build')
    if ($Overrides.ContainsKey('Steps') -and $null -ne $Overrides['Steps']) {
        $steps = @($Overrides['Steps'] | ForEach-Object { $_ -split ',' } |
                   ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
    }

    foreach ($stepName in $steps) {
        $entry = @{ action = $stepName }

        # If CLI provides a project file, inject it as a single build job
        if ($stepName -eq 'Build' -and $Overrides.ContainsKey('ProjectFile') -and
            -not [string]::IsNullOrWhiteSpace($Overrides['ProjectFile'])) {
            $entry['jobs'] = @([PSCustomObject]@{ projectFile = $Overrides['ProjectFile'] })
        }

        # If CLI provides an execute target, inject it as a single run job
        if ($stepName -eq 'Run' -and $Overrides.ContainsKey('Execute') -and
            -not [string]::IsNullOrWhiteSpace($Overrides['Execute'])) {
            $entry['jobs'] = @([PSCustomObject]@{ execute = $Overrides['Execute'] })
        }

        # If CLI provides a version file, inject it as a single incver job
        if ($stepName -eq 'IncVer' -and $Overrides.ContainsKey('IncVerFile') -and
            -not [string]::IsNullOrWhiteSpace($Overrides['IncVerFile'])) {
            $entry['jobs'] = @([PSCustomObject]@{ file = $Overrides['IncVerFile'] })
        }

        # If CLI provides copy source/destination, inject as a single copy job
        if ($stepName -eq 'Copy' -and $Overrides.ContainsKey('CopySource') -and
            -not [string]::IsNullOrWhiteSpace($Overrides['CopySource'])) {
            $copyJob = @{ source = $Overrides['CopySource'] }
            if ($Overrides.ContainsKey('CopyDestination') -and
                -not [string]::IsNullOrWhiteSpace($Overrides['CopyDestination'])) {
                $copyJob['destination'] = $Overrides['CopyDestination']
            }
            $entry['jobs'] = @([PSCustomObject]$copyJob)
        }

        # If CLI provides compress source/destination, inject as a single compress job
        if ($stepName -eq 'Compress' -and $Overrides.ContainsKey('CompressSource') -and
            -not [string]::IsNullOrWhiteSpace($Overrides['CompressSource'])) {
            $compressJob = @{ source = $Overrides['CompressSource'] }
            if ($Overrides.ContainsKey('CompressDestination') -and
                -not [string]::IsNullOrWhiteSpace($Overrides['CompressDestination'])) {
                $compressJob['destination'] = $Overrides['CompressDestination']
            }
            $entry['jobs'] = @([PSCustomObject]$compressJob)
        }

        # If CLI provides coverage dproj or execute/mapfile, inject as a single coverage job
        if ($stepName -eq 'Coverage') {
            if ($Overrides.ContainsKey('CoverageDproj') -and
                -not [string]::IsNullOrWhiteSpace($Overrides['CoverageDproj'])) {
                $coverageJob = @{ dproj = $Overrides['CoverageDproj'] }
                $entry['jobs'] = @([PSCustomObject]$coverageJob)
            }
            elseif ($Overrides.ContainsKey('CoverageExecute') -and
                -not [string]::IsNullOrWhiteSpace($Overrides['CoverageExecute'])) {
                $coverageJob = @{ execute = $Overrides['CoverageExecute'] }
                if ($Overrides.ContainsKey('CoverageMapFile') -and
                    -not [string]::IsNullOrWhiteSpace($Overrides['CoverageMapFile'])) {
                    $coverageJob['mapFile'] = $Overrides['CoverageMapFile']
                }
                $entry['jobs'] = @([PSCustomObject]$coverageJob)
            }
        }

        # If CLI provides a test executable, inject it as a single test job
        if ($stepName -eq 'Test' -and $Overrides.ContainsKey('TestExecute') -and
            -not [string]::IsNullOrWhiteSpace($Overrides['TestExecute'])) {
            $entry['jobs'] = @([PSCustomObject]@{ execute = $Overrides['TestExecute'] })
        }

        # If CLI provides call graph path or project file, inject as a single callgraph job
        if ($stepName -eq 'CallGraph') {
            if ($Overrides.ContainsKey('CallGraphProjectFile') -and
                -not [string]::IsNullOrWhiteSpace($Overrides['CallGraphProjectFile'])) {
                $callGraphJob = @{ projectFile = $Overrides['CallGraphProjectFile'] }
                $entry['jobs'] = @([PSCustomObject]$callGraphJob)
            }
            elseif ($Overrides.ContainsKey('CallGraphPath') -and
                $null -ne $Overrides['CallGraphPath']) {
                $callGraphJob = @{ path = @($Overrides['CallGraphPath']) }
                $entry['jobs'] = @([PSCustomObject]$callGraphJob)
            }
        }

        $pipeline.Add([PSCustomObject]$entry)
    }

    return $pipeline.ToArray()
}

function Assert-CleanConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved clean configuration.
    #>
    param([hashtable]$Config)

    $validLevels = @('basic', 'standard', 'deep')
    $validOutputLevels = @('detailed', 'summary', 'quiet')

    if ($Config.ContainsKey('level') -and $Config['level'] -notin $validLevels) {
        throw "Invalid clean level '$($Config['level'])'. Valid values: $($validLevels -join ', ')"
    }
    if ($Config.ContainsKey('outputLevel') -and $Config['outputLevel'] -notin $validOutputLevels) {
        throw "Invalid clean output level '$($Config['outputLevel'])'. Valid values: $($validOutputLevels -join ', ')"
    }
}

function Format-ConfigOrigin {
    <#
    .SYNOPSIS
        Renders the "where did this value come from" footer appended to a build
        validation error (#34).

    .DESCRIPTION
        A standalone function rather than a scriptblock closing over its caller's
        variables, for two reasons. It is independently testable, and PSScriptAnalyzer's
        PSReviewUnusedParameter does not follow a capture into a scriptblock -- it
        reported Assert-BuildConfig's -Provenance as declared-but-unused when the only
        reference was inside one. Passing the data explicitly is the fix the lint gate
        was asking for, not a false positive to suppress.

        Returns '' when there is nothing to say, so callers can concatenate
        unconditionally.

    .PARAMETER Scope
        The scope being validated. A value whose origin IS that scope is reported as
        'set here' rather than named, because that is the case needing no further
        pointing -- the reader is already looking at it.
    #>
    [OutputType([string])]
    param(
        [hashtable]$Config,
        [AllowNull()]
        [hashtable]$Provenance,
        [string]$Scope,
        [string[]]$Keys
    )

    if ($null -eq $Provenance) { return '' }

    $lines = foreach ($k in $Keys) {
        if (-not $Config.ContainsKey($k)) { continue }
        $val   = $Config[$k]
        # Booleans render as PowerShell's True/False otherwise, which does not match the
        # lower-case true/false a JSON author wrote and would be looked for.
        $shown = if ($val -is [bool]) { $val.ToString().ToLower() } else { "'$val'" }
        $from  = if (-not $Provenance.ContainsKey($k)) { 'an unrecorded layer' }
                 elseif ($Provenance[$k] -eq $Scope)   { 'set here' }
                 else                                  { $Provenance[$k] }
        "  {0,-15} {1,-10} <- {2}" -f $k, $shown, $from
    }

    if (@($lines).Count -eq 0) { return '' }
    return "`n" + (@($lines) -join "`n")
}

function Assert-BuildConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved build configuration.

    .PARAMETER Scope
        Describes WHICH scope is being validated, e.g. 'the Build action defaults' or
        "Build job 'Main App'", and is woven into every message this function throws.

        Build is the only action validated TWICE -- once on the action defaults and again
        on each resolved job (#24) -- so it is the only one where an error is ambiguous
        about where to look. The other Assert-*Config functions see exactly one scope per
        action and need no label, which is why this parameter is not part of the uniform
        dispatch signature (see Assert-CopyConfig).

        Without it, fixing one of several offending scopes produced a BYTE-IDENTICAL
        error, so a partial fix was indistinguishable from no fix at all and the message
        named neither the scope nor which of several build jobs was at fault (#33).

        Optional: omitted, the messages read exactly as they did before, so the function
        remains usable on its own.

    .PARAMETER Provenance
        Optional key -> layer-description map from Merge-ActionConfig, used to append a
        line per offending value naming WHERE it came from (#34).

        Naming the scope (above) is not enough on its own, because the offending key may
        not appear in that scope's own JSON at all. The example's 'Tests' job states
        neither `verbosity` nor `failOnWarning`: told only "in Build job 'Tests'", a
        reader opens that block, finds neither key, and has nothing to act on.

        Also optional: omitted, no origin lines are appended.
    #>
    param(
        [hashtable]$Config,
        [string]$Scope = '',
        [AllowNull()]
        [hashtable]$Provenance
    )

    $validEngines     = @('MSBuild', 'DCCBuild')
    $validVerbosities = @('quiet', 'minimal', 'normal', 'detailed', 'diagnostic')
    $validTargets     = @('Build', 'Clean', 'Rebuild')

    $where = if ([string]::IsNullOrWhiteSpace($Scope)) { '' } else { " in $Scope" }

    if ($Config.ContainsKey('engine') -and $Config['engine'] -notin $validEngines) {
        throw "Invalid build engine '$($Config['engine'])'$where. Valid values: $($validEngines -join ', ')$(Format-ConfigOrigin -Config $Config -Provenance $Provenance -Scope $Scope -Keys 'engine')"
    }
    if ($Config.ContainsKey('verbosity') -and $Config['verbosity'] -notin $validVerbosities) {
        throw "Invalid build verbosity '$($Config['verbosity'])'$where. Valid values: $($validVerbosities -join ', ')$(Format-ConfigOrigin -Config $Config -Provenance $Provenance -Scope $Scope -Keys 'verbosity')"
    }
    if ($Config.ContainsKey('target') -and $Config['target'] -notin $validTargets) {
        throw "Invalid build target '$($Config['target'])'$where. Valid values: $($validTargets -join ', ')$(Format-ConfigOrigin -Config $Config -Provenance $Provenance -Scope $Scope -Keys 'target')"
    }

    # The diagnostic gates are validated as REAL booleans (#24). PowerShell's [bool] cast makes any
    # non-empty string true, so a quoted "false" in JSON would silently gate every build in the
    # pipeline -- a value that reads as off while behaving as on. The older boolean keys (noConfig)
    # are deliberately left unvalidated here: tightening them would change the behaviour of configs
    # that already pass a string, which is a separate decision from adding these two.
    foreach ($gateKey in @('failOnWarning', 'failOnHint')) {
        if (-not $Config.ContainsKey($gateKey)) { continue }
        if ($Config[$gateKey] -isnot [bool]) {
            throw "Invalid build $gateKey '$($Config[$gateKey])'$where. Expected a boolean (true or false), unquoted in JSON -- a quoted string is not a boolean and would read as off while gating every build.$(Format-ConfigOrigin -Config $Config -Provenance $Provenance -Scope $Scope -Keys $gateKey)"
        }
    }

    # A GATE MAY NOT BE PAIRED WITH A VERBOSITY THAT HIDES WHAT IT COUNTS (#24). Refused rather
    # than quietly honoured, because the combination produces a gate that CANNOT FIRE -- the exact
    # defect the gate was added to fix, one layer down, and invisible: the diagnostics still appear
    # in the build log while the count the gate reads is 0.
    #
    # MEASURED on Delphi 13 with a W1036 injected into a compiled unit, not inferred from the
    # verbosity names:
    #   MSBuild  quiet   -> Warnings=0, warning present in the log
    #   MSBuild  minimal -> Warnings=0, warning present in the log
    #   MSBuild  normal  -> Warnings=1   (delphi-msbuild parses the "N Warning(s)" summary line,
    #                                     which msbuild omits below normal)
    #   DCCBuild quiet   -> dcc -Q, documented to suppress hints and warnings outright
    #   DCCBuild minimal -> mapped to dcc -Q by Invoke-DelphiBuild (#26), so it suppresses too --
    #                       which is why 'minimal' is refused here for BOTH engines, not msbuild
    #                       alone. DCCBuild's detailed/diagnostic map to 'normal' and are fine.
    $gatesOn = (($Config.ContainsKey('failOnWarning') -and $Config['failOnWarning']) -or
                ($Config.ContainsKey('failOnHint')    -and $Config['failOnHint']))
    if ($gatesOn -and $Config.ContainsKey('verbosity') -and $Config['verbosity'] -in @('quiet', 'minimal')) {
        $engineName = if ($Config.ContainsKey('engine')) { $Config['engine'] } else { 'MSBuild' }
        # Report the verbosity AND whichever gate is actually on -- the pairing is the
        # fault, so naming one half leaves the reader guessing at the other.
        $gateKeys = @('verbosity') + @(@('failOnWarning', 'failOnHint') | Where-Object { $Config.ContainsKey($_) -and $Config[$_] })
        throw ("Invalid build configuration$where" + ": failOnWarning/failOnHint cannot be used with verbosity '$($Config['verbosity'])'. " +
               "Under $engineName that verbosity suppresses what the counts are read from (msbuild omits its 'N Warning(s)' " +
               "summary below 'normal'; dcc 'quiet' passes -Q), so the gate would report 0 while the diagnostics sit in the " +
               "build log. Use 'normal' or higher, or turn the gate off." +
               (Format-ConfigOrigin -Config $Config -Provenance $Provenance -Scope $Scope -Keys $gateKeys))
    }
}

function Assert-IncVerConfig {
    <#
    .SYNOPSIS
        Validates fields in a resolved incver configuration.
    #>
    param([hashtable]$Config)

    $validTargets = @('', 'RC', 'DProj', 'Text')
    $validStyles  = @('', 'WinVer', 'SemVer')
    $validParts   = @('', 'major', 'minor', 'patch', 'build', 'pre-release')

    if ($Config.ContainsKey('target') -and $Config['target'] -notin $validTargets) {
        throw "Invalid incver target '$($Config['target'])'. Valid values: RC, DProj, Text"
    }
    if ($Config.ContainsKey('style') -and $Config['style'] -notin $validStyles) {
        throw "Invalid incver style '$($Config['style'])'. Valid values: WinVer, SemVer"
    }
    if ($Config.ContainsKey('part') -and $Config['part'] -notin $validParts) {
        throw "Invalid incver part '$($Config['part'])'. Valid values: major, minor, patch, build, pre-release"
    }
    # RC target cannot use SemVer style
    $effectiveTarget = if ($Config.ContainsKey('target')) { $Config['target'] } else { '' }
    $effectiveStyle  = if ($Config.ContainsKey('style'))  { $Config['style'] }  else { '' }
    if ($effectiveTarget -in @('RC', 'DProj') -and $effectiveStyle -eq 'SemVer') {
        throw "Invalid incver combination: $effectiveTarget target does not support SemVer style."
    }
    # pre-release part only valid for SemVer
    $effectivePart = if ($Config.ContainsKey('part')) { $Config['part'] } else { '' }
    if ($effectivePart -eq 'pre-release' -and $effectiveStyle -ne '' -and $effectiveStyle -ne 'SemVer') {
        throw "Invalid incver combination: part 'pre-release' is only valid with SemVer style."
    }
}

function Assert-CopyConfig {
    <#
    .SYNOPSIS
        Validates fields in a resolved copy configuration.
    #>
    # $Config is deliberately unused. Every action is validated through the same
    # `Assert-${action}Config $actionDefaults` switch, so each validator carries the
    # identical signature whether or not it currently has anything to check -- and a
    # present-but-empty validator is what makes it obvious where to add the first rule.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Config',
        Justification = 'Uniform signature for the Assert-<action>Config dispatch switch; this action has no enum-like fields yet.')]
    param([hashtable]$Config)
    # No enum-like fields to validate. Boolean fields are type-coerced
    # during merge. Required fields (source, destination) are validated
    # by the pipeline orchestrator at dispatch time.
}

function Assert-CompressConfig {
    <#
    .SYNOPSIS
        Validates fields in a resolved compress configuration.
    #>
    # See Assert-CopyConfig: $Config is unused on purpose, for signature uniformity.
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', 'Config',
        Justification = 'Uniform signature for the Assert-<action>Config dispatch switch; this action has no enum-like fields yet.')]
    param([hashtable]$Config)
    # No enum-like fields to validate.
}

function Assert-CoverageConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved coverage configuration.
    #>
    param([hashtable]$Config)

    $validEngines = @('DelphiCodeCoverage', 'radCodeCoverage')
    $validFormats = @('html', 'xml', 'emma', 'lcov', 'cobertura', 'md', 'covdb')

    if ($Config.ContainsKey('engine') -and $Config['engine'] -notin $validEngines) {
        throw "Invalid coverage engine '$($Config['engine'])'. Valid values: $($validEngines -join ', ')"
    }
    if ($Config.ContainsKey('formats')) {
        foreach ($fmt in $Config['formats']) {
            if ($fmt.ToLower() -notin $validFormats) {
                throw "Invalid coverage format '$fmt'. Valid values: $($validFormats -join ', ')"
            }
        }
    }
}

function Assert-CallGraphConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved call graph configuration.
    #>
    param([hashtable]$Config)

    $validEngines = @('radCallGraph', 'PasDoc', 'DCC')
    $validFormats = @('json', 'dot', 'txt')
    $validGraphKinds = @('', 'call', 'uses', 'classes', 'dependency', 'all')

    if ($Config.ContainsKey('engine') -and $Config['engine'] -notin $validEngines) {
        throw "Invalid callgraph engine '$($Config['engine'])'. Valid values: $($validEngines -join ', ')"
    }
    if ($Config.ContainsKey('formats')) {
        foreach ($fmt in $Config['formats']) {
            if ($fmt.ToLower() -notin $validFormats) {
                throw "Invalid callgraph format '$fmt'. Valid values: $($validFormats -join ', ')"
            }
        }
    }
    if ($Config.ContainsKey('graphKind') -and $Config['graphKind'] -notin $validGraphKinds) {
        throw "Invalid callgraph graphKind '$($Config['graphKind'])'. Valid values: call, uses, classes, dependency, all"
    }
}

function Assert-CodesignConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved codesign configuration.
    #>
    param([hashtable]$Config)

    $validActions = @('Sign', 'Verify')
    $validEngines = @('AzureTrustedSigning')

    if ($Config.ContainsKey('action') -and $Config['action'] -notin $validActions) {
        throw "Invalid codesign action '$($Config['action'])'. Valid values: $($validActions -join ', ')"
    }
    if ($Config.ContainsKey('engine') -and $Config['engine'] -notin $validEngines) {
        throw "Invalid codesign engine '$($Config['engine'])'. Valid values: $($validEngines -join ', ')"
    }
}

function Assert-TestConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved test configuration.

    .DESCRIPTION
        summaryLevel is checked against the BUNDLED TOOL's set, not the
        module's own vocabulary. delphi-test.ps1 takes
        -SummaryLevel compact|summary|detailed and -OutputLevel
        detailed|summary|quiet; the two sets overlap on two words and mean
        different things. A value from the wrong set fails the CHILD's
        parameter binding, and a binding failure exits 0 -- which the parent
        would read as a clean pass (#26).

        badge extension is checked here too: the tool exits 2 on anything but
        .svg or .json, and catching it during resolution names the job rather
        than surfacing as an opaque child exit code mid-pipeline.
    #>
    param([hashtable]$Config)

    $validSummaryLevels = @('compact', 'summary', 'detailed')
    $validBadgeTypes    = @('.svg', '.json')

    if ($Config.ContainsKey('summaryLevel') -and
        -not [string]::IsNullOrWhiteSpace($Config['summaryLevel']) -and
        $Config['summaryLevel'] -notin $validSummaryLevels) {
        throw "Invalid test summaryLevel '$($Config['summaryLevel'])'. Valid values: $($validSummaryLevels -join ', ')"
    }
    if ($Config.ContainsKey('badge') -and -not [string]::IsNullOrWhiteSpace($Config['badge'])) {
        $ext = [System.IO.Path]::GetExtension($Config['badge']).ToLowerInvariant()
        if ($ext -notin $validBadgeTypes) {
            throw "Invalid test badge '$($Config['badge'])'. The extension must be one of: $($validBadgeTypes -join ', ')"
        }
    }
    if ($Config.ContainsKey('timeoutSeconds') -and $null -ne $Config['timeoutSeconds']) {
        $seconds = [int]$Config['timeoutSeconds']
        if ($seconds -lt 1 -or $seconds -gt 2147483) {
            throw "Invalid test timeoutSeconds '$seconds'. Must be between 1 and 2147483."
        }
    }
}

function Assert-FormatConfig {
    <#
    .SYNOPSIS
        Validates enum-like fields in a resolved format configuration.
    #>
    param([hashtable]$Config)

    $validEngines      = @('formatter', 'radFormatter')
    $validOutputLevels = @('detailed', 'summary', 'quiet')

    if ($Config.ContainsKey('engine') -and $Config['engine'] -notin $validEngines) {
        throw "Invalid format engine '$($Config['engine'])'. Valid values: $($validEngines -join ', ')"
    }
    if ($Config.ContainsKey('outputLevel') -and $Config['outputLevel'] -notin $validOutputLevels) {
        throw "Invalid format output level '$($Config['outputLevel'])'. Valid values: $($validOutputLevels -join ', ')"
    }
}
