# Changelog

All notable changes to this project will be documented in this file.

---
## [0.4.41]
- Build validation errors now name the LAYER each offending value came from (#34),
  which is the case naming the scope (#33) could not reach. Told only
  "in Build job 'Tests'", a reader opens that block and finds neither offending key
  -- the example's Tests job states neither `verbosity` nor `failOnWarning`, both
  inherited. Errors now carry an origin line per value:

      Invalid build configuration in Build job 'Tests': failOnWarning/failOnHint
      cannot be used with verbosity 'minimal'. ...
        verbosity       'minimal'  <- the Build action entry
        failOnWarning   true       <- set here

  Origins distinguish the built-in defaults, the config file `defaults.<action>`
  section, the action entry, the job itself (reported as `set here`, since the reader
  is already looking at it) and a command-line parameter. That last one matters
  because since 0.4.38 a CLI value outranks the file, so the offending value may have
  no corresponding line in the JSON at all -- pointing at the file would send the
  reader hunting for something that is not there.
- `Merge-ActionConfig` takes an optional `-Provenance` hashtable plus `-LayerName`,
  recording the origin as a BY-PRODUCT of the merge rather than re-deriving it
  afterwards. Re-deriving would be a second implementation of the precedence rules,
  and 0.4.38 has already changed those once; a by-product cannot drift from the merge
  that produces it. Omitting both leaves the merge behaving exactly as before. For an
  appended array or a shallow-merged object the recorded layer is the last
  contributor, not the sole source, since no single layer owns that result -- only
  scalars have an unambiguous origin, and scalars are all these messages report.
- **Decided, not left implicit:** provenance is NOT surfaced on `Get-DelphiCiConfig`
  output. The labels are prose written for error text, and exposing them as data
  would freeze human-readable strings into a public contract; per-job provenance
  would also mean either polluting each job hashtable with an extra key or
  restructuring the `Jobs` array. A useful version would expose a structured form
  (layer kind plus identifier), which is its own design decision rather than a
  by-product of this one.

---
## [0.4.40]
- Build validation errors now name the scope they came from (#33, Part A). Build is
  the only action validated twice -- once on the action defaults, then again on each
  resolved job (#24) -- and both produced identical text, so fixing one of several
  offending scopes gave a byte-identical error and a partial fix was
  indistinguishable from no fix. With two build jobs, nothing said which was at
  fault. `Assert-BuildConfig` takes an optional `-Scope` label that is woven into
  every message it throws:

      Invalid build configuration in the Build action defaults: failOnWarning/...
      Invalid build configuration in Build job 'Main App': failOnWarning/...

  An unnamed job falls back to its 1-based position (`Build job #2 (unnamed)`)
  rather than printing an empty pair of quotes, which would name nothing while
  looking like it had. The engine, verbosity, target and quoted-boolean-gate
  messages carry the scope too. Omitting `-Scope` leaves the text exactly as it was,
  so the function is still usable on its own, and the other `Assert-*Config`
  validators are unchanged -- they only ever see one scope per action, so the
  ambiguity this fixes does not arise for them.

---
## [0.4.39]
- Fix `examples/delphi-ci.json`, which could not be resolved at all (#32).
  `Invoke-DelphiCi -ConfigFile ./examples/delphi-ci.json` -- the command CLAUDE.md
  gives for running a config -- threw before a single step ran, because the Build
  entry paired `"verbosity": "minimal"` with `"failOnWarning": true`. #24 added
  that refusal deliberately (the combination produces a gate that cannot fire)
  but the annotated example was never updated with it, so the file handed to
  config authors as the reference for every option was itself invalid. Both the
  action-level and the job-level verbosity needed correcting -- fixing only the
  action still throws on the Main App job's own override. `failOnWarning` stays
  on, at a verbosity the gate can actually read.
- Add a test that RESOLVES every example config under `examples/` rather than
  only schema-validating it. `Schema.Tests.ps1` had an example check that passed
  for the defect's entire life: `Test-Json` constrains keys and value sets, and
  cannot see an invalid relationship BETWEEN two individually valid values, which
  is what this was. The new test keys off the resolver's own contract -- a config
  file is one declaring a `pipeline` -- so an example added later is covered
  without being named, and it fails loudly if the glob matches nothing rather
  than passing having checked zero files. Two companion assertions stop the gate
  being weakened by trimming the example to an empty pipeline or by deleting
  `failOnWarning` instead of fixing it; both were measured firing.

---
## [0.4.38]
- **Breaking:** CLI parameters now outrank action-level and job-level pipeline
  properties instead of losing to them (#31). The precedence chain is now
  built-in defaults > JSON `defaults` > action-level > job-level > CLI. The
  reported symptom was `Invoke-DelphiCi -ConfigFile x.json -FormatCheck $true`
  doing nothing: the CLI layer was folded into the DEFAULTS during resolution,
  so any key the config stated explicitly beat anything typed on the command
  line, silently. It affected every prefixed parameter on every action, not just
  Format -- `-CleanCheck`, `-Platform`, `-BuildVerbosity` and the rest behaved
  the same way, and the bundled `examples/delphi-ci.json` sets `"check"` on both
  its Clean and Format entries, so the flags were no-ops against the repo's own
  reference config. Two CLI parameters on one command line could even have
  opposite precedence: `-ProjectFile` and friends are injected as a JOB (the top
  layer) and always won, while everything else always lost.
- A CLI array parameter now REPLACES the resolved array rather than appending to
  it. The CLI layer already emitted the `key!` replacement suffix, but that was
  defeated one layer up -- the job layer appends to an array base, so
  `-FormatPath source` against a job carrying `"path": ["lib"]` formatted both.
  `Merge-ActionConfig` gained a `-ReplaceArrays` switch for this; append
  semantics are unchanged between the config's own layers, where extending a
  parent list is the point.
- **Migration note.** A pipeline that relied on a job value outranking the
  command line will behave differently. The visible case is matrix builds:
  `-Platform Win32` against a job declaring `"platform": ["Win32","Win64"]` now
  builds Win32 only instead of both. Omit `-Platform` to run the full matrix.
  This is asserted by a test so it stays a decision rather than a surprise.
- The `Assert-*Config` validators now run on the post-CLI values, so the top
  layer cannot smuggle in a combination they exist to refuse -- notably
  `-BuildVerbosity minimal` against a job carrying `failOnWarning: true`, which
  #24 rejects because it produces a gate that cannot fire.
- Add the missing `Test*` parameters to `Get-DelphiCiConfig`
  (`-TestExecute`, `-TestTimeoutSeconds`, `-TestBadge`, `-TestSummary*`, and the
  rest). The Test action shipped in #29 with CLI parameters on `Invoke-DelphiCi`
  and on `tools/delphi-ci.ps1` but none on the command whose whole purpose is to
  show what a pipeline will do, so a Test override could not be inspected at all.
- Document the `-Configuration` engine asymmetry on the parameter itself, by
  symmetry with the three DCCBuild-only parameters `Invoke-DelphiBuild` already
  guards. It is the one engine difference the wrapper does NOT reject, because
  both engines accept the value -- they just disagree on what it does. Under
  MSBuild it is `/p:Config=<value>`, which selects the matching `.dproj`
  configuration PropertyGroup and every codegen switch in it; under DCCBuild it
  becomes a single uppercased `-D<CONFIGURATION>` conditional define and nothing
  else, because a `.dpr` has no configuration groups to select. So
  `-Configuration Release -BuildEngine DCCBuild` is not an optimized build -- it
  is a default build that can see `{$IFDEF RELEASE}`. A test reads the bundled
  tool's source and fails if that stops being true, since a wholesale
  bundled-tool refresh is otherwise free to make the comment a lie.
- 22 tests cover the new precedence, one per action that builds a CLI layer,
  with a drift guard that reads the resolver source and fails if an action gains
  CLI parameters without a case. 18 of the 22 were measured failing against the
  pre-fix resolver before the fix landed; the other 4 are non-regression guards.

---
## [0.4.36]
- Fix `-Toolchain <version>`, which had never worked: pinning to a specific
  Delphi version always failed with `delphi-inspect.ps1 exited with code 1`,
  even on a machine where that version was installed and `-Toolchain Latest`
  built the same project. Two layered defects, either of which alone kept the
  feature dead. `Invoke-DelphiBuild` and `Invoke-TestBuild` each built
  `-Locate -Name <v> -Platform <p> -BuildSystem <b>`, but `-Platform` and
  `-BuildSystem` are not in `delphi-inspect`'s `Locate` parameter set, so the
  binder rejected the command; and `Invoke-BuildPipeline` read the rootDir from
  `result.installation.rootDir`, which is the `detectLatest` shape -- `locate`
  returns `result.rootDir`. `-ToolchainRootDir` was the only way to target a
  specific installation
  [#30](https://github.com/continuous-delphi/delphi-powershell-ci/issues/30)
- A pinned version is now readiness-gated exactly like `Latest`. `-Resolve`
  canonicalises the value, so `VER370`, `Delphi 13 Florence` and the dataset
  alias `Florence` all work, then `-ListInstalled` assesses that version's
  readiness for the requested platform and build system. A version that is not
  installed, does not support the requested platform/build system, or is missing
  a component now fails before the build tool runs, naming the version and the
  problem -- including where inspect looked for the missing file. Gating matters
  most under MSBuild, where a missing `EnvOptions.proj` does not stop the build
  but produces `F1026 File not found` errors much later
- Toolchain resolution moved out of the two callers and into
  `Invoke-BuildPipeline`, which now takes `-Toolchain`/`-Platform` instead of a
  pre-built `-InspectArgs` list and derives the build system from `-Engine`.
  Each inspect command and the property its result is read from are now chosen
  together in one place; the duplicated argument list is what let one wrong
  command line exist in two files. A test asserts the `InspectArgs` parameter
  stays gone, since a caller resurrecting it would silently regress every pinned
  build back to `Latest`

---
## [0.4.35]
- Bump bundled `delphi-inspect` to 1.5.0 and `delphi-dccbuild` to 0.4.17: 64-bit
  target compilers are now found on Delphi versions before 12 Athens. Both tools
  derived the compiler's bin subdirectory from the compiler name ending in `64`
  and so looked in `bin64`, which is the **64-bit hosted** toolset rather than
  "where the 64-bit target compilers live". Only 12 Athens and later ship
  compilers there; XE2 through 11 Alexandria keep every compiler in `bin`. A
  `Win64` build against 10.4 Sydney or 11 Alexandria therefore failed to resolve
  a compiler at all under the DCCBuild engine, and `delphi-inspect` reported a
  fully working installation as `partialInstall` -- which, because toolchain
  detection gates on readiness, made `-Platform Win64` unusable on those versions
  without an explicit `-ToolchainRootDir`. Both tools now probe `bin64` then
  `bin` and let the filesystem decide; behaviour on 12 and 13 is unchanged. Every
  64-bit target was affected, not just `Win64`
  ([delphi-inspect #38](https://github.com/continuous-delphi/delphi-inspect/issues/38),
  [delphi-dccbuild #23](https://github.com/continuous-delphi/delphi-dccbuild/issues/23))
- The refreshed `delphi-inspect` also maps `WinARM64EC`, which its `-Platform`
  validation accepted but which had no compiler mapped, so requesting it died
  inside the tool with
  `Registry access failed: You cannot call a method on a null-valued expression`.
  It now reports `ready` against a 13 Florence Update 1 installation. The module
  needed no change for this -- `platform` is a free-form string in both the CLI
  parameter and the JSON schema, so new platforms pass straight through
  ([delphi-inspect #39](https://github.com/continuous-delphi/delphi-inspect/issues/39))
- `delphi-inspect` readiness results gained a `compilerPath` field reporting which
  bin subdirectory the compiler was resolved from. `Invoke-BuildPipeline` reads
  `rootDir` and is unaffected by the addition

---
## [0.4.34]
- New **Test** pipeline action and `Invoke-DelphiTest` command for DUnitX test
  executables, bundling `delphi-test` v0.1.5 as the tenth bundled tool. It runs
  the suite, parses the XML (NUnit 2, NUnit 3 or JUnit), and publishes a badge,
  an in-place README badge rewrite, and a Markdown report at three detail levels.
- `Test` differs from `Run` in what it checks: Run reads an exit code, Test reads
  the results. A DUnitX exe that rejects its command line, or that was built
  without the `CI` define, exits **0** having run nothing -- indistinguishable
  from a clean pass by exit code alone. The step also fails when no readable
  result file came back, so a run that produced no evidence is never green.
- Config: a `test` defaults section, `testConfig`/`testJob`/`testAction` in the
  JSON schema, and a Test entry in `examples/delphi-ci.json`. `tools/delphi-ci.ps1`
  gains the `-Test*` shorthands. `arguments` is a raw command-line string, not an
  array -- under `pwsh -File` an array element starting with `-` binds as a
  parameter name, and a binding failure exits 0.
- 51 new tests, including an integration pair that builds the example DUnitX
  project with `-Defines CI` and lets the real executable answer: one run passes
  and writes a badge and report, the other passes an option DUnitX rejects by
  name and must fail the step and repoint the badge.

---
## [0.4.33]
- The PSScriptAnalyzer lint gate now actually lints. `PSScriptAnalyzer.Tests.ps1`
  asserted on a `$script:violations` variable nothing in the suite ever assigned,
  so it evaluated `$null | Should -BeNullOrEmpty`, passed unconditionally in
  ~15ms, and never invoked the analyzer at all -- hiding 23 real violations in
  `source/` for the gate's whole lifetime. It now analyses `source/`, `tests/`
  and `tools/` (47 files) against a new root-level `PSScriptAnalyzerSettings.psd1`,
  which the VS Code PowerShell extension also picks up so an editor warns about
  what the suite fails on. `source/bundled-tools/` is excluded: those scripts are
  vendored verbatim from their own standalone repos and are linted there.
- All 83 violations across the analysed tree are accounted for, none by blanket
  disabling. **Fixed:** six empty catch blocks now log the swallowed error with
  `Write-Verbose` (strictly better than suppressing, and the lesson of #26 where a
  discarded child-process error cost real debugging time); four incorrect
  `OutputType` declarations, two of them in code added only last version;
  one trailing-whitespace line. **Suppressed at the site with a `Justification`:**
  the two deliberately-uniform `Assert-*Config` validators that ignore their
  `$Config`, and the two interactive symlink helpers in `tools/`. **Excluded by
  rule, with the reasoning and site count recorded in the settings file:**
  `PSAvoidUsingWriteHost` (41 -- console output is the product for a CI tool;
  `Write-DelphiCiMessage` is the module's output channel), `PSAvoidUsingPositional`
  `Parameters` (24 -- every one is `Join-Path $a $b $c`, which cannot be written
  with named parameters past the second segment) and `PSUseSingularNouns` (3 --
  private helpers that genuinely return collections).
- The gate also asserts that it is *running*, which a passing lint test does not
  otherwise show: that specific known files were analysed, that no
  `bundled-tools` file is in the set, and that a file planted with a violation is
  still reported. A lint gate reports zero violations both when the code is clean
  and when it analysed nothing, and those two states must not look alike. Verified
  by planting a violation in each of `source/`, `tests/` and `tools/` (each fails
  the suite), in `bundled-tools/` (correctly ignored), and by confirming all three
  rule exclusions and the suppressions are still load-bearing
  [#27](https://github.com/continuous-delphi/delphi-powershell-ci/issues/27)

---
## [0.4.32]
- Add `tests/pwsh/Schema.Tests.ps1`, a drift gate between
  `schemas/delphi-ci.schema.json` and `Resolve-DelphiCiConfig.ps1`. The schema
  is the editor-facing contract and sets `additionalProperties: false`
  everywhere, so it REJECTS keys it does not know; the resolver's
  `$builtInDefaults` is the runtime source of truth. Nothing compared them, and
  drift was silent in both directions -- a resolver-only key puts a red squiggle
  on working config, and a schema-only key completes in the editor then does
  nothing at runtime, which is the worse direction for anything gate-shaped
  (#24's `failOnWarning`/`failOnHint` were added to three schema places by hand,
  verified only by reading the file). The test reads the resolver's defaults out
  of the source with the PowerShell parser, so no production change was needed
  to expose them, and checks per action: every resolver default is declared;
  every schema key is a resolver default or an explicitly allow-listed required
  input, with the allow-list itself checked for stale entries; array-valued
  defaults have a matching `key!` replacement spelling and vice versa; and
  `<action>Job` / `<action>Action` re-list every `<action>Config` property as a
  `$ref` -- a forgotten one being the defect the ticket was really about. It also
  checks that the file parses, that every local `$ref` resolves to a node that
  exists (a typo'd pointer validates nothing), and that every action is reachable
  through `defaults` and `pipelineAction.oneOf`. 88 tests; each assertion was
  verified to FIRE by perturbing one side and reverting
  [#25](https://github.com/continuous-delphi/delphi-powershell-ci/issues/25)
- `tests/run-tests.ps1` no longer exits 0 when a test file fails DISCOVERY or
  contributes no tests at all, and names the file in both cases. Neither produces
  a failed TEST -- a discovery failure produces a failed CONTAINER with
  `TotalCount = 0` -- so gating on the failed-test count alone reported success
  with a whole file missing. Found while doing #25 and measured: a trailing comma
  in the schema dropped all 85 of the new tests, printed the parse error in red,
  reported "Tests Passed: 477, Failed: 0" and exited 0. The per-file zero-test
  check is deliberately used instead of an expected-total constant, which would
  need bumping by every new test file and is a silent gate once stale; it also
  catches a single file emptying out (an `-ForEach` collection that computes to
  nothing generates no tests and "passes") while the suite total stays high
  [#28](https://github.com/continuous-delphi/delphi-powershell-ci/issues/28)
- `tests/README.md` now documents `Schema.Tests.ps1` and the runner's exit
  conditions, and no longer claims `PSScriptAnalyzer.Tests.ps1` lints anything:
  its assertion reads a `$script:violations` variable nothing ever assigns, so it
  has never run the analyzer. Measured: `source/` has 23 real violations the gate
  never reported. Left as-is and tracked, since the work is deciding per rule
  whether to fix, suppress or exclude -- `PSAvoidUsingWriteHost` is deliberate in
  `Write-DelphiCiMessage`
  [#27](https://github.com/continuous-delphi/delphi-powershell-ci/issues/27)

---
## [0.4.31]
- `-BuildVerbosity` is now MAPPED per engine instead of forwarded verbatim, and
  a build tool that reports no result at all is now a FAILURE. Both halves fix
  the same defect: `-BuildEngine DCCBuild` with `-BuildVerbosity minimal`,
  `detailed` or `diagnostic` returned `Success=True ExitCode=0 Output=''` with
  zero Hints/Warnings/Errors for a build that never compiled anything.
  `Invoke-DelphiBuild` validates the verbosity against msbuild's five levels and
  passed the value to whichever tool was selected, but `delphi-dccbuild.ps1`
  accepts only `quiet` and `normal` -- dcc32 has no five-level verbosity -- so
  the other three failed the CHILD process's parameter binding, which skips the
  script body without setting an exit code, and a PowerShell process that exits
  without one exits 0. The result was indistinguishable from a genuinely clean
  build, so the `failOnWarning`/`failOnHint` gates added in 0.4.30 passed on a
  project nobody had compiled.
  - All five levels are still accepted for both engines so one config can drive
    either, but under DCCBuild `minimal` now maps to `quiet` and
    `detailed`/`diagnostic` map to `normal`; `quiet`/`normal` and every MSBuild
    value are unchanged. No caller has to change.
  - `Invoke-BuildPipeline` now treats a missing or unparseable result file as a
    failure whatever the child exited with, and surfaces the child's stderr in
    the error message (so the binding error that caused it is readable rather
    than discarded). That is the half that catches the NEXT unmapped argument
    rather than just this one, and it moves a guard consumers were writing
    locally -- radSecureSocket's `tools/Build-Harnesses.ps1` treats empty build
    output as a failure for exactly this reason -- into the module. Emptiness of
    `Output` is deliberately NOT the test, since `quiet` legitimately produces
    none and `Invoke-TestBuild` relies on that.
  - Tests cover the no-result shape directly, in both the argument-binding form
    and the general one, since it is what makes every other argument bug silent.
    The verbosity regression test reads the accepted set from
    `delphi-dccbuild.ps1`'s own parameter metadata rather than hard-coding it,
    so the module and the tool cannot drift apart unnoticed again. Documented in
    README, `docs/Invoke-DelphiBuild.md` and `schemas/delphi-ci.schema.json`
  [#26](https://github.com/continuous-delphi/delphi-powershell-ci/issues/26)

---
## [0.4.30]
- Add `failOnWarning` and `failOnHint` to the Build action (and
  `-BuildFailOnWarning` / `-BuildFailOnHint` on `Invoke-DelphiCi`,
  `Get-DelphiCiConfig` and the `tools/delphi-ci.ps1` wrapper), both defaulting
  to `false` so no existing pipeline changes behaviour. **Neither bundled engine
  fails a build on a warning** -- msbuild certainly does not -- so until now a
  repo whose standard was "zero warnings as well as zero errors" could not
  enforce it through this module at all; the only gate was a human reading the
  log. When a gate trips, the failing STEP's own `Success` becomes `$false` and
  its `Message` names the counts, so `Steps` cannot disagree with the overall
  result; `ExitCode` stays as the tool returned it, because the compiler
  succeeded and the gate is what failed. Which key you want depends on the
  engine: under MSBuild the warning total already includes Delphi hints so
  `failOnWarning` gates both and `failOnHint` cannot fire, while under DCCBuild
  the counts are disjoint and "no diagnostics" needs both -- documented in
  README, `docs/Invoke-DelphiBuild.md` and `docs/Invoke-DelphiCi.md`. Build
  JOBS are now validated as well as action defaults, so a quoted `"false"` (any
  non-empty string is truthy once cast) is refused with a clear message at
  either scope instead of silently gating every build
  [#24](https://github.com/continuous-delphi/delphi-powershell-ci/issues/24)

---
## [0.4.29]
- Build results now carry a `Hints` count beside `Warnings` and `Errors`, so a
  caller can gate Delphi hints (`H####`) without re-counting them from
  `.Output`. `Invoke-BuildPipeline` marshals the bundled tool's `hints` field
  through the existing defensive `$getProp` probe and both stand-in result
  objects (the pre-flight failure and the declined-`ShouldProcess` path) carry
  it, which `Set-StrictMode -Version Latest` requires of every property a
  caller dereferences. `Hints` is 0 under the MSBuild engine, and the README,
  `docs/Invoke-DelphiBuild.md` and the code now say why that is not the same as
  "there were no hints": msbuild's
  `N Warning(s)` summary already includes them, so there is no separate tally to
  report, while DCCBuild keeps the two disjoint. Bundled `delphi-dccbuild.ps1`
  updated 0.4.13 -> 0.4.15, which also brings its `dcclinux64` linker and
  back-end switches (`-Linker`, `-LibraryPath`, `-LinkerOption`,
  `-AllowUndefined`, `-TargetTriple`) into the bundle.
  [#23](https://github.com/continuous-delphi/delphi-powershell-ci/issues/23)

---
## [0.4.27]
- Expose the `-ToolchainRootDir` and `-NoConfig` build shorthands in the
  `tools/delphi-ci.ps1` CLI wrapper (they were reachable only via `-ConfigFile`).
  The data-heavy actions (IncVer, Copy, Compress, Coverage, CallGraph, Codesign)
  remain `-ConfigFile`-only by design; the wrapper help and README now document
  that boundary.
  [#22](https://github.com/continuous-delphi/delphi-powershell-ci/issues/22)

---
## [0.4.26]
- Test: add a skip-if-engine-absent integration test for the delphi-format step.
  Runs the real bundled `delphi-format.ps1` in check mode against the demo source
  (asserts the result shape and the dirty -> `Success:$false` / exit 1 mapping),
  covers a deterministic clean-path case on a throwaway copy, verifies check mode
  never modifies repository source, and skips (rather than fails) when no
  formatting engine is on PATH.
  [#21](https://github.com/continuous-delphi/delphi-powershell-ci/issues/21)

---
## [0.4.24]
- Expose the `Format*` shorthand parameters in the `tools/delphi-ci.ps1` CLI
  wrapper so a format-check gate can run through the wrapper
  (`.\tools\delphi-ci.ps1 -Steps Format -FormatCheck $true`).
  [#19](https://github.com/continuous-delphi/delphi-powershell-ci/issues/19)
- Add a `Format` action (and `defaults.format` section) to the annotated
  `Examples/delphi-ci.json` reference config.
  [#20](https://github.com/continuous-delphi/delphi-powershell-ci/issues/20)

---
## [0.4.21]
- Docs: add a per-command `docs/Invoke-DelphiFormat.md` reference page and list
  `Invoke-DelphiFormat` (and the previously-missing `Invoke-DelphiCodesign`) in
  the README "v1 scope", "Repository structure", and "Reference documentation"
  sections. Documentation only; no behavior change.
  [#17](https://github.com/continuous-delphi/delphi-powershell-ci/issues/17)

---
## [0.4.20]
- Add a `Format` action to the `Invoke-DelphiCi` pipeline and `delphi-ci.schema.json`,
  wired to the `Invoke-DelphiFormat` wrapper. Formatting (and audit-only
  `check` mode, which fails the run when files need formatting) can now run as a
  CI step via config file or the `Format*` CLI shorthands. Follow-up to #17.
  [#18](https://github.com/continuous-delphi/delphi-powershell-ci/issues/18)

---
## [0.4.19]
- Integrate the bundled `delphi-format` tool and expose `Invoke-DelphiFormat`,
  a Format step wrapping the pluggable formatting engine (formatter.exe /
  radFormatter). Supports `-FormatCheck` for audit-only CI gates. Registered
  with `Get-BundledToolInfo` so its version is reported by
  `Invoke-DelphiCi -VersionInfo`.
  [#17](https://github.com/continuous-delphi/delphi-powershell-ci/issues/17)

---
## [0.4.15]
- Bump bundled `delphi-msbuild` to 1.2.9: `-Define` / `-UnitSearchPath` no longer
  clobber the project's config-scoped defines/paths. They were passed as
  `/p:DCC_Define="$(DCC_Define);CI"` global properties, which override the project's
  `<DCC_Define>DEBUG;$(DCC_Define)</DCC_Define>` config assignment -- dropping `DEBUG`
  and leaving a stray `$` define. They now travel as the `DCC_Define` /
  `DCC_UnitSearchPath` environment variables, so the project's defines/paths are
  preserved and the supplied values appended.
  [delphi-msbuild #26](https://github.com/continuous-delphi/delphi-msbuild/issues/26)

---
## [0.4.14]
- Bump bundled `delphi-msbuild` to 1.2.8: fixes a regression where an MSBuild
  build with more than a base `-Define` (or `-UnitSearchPath`) failed with
  `MSB1006: Property is not valid. Switch: CI` -- the unquoted
  `/p:DCC_Define=$(DCC_Define);CI` was split by MSBuild on the semicolon.
  Properties now travel via a temporary response file, so semicolons, spaces, and
  trailing backslashes reach MSBuild intact on both Windows PowerShell 5.1 and 7.
  [delphi-msbuild #25](https://github.com/continuous-delphi/delphi-msbuild/issues/25)

---
## [0.4.13] - Unreleased
- Surface the DCCBuild `-NoConfig` switch (dcc32 `--no-config`) end-to-end:
  `Invoke-DelphiBuild`, `Invoke-DelphiCi`, `Get-DelphiCiConfig`, the config
  resolver, and the JSON schema (`noConfig` build key). Skips loading a
  toolchain's `dcc32.cfg` when it carries actively wrong paths/options.
  DCCBuild-only; rejected for MSBuild with a clear error.
  [#16](https://github.com/continuous-delphi/delphi-powershell-ci/issues/16)
- Bundled `delphi-dccbuild.ps1`: tee compiler output (always capture, also
  stream under `-ShowOutput`) so the `warnings`/`errors` counts populate on the
  module's build path, which always passes `-ShowOutput`. Counts are parsed
  from locale-invariant dcc32 message codes (W#### / E#### / F####).

## [0.4.11] - Unreleased
- Fix `Invoke-DelphiBuild` array parameters (`-Namespace`, `-UnitSearchPath`,
  `-IncludePath`, `-Defines`) failing to bind when 2+ values were supplied.
  `Invoke-BuildPipeline` now splats the build tool's parameters in the child
  process (via a serialized hashtable) instead of `pwsh -File`, so multi-value
  arrays reach `delphi-dccbuild.ps1` / `delphi-msbuild.ps1` as distinct
  elements. Also hardens the result read so the DCCBuild engine's result shape
  (no warnings/errors) no longer trips StrictMode.
  [#15](https://github.com/continuous-delphi/delphi-powershell-ci/issues/15)

## [0.4.6] - Unreleased
- Add explicit `toolchain.rootDir` (config) / `-ToolchainRootDir` (parameter) to
  `Invoke-DelphiBuild` and `Invoke-DelphiCi`. When set, registry detection
  (`delphi-inspect`) is skipped entirely and the path is passed straight to the
  build tool's `-RootDir`, enabling builds against trimmed, non-registered
  toolchains (e.g. `rad-buildfiles-d<NN>`). A non-existent root fails fast with
  a clear error. Also adds `WARN` to `Write-DelphiCiMessage` and completes the
  pipeline's failure-result shape, repairing a latent StrictMode crash.
  [#14](https://github.com/continuous-delphi/delphi-powershell-ci/issues/14)

## [0.4.5] - Unreleased
- Fix `Codesign` Verify failing with "Parameter set cannot be resolved" when a
  Verify job inherited Sign-only params (`metadataPath`/`envFile`/`dlibPath`),
  e.g. from action-level codesign defaults. `Invoke-DelphiCodesign` now forwards
  those params only for the Sign action.
  [#13](https://github.com/continuous-delphi/delphi-powershell-ci/issues/13)

## [0.3.0] - Unreleased
- Add `Codesign` pipeline action and `Invoke-DelphiCodesign`, bundling
  `delphi-codesign-azure.ps1` for Authenticode signing and verification
  via Azure Trusted Signing. Supports Sign and Verify actions with
  engine abstraction for future signing providers.
  [#12](https://github.com/continuous-delphi/delphi-powershell-ci/issues/12)

## [0.2.0] - Unreleased
- Add `schemas/delphi-ci.schema.json` for editor completion and validation of
  `delphi-ci.json` pipeline configuration files.
- Remove unreleased legacy JSON config support for top-level `"steps"` and
  named action sections; config files now use the ordered `"pipeline"` format.
- Extended pipeline redesign v2: replaced the fixed `"steps"`
and named-section config layout with an ordered `"pipeline"` array
of action objects. This enables repeatable and freely ordered actions
(Clean, Build, Run, Copy, Compress, etc.) without schema changes.
- Update `delphi-clean` to `0.10.0`. Clean settings (level, file patterns,
  directory exclusions) now live in `delphi-clean`'s own config file hierarchy
  (`delphi-clean.json` / `delphi-clean.local.json` / `$HOME/delphi-clean.json`)
  rather than in `delphi-ci.json`. `Invoke-DelphiClean` is now a thin wrapper
  that passes only `-RootPath` to `delphi-clean.ps1`.
- Total revamp/redesign of pipeline to support multiple jobs per step with matrix expansion
- Support more options in the external config file for delphi-clean, delphi-msbuild, delphi-dccbuild
- Support -Verbosity for delphi-msbuild and outputLevel for delphi-clean
- Add -ExeOutputDir+DcuOutputDir parameters to Invoke-DelphiBuild
- Add `CallGraph` pipeline action and `Invoke-DelphiCallGraph`, bundling
  `delphi-callgraph.ps1` for radCallGraph, PasDoc GraphViz, and DCC GraphViz output.
- Enable deterministic radCallGraph output by default and expose
  `CallGraphDeterministic` / `deterministic` opt-out controls.
- Add `covdb` coverage output format (SQLite) for radCodeCoverage engine
  [#10](https://github.com/continuous-delphi/delphi-powershell-ci/issues/10)

---

## [0.1.0] - Unreleased

- Update `delphi-clean` to `0.7.0` to use new clean levels (basic+standard+deep)
  [#5](https://github.com/continuous-delphi/delphi-powershell-ci/issues/5)

Initial commit of `delphi-powershell-ci`.

### Public commands

- `Invoke-DelphiCi` -- primary orchestration command; runs pipeline
  actions (Clean, IncVer, Build, Run, Coverage, CallGraph, Copy, Compress),
  `-VersionInfo` reports module and bundled tool versions
- `Invoke-DelphiClean` -- thin wrapper over `delphi-clean.ps1`; passes
  `-RootPath` and optional `-CleanConfigFile`; `-WhatIf` support;
  structured result object
- `Invoke-DelphiBuild` -- wraps `delphi-inspect.ps1` + `delphi-msbuild.ps1`;
  detect-latest or pinned toolchain, platform/configuration/defines
  forwarding, structured result object
- `Invoke-DelphiRun` -- executes a compiled binary (DUnitX test runner or
  other utility) with timeout, argument forwarding, and structured result
- `Invoke-DelphiIncVer` -- increments version numbers in RC or text files
  via `delphi-incver.ps1`; target/style/part/pattern controls
- `Invoke-DelphiCoverage` -- code coverage orchestrator via
  `delphi-coverage.ps1`; supports multiple coverage engines and output formats
- `Invoke-DelphiCallGraph` -- call graph and dependency analysis via
  `delphi-callgraph.ps1`; radCallGraph, PasDoc GraphViz, and DCC GraphViz output
- `Invoke-DelphiCopy` -- copies build artifacts to a destination directory
- `Invoke-DelphiCompress` -- compresses build artifacts into a zip archive
- `Get-DelphiCiConfig` -- returns the fully-resolved configuration object
  for inspection; supports JSON config files and CLI overrides

### Bundled tools

| Tool | Version |
|---|---|
| delphi-inspect | 1.1.0 |
| delphi-clean | 1.0.0 |
| delphi-msbuild | 0.7.0 |
| delphi-dccbuild | 0.3.0 |
| delphi-incver | 0.2.0 |
| delphi-coverage | 1.0.0 |
| delphi-callgraph | 0.1.0 |

### Module

- Module manifest (`Delphi.PowerShell.CI.psd1`) with explicit exports,
  PowerShell 5.1 minimum version requirement, and PowerShell Gallery
  metadata (Tags, ProjectUri, LicenseUri)
- Wrapper script (`tools/delphi-ci.ps1`) for script-style callers who
  prefer a single entry-point over managing module imports

### Other

- JSON configuration file support with CLI override precedence and
  ordered `pipeline` array of action objects
- CI-friendly console output with [INFO], [STEP], [OK], [ERROR] prefixes
- 332 Pester tests (unit and integration) -- all passing
- Reference documentation in `docs/` for all public commands

<br />
<br />

### `delphi-powershell-ci` - a developer tool from Continuous Delphi

![continuous-delphi logo](https://continuous-delphi.github.io/assets/logos/continuous-delphi-480x270.png)

https://github.com/continuous-delphi