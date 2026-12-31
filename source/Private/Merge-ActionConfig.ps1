function Merge-ActionConfig {
    <#
    .SYNOPSIS
        Merges a layer of configuration onto a base using scalar-override
        and array-append semantics.

    .DESCRIPTION
        Rules:
        - Scalar values: child replaces parent (last writer wins).
        - Array values: child appends to parent.
        - Hashtable values: shallow merge (child keys overwrite parent keys).
        - Key! suffix: forces array replacement instead of append.

        The base hashtable defines the canonical types -- if a key has an
        array value in the base, any child value for that key is appended.

        -ReplaceArrays turns the append off for the whole layer: every key
        assigns. It exists for the CLI layer (#31), which is applied LAST and
        whose every value means "use this, not what the config said". Append
        semantics are a config-authoring convenience -- a job extending the
        action's exclude list -- and are wrong for a command line: without this
        a scalar `-Platform Win32` lands on a matrix job holding
        @('Win32','Win64') and appends to it, and an array `-FormatPath src`
        would have to re-derive the `!` suffix at every call site.

    .PARAMETER Provenance
        Optional hashtable, MUTATED IN PLACE, recording which layer last wrote
        each key. Supply it with -LayerName to have the merge report where a
        resolved value came from (#34).

        This is deliberately a BY-PRODUCT of the real merge rather than a
        separate "which layer wrote this?" routine. The alternative -- asking
        each layer in reverse precedence order after the fact -- would be a
        second implementation of the precedence rules, and #31 has already
        changed those rules once. A by-product cannot drift from the merge it
        is produced by.

        For a key whose value was APPENDED to (an array) or shallow-merged (a
        nested object), the recorded layer is the last CONTRIBUTOR, not the sole
        source, because no single layer owns the result. Only scalars have an
        unambiguous origin, and scalars are all the error messages report.

    .PARAMETER LayerName
        Human-readable description of $Layer, e.g. 'the Build action entry'.
        Recorded into -Provenance. Ignored when -Provenance is absent.
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param(
        [Parameter(Mandatory)]
        [hashtable]$Base,

        [Parameter(Mandatory)]
        [AllowNull()]
        [hashtable]$Layer,

        [switch]$ReplaceArrays,

        [AllowNull()]
        [hashtable]$Provenance,

        [string]$LayerName = ''
    )

    $trackOrigin = ($null -ne $Provenance -and -not [string]::IsNullOrWhiteSpace($LayerName))

    $result = $Base.Clone()

    if ($null -eq $Layer) { return $result }

    foreach ($key in $Layer.Keys) {
        $value = $Layer[$key]

        # Escape hatch: key! suffix forces array replacement
        if ($key.EndsWith('!')) {
            $realKey = $key.TrimEnd('!')
            $result[$realKey] = @($value)
            if ($trackOrigin) { $Provenance[$realKey] = $LayerName }
            continue
        }

        # If base has an array for this key, append
        if (-not $ReplaceArrays -and $result.ContainsKey($key) -and $result[$key] -is [array]) {
            $result[$key] = @($result[$key]) + @($value)
            if ($trackOrigin) { $Provenance[$key] = $LayerName }
            continue
        }

        # If both sides are hashtables, shallow merge
        if ($result.ContainsKey($key) -and
            $result[$key] -is [hashtable] -and
            $value -is [hashtable]) {
            $merged = $result[$key].Clone()
            foreach ($subKey in $value.Keys) {
                $merged[$subKey] = $value[$subKey]
            }
            $result[$key] = $merged
            if ($trackOrigin) { $Provenance[$key] = $LayerName }
            continue
        }

        # Scalar override (or new key)
        $result[$key] = $value
        if ($trackOrigin) { $Provenance[$key] = $LayerName }
    }

    return $result
}
