function Get-DelphiCiConfig {
    [CmdletBinding()]
    param(
        [string]$ConfigFile,
        [string]$Root,
        [string[]]$Steps,

        # Build defaults
        [string]$ProjectFile,
        [string]$Platform,
        [string]$Configuration,
        [string]$Toolchain,
        [string]$ToolchainRootDir,
        [string]$BuildEngine,
        [string[]]$Defines,
        [ValidateSet('quiet', 'minimal', 'normal', 'detailed', 'diagnostic')]
        [string]$BuildVerbosity,
        [ValidateSet('Build', 'Clean', 'Rebuild')]
        [string]$BuildTarget,
        [string]$ExeOutputDir,
        [string]$DcuOutputDir,
        [string[]]$UnitSearchPath,
        [string[]]$IncludePath,
        [string[]]$Namespace,
        [switch]$NoConfig,
        # Diagnostic gates (#24). Mirrors Invoke-DelphiCi, so a caller can inspect the resolved
        # value before running a pipeline with it.
        [switch]$BuildFailOnWarning,
        [switch]$BuildFailOnHint,

        # Clean defaults
        [ValidateSet('basic', 'standard', 'deep')]
        [string]$CleanLevel,
        [ValidateSet('detailed', 'summary', 'quiet')]
        [string]$CleanOutputLevel,
        [string[]]$CleanIncludeFilePattern,
        [string[]]$CleanExcludeDirectoryPattern,
        [string]$CleanConfigFile,
        [bool]$CleanRecycleBin,
        [bool]$CleanCheck,

        # Run defaults
        [string]$Execute,
        [string[]]$RunArguments,
        [int]$RunTimeoutSeconds,

        # IncVer defaults
        [string]$IncVerFile,
        [string]$IncVerTarget,
        [string]$IncVerStyle,
        [string]$IncVerPart,
        [string]$IncVerPattern,
        [string]$IncVerDateformat,

        # Copy defaults
        [string]$CopySource,
        [string]$CopyDestination,
        [bool]$CopyFlatten,
        [bool]$CopyOverwrite,
        [bool]$CopyCreateDestination,
        [bool]$CopyChecksum,

        # Compress defaults
        [string]$CompressSource,
        [string]$CompressDestination,
        [bool]$CompressOverwrite,
        [bool]$CompressChecksum,

        # Test defaults. Added with #31: the Test action shipped in #29 with CLI
        # parameters on Invoke-DelphiCi but none here, so the command that exists to
        # show what a pipeline will do could not be asked about a Test override at all.
        [string]$TestExecute,
        [string]$TestResultsFile,
        [string]$TestArguments,
        [int]$TestTimeoutSeconds,
        [string]$TestBadge,
        [string]$TestBadgeLabel,
        [string]$TestReadme,
        [string]$TestSummary,
        [ValidateSet('compact', 'summary', 'detailed')]
        [string]$TestSummaryLevel,
        [string]$TestSummaryTitle,
        [switch]$TestIncludeTimes,
        [switch]$TestFailOnIgnored,
        [switch]$TestAllowFailure,

        # Coverage defaults
        [string]$CoverageExecute,
        [string]$CoverageMapFile,
        [string]$CoverageDproj,
        [string]$CoverageEngine,
        [string]$CoverageEnginePath,
        [string[]]$CoverageSourceDir,
        [string[]]$CoverageUnits,
        [string[]]$CoverageExcludeUnits,
        [string]$CoverageOutputDir,
        [string[]]$CoverageFormats,
        [int]$CoverageThreshold,
        [int]$CoverageTimeoutSeconds,
        [string]$CoverageBadge,

        # CallGraph defaults
        [string[]]$CallGraphPath,
        [string]$CallGraphEngine,
        [string]$CallGraphEnginePath,
        [string]$CallGraphOutputDir,
        [string[]]$CallGraphFormats,
        [string]$CallGraphJsonFile,
        [string]$CallGraphDotFile,
        [string]$CallGraphSummaryFile,
        [string]$CallGraphClass,
        [bool]$CallGraphAnnotations,
        [bool]$CallGraphDeterministic,
        [string]$CallGraphGraphKind,
        [bool]$CallGraphGraphVizUses,
        [bool]$CallGraphGraphVizClasses,
        [string[]]$CallGraphPasDocOptions,
        [string]$CallGraphProjectFile,
        [string[]]$CallGraphGraphVizExclude,
        [string[]]$CallGraphEngineArguments,
        [int]$CallGraphTimeoutSeconds,

        [ValidateSet('Sign', 'Verify')]
        [string]$CodesignAction,
        [string]$CodesignEngine,
        [string]$CodesignSignToolPath,
        [string]$CodesignDlibPath,
        [string]$CodesignMetadataPath,
        [string]$CodesignEnvFile,

        # Format defaults
        [ValidateSet('formatter', 'radFormatter')]
        [string]$FormatEngine,
        [string]$FormatEnginePath,
        [string]$FormatEngineConfigFile,
        [string[]]$FormatPath,
        [string[]]$FormatIncludeFilePattern,
        [string[]]$FormatExcludeDirectoryPattern,
        [string]$FormatEncoding,
        [bool]$FormatCreateBackups,
        [ValidateSet('detailed', 'summary', 'quiet')]
        [string]$FormatOutputLevel,
        [string]$FormatConfigFile,
        [bool]$FormatCheck
    )

    $overrides = @{}
    if ($PSBoundParameters.ContainsKey('Root'))                          { $overrides['Root']                         = $Root }
    if ($PSBoundParameters.ContainsKey('Steps'))                         { $overrides['Steps']                        = $Steps }
    if ($PSBoundParameters.ContainsKey('ProjectFile'))                   { $overrides['ProjectFile']                  = $ProjectFile }
    if ($PSBoundParameters.ContainsKey('Platform'))                      { $overrides['Platform']                     = $Platform }
    if ($PSBoundParameters.ContainsKey('Configuration'))                 { $overrides['Configuration']                = $Configuration }
    if ($PSBoundParameters.ContainsKey('Toolchain'))                     { $overrides['Toolchain']                    = $Toolchain }
    if ($PSBoundParameters.ContainsKey('ToolchainRootDir'))              { $overrides['ToolchainRootDir']             = $ToolchainRootDir }
    if ($PSBoundParameters.ContainsKey('BuildEngine'))                   { $overrides['BuildEngine']                  = $BuildEngine }
    if ($PSBoundParameters.ContainsKey('Defines'))                       { $overrides['Defines']                      = $Defines }
    if ($PSBoundParameters.ContainsKey('BuildVerbosity'))                { $overrides['BuildVerbosity']               = $BuildVerbosity }
    if ($PSBoundParameters.ContainsKey('BuildTarget'))                   { $overrides['BuildTarget']                  = $BuildTarget }
    if ($PSBoundParameters.ContainsKey('ExeOutputDir'))                  { $overrides['ExeOutputDir']                 = $ExeOutputDir }
    if ($PSBoundParameters.ContainsKey('DcuOutputDir'))                  { $overrides['DcuOutputDir']                 = $DcuOutputDir }
    if ($PSBoundParameters.ContainsKey('UnitSearchPath'))                { $overrides['UnitSearchPath']               = $UnitSearchPath }
    if ($PSBoundParameters.ContainsKey('IncludePath'))                   { $overrides['IncludePath']                  = $IncludePath }
    if ($PSBoundParameters.ContainsKey('Namespace'))                     { $overrides['Namespace']                    = $Namespace }
    if ($PSBoundParameters.ContainsKey('NoConfig'))                      { $overrides['NoConfig']                     = [bool]$NoConfig }
    if ($PSBoundParameters.ContainsKey('BuildFailOnWarning'))            { $overrides['BuildFailOnWarning']           = [bool]$BuildFailOnWarning }
    if ($PSBoundParameters.ContainsKey('BuildFailOnHint'))               { $overrides['BuildFailOnHint']              = [bool]$BuildFailOnHint }
    if ($PSBoundParameters.ContainsKey('CleanLevel'))                    { $overrides['CleanLevel']                   = $CleanLevel }
    if ($PSBoundParameters.ContainsKey('CleanOutputLevel'))              { $overrides['CleanOutputLevel']             = $CleanOutputLevel }
    if ($PSBoundParameters.ContainsKey('CleanIncludeFilePattern'))       { $overrides['CleanIncludeFilePattern']      = $CleanIncludeFilePattern }
    if ($PSBoundParameters.ContainsKey('CleanExcludeDirectoryPattern'))  { $overrides['CleanExcludeDirectoryPattern'] = $CleanExcludeDirectoryPattern }
    if ($PSBoundParameters.ContainsKey('CleanConfigFile'))               { $overrides['CleanConfigFile']              = $CleanConfigFile }
    if ($PSBoundParameters.ContainsKey('CleanRecycleBin'))               { $overrides['CleanRecycleBin']              = $CleanRecycleBin }
    if ($PSBoundParameters.ContainsKey('CleanCheck'))                    { $overrides['CleanCheck']                   = $CleanCheck }
    if ($PSBoundParameters.ContainsKey('Execute'))                        { $overrides['Execute']                      = $Execute }
    if ($PSBoundParameters.ContainsKey('RunArguments'))                  { $overrides['RunArguments']                 = $RunArguments }
    if ($PSBoundParameters.ContainsKey('RunTimeoutSeconds'))             { $overrides['RunTimeoutSeconds']            = $RunTimeoutSeconds }
    if ($PSBoundParameters.ContainsKey('IncVerFile'))                    { $overrides['IncVerFile']                   = $IncVerFile }
    if ($PSBoundParameters.ContainsKey('IncVerTarget'))                  { $overrides['IncVerTarget']                 = $IncVerTarget }
    if ($PSBoundParameters.ContainsKey('IncVerStyle'))                   { $overrides['IncVerStyle']                  = $IncVerStyle }
    if ($PSBoundParameters.ContainsKey('IncVerPart'))                    { $overrides['IncVerPart']                   = $IncVerPart }
    if ($PSBoundParameters.ContainsKey('IncVerPattern'))                 { $overrides['IncVerPattern']                = $IncVerPattern }
    if ($PSBoundParameters.ContainsKey('IncVerDateformat'))              { $overrides['IncVerDateformat']             = $IncVerDateformat }
    if ($PSBoundParameters.ContainsKey('CopySource'))                    { $overrides['CopySource']                   = $CopySource }
    if ($PSBoundParameters.ContainsKey('CopyDestination'))               { $overrides['CopyDestination']              = $CopyDestination }
    if ($PSBoundParameters.ContainsKey('CopyFlatten'))                   { $overrides['CopyFlatten']                  = $CopyFlatten }
    if ($PSBoundParameters.ContainsKey('CopyOverwrite'))                 { $overrides['CopyOverwrite']                = $CopyOverwrite }
    if ($PSBoundParameters.ContainsKey('CopyCreateDestination'))         { $overrides['CopyCreateDestination']        = $CopyCreateDestination }
    if ($PSBoundParameters.ContainsKey('CopyChecksum'))                  { $overrides['CopyChecksum']                 = $CopyChecksum }
    if ($PSBoundParameters.ContainsKey('CompressSource'))                { $overrides['CompressSource']               = $CompressSource }
    if ($PSBoundParameters.ContainsKey('CompressDestination'))           { $overrides['CompressDestination']          = $CompressDestination }
    if ($PSBoundParameters.ContainsKey('CompressOverwrite'))             { $overrides['CompressOverwrite']            = $CompressOverwrite }
    if ($PSBoundParameters.ContainsKey('CompressChecksum'))              { $overrides['CompressChecksum']             = $CompressChecksum }
    if ($PSBoundParameters.ContainsKey('TestExecute'))                   { $overrides['TestExecute']                  = $TestExecute }
    if ($PSBoundParameters.ContainsKey('TestResultsFile'))               { $overrides['TestResultsFile']              = $TestResultsFile }
    if ($PSBoundParameters.ContainsKey('TestArguments'))                 { $overrides['TestArguments']                = $TestArguments }
    if ($PSBoundParameters.ContainsKey('TestTimeoutSeconds'))            { $overrides['TestTimeoutSeconds']           = $TestTimeoutSeconds }
    if ($PSBoundParameters.ContainsKey('TestBadge'))                     { $overrides['TestBadge']                    = $TestBadge }
    if ($PSBoundParameters.ContainsKey('TestBadgeLabel'))                { $overrides['TestBadgeLabel']               = $TestBadgeLabel }
    if ($PSBoundParameters.ContainsKey('TestReadme'))                    { $overrides['TestReadme']                   = $TestReadme }
    if ($PSBoundParameters.ContainsKey('TestSummary'))                   { $overrides['TestSummary']                  = $TestSummary }
    if ($PSBoundParameters.ContainsKey('TestSummaryLevel'))              { $overrides['TestSummaryLevel']             = $TestSummaryLevel }
    if ($PSBoundParameters.ContainsKey('TestSummaryTitle'))              { $overrides['TestSummaryTitle']             = $TestSummaryTitle }
    if ($PSBoundParameters.ContainsKey('TestIncludeTimes'))              { $overrides['TestIncludeTimes']             = [bool]$TestIncludeTimes }
    if ($PSBoundParameters.ContainsKey('TestFailOnIgnored'))             { $overrides['TestFailOnIgnored']            = [bool]$TestFailOnIgnored }
    if ($PSBoundParameters.ContainsKey('TestAllowFailure'))              { $overrides['TestAllowFailure']             = [bool]$TestAllowFailure }
    if ($PSBoundParameters.ContainsKey('CoverageExecute'))               { $overrides['CoverageExecute']              = $CoverageExecute }
    if ($PSBoundParameters.ContainsKey('CoverageMapFile'))               { $overrides['CoverageMapFile']              = $CoverageMapFile }
    if ($PSBoundParameters.ContainsKey('CoverageDproj'))                 { $overrides['CoverageDproj']                = $CoverageDproj }
    if ($PSBoundParameters.ContainsKey('CoverageEngine'))                { $overrides['CoverageEngine']               = $CoverageEngine }
    if ($PSBoundParameters.ContainsKey('CoverageEnginePath'))            { $overrides['CoverageEnginePath']           = $CoverageEnginePath }
    if ($PSBoundParameters.ContainsKey('CoverageSourceDir'))             { $overrides['CoverageSourceDir']            = $CoverageSourceDir }
    if ($PSBoundParameters.ContainsKey('CoverageUnits'))                 { $overrides['CoverageUnits']                = $CoverageUnits }
    if ($PSBoundParameters.ContainsKey('CoverageExcludeUnits'))          { $overrides['CoverageExcludeUnits']         = $CoverageExcludeUnits }
    if ($PSBoundParameters.ContainsKey('CoverageOutputDir'))             { $overrides['CoverageOutputDir']            = $CoverageOutputDir }
    if ($PSBoundParameters.ContainsKey('CoverageFormats'))               { $overrides['CoverageFormats']              = $CoverageFormats }
    if ($PSBoundParameters.ContainsKey('CoverageThreshold'))             { $overrides['CoverageThreshold']            = $CoverageThreshold }
    if ($PSBoundParameters.ContainsKey('CoverageTimeoutSeconds'))        { $overrides['CoverageTimeoutSeconds']       = $CoverageTimeoutSeconds }
    if ($PSBoundParameters.ContainsKey('CoverageBadge'))                 { $overrides['CoverageBadge']                = $CoverageBadge }
    if ($PSBoundParameters.ContainsKey('CallGraphPath'))                 { $overrides['CallGraphPath']                = $CallGraphPath }
    if ($PSBoundParameters.ContainsKey('CallGraphEngine'))               { $overrides['CallGraphEngine']              = $CallGraphEngine }
    if ($PSBoundParameters.ContainsKey('CallGraphEnginePath'))           { $overrides['CallGraphEnginePath']          = $CallGraphEnginePath }
    if ($PSBoundParameters.ContainsKey('CallGraphOutputDir'))            { $overrides['CallGraphOutputDir']           = $CallGraphOutputDir }
    if ($PSBoundParameters.ContainsKey('CallGraphFormats'))              { $overrides['CallGraphFormats']             = $CallGraphFormats }
    if ($PSBoundParameters.ContainsKey('CallGraphJsonFile'))             { $overrides['CallGraphJsonFile']            = $CallGraphJsonFile }
    if ($PSBoundParameters.ContainsKey('CallGraphDotFile'))              { $overrides['CallGraphDotFile']             = $CallGraphDotFile }
    if ($PSBoundParameters.ContainsKey('CallGraphSummaryFile'))          { $overrides['CallGraphSummaryFile']         = $CallGraphSummaryFile }
    if ($PSBoundParameters.ContainsKey('CallGraphClass'))                { $overrides['CallGraphClass']               = $CallGraphClass }
    if ($PSBoundParameters.ContainsKey('CallGraphAnnotations'))          { $overrides['CallGraphAnnotations']         = $CallGraphAnnotations }
    if ($PSBoundParameters.ContainsKey('CallGraphDeterministic'))        { $overrides['CallGraphDeterministic']       = $CallGraphDeterministic }
    if ($PSBoundParameters.ContainsKey('CallGraphGraphKind'))            { $overrides['CallGraphGraphKind']           = $CallGraphGraphKind }
    if ($PSBoundParameters.ContainsKey('CallGraphGraphVizUses'))         { $overrides['CallGraphGraphVizUses']        = $CallGraphGraphVizUses }
    if ($PSBoundParameters.ContainsKey('CallGraphGraphVizClasses'))      { $overrides['CallGraphGraphVizClasses']     = $CallGraphGraphVizClasses }
    if ($PSBoundParameters.ContainsKey('CallGraphPasDocOptions'))        { $overrides['CallGraphPasDocOptions']       = $CallGraphPasDocOptions }
    if ($PSBoundParameters.ContainsKey('CallGraphProjectFile'))          { $overrides['CallGraphProjectFile']         = $CallGraphProjectFile }
    if ($PSBoundParameters.ContainsKey('CallGraphGraphVizExclude'))      { $overrides['CallGraphGraphVizExclude']     = $CallGraphGraphVizExclude }
    if ($PSBoundParameters.ContainsKey('CallGraphEngineArguments'))      { $overrides['CallGraphEngineArguments']     = $CallGraphEngineArguments }
    if ($PSBoundParameters.ContainsKey('CallGraphTimeoutSeconds'))       { $overrides['CallGraphTimeoutSeconds']      = $CallGraphTimeoutSeconds }

    if ($PSBoundParameters.ContainsKey('CodesignAction'))               { $overrides['CodesignAction']               = $CodesignAction }
    if ($PSBoundParameters.ContainsKey('CodesignEngine'))               { $overrides['CodesignEngine']               = $CodesignEngine }
    if ($PSBoundParameters.ContainsKey('CodesignSignToolPath'))         { $overrides['CodesignSignToolPath']         = $CodesignSignToolPath }
    if ($PSBoundParameters.ContainsKey('CodesignDlibPath'))             { $overrides['CodesignDlibPath']             = $CodesignDlibPath }
    if ($PSBoundParameters.ContainsKey('CodesignMetadataPath'))         { $overrides['CodesignMetadataPath']         = $CodesignMetadataPath }
    if ($PSBoundParameters.ContainsKey('CodesignEnvFile'))              { $overrides['CodesignEnvFile']              = $CodesignEnvFile }

    if ($PSBoundParameters.ContainsKey('FormatEngine'))                  { $overrides['FormatEngine']                  = $FormatEngine }
    if ($PSBoundParameters.ContainsKey('FormatEnginePath'))             { $overrides['FormatEnginePath']             = $FormatEnginePath }
    if ($PSBoundParameters.ContainsKey('FormatEngineConfigFile'))       { $overrides['FormatEngineConfigFile']       = $FormatEngineConfigFile }
    if ($PSBoundParameters.ContainsKey('FormatPath'))                   { $overrides['FormatPath']                   = $FormatPath }
    if ($PSBoundParameters.ContainsKey('FormatIncludeFilePattern'))     { $overrides['FormatIncludeFilePattern']      = $FormatIncludeFilePattern }
    if ($PSBoundParameters.ContainsKey('FormatExcludeDirectoryPattern')) { $overrides['FormatExcludeDirectoryPattern'] = $FormatExcludeDirectoryPattern }
    if ($PSBoundParameters.ContainsKey('FormatEncoding'))              { $overrides['FormatEncoding']               = $FormatEncoding }
    if ($PSBoundParameters.ContainsKey('FormatCreateBackups'))          { $overrides['FormatCreateBackups']          = $FormatCreateBackups }
    if ($PSBoundParameters.ContainsKey('FormatOutputLevel'))            { $overrides['FormatOutputLevel']            = $FormatOutputLevel }
    if ($PSBoundParameters.ContainsKey('FormatConfigFile'))            { $overrides['FormatConfigFile']             = $FormatConfigFile }
    if ($PSBoundParameters.ContainsKey('FormatCheck'))                  { $overrides['FormatCheck']                  = $FormatCheck }

    Resolve-DelphiCiConfig -ConfigFile $ConfigFile -Overrides $overrides
}
