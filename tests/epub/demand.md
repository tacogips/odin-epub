# Chapter demand model

`mise run verify:formal` simulates safety in `demand.qnt` with 1000
histories of 60 steps and executes its eight directed scenarios. The exhaustive
Veil attempt reached the three-minute limit without a verdict. The reader
state count alone exceeds 858,000 at depth 12, before accounting for the
previous state and action inputs.

`mise run verify:epub-demand` generates all eight directed traces and 100
simulated traces of 40 steps for each of seeds 12345 and 67890 for native
replay. Raven removes the private run directory on success and reports its
path on failure.

The model uses a single book with five occurrences and a serial ceiling
of five. A page has one unit of distinct asset cost. Slots record zero for
absent, −1 for wanted, −2 for running, −3 for failed and the positive
attempt number for a published section. The model stores a five-element
observation of at most three occupied slots. Four external handle locations
make a fourth acquisition attempt observable. At most three may be pinned.

Each ITF row records `inp`, the previous observations in `prev`, the result
in `status` and the new observations in `s`. The search token for an input
can be the generation of that search request. A focus refresh preserves
the original token. The model treats a single outstanding physical job
as implicit. An inactive job remains pinned until consumed. In particular,
a stale completion may change physical job fields and the discard count
only. It cannot publish a label, move the cursor or charge an asset.

## Odin replay

The test runner generates a five-chapter Japanese EPUB in a private
directory and executes the public reader API from a separate package.
Each new trace opens a fresh book. The allocator refuses a worker
allocation for the fault operation. The runner compares the status, focus,
generations, attempts, per-occurrence slot states, job phase, active
authority, leases, pending target, delivered generation, publication set,
chapter reads and discards. A successful jump must carry the original
search token and current book and occurrence.

The separate file and memory test verifies the digest, an independent
owned snapshot, heading and emphasis ranges, the TOC fragment jump and
a leased section after close. It also checks rejection of copied job
and lease handles and foreign completion.

The model's unit asset charges have no counterpart in the text-only
fixture. Asset accounting, cancellation during conversion, malformed
HTML recovery and full import still need independent checks.

The final stale-publication control runs the first six observations of
`supersedeTest` on a fresh copy of the reader. It requires success before
and after the mutation. Forcing authority to true must fail specifically
at step 5 when the first completion reports Ready instead of Stale.
Compile errors, process crashes and unrelated failures cannot satisfy it.
