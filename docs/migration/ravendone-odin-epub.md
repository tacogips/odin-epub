# Raven commands alone, and no `.raven` link

Status: implemented. Independent full-suite verification is pending. Base commit `d4f7900`, which pins Raven `a3db4be`. Measurements below: 2026-12-30, macOS, on a busy machine.

This project has two Quint models, two Lean files, no generated bindings, no `quint-odin` import and no copy of Raven's sources, tests or setup script.
The change is therefore small: one build recipe, one new task, one helper module, the paths in six checks, and documents.

## 1. Verified gap

| # | Today | Where |
| --- | --- | --- |
| G1 | **Every gate fails at the base commit.** `build:raven` starts `vendor/raven/cli/build_paths.py`, which Raven deleted. All seven gates depend on it. Seen: `can't open file .../build_paths.py`, exit 2 | `mise.toml:33,36,39,40` |
| G2 | `check_policy.py` starts the deleted `vendor/raven/lean-odin/audit_axioms.py` | `tests/epub/check_policy.py:120-131`, `tests/epub/policy.md:46-55` |
| G3 | The old `deps.py` looks for `cli/build_paths.py`. The submodule no longer has it, so it stops with "Raven submodule is not initialized" | `.agents/skills/odin-package-design/scripts/deps.py:42-109` |
| G4 | The binary, the scratch root and durable logs are reached through the `.raven` link | `mise.toml` (18 lines), `check_core.py:54,283`, `check_cover.py:121,226`, `check_demand.py:89,130`, `check_lenient.py:162,165`, `check_policy.py:95,96,158`, `check_zip.py:77`, `test_mise_tasks.py:26` |
| G5 | Six checks each read `RAVEN_RUN_DIR` on their own | the `RAVEN_RUN_DIR` lines of the same files |
| G6 | Nothing runs `raven verify`. `cover.qnt` is finite and was only simulated | no `raven.json`, no `verify:formal` |
| G7 | Java is installed although no check starts it | `mise.toml:4` |
| G8 | `AGENTS.md:6,20-41`, README "Verification" and the skills name the old helper, the link, or tasks that this project does not have | |

The Odin packages and the models themselves have no gap.

## 2. User journey

```sh
git clone https://github.com/tacogips/odin-epub.git && cd odin-epub
git submodule update --init vendor/raven
mise trust && mise install
mise run build:raven               # bin/raven
bin/raven veil install --check     # must say "ready"; else once per machine: bin/raven veil install
mise run verify:formal             # proofs and models
mise run --jobs 1 test             # everything
```

No `.raven` or `_apalache-out` appears in the checkout. `bin/raven home` prints where the output is.
An older checkout keeps working with its link, because `raven home` follows it. `bin/raven builds unlink`, once, removes the link and keeps the output.

## 3. Invariants

- **I1** Nothing that was checked is lost: all 36 theorem names and their axioms, the definition audit, 2526 vectors, 18 directed runs with their lengths and final states, both seeds with 100 traces each, all witnesses, every native test, 4 cover, 3 stale and 4 lenient mutants, and the seeded dependency control.
- **I2** No tracked file reads or writes below `.raven/`. Exceptions in section 6.
- **I3** One module, `scripts/raven_output.py`, knows where the binary, the run directory and the durable directory are.
- **I4** Each check keeps its private `raven builds run` directory. The only durable output, the lenient logs, keeps its random name. `raven verify` and `deps.py` make private directories themselves.
- **I5** No Java, no optimized build, no machine path in a tracked file.
- **I6** A running check never sees a half written `bin/raven`: it is built under a random name and renamed.

## 4. Decisions

**Engines.** `raven.json` says only what discovery cannot know:

```json
{
  "version": 1,
  "models": {
    "cover.qnt": {"verify": ["safe"]}
  }
}
```

| Model | Old check and verdict | New check and verdict |
| --- | --- | --- |
| `cover.qnt` | typecheck; 10 runs pass; `safe` simulated with 100 samples of 30 steps for seeds 12345 and 67890: no violation, about 2 s each | all of that, plus 1000 samples of 60 steps, plus Veil: **`holds safe`, 323 states**, every reachable state. 99 s the first time on the busy machine, 8 to 12 s with the cached checker |
| `demand.qnt` | typecheck; 8 runs pass; `safe` simulated with 100 samples of 40 steps for both seeds: no violation, about 2 s each | all of that, plus 1000 samples of 60 steps. **No exhaustive verdict** |
| `EpubPolicy.lean` | proof, axiom audit, definition audit | the same, by `raven verify` and `raven lean olean` |
| `Vectors.lean` | compiled and run | the same, plus the definition audit |

- 323 is confirmed independently: a breadth-first search in Python, written from the rules of the model, finds 323 distinct `(s, prev, inp, status)` and depth 6.
- `demand.qnt` with Veil reached the limit of three minutes without a verdict. That time included the build of the checker, so it does not show how far a search gets. A separate Python count does: 858,373 reader states at depth 12, each level about 2.2 to 2.7 times the last, and Veil also multiplies by `prev` and `inp`. By the rule of step 3 the search is not repeated, the old check stays, and it is listed as **without a verdict**.
  There is no harness with a step limit: it would be a new check of another statement, not a replacement (section 11).
- TLC and Apalache were never used here. Remaining Java: none. The `java` entry of `[tools]` goes.

**Tasks.** None is removed. No task was only formal: `verify:epub-policy`, `verify:epub-demand` and `verify:epub-cover` also compare, replay and mutate native code. What goes is the repeated work inside them:

| Removed step | Covered by this line of `raven verify --list` |
| --- | --- |
| `raven quint check cover.qnt` in `check_cover.py` | `model        cover.qnt (simulate 1000x60, 10 runs)` |
| `raven quint check demand.qnt` in `check_demand.py` | `model        demand.qnt (simulate 1000x60, 8 runs)` |
| `lean EpubPolicy.lean` and its axiom audit in `check_policy.py` | `proof        tests/epub/proofs/EpubPolicy.lean` |

That is two Quint runs and one Lean compilation with one audit saved in each complete run. Say this in the notes together with what `verify:formal` adds; the total is not smaller.

**What stays in the drivers.** `quint test` and `quint run --out-itf` still write the traces that the native replay reads. They are the input of the replay, not a repeated verdict. `raven verify` deletes its traces and only replays them through programs that import `quint-odin`; these runners read a text format.
`raven quint test` runs one invariant with one runner and no named runs. This goes into the notes as a missing feature of Raven, not as a defect. The definition audit of `EpubPolicy.lean` stays in `check_policy.py`, since `raven verify` audits that file for axioms only.

**`.gitignore`.** `.raven` and `_apalache-out` go, `/bin/` comes. A checkout that still has the link then shows it as untracked until `builds unlink`. That is the wanted reminder.

## 5. Interfaces

No Odin API changes. No Odin file changes. Ownership, threads and allocation: not applicable.

`scripts/raven_output.py`, standard library only, no command line:

```python
ROOT: Path                      # the checkout
RAVEN: Path                     # ROOT / "bin/raven"

def run_dir(argv) -> Path
    # argv[1] if given, else RAVEN_RUN_DIR, else
    # SystemExit("run through `bin/raven builds run --` or pass a directory")

def output_dir() -> Path
    # RAVEN_OUTPUT_DIR if set, else the output of `bin/raven home --create` run in ROOT.
    # Strip exactly one final newline: the path may hold spaces. Resolved, must be a directory.
    # A missing binary: SystemExit("bin/raven is missing; run `mise run build:raven`")
    # A failing raven: its stderr passes through, SystemExit names the exit code.
```

`run_dir` returns the path as given. `check_zip.py` and `check_policy.py` keep their own `resolve(strict=True)`.

| Failure | Result |
| --- | --- |
| submodule not initialized | `build:raven` prints the `git submodule` command, exit 1, changes nothing |
| compiler error | the old `bin/raven` stays, the temporary directory is removed |
| Veil not installed | the Veil check is blocked and its log names `raven veil install`; the task fails. No engine is replaced silently |
| `.raven` points elsewhere | Raven refuses and names both places; the check fails before it compiles |
| a stale `raven` elsewhere on PATH | never used: tasks and helpers name `bin/raven` (section 7, step 5) |

## 6. Which files change, by rule

Run this first; the lists above are from the base commit:

```sh
git grep -n -E '\.raven([^-_a-z]|$)|build_paths|audit_axioms|RAVEN_RUN_DIR|raven-(quint|lean|ir) |mise run (build:cli|prove|model|replay|run|build)([^-a-z:_]|$)|c696bee|java' -- ':!vendor'
```

The first version of this search ended the task names with `\b`. `git grep -E` on macOS does not match that, so it silently missed every `mise run` line.

- **R1** `.raven/raven` in a command becomes `bin/raven`.
- **R2** Any other use of `.raven` as a place becomes `raven_output.output_dir()`; reading `RAVEN_RUN_DIR` becomes `raven_output.run_dir(...)`.
- **R3** Files that Raven publishes are renewed, not edited: both `raven-builds/SKILL.md` from `bin/raven skill prompt`, and `deps.py` byte for byte from `vendor/raven/.agents/skills/odin-package-design/scripts/deps.py` (pattern P12; it keeps the options `--attribute`, `--collection` and `--forbid-tests-under`).
- **R4** In the other skills `raven-X ...` becomes `bin/raven X ...`, and a task that does not exist here becomes the command that does the work. An example that lives in Raven is named by its path below `vendor/raven`, for reading only: no skill tells the reader to generate into or edit `vendor/`.

After the change `.raven` may remain only in: the files of R3 (Raven's own text, and its fallback for linked projects, which is not reached while `bin/raven` exists), the one line about `builds unlink` in README and in AGENTS.md, this document, the older notes in `docs/migration`, and the test of section 8 that searches for it.

Does not apply: P1 to P4 outside G1 and G3 (no other use); P6 to P9 (no codegen, no shrink, no build inputs list); P10 and P11 (`git ls-files | grep -E 'raven-setup|build_paths|negative|stage3'` finds nothing); `raven init` (nothing imports `quint-odin`); extraction; bindings; checked-in traces.

## 7. Implementation instructions

Work in this order. Run the type check of the workflow after each step.

1. **Ready?** `bin/raven veil install --check` can only run after step 2; if it does not say `ready`, stop and report. Never install, clean or move Veil.
2. **`mise.toml`.** Delete the `java` line. Replace `build:raven` and add `verify:formal` with exactly this text:

   ```toml
   [tasks."build:raven"]
   description = "Build bin/raven from the pinned submodule"
   run = '''
   set -eu
   if [ ! -f vendor/raven/cli/main.odin ]; then
     echo "vendor/raven is empty; run: git submodule update --init vendor/raven" >&2
     exit 1
   fi
   mkdir -p bin
   stage=$(mktemp -d bin/build.XXXXXX)
   trap 'rm -rf "$stage"' EXIT
   odin build vendor/raven/cli -o:none -out:"$stage/raven"
   mv -f "$stage/raven" bin/raven
   '''

   [tasks."verify:formal"]
   description = "Check the Lean proofs and Quint models that raven verify finds"
   depends = ["build:raven"]
   run = "bin/raven verify --jobs 2"
   ```

   Apply R1 to the seven gates. Add `"verify:formal"` at the end of `depends` of `test`. Keep every task name.
3. **`raven.json`** as in section 4. **`.gitignore`**: replace the lines `.raven` and `_apalache-out` by `/bin/`.
4. **`scripts/raven_output.py`** as in section 5.
5. **Checks**, by R1 and R2:
   - All six: `run_dir` from the helper; delete the private copies. Correct the docstrings.
   - `check_cover.py`, `check_demand.py`: delete the `quint check` call. Keep everything else, also the log names.
   - `check_lenient.py`: `mkdtemp(prefix="epub-lenient-", dir=raven_output.output_dir())`. The logs stay durable.
   - `check_policy.py`: the guard accepts only a directory below `output_dir()`. Replace the compile and audit steps (`lean PROOF`, `axioms`, `lean -o`, `defs`) by one `invoke(log, raven_output.RAVEN, "lean", "olean", PROOF, both=True)` that must print `definition audit ok`.
     The present `env` (`LEAN_PATH`, `RAVEN_LEAN_SRC`, `RAVEN_LEAN_OLEAN`, `RAVEN_TOOL_LEAN`) stays. This compiles with warnings as errors and writes `EpubPolicy.olean` into `work`: tried, exit 0, 234 declarations. Keep the inventory test, the `#print axioms` report for all 36 names, both comparisons and the native tests.
   - `check_core.py`, `isolated_audit`: the staged tree is no project of its own. Without a setting, `deps.py` would take any `raven` on PATH and leave a new output directory for each run. Give that one call `PATH` with `ROOT/bin` in front and `RAVEN_BUILD_ROOT` set to the absolute `raven-home` directory in the staged base. Replace the comment about the link.
     Tried on a staged package: exit 0, output only below that directory. The `deps` calls on the real tree need no change.
6. **`test_mise_tasks.py`**: section 8, A2 to A4.
7. **R3**: `bin/raven skill prompt` into both `raven-builds/SKILL.md`; copy `deps.py`. Compare with `cmp`.
8. **Skills by R4.** `odin-package-design/SKILL.md`: replace only the paragraph about placement and "builds an object under .raven" by the current text of Raven's copy; keep the section on platform selection and the paragraph on `*_test.odin`, which Raven's copy lacks. `raven-quint`: `raven quint verify` for what must hold, `refute` for what must be possible, exit 3 is no verdict, `mise run verify:formal`.
   `raven-ir`: take the changed paragraphs of Raven's copy (Veil instead of Apalache). `raven-lean`: `bin/raven lean prove tests/epub/proofs/EpubPolicy.lean`. `homebrew-release`: name the directory printed by `bin/raven home` instead of `.raven/app`. `odin-coding`: drop the starter packages `src` and `replay`, name `odin check .` and `mise run test`.
9. **`AGENTS.md`.** Line 6: "Keep generated traces and binaries in the directory that `bin/raven home` prints." Replace the block under "Temporary files" by the text below. Keep the two paragraphs on `odin_paths.py --logical`, but say "before changing HOME" instead of "after the Raven checks".

   ````markdown
   Raven writes to one directory per checkout, outside the repository. Capture the paths before changing HOME:

   ```sh
   output=$(bin/raven home --create) || exit $?
   root=$(python3 -B scripts/odin_paths.py) || exit $?
   ```

   Quote them: they can hold spaces. Python checks take them from `scripts/raven_output.py`.
   Use `bin/raven builds run -- PROGRAM` and its `RAVEN_RUN_DIR` for disposable files, `RAVEN_OUTPUT_DIR` for logs that stay.
   A checkout from before this layout: run `bin/raven builds unlink` once to remove the `.raven` link and keep its output.

   ## Fewer Lean and Quint runs

   - While coding: `odin check` and the tests of the changed package.
   - Part finished: only its models and proofs, for example `bin/raven verify cover.qnt`.
   - Review: read the logs; repeat only what is missing, failed or outdated.
   - Same inputs, options and Raven commit already passed: reuse the result.
   - Complete test suite: once, before the merge.
   - At most two heavy searches at once, three minutes each. A search without a verdict is listed, never reported as passed.
   ````

   Remove the text after it that asks for `raven builds prepare`.
10. **README "Verification"**: the journey of section 2, `bin/raven`, eight gates, no commit hash of Raven, a row for `verify:formal` ("proofs with their axiom audit, 18 runs, 1000 simulated histories per model and every reachable state of `cover.qnt`; `demand.qnt` is simulated only"), the `unlink` line. In the rows for demand, cover and policy move the proof and typecheck wording to the new row where section 4 moves the step.
    `policy.md`: replace the section "Proof audit in a consumer checkout" by three sentences on `raven verify` and `raven lean olean`, and drop "pending the verifier". `demand.md`: say that its safety check is a simulation and why (section 4).
11. **Notes.** Copy the tables of section 4 with the durations of your own runs, the remaining Java (none), the check without a verdict, the runs saved, the missing Raven feature, and section 10.
12. **Run** the checks of section 8. Tasks that do not depend on each other may run at the same time, at most two builds or searches. Report every exit code and log path, and everything that did not run.

## 8. Acceptance tests

Expected values come from this table, not from the output under test.

| | Test | Expected |
| --- | --- | --- |
| A1 | Fresh clone with only the submodule: `build:raven`, then `verify:formal` | exit 0; `5 parts, 0 skipped, 0 unresolved`, 5 passed; the check log ends in `holds safe: veil, 323 states`; `git status --short` is empty; no `.raven`, no `_apalache-out`; `bin` holds only `raven` |
| A2 | `test_mise_tasks.py`: tasks | the seven gates run through `bin/raven builds run --`; `verify:formal` runs exactly `bin/raven verify --jobs 2` and depends on `build:raven`; `test` depends on exactly the eight; `java` is not in `[tools]` |
| A3 | the same file: `raven.json` | equals the object of section 4, so that no `skip`, no `engine` and no dropped `verify` can enter unnoticed |
| A4 | the same file: a search of the tracked files for the link followed by a slash | hits only in the allowed files of section 6. Build the search text from two parts, so that the test does not find itself |
| A5 | `mise run test` | all eight pass with the counts of I1: 36 theorems, 2526 cases, 208 demand traces, 210 cover traces, 4 + 3 + 4 mutants rejected |
| A6 | a disposable clone after `bin/raven builds prepare` (it now has the link): `verify:epub-lenient` and `verify:packages` | pass; the logs are in the linked directory; `builds unlink` removes both links and the logs are still there |
| A7 | `check_zip.py` without `RAVEN_RUN_DIR` | exit 1 with the sentence of section 5 |
| A8 | the seeded dependency control of `verify:packages` | still rejects `forbidden src/banned/forbidden`; the parent of the Raven home has no new directory afterwards |
| A9 | `cmp` of the three files of R3 | equal |

Mutation controls, each in a disposable clone, never in the checkout. Record exit code and the quoted line.

| | Change | Must fail with |
| --- | --- | --- |
| M1 | `cover.qnt`: replace `mem.comp > z.input or mem.infl > z.output)` by `false)` | `bin/raven verify cover.qnt` exit 1, both `FAIL    model cover.qnt` and `FAIL    check cover.qnt`; the check log says `violated safe: veil`. Tried: 4 states |
| M2 | `cover.qnt`: `orderOf` starts with tier 3 and ends with tier 1 | `bin/raven quint refute cover.qnt safe` exit 0, `violated safe`. Tried: 1 state, seed 42 |
| M3 | `EpubPolicy.lean`: add `theorem bad : 1 = 2 := by sorry` before the final `end` | `verify:formal` exit 1 with `FAIL    proof tests/epub/proofs/EpubPolicy.lean`. Tried |
| M4 | `raven.json`: remove the `verify` list | A3 fails |

M1 and M3 show that the new task can fail for a model and for a proof. The eleven source mutants in the existing gates stay as they are.

## 9. Lean and Quint

No new model or theorem: nothing in this change has state or arithmetic of its own. The build recipe's single rename and the path lookup are covered by A1, A6 and A7.

## 10. Consumers

| Consumer | What it uses | What it must change with the new pin |
| --- | --- | --- |
| Bukko | the Odin package, `policy`, `demand.qnt` as a file, the file list for parity | nothing. It runs its own copies of the checks with its own Raven and its own `.raven`, and calls no script of this repository |
| Noko | the Odin package | its own constant with the pinned commit in `tests/anydoc/check.py`, as with each new pin. That check also requires a clean submodule: a submodule checkout that ever had its own `.raven` needs `raven builds unlink --project vendor/odin-epub`. None has one today |

Both build only `*.odin` files, and none changes. `raven verify` in a consumer does not enter this checkout.

## 11. Deliberately open

- Exhaustive verdict for `demand.qnt`. Ways out, for a later slice: a lower serial limit in a separate configuration, or a harness that counts steps. Both check less than the model says.
- Runners that import `quint-odin`, so that `raven verify` could replay the models itself and the drivers could stop calling Quint.
- `ODIN_CHECK_RELEASE=1`, Linux and Windows: not run here.
- **For the operator:** the gate as described rejects a change without a production `.odin` file. This slice needs none, and the brief forbids a change of behaviour. It must run as a maintenance slice. Do not touch an Odin file only to satisfy the gate.

## 12. Implementation verification

| Checks | Result |
| --- | --- |
| A1 | A fresh local clone with only the pinned submodule and the uncommitted patch built `bin/raven` and passed all five formal parts. Veil reported `holds safe: veil, 323 states`. The build and verification left Git status unchanged and created neither checkout link. The clean-status assertion with the patch committed remains open. |
| A2–A4, A7, A9 | Task wiring, manifest, tracked output paths and generated-file comparisons passed. The ZIP launcher without a run directory exited 1 with the expected usage message. |
| A5 | The full suite passed once outside the gate (`mise run --jobs 2 test`, eight tasks, exit 0). The independent gate is pending. `mise run --jobs 2 verify:formal` exited 0 with five passed, zero skipped and zero unresolved. Focused native checks matched 2526 vectors, audited 36 theorems, replayed 208 demand and 210 cover traces, and rejected all three stale-publication and four cover mutants. |
| A6, A8 | The lenient and package gates passed in a disposable linked checkout. Ten lenient tests passed and all four lenient mutants were rejected. The closure control rejected `forbidden src/banned/forbidden` without adding a directory beside the Raven home. Unlink removed both links and preserved the lenient logs. |
| M1–M4 | Both cover verifiers rejected the budget mutant. The refutation command found the priority mutant in one state with seed 42. The formal task rejected the proof containing `sorry` and the manifest test rejected the missing `verify` list. |

## Gekko gaps

None: no window, GPU, text or input code. Duplicated between Emaki, Bukko and this repository: `deps.py`, `scripts/check_modes.py`, `scripts/odin_paths.py` and the `raven-*` skills. Bukko also keeps its own versions of `tests/epub/check_*.py`.
