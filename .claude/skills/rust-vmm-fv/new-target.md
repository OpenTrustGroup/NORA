<!-- SPDX-License-Identifier: BSD-3-Clause -->

# Adding verification to a new Rust VMM component

1. **Pick the tool by the question.** The main tools are the ones upstream
   uses: fuzzing, Kani and Loom. TLA+ is for scenarios that span several
   systems.
   - Can threads of one Rust process interleave badly (Mutex, Condvar,
     atomics)? Loom (or Shuttle for larger state) on the real code, in the
     crate's unit tests, not a TLA+ model: it runs on the code as it is,
     so a code change is checked at once.
   - Does the code behave for every input (indexing, overflow, decode,
     guest-supplied addresses)? Kani on the real Rust code.
   - Every crate that takes outside input also gets fuzzing (step 6a),
     whatever else checks it. `unsafe` code: add Miri.
   - Can events across several systems interleave badly (the HSM in the
     SOS kernel, Nebula, zircon, a TEE: code no in-process tool can run)?
     TLA+, as a design tool when the protocol or the design changes:
     compare the options, find the counterexample, then turn it into a
     deterministic test. Keep a model small: the chosen design, the
     configurations that show a real race, and the broken designs that
     show it can fail; delete superseded designs. Include liveness (with
     fairness) when "never hangs" is part of the promise. A model is not a
     maintained gate; if one must stay in sync with the code for long,
     check traces of real runs against it rather than rely on reading.
   - Not suited: the zx FFI ABI (the ABI gates check it), timing and
     scheduling, FIDL integration, private protocols with no spec.
2. **Upstream first.** Look for upstream's design and method before
   writing: rust-vmm vm-virtio `virtio-queue/src/queue/verification.rs`
   (a Kani harness per spec section) and its `fuzz/`, crosvm's own Kani
   harnesses and `fuzz/fuzz_targets/`, Cloud Hypervisor's fuzz targets,
   OpenVMM `vmm_core/virt_support_gic` (a Rust userspace GIC), Fuchsia's
   `zircon/system/ulib/concurrent/models/chainlock_tla/` (a TLA+ layout: a
   passing configuration plus broken ones with the counterexample
   explained). Say what upstream does; a departure needs a reason in the
   code comment.
3. **Make it checkable.** Pure logic in a host-buildable module (`no_std`,
   `forbid(unsafe_code)` where possible); zx calls and ioctls behind a
   trait, with a fake for unit tests (as `acrn::fakes` stands in for the
   HSM). Size by const generics so proofs can run on a small instance, and
   keep full-size proofs for whatever depends on the size.
4. **Write the promise in one sentence**, then the properties as a
   numbered list (SKILL.md section 0). Write spec formulas in harnesses
   from the spec, not from the code under test. Code, proofs, fuzz targets
   and the final audit are written by four different agents.
5. **Show it can fail.** A mutant per proof, and a planted defect per fuzz
   target, including any defect found in the code being replaced. A check
   never seen failing proves nothing.
6. **Keep within NORA-dev.** Code builds with the tree's rustc and
   rustflags. No Kani release pins the tree's nightly: use a Kani release
   that builds the same source, and say which in the commit.
6a. **Fuzz every crate that takes outside input.** cargo-fuzz (libFuzzer)
   targets in the workspace's `fuzz/` package, as upstream rust-vmm
   vm-virtio and crosvm keep them (`fuzz/fuzz_targets/*.rs`).
   - One target per entry point that takes outside input: decoders,
     register files (a sequence of reads and writes), protocol state
     machines (submit and complete against a fake page).
   - Structure-aware: turn the fuzzer's bytes into the crate's own types,
     as vm-virtio does with serde/bincode (or `arbitrary` where it fits),
     and assert the same properties the Kani proofs state, so fuzzing
     reaches deep states Kani's small bounds do not.
   - Keep the corpus, and turn every crash into a unit test in the crate
     before fixing it (fix it in the commit that introduced the defect).
   - Upstream status (checked 2026-11-28): in rust-vmm only vm-virtio
     fuzzes (virtio_queue, virtio_queue_ser, vsock, blk); vm-memory,
     vm-fdt, linux-loader, vhost and vmm-sys-util have no fuzz targets.
     Cloud Hypervisor and crosvm are in OSS-Fuzz: reuse their target
     shapes for the rust-vmm crates taken, since upstream does not fuzz
     them.
7. **Keep it cheap.** One command, minutes not hours. Kani is slow on
   large structs indexed by symbolic values: use small instances,
   word-wide actions, `#[kani::solver(cadical)]`.
   - All of a crate's per-change Kani harnesses, run as one
     `cargo kani -p <crate>`, finish within 15 minutes: upstream rust-vmm
     vm-virtio runs `cargo kani --package virtio-queue` as one CI step
     with rust-vmm-ci's default `timeout_in_minutes: 15`, and writes its
     proofs with `#[kani::unwind(0)]`. Upstream crosvm runs no Kani in CI;
     its harnesses use unwind 5-38.
   - A harness that does not fit is reshaped: concrete enumeration of
     small values instead of a symbolic length or count, fixed-index reads
     instead of symbolic indexing, split per case. Never weaken the
     property or shrink a bound to make it fit; inputs past the bound go
     to the fuzz targets.
   - If the crate still does not fit after reshaping, split it: a
     per-change set within 15 minutes, and the rest (`full_size_*`)
     nightly and whenever the files they cover change. Both sets keep the
     spec's bounds.
   - A mutant whose run times out is not killed. Find a harness that
     fails within the limit, or report the property as not covered.
   - Waiting on a job from a shell: never `until ! pgrep -f "<text>"` (or
     `while pgrep -f`), since the waiting shell's own command line matches
     and it never ends. Wait on a pid (`while kill -0 $pid`), a result
     line in a log, or with `timeout`.
8. **Record coverage** in the component's README or VERIFY.md: the
   properties, each harness and fuzz target with the property it checks,
   bounds, mutants and "Not covered".
9. **Check independently before reporting**, then test: every defect a
   check finds needs a unit test that fails without the fix before it is
   reported as confirmed.
