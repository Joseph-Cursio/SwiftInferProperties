# SwiftInferProperties — test orchestration.
#
# The verify suites are `.tags(.subprocess)`: each spawns real `swift build`
# + verifier runs (the `.tca` ones resolve swift-composable-architecture +
# swift-syntax). Running them all at once spikes temp-disk usage and contends
# with the PRD §13 perf-budget tests, so `make test` runs the fast suite plus
# seven sequential subprocess batches. See CLAUDE.md "Build & test".
#
# The §13 perf suites are ALSO isolated, for the same reason from the other
# side. They assert wall-clock and peak-RSS budgets, so running them next to
# ~4,300 other tests measures the MACHINE, not the code: observed 3.65s against
# a 2s budget and 1008 MB against an 800 MB one in a loaded run, with all five
# passing in 6.1s and 167 MB immediately afterwards in isolation. A budget test
# that shares a box with a full test suite is not a budget test, and its flakes
# cost more than they catch — every one has to be re-run by hand to find out it
# was noise. They now run alone, in their own serial target.

# Under Xcode 26's bundled toolchain (6.3.3) this package did not build: every source file
# compiled, then the post-build plugin stage ("Applying swift-infer", "Applying soundness-probe")
# failed with `Internal Error: DecodingError.dataCorrupted ... Corrupted JSON` and
# `error: fatalError`, where swift.org's 6.3.3 built it in ~55s. Xcode 27's own toolchain (6.4)
# builds it, but swift.org's 6.3.3 cannot use the macOS 27 SDK at all: manifests segfault and the
# frontend rejects `-target-arch-variant`. So the pin moved to 6.4.0 (2026-10-10), then to 6.4.1
# (2026-10-14), the newest 6.4 release. See CLAUDE.md.
#
# So `swift` is not assumed: SWIFT defaults to the pinned swift.org toolchain when it is installed
# and falls back to whatever is on PATH otherwise. Override with `make test SWIFT=/path/to/swift`.
# ⚠ The default is chosen by existence alone, so a toolchain at this path that the SDK rejects
# breaks `make` for every session on the machine. Move the pin when Xcode moves the SDK.
SWIFT_ORG := $(HOME)/Library/Developer/Toolchains/swift-6.4.1-RELEASE.xctoolchain/usr/bin/swift
SWIFT ?= $(if $(wildcard $(SWIFT_ORG)),$(SWIFT_ORG),swift)

# ...AND THE CHILD PROCESSES A TEST SPAWNS MUST GET THE SAME TOOLCHAIN.
#
# Choosing SWIFT above only decides what compiles and runs the tests. Several of them shell out
# to SwiftPM again — `TestTargetScope`, `VerifyTargetInference`, `PackageProductResolver` all run
# `swift package dump-package` through `DrainedProcess.standardOutputViaEnv`, which resolves the
# name on PATH on purpose, "so the toolchain that runs `swift build` is the one that answers
# these questions too". With SWIFT pointing one way and PATH another, that sentence is false and
# the child gets a different compiler from its parent.
#
# Measured 2026-09-16, and it is not hypothetical: with swiftly on the `xcode` toolchain, PATH's
# `swift` (Xcode 6.3.3) resolves the SDK to /Library/Developer/CommandLineTools (27.0, built with
# Swift 6.4) and cannot compile ANY Package.swift — "failed to build module 'Swift'; this SDK is
# not supported by the compiler". `dump-package` fails, `TestTargetScope.dump` returns nil, no
# test target is found, and `GeneratedStubDestinationTests` goes red with 8 issues. That suite
# exists to catch #414 — accepted stubs written to `Tests/Generated/`, which no SwiftPM target
# builds — so the failure reads as the defect it guards against rather than as a broken PATH.
#
# Prepending SWIFT's own directory makes `/usr/bin/env swift` find the toolchain the gate already
# chose. Only when SWIFT names a path: a bare `swift` has no directory, and `$(dir swift)` is
# `./`, which would put the working directory on PATH.
SWIFT_BIN_DIR := $(if $(findstring /,$(SWIFT)),$(patsubst %/,%,$(dir $(SWIFT))))
export PATH := $(if $(SWIFT_BIN_DIR),$(SWIFT_BIN_DIR):$(PATH),$(PATH))

SWIFT_TEST := $(SWIFT) test

# Every `.subprocess` suite matches this regex: the `*MeasuredTests` family,
# `InteractionVerifyMeasuredExecutionTests`, and the 6 `VerifyPipeline*`.
# It deliberately EXCLUDES the fast `MeasuredPromotionDeterminismTests`
# ("Measured" is a prefix there, not the `…MeasuredTests` suffix).
# IMPORTANT: every suite matched here MUST appear in exactly one BATCH below
# (`make test` runs the batches, not this regex), else it's skipped-by-fast
# AND never run — the cycle-N orphaning trap. The MVVM suites (BATCH5) were
# orphaned this way until BATCH5 was added; the TCA-corpus + composition-payload
# suites (BATCH6/BATCH7) were orphaned until those batches were added.
SUBPROCESS_RE := MeasuredTests|MeasuredExecutionTests|VerifyPipeline

# The five PRD §13 budget suites, all in Tests/SwiftInferPerformanceTests/ and
# all named `*PerformanceTests` (DriftIncremental, InteractiveFirstPrompt,
# MemoryCeiling, TestLifter, and the bare `PerformanceTests`). Same contract as
# SUBPROCESS_RE: skipped by the fast path, so a suite matched here MUST be run
# by the `perf` target below or it is never run at all. A new perf suite is
# auto-covered by both only if it keeps the `*PerformanceTests` suffix.
PERF_RE := PerformanceTests

# What the fast path skips. `scripts/local_ci.sh` reads it from here for the Linux half.
FAST_SKIP_RE := $(SUBPROCESS_RE)|$(PERF_RE)

# Subprocess batches — sized to bound peak temp-disk + build contention. Note
# the batch FILTERS are substrings, so `BATCH3 := VerifyPipeline` matches every
# `VerifyPipeline*` suite. Keep every regex-matched suite in exactly one batch.
BATCH1 := TCAVerifyCorpusMeasuredTests|TCACarrierMeasuredTests|MobiusVerifyCorpusMeasuredTests
# TrapAttributionCensusMeasuredTests is batched to satisfy the coverage guard but
# is opt-in (SWIFT_INFER_RUN_TRAP_CENSUS) — it re-surveys corpora this batch and
# BATCH4/BATCH7 already build, so it costs nothing here unless asked for.
# PurityRefutationCensusMeasuredTests spawns nothing — it is here because it
# parses all of Sources/ four times over and would add ~20s to the ~35s fast
# path, which is the developer loop. Named `…MeasuredTests` so SUBPROCESS_RE
# skips it there, and batched here so the coverage guard is satisfied and it
# actually runs. PurityAllowlistCensusMeasuredTests shares that suite's parsed
# corpus, so it belongs in the SAME batch — split them and the second batch pays
# for the whole scan again.
BATCH2 := CardinalityVerifyCorpusMeasuredTests|BiconditionalVerifyCorpusMeasuredTests|RefIntVerifyCorpusMeasuredTests|TrapAttributionCensusMeasuredTests|PurityRefutationCensusMeasuredTests|PurityAllowlistCensusMeasuredTests|PurityBlockingCalleeCensusMeasuredTests|PurityHigherOrderCensusMeasuredTests|PurityFixpointCensusMeasuredTests|OwnershipPremiseCensusMeasuredTests|ModuleStateCensusMeasuredTests|ModuleStateCorpusCensusMeasuredTests|PurityBacktestMeasuredTests|BlindSpotBaseRateCensusMeasuredTests|PartialPurityConsumerMeasuredTests|PureAdvisoryRoundTripMeasuredTests|SoundnessArmReachCensusMeasuredTests|SandboxDetectorMechanismMeasuredTests|PurityRefactoringReachMeasuredTests|PackagePurityJoinMeasuredTests|PurityVetoPrecisionMeasuredTests|ModifyAccessorCensusMeasuredTests|SoundnessArmProbeMeasuredTests|LiftCallerReachMeasuredTests|ParameterRoleCensusMeasuredTests|CrossTypePairCensusMeasuredTests
BATCH3 := VerifyPipeline|BuildingFeatureMeasuredTests
BATCH4 := InteractionVerifyMeasuredExecutionTests|IdempotenceCorpusMeasuredTests|IdempotenceSurveyCorpusMeasuredTests|VerifyInteractionSurveyMeasuredTests|PromotionDeterminismMeasuredTests|ConservationSurveyCorpusMeasuredTests|AlgebraicSurveyCorpusMeasuredTests
# MVVM-carrier verify suites (dependency-free builds — light; one batch is fine).
BATCH5 := ResultCarrierReachMeasuredTests|ViewModelVerifyCorpusMeasuredTests|ViewModelRefintVerifyCorpusMeasuredTests|ViewModelKeyedRefintVerifyMeasuredTests|VMStateInvariantVerifyMeasuredTests|ViewModelFakedDepVerifyMeasuredTests|ViewModelPackageVerifyMeasuredTests|ViewModelVerifyEvidenceJoinMeasuredTests|ViewModelM1PrimeVerifyMeasuredTests
# Composition-action payload measured suites (slices 2/3/4 — TCA corpus builds).
BATCH6 := CompositionPayloadCorpusMeasuredTests|IdentifiedActionCorpusMeasuredTests|BindingActionCorpusMeasuredTests|TraceMiningMeasuredTests
# TCA/redux determinism / real-examples / unknown-action / multi-module corpora,
# plus the generator-recipe compile guard (a single light kit-only build).
BATCH7 := DeterminismVerifyCorpusMeasuredTests|TCADeterminismCorpusMeasuredTests|TCAExamplesMeasuredTests|UnknownActionCorpusMeasuredTests|MultiModuleVerifyMeasuredTests|GeneratorRecipeCompileMeasuredTests|AlgebraicLawsVerifyMeasuredTests|VerifyEmitterMatrixMeasuredTests|RecursiveCarrierMeasuredTests|RecursiveWrittenFilesMeasuredTests|NamespaceRoundTripVerifyMeasuredTests
# Codec round-trip / output-determinism / reorder / value-semantics corpora.
# These eight had NEVER run — matched by SUBPROCESS_RE (so skipped by the fast
# path) and named by no batch, from the day each was written until 2026-08-05.
# `SubprocessBatchCoverageTests` now fails if that recurs; the Makefile comment
# above asking for it was unenforced prose for nine suites' worth of drift.
# Measured when first run: 8 suites, ~206s total, all green.
BATCH8 := GeneratorBlockerCensusMeasuredTests|DelegationGateCensusMeasuredTests|NullaryReceiverCensusMeasuredTests|NullaryReceiverEmissionLossMeasuredTests|LiteralWitnessCensusMeasuredTests|S3ShapeCensusMeasuredTests|RolePostconditionCensusMeasuredTests|ThrowingCodecCensusMeasuredTests|GuardPostconditionCensusMeasuredTests|CatalogHealthCensusMeasuredTests|InactiveIfConfigCensusMeasuredTests|CodableRoundTripCorpusMeasuredTests|CodableRoundTripLiveSurveyMeasuredTests|InitDecodeCorpusMeasuredTests|OutputDeterminismCorpusMeasuredTests|OutputDeterminismJoinMeasuredTests|ReorderPartitionCorpusMeasuredTests|ValueSemanticVerifyMeasuredTests|ValueSemanticPackageVerifyMeasuredTests

# Never run batches concurrently (peak-disk + perf-contention safety), even
# under `make -j`.
.NOTPARALLEL:
.DEFAULT_GOAL := help
.PHONY: help ci ci-macos ci-linux test test-fast lint perf dead-code corpus-check batch1 batch2 batch3 batch4 batch5 batch6 batch7 batch8 clean-temp

help: ## List targets
	@grep -E '^[a-zA-Z0-9_-]+:.*## ' $(MAKEFILE_LIST) | sed 's/:.*## /\t/' | sort | awk -F'\t' '{printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

test: lint test-fast perf batch1 batch2 batch3 batch4 batch5 batch6 batch7 batch8 ## Lint + fast suite + §13 perf + the eight subprocess batches, in sequence (fail-fast)

# Local CI replaced GitHub Actions on 2026-12-27. It tests the COMMIT, merged with main, in checkouts
# of its own; the script's header says why that differs from `make test-fast`, and how to configure it.
# It does not run the measured batches or the §13 budgets; those stay with `make test`.
ci: ## Local CI: HEAD merged with main, clean checkout, fast suite on macOS and Linux (Docker)
	@./scripts/local_ci.sh all

ci-macos: ## The macOS half of `make ci`
	@./scripts/local_ci.sh macos

ci-linux: ## The Linux half of `make ci`, in Docker
	@./scripts/local_ci.sh linux

# `make -s print-SWIFT` prints that variable, so a script need not keep its own copy.
print-%:
	@echo '$($*)'

# `lint` gates `test-fast` (the command cycle commits run) so a SwiftLint
# regression fails the same way a test failure does. `--strict` upgrades
# warnings to a non-zero exit; `--quiet` prints only violations. History: lint
# warnings repeatedly slipped through cycle commits because `swift test` doesn't
# run SwiftLint (e.g. file_length/type_body_length from added tests). Make is
# .NOTPARALLEL and dedupes shared prerequisites, so lint runs once before tests.
# Wall-clock ceiling for the fast suite, in seconds.
#
# DELIBERATELY LOOSE. The suite runs in ~35s; this fails at 240. It is not here to police
# seconds — a tight budget on a shared machine is the §13 flake, where a peak-RSS assertion
# read 150 MB alone and 4,800 MB under load. It is here to catch an ORDER-OF-MAGNITUDE
# regression, which is the one that actually happened: 2026-08-14, a per-index-entry
# `swift package dump-package` took this target from ~33s past ten minutes, and nothing
# reported it. A human noticed a long wait.
#
# The precise guard for that defect is `ManifestSpawnBudgetTests`, which counts SwiftPM
# spawns instead of timing them and fails at the FIRST extra call. This is the backstop for
# the next slow path nobody thought to count.
#
# Raise it when the suite legitimately grows; do not silence it.
FAST_BUDGET_SECONDS ?= 240

measurement-selftest: ## Guard the shared measurement primitives (corpus scope, detector reach) and the scaffold census harness
# Wired into `test-fast` deliberately, which makes it the FIRST thing in `scripts/` that
# `make test` runs. The convention until 2026-08-23 was that scripts/ is study tooling and
# the suite does not touch it — and that convention is exactly why six measurement
# instruments returned a wrong number in one cycle with nothing to catch them. The
# self-test found three silently-zero corpora on its first run. It costs ~0.3s.
#
# The reference-oracle scaffold census's two scripts joined 2026-10-05, after review found
# `--reclassify` re-reading a moved subject HEAD under the measured run's SHA. Theirs need git,
# no compiler, and cost ~0.4s more.
#
# The corpus funnel's two joined 2026-10-27 with #665's reach bucket. Stage 5's parser replays
# real Swift Testing captures (`fixtures/predicate-outcome-reach/swift-testing-output/`) against
# what the UNPATCHED fef2971d loop read from them, `record_outcomes` is held to the assignments
# it replaced, and `walk_repo` itself runs behind a scripted `swift test` against what fef2971d's
# walk wrote (every legacy key's value and order, each command and its timeout) — so a reach test
# cannot leak into a law column, nor the patch move arm A, unseen. No compiler, ~0.1s.
#
# #665's census probe joined with them: its wrap, clone, process-status and class rules, the frozen
# DECISION function at its boundaries, the stratified hand sample and the kill match, over canned
# stubs and logs (V0 in `docs/plans/predicate-outcome-reach-scope.md`). No compiler, ~0.1s.
#
# The memory guard joined after the 2026-11-12 reboot: one law that allocated without bound held
# 212 GB across five test helpers a timed-out `swift test` left running. Selection by process name,
# run root and size, the limit, and a live kill of a process named like a helper; the stage-5 sweep
# that kills a timed-out run's leftovers is checked live in its own self-test. ~1s.
#
# #684's arms wrapper joined with the census's `compare` subcommand: the corpus-cost count, the arm
# environment (the switch set, deterministic hashing unset), the run claim and the 19 pins.
# No compiler, ~0.05s.
#
# The generator-diversity census joined after #665: which stub files a build error names, in both of
# Swift 6.4's error forms, and which generators a stub draws, hoisted or inline. No compiler, ~0.1s.
#
# The mutation check joined with it: a hung law's sweep kills only its own package's test helpers,
# never another session's. No compiler, ~0.1s.
#
# #666's regex-acceptor census joined next: the pass's 52 controls (the two witnesses verbatim at
# three revisions, the rest one synthetic source per rule) and the precision arm's four domain counts,
# which are #666's own, its balanced-domain membership and its shrink rule. The harness's compiled
# controls (`regex_acceptor_precision.py controls`) need swiftc and stay out of here. No compiler, ~0.15s.
#
# #667's layering census joined after it: the pass's and decision's 255 checks (every cue word and phrase,
# every SHAPE spelling and skip name, against the controls' own copy of the frozen lists; the label join;
# every §8 outcome and sensitivity line; the corpus mode's universe, hash and kill-arm refusals and its
# role-name probe). No compiler, ~0.1s.
#
# Its kill arm joined with it: the operator rewrites on a fixture snippet, every rewrite of the road test's
# tool, and the reduced-suite and flake rules against a scripted suite. The runner controls (RC1-RC7)
# build an export of SwiftUMLStudio and stay out of here. No compiler, ~0.05s.
#
# #669's uniquifier census joined after it: the pass's cue, candidate and gate controls (#669's witnesses
# at both revisions, its `uniqueId` counterexample, one synthetic source per rule), the copy merge, every
# §8 outcome, the label join's refusals and the calibration check. Its kill arm's checks cover the plan,
# the suite filters and the reduced-suite and flake rules against a scripted suite; its runner controls
# build an export and stay out of here. No compiler, ~0.1s.
#
# #668's XML emitter census joined after it: the pass's controls (the witness's four renderers at `9ad7631` and
# `SVGRenderer` at `e36da59`, verbatim apart from elided lines, and one synthetic source per cue and per rule each
# review round's audit broke), the literal view, the packets, every §8 outcome for both laws, the judge files and
# the judge workflow's constants, the label join's refusals and the calibration check. Its kill arm's checks cover
# the F5 sites, the control and H-mutant patches, the derived-test parser and skip regex, the reduced-suite and flake
# rules against a scripted suite, the counterexample kept and the watchdog; its runner controls build an export and
# stay out of here. No compiler, ~1.5s.
	@python3 scripts/measurement.py --self-test
	@python3 scripts/reference_oracle_scaffold_census.py --self-test
	@python3 scripts/reference_oracle_scaffold_rows.py --self-test
	@python3 scripts/memory_guard.py --self-test
	@python3 scripts/corpus_funnel_stage5.py --self-test
	@python3 scripts/corpus_funnel.py --self-test
	@python3 scripts/predicate_outcome_reach.py --self-test
	@python3 scripts/reach_arms.py --self-test
	@python3 scripts/generator_diversity.py --self-test
	@python3 scripts/mutation_check.py --self-test
	@python3 scripts/regex_acceptor_census.py --self-test
	@python3 scripts/regex_acceptor_precision.py --self-test
	@python3 scripts/layering_census.py --self-test
	@python3 scripts/layering_kill_arm.py --self-test
	@python3 scripts/uniquifier_census.py --self-test
	@python3 scripts/uniquifier_kill_arm.py --self-test
	@python3 scripts/xml_emitter_census.py --self-test
	@python3 scripts/xml_emitter_kill_arm.py --self-test

test-fast: lint measurement-selftest ## SwiftLint + measurement guard + every non-subprocess, non-perf test (~35s)
	@start=$$(date +%s); \
	$(SWIFT_TEST) --skip '$(FAST_SKIP_RE)'; \
	status=$$?; \
	elapsed=$$(($$(date +%s) - start)); \
	if [ $$status -ne 0 ]; then exit $$status; fi; \
	echo "fast suite: $${elapsed}s (budget $(FAST_BUDGET_SECONDS)s)"; \
	if [ $$elapsed -gt $(FAST_BUDGET_SECONDS) ]; then \
		echo "error: fast suite took $${elapsed}s against a $(FAST_BUDGET_SECONDS)s budget." >&2; \
		echo "  A 7x regression is a new cost per test, not gradual growth — look for work" >&2; \
		echo "  added to a per-item path (a subprocess, a file read, a manifest parse)." >&2; \
		echo "  See ManifestSpawnBudgetTests for the shape this backstops." >&2; \
		exit 1; \
	fi

lint: ## SwiftLint, failing on any warning (--strict)
	@command -v swiftlint >/dev/null 2>&1 || { echo "Error: swiftlint not installed (brew install swiftlint)." >&2; exit 1; }
	swiftlint lint --quiet --strict

perf: ## PRD §13 wall-clock + peak-RSS budgets, alone and serial (see header)
	$(SWIFT_TEST) --filter '$(PERF_RE)' --no-parallel

batch1: ## Subprocess batch 1 — TCA carrier + verify-ready corpus (heaviest)
	$(SWIFT_TEST) --filter '$(BATCH1)'

batch2: ## Subprocess batch 2 — cardinality/biconditional/refint corpus surveys
	$(SWIFT_TEST) --filter '$(BATCH2)'

batch3: ## Subprocess batch 3 — VerifyPipeline* integration suites, and the specs that build a package
	$(SWIFT_TEST) --filter '$(BATCH3)'

batch4: ## Subprocess batch 4 — interaction/idempotence/conservation/determinism
	$(SWIFT_TEST) --filter '$(BATCH4)'

batch5: ## Subprocess batch 5 — MVVM-carrier verify suites (ViewModel/VMState)
	$(SWIFT_TEST) --filter '$(BATCH5)'

batch6: ## Subprocess batch 6 — composition-action payload measured (slices 2/3/4)
	$(SWIFT_TEST) --filter '$(BATCH6)'

batch7: ## Subprocess batch 7 — TCA determinism / real-examples / unknown-action
	$(SWIFT_TEST) --filter '$(BATCH7)'

batch8: ## Subprocess batch 8 — codec round-trip / output-determinism / value-semantics
	$(SWIFT_TEST) --filter '$(BATCH8)'

docs-drift: ## Report which docs/design-internal/ docs have a subject repo that has moved
	@./scripts/docs_drift.sh

# Run BEFORE a sweep, not after. A corpus that has moved off the revision its baseline was
# measured at still surveys fine — what it cannot do is tell you whether the SUBJECT or the
# TOOL moved, which is the one confound `survey-diff` exists to separate.
# `--strict` fails on off-pin and dirty, and deliberately NOT on a checkout it could not read:
# these clones live outside the repo and this project is worked from two machines, so an absent
# one is ordinary. It is reported, and the summary states how many of how many were read.
corpus-check: ## Report whether each measured corpus stands at the revision its baseline was taken at
	@swift run --quiet swift-infer corpus --strict

dead-code: ## Report source files no other Sources file reaches (test-only or unreached)
	@python3 scripts/dead_public_api.py

clean-temp: ## Remove leftover verifier/corpus/measured build dirs (from killed runs + verify surveys)
	find "$${TMPDIR:-/tmp}" -maxdepth 1 \( -name '*verify-pipeline-integration*' -o -name '*verify-interaction*' -o -name '*-corpus*' -o -name '*-survey-corpus*' -o -name '*measured*' -o -name 'tca-*' -o -name 'vm-*' -o -name 'InferSpecs-*' -o -name 'swift-infer-manifest-scratch*' -o -name 'TemporaryDirectory.*' -o -name '*.lock' \) -exec rm -rf {} + 2>/dev/null || true
# `verify --all-from-index` does NOT use $TMPDIR — it synthesizes one workdir per
# suggestion under <packageRoot>/.swiftinfer/verify-workdir/, each with its own
# .build/. A survey of the repo's own 85-entry index left 3.4 GB there. Gitignored,
# so `git status` shows nothing but the directory name and it accumulates silently.
	rm -rf .swiftinfer/verify-workdir
	@df -h "$${TMPDIR:-/tmp}" | tail -1
