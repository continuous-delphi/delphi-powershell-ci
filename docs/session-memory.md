# Session Memory

This file preserves durable, cross-session insights about `delphi-powershell-ci`
that would otherwise live only in the per-machine Claude auto-memory folder
(`~/.claude/projects/.../memory/`). Because that folder is outside the repo, its
contents are lost when the development VM is retired or replaced. Anything worth
remembering across sessions belongs here, in the tracked repo, instead.

See the project `CLAUDE.md` for the policy: session memories go in `/docs`.

> These entries are point-in-time observations migrated from the auto-memory
> folder. Verify against current code before relying on any file/parameter
> claim.

---

## Invoke-DelphiClean parameter naming convention

_Type: feedback. Originally recorded ~2026-04 (verified accurate 2026-08-06)._

All parameters on `Invoke-DelphiClean` use the `Clean` prefix to match the
naming convention of the other Clean-related parameters (`CleanLevel`,
`CleanIncludeFilePattern`, `CleanExcludeDirectoryPattern`, `CleanConfigFile`).

**Why:** Consistent prefixing makes parameters unambiguous when splatted or
called from `Invoke-DelphiCi`, which also uses a `Clean` prefix on its own
corresponding parameters.

**How to apply:** The root path parameter is `-CleanRoot`, not `-Root`. When
updating callers or writing new tests, always use `-CleanRoot`. (Confirmed
present in `source/Public/Invoke-DelphiClean.ps1` and documented in
`docs/Invoke-DelphiClean.md` as of 2026-08-06.)

---

## Code coverage tool landscape

_Type: project. Originally recorded ~2026-05._

The user is building a code coverage tool called **radCodeCoverage**, which was
reaching its RC1 phase. It supports DelphiCodeCoverage-compatible command-line
parameters (a decision the user may revisit).

**Why:** DelphiCodeCoverage's CLI usability is poor -- too many odd parameters
and weak documentation. A `delphi-coverage` wrapper would simplify usage.

**How to apply:** When designing `delphi-coverage`, abstract the engine so
multiple tools can be supported (DelphiCodeCoverage first, radCodeCoverage
later, potentially Coverage Validator). Don't hardcode to one engine's CLI --
use an engine property similar to how `delphi-powershell-ci` uses an engine
selector (MSBuild / DCCBuild) for builds.

---

## New markdown/txt/bat docs are gitignored -- keep docs in tracked files

_Type: project. Recorded 2026-09-03 (during #17)._

The repo `.gitignore` ends with catch-all patterns `*.bat`, `*.txt`, `*.md`,
and `/.claude`. Files already tracked (README.md, CHANGELOG.md, CLAUDE.md,
`docs/*.md`, `tools/repo_tickets.txt`) are unaffected because gitignore does
not apply to tracked files -- but any NEW `.md`/`.txt`/`.bat` is invisible to
`git add -A`.

**Why:** The pattern exists to keep session commit bats and scratch
plan/notes out of the repo. The side effect is that a brand-new per-command
doc page (e.g. `docs/Invoke-DelphiFormat.md`) would be silently dropped by the
normal `git add -A` commit-bat flow.

**How to apply:** When adding a new command, document it INLINE in the existing
tracked `README.md` (bundled-tools table, step-command examples, repository
structure, reference table, result-shape note) rather than creating a new
`docs/<Command>.md`. If a dedicated doc page is genuinely wanted, it must be
`git add -f`'d explicitly. `Invoke-DelphiFormat` was documented inline in
README for this reason; no `docs/Invoke-DelphiFormat.md` was created.

---

## Adding a bundled tool: bump the hard-coded count assertion

_Type: project. Recorded 2026-09-03 (during #17)._

`Get-BundledToolInfo` (`source/Private/Get-BundledToolInfo.ps1`) holds the
authoritative `$toolDefs` list of bundled tools. `Invoke-DelphiCi.VersionInfo.Tests.ps1`
asserts the exact count of real tools (`@($info).Count | Should -Be N`) in the
`Get-BundledToolInfo -- unit` Describe.

**Why:** The count is hard-coded, so registering a new tool without updating the
assertion breaks the suite. (The separate `Should -Be 4` in the same file is
against a MOCKED `Get-BundledToolInfo` and is independent of the real count.)

**How to apply:** When adding an entry to `$toolDefs`, bump the real-count
assertion in `Invoke-DelphiCi.VersionInfo.Tests.ps1` to match, and add an
`includes <tool-name>` case. As of #17 the count is 9
(inspect, clean, msbuild, dccbuild, incver, coverage, callgraph,
codesign-azure, format).

## Adding a property to the build result: the mocks are part of the contract

_Type: project. Recorded 2026-11-14 (during #23)._

`Invoke-BuildPipeline` returns the build result and `Invoke-DelphiBuild`
re-publishes it. Under `Set-StrictMode -Version Latest` a property missing from
ANY of the places that construct that object throws where it is dereferenced,
not where it was forgotten -- so adding one (e.g. `Hints` in #23) means editing
four kinds of site, not one:

1. the marshalled return in `Invoke-BuildPipeline` (via the `$getProp` probe, so
   an engine that omits the field still works),
2. its `$newFailure` stand-in for pre-compiler failures,
3. `Invoke-DelphiBuild`'s `$toolResult` literal, used when `ShouldProcess`
   declines (`-WhatIf`) -- easy to miss because no build runs on that path,
4. **every `Mock Invoke-BuildPipeline` in `Invoke-DelphiBuild.Tests.ps1`** (7 of
   them at the time of #23). A mock returning the old shape fails the whole
   Describe, including tests that have nothing to do with the new property.

**Why:** measured by mutation during #23 -- dropping the property from site 2 or
3 reddened tests whose names mention neither the property nor StrictMode (e.g.
"does not invoke the pipeline when -WhatIf is set"), and the integration
Describes that run a real msbuild went red too. The failure is loud but points
at the wrong line, so knowing the four-site list is what makes it quick.

**How to apply:** when a mocked result object exists only to stand in for the
pipeline, give the NEW count a distinct non-zero value in the shared
`BeforeAll` mock. A surfacing test that asserts 0 passes just as well when the
value silently comes from the `-WhatIf` default object instead of the result.

## A Mock's script block cannot see a test helper's parameters

_Type: project. Recorded 2026-11-15 (during #24)._

Pester evaluates a `Mock`'s script block when the mock is INVOKED, not where it
is declared. So a helper function that takes parameters and sets up mocks from
them fails with "The variable '$X' cannot be retrieved because it has not been
set" -- the helper's locals are out of scope by then. This is why every mock in
`Invoke-DelphiCi.Tests.ps1` is either inlined in its `It` or reads a
`script:`-scoped variable.

**Why:** the failure looks like a test-logic bug rather than a scoping one, and
it only appears once a helper is introduced to remove duplication -- which is
exactly when a large test file tempts you into one.

**How to apply:** pass setup values through `$script:`-scoped variables (the
file's script scope is what a mock block can see), and have the mock BUILD its
return value each call rather than closing over one instance. The second half
matters here specifically: `Invoke-DelphiCi`'s diagnostic gate REWRITES
`.Success` and `.Message` on the result object it is handed, so a shared
instance would carry one call's mutation into the next.

## The psd1 version and the CHANGELOG heading are off by one on the remote

_Type: project. Recorded 2026-11-14 (during #23)._

`tools/hooks/pre-commit` runs `Invoke-DelphiIncVer` DURING `git commit` and
re-stages `source/Delphi.PowerShell.CI.psd1`, so the version that ships is the
working-tree value PLUS 1 on the patch. At HEAD (2026-11-14) `ModuleVersion` is
`0.4.28` while the newest CHANGELOG heading is `[0.4.27]` -- i.e. that entry was
authored from the pre-increment value and is one behind the commit that carries
it.

**Why:** it makes the CHANGELOG an unreliable way to infer the current version,
and it is self-perpetuating: reading the previous heading and adding one
reproduces the error.

**How to apply:** read `ModuleVersion` from the psd1 at authoring time and add 1
for the CHANGELOG heading, the commit-message version line, and the commit-bat
name. #23's entry is `[0.4.29]` on that basis (psd1 read `0.4.28`). Note
`delphi-dccbuild` does NOT have this drift -- its `$script:Version` and
CHANGELOG top agreed at `0.4.14`, and `tools/tag-release.ps1` there validates
that they match, which is why the error cannot accumulate in that repo.

## A child .ps1 whose parameters fail to bind exits 0, so the parent sees success

_Type: project. Recorded 2026-11-15 (during #26)._

`Invoke-BuildPipeline` runs the bundled build tools in a child `pwsh`. If an
argument fails the CHILD's parameter binding (a `ValidateSet` it is not in, a
parameter that does not exist), PowerShell writes the binding error to stderr
and never runs the script body -- so `$LASTEXITCODE` is never set and the child
process exits **0**. Measured directly: a fake tool given a `-Verbosity` outside
its set produced `child exit code: 0`, a zero-byte result file, and the binding
error on stderr only.

The parent therefore read exit 0 and reported `Success = $true` with `$null`
`Output` and zero `Hints`/`Warnings`/`Errors` -- byte-identical to a clean
build. That is how `-BuildEngine DCCBuild -BuildVerbosity minimal` passed a
`failOnWarning` gate on a project that was never compiled (#26).

**Why:** exit code is the only signal most of this code trusts across the
process boundary, and in this one case it is actively wrong rather than merely
uninformative. Every `[ValidateSet]` on a public parameter is a potential
instance: `Invoke-DelphiBuild` validates against msbuild's five verbosity levels
while `delphi-dccbuild.ps1` accepts two.

**How to apply:** two rules, both now in the code.
1. A parameter forwarded to a bundled tool must be checked against THAT tool's
   accepted set, not the module's. Map it in `Invoke-DelphiBuild` (as verbosity
   now is: `minimal`->`quiet`, `detailed`/`diagnostic`->`normal` for DCCBuild)
   or reject it the way `IncludePath`/`Namespace`/`NoConfig` are rejected for
   MSBuild. A test can read the tool's real set without hard-coding it:
   `(Get-Command <tool>.ps1).Parameters['X'].Attributes` filtered to
   `[ValidateSetAttribute]` and read via `.ValidValues`.
2. The general guard is RESULT-FILE PRESENCE, not exit code and not output
   emptiness. `-OutputFile` is passed on every invocation and both tools write
   it before returning, so a missing/unparseable result file means the tool
   never reached its end -- `Invoke-BuildPipeline` now fails on that whatever
   the child exited with, and surfaces the captured stderr so the binding error
   is readable. Do NOT gate on empty `.output`: `quiet` legitimately produces
   none and `Invoke-TestBuild` passes `-Verbosity quiet` on every test build.

Also measured, and contrary to its documentation: dcc32 `-Q` did NOT suppress
diagnostics on Delphi 13 (compiler 37.0) -- a project with one `W1036` and two
`H2164`s still reported `Hints=2 Warnings=1` under it. The suppression is
version-dependent, so do not rely on it in either direction; that is why #24's
refusal of a gate combined with `quiet`/`minimal` stays in place.

## A Pester discovery failure produces FailedCount = 0

_Type: project. Recorded 2026-11-15 (during #25). The runner was fixed the same
day in #28; the Pester behaviour below is permanent and still shapes how test
files should be written._

A DISCOVERY failure produces no failed TESTS -- it produces a failed CONTAINER
whose `TotalCount` is 0 -- so any gate written on `$result.FailedCount` stays
false while a whole file contributes nothing. `tests/run-tests.ps1` was gated
that way.

MEASURED, with a trailing comma in `schemas/delphi-ci.schema.json` while
`Schema.Tests.ps1` parsed it at discovery time:

    Invoke-Pester -PassThru  ->  FailedCount = 0, TotalCount = 0, Result = Failed
    tests/run-tests.ps1      ->  prints the discovery error in red, drops all 85
                                 of that file's tests, reports
                                 "Tests Passed: 477, Failed: 0", EXITS 0

The red error text scrolls past in the middle of several hundred lines. In CI
that is a green build. This applies to ANY test file: a syntax error, or
anything that throws while building `-ForEach` data, silently removes the file.

**Why:** it inverts the normal assumption that a visibly broken test run fails.
It also makes "I added a test file and the suite is green" worthless as evidence
the new tests ran at all.

**How to apply:** the runner now also gates on `$result.Result -eq 'Failed'` and
on any container with `TotalCount -eq 0`, naming the file (#28), so the exit code
can be trusted again. Two habits still matter, because they put the diagnosis in
the right place rather than relying on the runner to notice:
1. In a test file, do discovery-time work DEFENSIVELY -- `try`/`catch` the parse
   or file read, stash the error text, and assert on it in a run-time `It`.
   `Schema.Tests.ps1` does this deliberately; that is why its 'parses as JSON'
   test reads a captured string instead of calling `ConvertFrom-Json` in the
   script body.
2. Add an ANTI-VACUITY assertion whenever `-ForEach` data is computed rather
   than literal: assert the generated case count equals what it should be. An
   empty `-ForEach` collection generates zero `It`s and is perfectly "passing",
   so a Describe can contain nothing and never say so.

After adding a test file, confirm the suite's total test count ROSE by the
expected amount. 477 -> 565 for the 88 that #25 added. A green run at the old
count means the new file never executed.

## Verify a new test fails before trusting it -- perturb, do not reason

_Type: feedback. Recorded 2026-11-15 (during #25 and #26)._

Both of these sessions produced a test that passed for the wrong reason until it
was measured. #26's guard tests passed against fakes that happened not to
exercise the path; #25's 'parses as JSON' test reported SUCCESS on a file with a
trailing comma, because the failure arrived as a discovery crash instead of an
assertion (see [[a-pester-discovery-failure-produces-failedcount-0]] above) --
which is also how the runner's own gate (#28) turned out to be wrong.

**Why:** a new assertion's passing state is indistinguishable from a vacuous
one, and the vacuous version is what gets committed, because green looks done.

**How to apply:** for each new assertion, break the thing it guards and confirm
THAT assertion is the one that fails -- not merely that something failed. A
scripted harness is worth writing when there are more than two or three: back up
the file, apply one perturbation, run only the affected test file, assert the
failing test NAME matches the intended one, restore from backup, and `filecmp`
the restore. #25's run covered 13 perturbations that way and caught one
assertion that never fired. Delete the harness afterwards -- it is scaffolding,
not a test.

Prefer perturbing through a PARSER over text matching (load the JSON, mutate the
object, dump it) so a perturbation cannot silently no-op on a layout assumption;
the file is restored from backup afterwards, so reformatting does not matter.
Assert the perturbation actually changed the file.

## A clean lint/scan result and a scan that ran nothing look identical

_Type: feedback. Recorded 2026-11-15 (during #27)._

`PSScriptAnalyzer.Tests.ps1` asserted `$script:violations | Should
-BeNullOrEmpty` against a variable NOTHING in the suite ever assigned. It
evaluated `$null | Should -BeNullOrEmpty`, passed unconditionally in ~15ms, and
`Invoke-ScriptAnalyzer` was never invoked -- hiding 23 real violations in
`source/` for the gate's entire lifetime, while `tests/README.md` and `CLAUDE.md`
both described it as a working gate.

**Why:** this is the general shape behind #25, #27 and #28 in one day. Any check
whose "pass" state is an EMPTY RESULT passes just as convincingly when it
examined nothing -- an unassigned variable, a glob that matched no files, a
settings file that excluded every rule, a path typo, an `-ForEach` collection
that computed to nothing. Green is not evidence the check ran.

**How to apply:** for any gate shaped as "collect findings, assert the
collection is empty", add assertions that the COLLECTION STEP happened, and make
them name things:
1. Compute the subject inside the test. Never read an ambient variable another
   file is supposed to have set -- that is the exact defect here.
2. Assert specific KNOWN inputs were examined (one named file per directory the
   gate covers), not just a count. A path typo then fails by name instead of
   silently shrinking the scope.
3. Assert any deliberate carve-out is still scoped -- e.g. that no
   `bundled-tools` file is in the analysed set -- so an exclusion cannot widen
   unnoticed.
4. Add a PLANTED-DEFECT assertion: run the real tool over a temp file containing
   a known violation and assert it is still reported. That is the one check that
   fails if the tool silently stops working or the config over-excludes.
5. Verify every exclusion is LOAD-BEARING by removing it and confirming the gate
   fires. An exclusion that is no longer needed is indistinguishable from one
   that is, and it hides whatever drifts into its rule later.

Points 2-5 are all in `PSScriptAnalyzer.Tests.ps1` now; the same reasoning
produced the anti-vacuity assertion in `Schema.Tests.ps1`. See
[[verify-a-new-test-fails-before-trusting-it-perturb-do-not-reason]].

## Reading DUnitX result XML: .Name is a lie, and four other traps

_Type: project. Recorded 2026-12-27, while building the standalone `delphi-test`
tool for the planned Test action. Verified against
`DUnitX.Loggers.XML.NUnit.pas`, `DUnitX.Loggers.XML.JUnit.pas` and two real
result files (`delphi-lexer` 293 tests, `delphi-forms-parser` 321 tests)._

DUnitX emits THREE XML formats: the NUnit 2 logger writes `<test-results>` (the
default), the same logger constructed with `TDUnitXNUnitFormat.NUnit3` writes
`<test-run>`, and the JUnit logger writes `<testsuites>`.
`DUnitX.Loggers.XML.xUnit.pas` is a 36-line stub that writes nothing.

> **Correction, 2026-12-27.** This entry originally said there were only two
> formats and that no `<test-run>` emitter existed "anywhere in the source". That
> was wrong, and the way it was wrong is the transferable part: it was verified
> against `C:\code\DUnitX`, a clone pinned at **2026-09-11**, while upstream
> commit `0b19b50` added opt-in NUnit 3 on **2026-12-11**. Checking a local
> clone is not measurement unless you also check the clone's date against
> upstream -- `gh api repos/VSoftTechnologies/DUnitX/commits/<sha>` answers it in
> one call. The error then propagated into a README, a CHANGELOG, a ticket and
> this file, stated with "MEASURED" emphasis, and `delphi-test` shipped a test
> fixture asserting that a valid DUnitX format was foreign output.

Whoever wires the Test action into this module will parse this again. Five
things cost real time:

1. **`$node.Name` returns the `name` ATTRIBUTE, not the tag name.** PowerShell's
   adapted XML view surfaces attributes as properties, and they shadow the
   node's own members. Every element in a DUnitX result file carries a `name`
   attribute, so `$root.Name -ne 'test-results'` is true for a perfectly valid
   file -- MEASURED, it returned
   `C:\code\delphi-lexer\test\Win32\Debug\Delphi.Lexer.Tests.exe`. Use
   `.LocalName` for tag names and `.GetAttribute('x')` for attributes; neither
   can be shadowed.
2. **`total` EXCLUDES ignored tests.** The logger writes
   `TestCount - IgnoredCount` and repeats `IgnoredCount` in both `ignored` and
   `not-run`. A node-count-vs-header cross-check therefore has to compare
   against `total + ignored`, not `total`.
3. **The assembly-level `<test-suite>` `time` attribute is a TIME OF DAY**
   (`FormatDateTime('hh:nn:ss')`), e.g. `time="22:17:49"`. Only the nested
   Namespace and Fixture suites carry durations in seconds.
4. **Per-test times are useless for a total.** They are `Format('%.3f')`, so a
   suite of sub-millisecond tests is a column of `0.000`. Summing the 293
   test-case times gave **0.013s** against the **0.211s** the fixture nodes
   recorded. Roll the duration up from the `<test-suite type="Fixture">` nodes
   instead; that reproduced the namespace rollup to within 1ms.
5. **The decimal separator is the machine's, not invariant.** `Format('%.3f')`
   honours Delphi's FormatSettings, so a run outside en-US writes
   `time="0,217"`. Parse invariant-first, then retry with `,` swapped for `.`.

Also: a passing `<test-case>` with no categories is written SELF-CLOSING, a
failing one gets `<failure><message><![CDATA[ ... ]]></message><stack-trace>`
children, and an ignored one gets `<reason><message>` -- the CDATA is padded
with a space either side, so trim it. The file starts with a UTF-8 BOM;
`XmlDocument.Load` handles it, `[xml](Get-Content -Raw)` is the fragile route.

**Why:** none of these fail loudly. Each one yields a plausible-looking number
(a zero duration, a nine-hour duration, a count that is short by the ignored
tests) rather than an error, which is the same shape as
[[a-clean-lint-scan-result-and-a-scan-that-ran-nothing-look-identical]].

The other two formats invert some of these, so a parser cannot share one code
path blindly.

**NUnit 3** (`<test-run>`) uses a different result vocabulary --
`Passed`/`Failed`/`Warning`/`Skipped` rather than
`Success`/`Failure`/`Error`/`Ignored` -- puts durations on a `duration`
attribute rather than `time`, carries a real duration on the root, counts
skipped tests INSIDE `total`, and adds a `Warning` result with no NUnit 2
equivalent. DUnitX's own `NUnit3SuiteResult` treats a warning as not-passed, so
it must not be allowed to count as a pass. The owning class is on the
`<test-case>` as `classname`, which is more reliable than walking up the tree.

**JUnit** inverts two as well: its root `tests` attribute INCLUDES the ignored
tests (it writes `RunResults.TestCount` directly, where the NUnit 2 logger
subtracts `IgnoredCount`), and its root `time` IS a real duration. Its
`<testsuite name>` is the NAMESPACE (`FullName` minus the fixture name) while
the class is on `testcase/@classname`, so grouping by suite name collapses every
fixture into one row. And `<failure>` repeats its message in the CDATA whereas
`<error>` puts the message on the attribute and the STACK TRACE in the CDATA;
`<skipped/>` is empty, so JUnit carries no ignore reason at all.

**How to apply:** `C:\code\delphi-test` already encodes all of this, with
fixtures in `tests/pwsh/fixtures/` that reproduce each quirk (BOM, comma
decimals, a header that outruns its nodes, an empty suite, the JUnit variant,
and a foreign `<test-run>` root). Copy the parser rather than rewriting it, and
keep the fixtures as the contract.

Two more traps in the same family, both measured:

- **XXE under Windows PowerShell 5.1.** A bare `$doc.Load($path)` on a results
  file carrying `<!ENTITY leak SYSTEM "file:///...">` referenced from ELEMENT
  TEXT loaded the document and put the referenced file's CONTENTS in the parsed
  value under `powershell.exe` -- .NET Framework supplies a resolver by default.
  PowerShell 7 resolved it to empty. Load through an `XmlReaderSettings` with
  `DtdProcessing = Prohibit` and `XmlResolver = $null`; `Prohibit` is the part
  that actually throws. An entity in an ATTRIBUTE value is illegal XML and is
  rejected either way, so testing that shape proves nothing.
- **`-WhatIf` plus a JSON output mode.** `ShouldProcess` writes its "What if:"
  line through the HOST, which in a redirected child process is the same handle
  as stdout, so the emitted JSON arrives with a prose line stapled to the front.
  Read `$WhatIfPreference` directly when a machine-readable mode is active.

## A bundled tool cannot take a `[string[]]` of DUnitX-style arguments

_Type: project. Recorded 2026-12-27, measured while merging the `delphi-test`
draft. This repo already solved it once and the fix is easy to re-break._

`Invoke-BundledTool.ps1:15` launches every bundled tool with `pwsh -File`. Under
`-File`, PowerShell reads an argument that starts with `-` as a PARAMETER NAME,
so an array parameter whose elements are tool flags cannot be passed at all.
MEASURED against a `[string[]]$Arguments` parameter:

    -Arguments '-b','-cm:Quiet'   ->  "Missing an argument for parameter 'Arguments'"
    -Arguments '-b' '-cm:Quiet'   ->  "parameter name 'b' is ambiguous...
                                       Possible matches include: -Badge -BadgeLabel"

Both are binding failures, and a binding failure **exits 0** -- see
[[a-child-ps1-whose-parameters-fail-to-bind-exits-0-so-the-parent-sees-success]].
So the pipeline reads success, no tests ran, and nothing says so.

**Why:** it is invisible in unit tests. A `[string[]]` parameter behaves
perfectly when the script is dot-sourced or called with `&`; only the `-File`
boundary breaks it, and that is exactly the boundary this module uses. A whole
suite can be green while the documented invocation in the README does not work.

**How to apply:** `Invoke-DelphiCoverage.ps1:77` already carries the answer and
the reasoning -- *"Pass test arguments via environment variable to avoid
PowerShell -File mode interpreting values like '-b' as parameter names"* -- for
literally the same `-b`. Give the tool a single raw command-line `[string]`
parameter plus an env-var fallback (`DELPHI_TEST_ARGS`, matching
`DELPHI_COVERAGE_ARGS`), and have the caller join. A `"-Arguments:-b -cm:Quiet"`
colon-joined token also binds correctly if a human needs to type it. Test it
THROUGH `pwsh -File`, with a value that starts with `-`; an in-process test
cannot fail.

Related, and worth stating precisely because the obvious version of it is wrong:
a DUnitX project built WITHOUT the `CI` define calls
`System.Write('Done.. press <Enter> key to quit.'); System.Readln;` under
`--exitbehavior:Pause`. MEASURED: this does NOT hang the current `Run` action --
`Invoke-TestRunner` uses `Start-Process -NoNewWindow`, the child inherits the
parent's stdin, and under a non-interactive `pwsh` that stdin returns EOF at
once, so a stub doing `set /p` completed in 0.0s. The hazard appears as soon as
a parent REDIRECTS stdin and then leaves the pipe open with no writer: the child
blocks on a read that will never complete. So any tool that sets
`RedirectStandardInput = $true` must also call `StandardInput.Close()` -- which
is what `delphi-test` does, and removing just the `Close()` reproduces the hang
on demand. Redirect-and-close is still the better choice than inheriting,
because it does not depend on what the parent's stdin happens to be.

---

## A DUnitX exe built without the CI define exits 0 having written nothing

**What:** `examples/ConsoleProjectGroup/Tests/ConsoleProject.Tests.dpr` -- and
every project from that template, including `radNullableTypes` -- opens with:

```pascal
{$IFDEF CI}
  {$UNDEF TESTINSIGHT}
{$ENDIF}
```

Without `CI`, `TESTINSIGHT` stays defined, `main` is just
`TestInsight.DUnitX.RunRegisteredTests`, and the NUnit XML logger is not even
compiled in. MEASURED against the exe the IDE leaves in
`test\Win32\Debug\`: it exits **0**, prints nothing, and writes no results
file -- regardless of `-xml:`, quoted or not, absolute or relative.

**Why:** that is byte-identical to "the test step is broken". Chasing it as an
argument-quoting problem in the module burned real time. It is also precisely
the failure the `Test` action exists to catch, and it does: the step reports
`Results file not found: ... (test executable exit code 0)` and fails, where
`Run` would have reported a green step for a suite that never ran.

**How to apply:** before blaming the module, check the exe. Any integration
test against a DUnitX suite must BUILD it with the define first --
`Invoke-DelphiBuild -ProjectFile ... -Defines CI` -- and assert that build
succeeded in its own named test, or a toolchain problem is indistinguishable
from an argument-passing defect. `Invoke-DelphiCi.Tests.ps1`'s
`Invoke-DelphiTest -- integration` block does both. Note `delphi-test` DELETES
the previous results file before running, so a stale `dunitx-results.xml` from
an older CI build does not survive a run of the TestInsight exe.

## Should -Invoke -ParameterFilter runs after the call, not during it

**What:** a filter that reads mutable state outside the arguments -- an
environment variable, a temp file -- is evaluated when `Should -Invoke`
executes, by which point the command under test has finished. For
`Invoke-DelphiTest`, whose `finally` block clears `DELPHI_TEST_ARGS`, a filter
of `$env:DELPHI_TEST_ARGS -eq '--hidebanner'` asserts on the CLEANUP and reports
"called 0 times".

**Why:** the failure message names the wrong thing entirely, so the obvious
reading is that the mock was not hit. `Invoke-DelphiCallGraph.Tests.ps1` gets
away with the same pattern only because that command never clears its variable.

**How to apply:** capture into a `$script:` variable INSIDE the mock body and
assert on that afterwards, seeded with a sentinel (`'<never called>'`) so a mock
that never ran is distinguishable from one that saw an empty value. See
[[a-mocks-script-block-cannot-see-a-test-helpers-parameters]] for the related
scoping rule.

## The CLI override layer is the TOP layer, and it replaces arrays

_Type: project. Recorded 2026-12-30 (during #31)._

`Resolve-DelphiCiConfig` resolves each job as:

    built-in defaults > JSON defaults > action-level > job-level > **CLI**

The CLI layer is NOT merged where it is built. The `$<action>CliLayer` hashtables
are collected into `$cliLayers`, keyed by action type, and applied twice in the
per-entry loop: once onto `$actionDefaults` (so the no-jobs dispatch path and the
`Assert-*Config` call see it) and again onto each `$resolved` job, because the job
layer merges over `$actionDefaults` and would otherwise win.

Both applications pass `-ReplaceArrays`. That switch exists for exactly this
caller: without it a scalar `-Platform Win32` lands on a matrix job holding
`@('Win32','Win64')` and `Merge-ActionConfig` APPENDS to it, giving
`@('Win32','Win64','Win32')`. Append is right between config layers and wrong for
a command line.

**Why:** it was the other way round until 0.4.38 -- the CLI layer was folded into
`$effectiveDefaults`, i.e. the bottom-but-one layer -- so `-FormatCheck $true`
against a config carrying `"check": false` was a silent no-op, as was every other
prefixed parameter on every action. Two things make the old shape easy to
reintroduce: the CLI layers are built ~250 lines above where they are now
consumed, and the `key!` suffix on CLI array overrides LOOKS like it already
guarantees replacement. It does not; it only replaces within the layer it is
merged into, and the next layer up appends to the array it produced.

**How to apply:** when adding a CLI parameter, add it to its action's
`$<action>CliLayer` and nothing else -- the two applications are generic. Do not
re-merge a CLI layer into `$effectiveDefaults`. Three traps measured during #31:

1. **`ConvertTo-ActionLayer` drops a key named `action`**, because that is the
   pipeline entry's own discriminator. So Codesign's `action` field (Sign/Verify)
   is unrepresentable at the ACTION level and can only be set per job. A test
   asserting `-CodesignAction` beats an action-level value cannot be written; the
   #31 suite uses `signToolPath` instead. For the same reason `-CodesignEngine`
   is untestable as an override -- `AzureTrustedSigning` is the only value
   `Assert-CodesignConfig` accepts, so there is no second VALID value to lose to.
2. **A script-scope variable set at discovery is `$null` inside an `It`.** The
   `-ForEach` case table for the per-action tests lives at file scope and is
   consumed at discovery, but a test that wants to assert something ABOUT the
   table (an anti-vacuity count, a coverage check) cannot read it back -- it
   fails with "You cannot call a method on a null-valued expression", which reads
   like a data bug rather than a phase bug. Thread what the assertion needs
   through `-ForEach` on that `It` as well. `Schema.Tests.ps1` threads everything
   the same way, which is why it never hits this. See
   [[a-mocks-script-block-cannot-see-a-test-helpers-parameters]].
3. **`Get-DelphiCiConfig` drifts behind `Invoke-DelphiCi`.** It carries a
   duplicate of the same ~95-line `$PSBoundParameters` collection, and #29 added
   the Test action to `Invoke-DelphiCi` and `tools/delphi-ci.ps1` but not to it --
   so the command that exists to SHOW a resolved pipeline silently ignored every
   `-Test*` parameter for a release. Nothing cross-checks the two parameter
   blocks; the gap only surfaced because a #31 test needed `-TestTimeoutSeconds`.
   When adding a CLI parameter, edit all three surfaces and consider whether a
   test should assert the sets match.

## delphi-inspect's -Locate takes neither -Platform nor -BuildSystem, and puts rootDir one level up

**What:** `-Locate` is its own parameter set in `delphi-inspect.ps1`. `-Platform` and
`-BuildSystem` are declared only for `ListInstalled` and `DetectLatest`, so
`-Locate -Name <v> -Platform Win64 -BuildSystem MSBuild` exits 1 with "Parameter set
cannot be resolved". Each command also returns its rootDir in a DIFFERENT place:

| Command          | Where the rootDir is          |
|------------------|-------------------------------|
| `-Locate`        | `result.rootDir`              |
| `-DetectLatest`  | `result.installation.rootDir` |
| `-ListInstalled` | `result.installations[]` (one entry per dataset version) |

`-Locate` performs no readiness assessment either -- it returns the registry
RootDir whether or not the platform is usable there.

> **Correction, 2026-12-30 (during #30).** This entry originally said
> `detectLatest` and `listInstalled` shared `result.installation.rootDir`. They do
> not: `listInstalled` returns a plural `installations` ARRAY. The table above is
> measured against all three commands at inspect v1.5.0.

**Why:** the module built exactly that rejected argument list for a pinned
`-Toolchain`, in two copies (`Invoke-DelphiBuild.ps1` and `Invoke-TestBuild.ps1`),
and read the detectLatest-shaped property for every command -- so the documented
"Pin the Delphi version" feature had never worked (#30). `Invoke-BuildPipeline`
surfaced it as `delphi-inspect.ps1 exited with code 1`, which does not point at the
cause, and the StrictMode throw from the absent `installation` property would have
been reported as "Failed to parse delphi-inspect.ps1 output as JSON" for JSON that
parsed fine.

**How to apply:** fixed in 0.4.36. Toolchain resolution now lives ENTIRELY in
`Invoke-BuildPipeline`, which takes `-Toolchain`/`-Platform` rather than a
pre-built `-InspectArgs` list, so the command, its arguments and the property its
result is read from are chosen together in one place. A pinned version resolves
through `Resolve-PinnedToolchain`: `-Resolve` canonicalises the alias, then
`-ListInstalled -Readiness all` gates on readiness for the requested
platform/build system. Do not reintroduce a caller-assembled inspect argument
list -- that shape is what allowed two copies of one wrong command line.
`Invoke-DelphiBuild.Tests.ps1` asserts `Invoke-BuildPipeline` has no `InspectArgs`
parameter for that reason. A 628-test green suite said nothing about the original
defect, because nothing covered the pinned path.
