---
name: rust-vmm-fv
description: How the Rust virtual machine monitor code of NORA-dev is verified and reviewed, today crosvm's acrn backend (third_party/crosvm hypervisor/src/acrn, hypervisor/src/acrn_core, devices/src/irqchip/acrn.rs, fuzz/fuzz_targets/acrn_*). Use when a change touches that code or the HSM ioreq protocol it speaks; when writing or reviewing a Kani proof, fuzz target, Loom test or TLA+ model (written by an AI or not); when adding verification to a new component; and when writing guest-facing Rust logic, which follows the four-author workflow in section 0.
---

# Verifying the Rust VMM code

Today one component is verified this way: crosvm's acrn backend, which runs
a user VM (UOS) on Nebula through the SOS kernel's HSM (`/dev/acrn_hsm`).
Its guest-facing decisions live in the pure, host-buildable module
`hypervisor::acrn_core`, checked by unit tests, Kani proofs and cargo-fuzz
targets; the backend's HSM calls are checked by unit tests with a fake HSM.
`third_party/crosvm/README.otg.md` ("Verification") lists every harness and
fuzz target with the spec property it checks, its bounds and what is not
covered. Read it before judging a result.

| check | tool | where | run time |
|---|---|---|---|
| acrn_core properties, per change | Kani, `kani_proofs::proof_*` | `hypervisor/src/acrn_core/*.rs` | about 9 min |
| acrn_core properties at full size | Kani, `kani_proofs::full_size_*` | same | about 38 min, about 21 GiB |
| decoders on long and large inputs | cargo-fuzz, `acrn_ioreq`, `acrn_traps`, `acrn_fdt`, `acrn_async` | `fuzz/fuzz_targets/` | a fixed time each |
| acrn_core logic | unit tests | `cargo test -p hypervisor --lib acrn_core` | seconds |
| the backend's HSM calls | unit tests, fake HSM | `hypervisor/src/acrn/tests.rs`, `fakes.rs` | seconds |
| the whole path on Nebula | guest tests | `target.crosvm.*` in venus_all | nora-ci |

nora-ci runs the guest tests (QEMU and the MT8668 board). It does not run
Kani or the fuzz targets yet: run them for every change to the files they
cover, and say so in the commit's test lines.

## 0. Who writes what: four separate authors (decided 2026-12-04)

New guest-facing logic (anything that decides on what a guest, the SOS or
the hypervisor supplies) and its verification are written by different
agents, so that no author checks their own work. The full four-author flow
is for code that parses or decides on input a guest or the SOS controls
(decoders, address and size checks, batch decode); other internal logic
gets unit tests and an independent review (scope decided 2026-12-09). A
proof or fuzz target written by the author of the code tends to restate the
code: crosvm's traps proof once used `page_bounds`, the function under
test, as its own reference, and passed a `page_bounds` that rounded a page
too far.

0. **Spec first.** Before any code: the promise of each entry point in one
   sentence and its properties as a numbered list, in the component's
   design note or VERIFY.md. A person writes or approves it. Every later
   author works from this list.
1. **Implementer** (one agent): the logic and its unit tests, guest-facing
   decisions in a pure, host-buildable module (`acrn_core`). Writes no Kani
   proof and no fuzz target.
2. **Prover** (a fresh agent, not the implementer): Kani harnesses from the
   spec list. Its reference values come from the spec, written
   independently in the proof (its own arithmetic, in a wider type where it
   helps), never by calling the code under test or its helpers. For each
   property, a mutant of the code that the harness must fail (new-target.md
   step 5). It does not change the implementation: a failing proof goes
   back to the implementer as a finding.
3. **Fuzzer** (a fresh agent): cargo-fuzz targets per entry point
   (new-target.md step 6a), asserting the spec's properties on long
   sequences and large inputs Kani's bounds cannot reach, plus a planted
   defect each target catches. It does not change the implementation
   either.
4. **Auditor** (a fresh agent, after 1-3): reads the spec, the code, the
   tests, proofs and fuzz targets, and reports, per property, what covers
   it (test, proof, fuzz) and at what bounds. It looks for: properties
   nothing covers; harnesses whose oracle calls the code under test;
   `kani::assume`s and bounds that leave cases out; mutants that survive;
   guest data that reaches a decision outside the pure module; waivers
   without a reason; code any of the four wrote that breaks the
   readability rules (section 5). Its findings go back to the author of the
   part they concern; it fixes nothing itself.

Rules for all four:
- Each agent starts fresh and gets the spec, the files and this skill, not
  another agent's reasoning or conclusions.
- Give the prover and the fuzzer the spec and the module's public API
  first; they read the implementation only to find the entry points and
  types, not to derive what the result should be.
- A disagreement between authors (the spec allows two readings, a property
  seems wrong) goes to a person, not to whichever agent runs last.
- A person still reviews what section 3 lists (the one-sentence promise
  against the asserts, assumptions and bounds); the auditor's report is the
  input to that review, not a replacement for it.
- Use a separate agent for each role, even on the same model.

## 1. Which tool answers which question

The main tools are the ones upstream uses: fuzzing, Kani and Loom. TLA+ is
kept for scenarios that span several systems (decided 2026-12-09). Upstream
crosvm and rust-vmm use no TLA+; in rust-vmm, vm-virtio has Kani and
fuzzing.

- Can threads of one Rust process interleave badly (the demultiplexer, the
  vCPU threads, the drainer; Mutex, Condvar, atomics)? Loom (or Shuttle for
  larger state) on the real code, in the crate's unit tests. It runs on the
  code as it is, so a change is checked at once.
- Can events across components interleave badly (the HSM in the SOS kernel,
  Nebula, zircon, a TEE: code no in-process tool can run)? TLA+, as a
  design tool when the protocol or design changes: compare the options,
  find the counterexample, turn it into a deterministic test. It is not a
  maintained gate and its models are not kept in these repositories. If a
  model must stay in sync with the code for long, check traces of real runs
  against it rather than rely on reading.
- Does the code behave for every input (indexing, overflow, decode,
  guest-supplied addresses)? Kani on the real Rust code, plus fuzzing for
  what Kani's bounds leave out. `unsafe` code: add Miri.
- Not suited to any of them: the zx FFI ABI (the ABI gates check it),
  timing and scheduling, FIDL integration, private protocols with no spec.

## 2. Run the checks

From `third_party/crosvm`, with a Kani release that builds the same source
as the tree's rustc (the tree's nightly has no matching Kani release):

```sh
cargo test -p hypervisor --features acrn --lib acrn         # unit tests
cargo kani -p hypervisor --harness kani_proofs::proof_      # per change
cargo kani -p hypervisor --harness kani_proofs::full_size_  # nightly
cargo fuzz run --fuzz-dir fuzz -s none <target>             # each target
```

`README.otg.md` says what the fuzz build needs: crosvm-crates' vendor
directory holds empty stubs of `libfuzzer-sys` and `arbitrary`, so fuzz
with a vendor directory whose copies of those two are the crates.io
releases, never by editing crosvm-crates; the targets link the real
libminijail and libcap built for the host.

Rules:
- A crate's per-change Kani harnesses together finish within 15 minutes,
  upstream rust-vmm vm-virtio's CI budget (decided 2026-12-07). What does
  not fit after reshaping goes to the nightly `full_size_*` set, which also
  runs on any change to the files it covers (`traps.rs`, `vgic.rs`,
  `ioevent.rs`). Both sets keep the spec's bounds. How to reshape a slow
  harness: new-target.md step 7.
- A run that finds nothing to check (no harness, no fuzz target) is a
  failure, not a pass: a Kani stage once passed having run zero harnesses.
- A timed-out mutant is not killed.
- When waiting on a job from a shell, never `until ! pgrep -f "<text>"`:
  the waiting shell's own command line matches. Wait on a pid, a result
  line in a log, or with `timeout`.

## 3. Read the result

**A Kani failure** prints the failed `assert!` and its location;
`cargo kani --harness <name> --exact --concrete-playback=print` turns the
counterexample into a unit test.

**A TLA+ failure** is a path of steps. Map every step to code: if every
step has a function and line in the code and can really happen there
(threads, timing, any guest, not only Linux), treat it as a real defect; if
some step cannot happen in the code, the model is wrong: fix the model
first and see whether the defect survives.

**A real defect stays "suspected"** until a unit test fails on the code
without the fix and passes with it; make the failure deterministic (drive
the timing from the test, or inject the inputs). Report the counterexample
in the code's own words, not in Kani or TLA+ terms.

**A pass** answers only within the bounds. Before trusting it, answer:
1. What does it promise? Say it in one sentence and compare it with the
   asserts. Weaker than the sentence means useless.
2. Has it been seen failing? Each property's mutant must still fail; a new
   property needs its own.
3. Within which bounds and assumptions? `kani::assume`, instance sizes,
   the README's "Not covered". A proof on a small instance says nothing
   about values only the full size has.

## 4. When a change is meant to alter behaviour

1. Change the spec and the harness to the new rule first; see it fail on
   the old code and pass on the new.
2. Never weaken a property, shrink a bound or add an `assume` to make the
   current code pass. A failure on current code is a finding: report it.
3. A mutant whose text is gone from the code is re-created against the new
   code, keeping what it breaks.
4. Before reporting a conclusion (pass, fail, root cause), have an
   independent agent re-derive it from the files and logs, and look for
   evidence against it (vacuous assumes, wrong spec formulas, results from
   a small instance taken for the full size).

## 5. Code style

The code follows upstream crosvm's style where it edits crosvm (rustfmt
with crosvm's `rustfmt.toml`, its clippy settings), and every OTG edit to
crosvm's common code carries an `OTG:` comment and is listed in
`README.otg.md`.

- **unsafe:** every `unsafe` block, fn and impl carries a comment saying
  what it assumes (`// SAFETY: ...`; a `# Safety` doc on an `unsafe fn`),
  and unsafety is packed into small wrappers.
- **Readability first (decided 2026-12-08).** Code is written for a human
  reader first: implementation, unit tests, Kani harnesses and fuzz targets
  alike. A reviewer must be able to read each line without working out an
  expression in their head.
  - One step per statement: compute an intermediate value, name it for
    what it is (`bell_page`, `last_byte_of_page`), then use it. No call
    chained onto an indexing expression that itself reads input, such as
    `list[input.below(list.len())].wrapping_add(PAGE - 1 - input.below(8))`.
  - Arithmetic with a meaning gets a name: `PAGE - 1 - back` becomes
    `last_byte_of_page.wrapping_sub(back)`. State a value's range in a
    short comment where it is made (`// 0..=63`).
  - A condition every arm of a `match` repeats is checked once, before it.
  - Nesting stays shallow: at most two levels of block inside a function
    body before a helper function or an early return or continue.
  - Fuzz targets: decoding the input bytes into a scenario is a separate,
    named step from checking it. If restructuring changes the order in
    which input bytes are read, say so in the commit (the corpus is then
    re-grown).
- **Clean Code (Robert C. Martin), on names and functions:**
  - Meaningful, intention-revealing names: no encodings, no abbreviations
    a reader must decode, no names that differ only by a number (`b`,
    `b2`, `tmp`). One word per concept across the code (do not mix `bell`,
    `doorbell` and `notify_page` for the same thing).
  - Name length follows scope: a loop index or a closure argument used on
    one line may be `i`; a local that lives across a function is a full
    name; a field, constant or public function is fully descriptive. A
    function name gets shorter as it gets more public and general.
  - Small functions that do one thing, at one level of abstraction: when a
    block needs a comment to say what it does, extract a function whose
    name is that comment. The top-level function reads as a list of steps.
  - No magic numbers: a literal with a meaning is a named constant or
    local, except 0, 1 and values whose meaning is the literal itself.
  - Comments explain why, not what; keep those that cite the spec,
    upstream, or a reason the code cannot show.
  - Where Clean Code and rustfmt or the lints disagree on layout, the
    formatter and the lints win; Clean Code governs names and function
    structure.
  - A reviewer reports violations as findings, not nits.

## 6. Adding verification to a new component

See `new-target.md` next to this file: choose the tool by the question,
follow upstream's method, split pure logic from zx, make every check able
to fail, keep within the NORA-dev toolchain, pair with tests.

This repository is published: write "Nebula" or "upstream" for the
hypervisor's vendor, and keep machine paths and internal ticket numbers
out of this skill.
