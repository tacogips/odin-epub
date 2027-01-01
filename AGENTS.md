# Odin development

Use the odin-coding skill for package changes, raven-quint for state machines
and raven-lean for verified algorithms. Work from a reviewed invariant or theorem,
implement the smallest change that satisfies it, then run `mise run test`.
Keep generated traces and binaries in the directory that `bin/raven home` prints. Check in a minimized failing
trace under tests when it becomes a regression test.

Checks compile without `-o:speed`. Only the release check, `ODIN_CHECK_RELEASE=1 mise run test`, adds it.
Take modes from scripts/check_modes.py, never from a private list.

Use the homebrew-release skill for Odin CLI archives, GitHub Releases for
Homebrew, tap formula updates and installation checks.

For Odin package boundaries and dependency checks, use the
[odin-package-design skill](.agents/skills/odin-package-design/SKILL.md).
Run `mise run verify:packages` after changing imports. Update its checks
when replacing the sample packages with your own.

## Time budget

A slow check is a defect of the check. On an otherwise idle machine the complete
test takes at most 30 minutes, at most 10 when nothing changed, and one task at
most 5. When a check exceeds this, measure what its time is spent on and remove
work before running more of it in parallel. State the cause in the report.

- After a failure repeat only the checks that failed or whose inputs changed. A
  script or agent workflow that retries follows the same rule.
- Every model and proof runs through one `raven verify`, never one after another
  in a list of commands, and never again in a second task.
- Compile a package once for each set of compile-time flags and select its tests
  at run time.
- Injected faults prove that a check can fail. Run them when that check changed,
  on request, and before a release, not in the complete test.
- Count whole test runs, builds and agents of all checkouts together when choosing
  how many run at once. A large Odin build uses every core and several gigabytes.
- One whole test of a repository at a time on a machine. An agent never starts one
  to prove its own change, and it leaves no process behind.
- Before the whole test look for fault controls whose text the change removed. This
  takes seconds, and the whole test would find them an hour later.
- Take the number and names of tests from the source. Never write a fixed count
  that every new test has to change.
- Run the complete test of a joined branch before the next branch is joined.
- A whole test reports failures while it runs. Do not call a running test clean
  because its log shows none yet.
- The commit message of a repair has lines `Problem:`, `Cause:`, `Fix:` and
  `Checked:`, with numbers before and after and with what was not checked.

## Temporary files

Raven writes to one directory per checkout, outside the repository. Capture the paths before changing HOME:

```sh
output=$(bin/raven home --create) || exit $?
root=$(python3 -B scripts/odin_paths.py) || exit $?
```

Quote them because they can hold spaces. Python checks take Raven paths from `scripts/raven_output.py`.
Use `bin/raven builds run -- PROGRAM` and its `RAVEN_RUN_DIR` for disposable files, and `RAVEN_OUTPUT_DIR` for durable logs.
For older checkouts, run `bin/raven builds unlink` once to remove the `.raven` link and keep its output.

To keep the configured spelling of the Odin output root (symlink aliases and
spaces, never the physical target), capture it the same way before changing HOME. `--logical` accepts no other flag and fails
instead of printing a physical fallback:

```sh
logical=$(python3 -B scripts/odin_paths.py --logical) || exit $?
```

Hand it to the foreground subprocess started by the existing background runner
as one quoted argument, and propagate its status:

```sh
HOME="$private_home" some-command "$logical" || exit $?
```

It names the same directory as the default output, so no separate output tree
exists. Do not start extra runners, terminals or watchers for it.

## Fewer Lean and Quint runs

- While coding, use `odin check` and the tests of the changed package.
- When a part is finished, run only its models and proofs, for example `bin/raven verify cover.qnt`.
- In review, read the logs and repeat only checks that are missing, failed or outdated.
- Reuse passing results for the same inputs, options and Raven commit.
- Run the complete test suite once before merging.
- Run at most two heavy searches at a time, with a three-minute limit each. List searches that produced no verdict.
