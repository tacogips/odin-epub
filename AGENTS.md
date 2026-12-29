# Odin development

Use the odin-coding skill for package changes, raven-quint for state machines
and raven-lean for verified algorithms. Work from a reviewed invariant or theorem
and implement the smallest change that satisfies it. Verify in the stages below.
Keep generated traces and binaries under .raven. Check in a minimized failing
trace under tests when it becomes a regression test.

Checks compile without `-o:speed`. Only the release check, `ODIN_CHECK_RELEASE=1 mise run test`, adds it.
Take modes from scripts/check_modes.py, never from a private list.

Use the homebrew-release skill for Odin CLI archives, GitHub Releases for
Homebrew, tap formula updates and installation checks.

For Odin package boundaries and dependency checks, use the
[odin-package-design skill](.agents/skills/odin-package-design/SKILL.md).
Run `mise run verify:packages` after changing imports. Update its checks
when replacing the sample packages with your own.

## When to verify

Check the idea early and the whole project once. Do not run the complete
`mise run test` after every change.

1. **Design.** For a new or changed state machine, write the Quint model and its
   invariant, simulate it, then model check it. For a verified algorithm, write
   the Lean theorem to be proved. Do this before writing the Odin code: a wrong
   model costs minutes here and a rewrite later.
2. **While coding.** Run `odin check` on the changed package, its own tests, and
   the safety or package checks of this file that apply.
3. **When a part is finished.** Run only the models and proofs of that part, and
   replay its traces against the real Odin code.
4. **Final version, before a merge or release.** Run the complete `mise run test`
   once. Repeat it if anything it checks changes afterwards; a change to prose
   alone needs no repeat.

An intermediate review runs the checks of the change, not the complete test. Name
the checks left for stage 4 in the report. If a change reaches shared code, also
run the tests of the packages that import it.

Use models and proofs where they pay off: several states, concurrency, recovery
after a crash, and calculations that must be exact. Plain commands, formatting
and configuration need ordinary tests only.

## Temporary files

Run `mise run build:raven` from the checkout root to bootstrap the pinned
CLI. The task uses a temporary compiler output, checks Raven placement, and
installs the CLI under the prepared `.raven`. Before changing HOME or writing
verification output, check the placement with the native CLI:

```sh
expected=$(.raven/raven builds path) || exit $?
if [ -L "$expected" ]; then echo "Invalid configured Raven destination" >&2; exit 1; fi
if [ -e .raven ] || [ -L .raven ]; then
  active=$(.raven/raven home) || exit $?
  if [ ! -L .raven ] || [ ! -d .raven ] || [ "$active" != "$expected" ]; then
    echo "Invalid Raven placement" >&2; exit 1
  fi
fi
.raven/raven builds prepare || exit $?
output=$(.raven/raven home) || exit $?
if [ -L "$expected" ] || [ ! -L .raven ] || [ ! -d .raven ] || [ "$output" != "$expected" ]; then
  echo "Invalid Raven placement" >&2; exit 1
fi
test "$(.raven/raven builds path)" = "$expected" || exit 1
root=$(python3 -B scripts/odin_paths.py) || exit $?
```

To keep the configured spelling of the Odin output root (symlink aliases and
spaces, never the physical target), capture it the same way, after the Raven
checks and before changing HOME. `--logical` accepts no other flag and fails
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

After bootstrap, use `raven builds prepare` and `raven home` from the
checkout root. Check `raven builds path` for the configured destination.
Apply the same checks before and after preparation with these commands. Stop on placement errors. Never replace an existing directory or link
during normal setup. Use the captured paths after switching HOME.
For disposable foreground test binaries use `raven builds run` and the
child's `RAVEN_RUN_DIR`. Keep durable evidence outside that directory.
