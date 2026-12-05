# shellcheck shell=bash
# shellcheck disable=2034  ## 'appears unused.' Read by cicd.bash and hooks/pre-push, which source this.

##	Purpose:
##		- tukzmon's settings for cicd.bash and the pre-push hook.
##		  Only assignments, and tests that don't run a command, since the
##		  hook sources it too.
##		- The tool pins are here. The image's Dockerfile repeats the ones it
##		  installs, and the Rust toolchain is pinned in rust-toolchain.toml,
##		  since rustup reads it from there. To bump a pin, change it, run the
##		  full pipeline, and commit.
##	History: At bottom of file.

##	Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT


projectName="tukzmon"

## "name|version|command that prints it". A box with something else gets a
## warning, so a lint result that moved can be traced to the tool.
TOOL_PINS=(
	"shellcheck|0.11.0|shellcheck --version"
	## markdownlint-cli, the `markdownlint` command, not markdownlint-cli2.
	"markdownlint|0.50.1|markdownlint --version"
	## The known-advisory scan. Pinned in the image's Dockerfile too.
	"cargo-deny|0.19.9|cargo deny --version"
	## The .deb and .rpm. Pinned in the image's Dockerfile too. A go-installed
	## one says it's version "dev", so a box with one gets the warning.
	"nfpm|2.47.0|nfpm --version"
	## The C++ and Python format and lint tools, in the image's Dockerfile
	## too. clang's come with the image's clang-19, and black from its apt
	## snapshot.
	"clang-format|19.1.7|clang-format --version"
	"clang-tidy|19.1.7|clang-tidy --version"
	"black|25.1.0|black --version"
	"ruff|0.15.22|ruff --version"
	## The CodeQL step's CLI, from the image's Dockerfile.
	"codeql|2.27.4|codeql version --format=terse"
)
## The sanitizers and Miri need nightly, so they run on this dated one, beside
## the stable toolchain rust-toolchain.toml pins. The image gets it as a build
## arg, with rust-src and miri.
RUST_NIGHTLY="nightly-2026-10-16"

## Paths that don't change the product. A push to main that changes only
## these skips the merge gate. They're bash patterns, matched against the
## whole path. A file a package includes, such as license.txt, doesn't go
## here, since the Packages step reads it. Test deqvk checks that.
DOCS_PATHS=(
	'*.md'
	'project/*'
	'assets/*'
)

## The content scrub, relative to the main checkout. It's outside the repo, so
## a fresh clone skips it. Lint and the pre-push hook's docs checks run it.
## Its findings fail them when CONTENT_SCRUB_FAILS is 1, and are only counted
## when it's 0.
CONTENT_SCRUB="../private/hooks/scrub.bash"
CONTENT_SCRUB_FAILS=1

## The release build dogfood copies from, and the dogfood itself.
RELEASE_PACKAGES=(-p tukzmon-xfce -p tukzmon-settings)
DOGFOOD_CMD=(utility/dev-install.bash)

## Rules markdownlint skips. Every doc is one line per paragraph, so MD013 is
## always off. The backlog's next-cut marker is bold on purpose.
MARKDOWNLINT_DISABLE=(MD013)
MARKDOWNLINT_DISABLE_FOR=(
	"project/backlog.md|MD036"
)

## The .deb, .rpm and sha256 sums from cicd/packaging/nfpm.yaml, one set per
## version, gitignored.
PACKAGE_DIR="cicd/artifacts/packages"

## The arm64 box step's test box, by its name in the host lock and the VM
## state script, and its ssh targets for the test user and for root. The step
## skips unless VM_STATE names the VM state script, and waits up to
## ARM64_BOX_WAIT seconds for the box in the host lock.
ARM64_BOX="vmDebARM64"
ARM64_BOX_SSH="${ARM64_BOX}"
ARM64_BOX_ROOT_SSH="root@${ARM64_BOX}"
ARM64_BOX_WAIT=600

## The profiler runs the panel's tick in core/examples/profile.rs under
## pprof's sampler, since perf often can't record without root. Its flamegraphs go here as
## flame_<stamp>.svg, rotated and gitignored, and flame-report.py's summary of
## the newest goes in the log. 20000 ticks take about 7 s of CPU (2026-10-25).
PROFILE_DIR="cicd/artifacts/profiling"
PROFILE_ROUNDS=20000

## The leak checks, "name|step function|length". The length comes from
## measured time. Fast ones run in every run, slow ones in all but --quick and
## --backlog-run-quick, and long and hours ones only in --long. --leakcheck
## adds every one to any run, and --no-leakcheck takes every one out. The
## name, in lower case, is its --backlog-run-quick area.
LEAK_CHECKS=(
	## The tests under ASan and LSan, then tukzmon-settings --snapshot with
	## its C++ under UBSan too. 1m 25s from a fresh target dir and about 5 s
	## with nothing to rebuild, at 8 jobs and load 14 (2026-10-25).
	"Sanitizers|fStepSanitizers|fast"
	## The soak test, core/tests/soak.rs. About 1 minute in a debug build.
	"Soak|fStepSoak|slow"
	## The settings window's soak, under heaptrack. Long, so only in --long,
	## --leakcheck or its area.
	"Window-soak|fStepWindowSoak|long"
	## CodeQL over the Rust and the C++. About 5 minutes at 8 jobs, with its
	## own build of tukzmon-settings (2026-11-10).
	"CodeQL|fStepCodeql|long"
	## The tests under Miri, one Miri per module, or a few for a long one. It takes hours, which is far
	## too long for the default run. It runs last, so a failure hours in doesn't
	## keep the shorter checks from running.
	"Miri|fStepMiri|hours"
)
## Steps that get a quarter of the CPUs, busy or not.
HEAVY_STEPS=(fStepSanitizers fStepMiri fStepSoak fStepWindowSoak fStepCodeql fStepDemo)
## The test targets Miri runs, as "package target-option". The soak test is
## left out, since it's already ignored and its allocator is dhat's.
MIRI_TARGETS=(
	"tukzmon-core --lib"
	"knobs --lib"
	"tukzmon-settings --bins"
)
## Modules Miri leaves out, as "package module". None has unsafe code of its own, and they took most of the 637 minutes on 2026-12-04. The plain tests and sanitizers still run them.
MIRI_SKIP=(
	"tukzmon-core render"
	"tukzmon-core history"
	"tukzmon-settings dice"
)
## One Miri's tests fail when they run longer than this, whether it runs a module or part of one. config::tests,
## the longest, took 6 hours on 2026-11-05, and the whole step 6h 12m. On
## 2026-12-01 render::tests ran past 8 hours, with dice and history near it.
## Whole minutes only, as with CICD_MAX_JOBS.
MIRI_MINUTES=720
[[ ! "${TUKZMON_MIRI_MINUTES:-}" =~ ^[1-9][0-9]{0,3}$ ]] || MIRI_MINUTES="${TUKZMON_MIRI_MINUTES}"
## A module that took longer than this in the last Miri log is split into
## enough Miris that each takes about this long. Each pays the spec parse
## again, so a short module stays whole. Whole minutes.
MIRI_SPLIT_MINUTES=240
[[ ! "${TUKZMON_MIRI_SPLIT_MINUTES:-}" =~ ^[1-9][0-9]{0,3}$ ]] || MIRI_SPLIT_MINUTES="${TUKZMON_MIRI_SPLIT_MINUTES}"
## The Miri step's log, rotated, with each module's time on its "## " lines.
MIRI_DIR="cicd/artifacts/miri"
## The soak test's reports, and dhat's heap profile when it fails, rotated.
SOAK_DIR="cicd/artifacts/soak"
## LeakSanitizer's suppressions. Prebuilt libraries only, by name.
LSAN_SUPP="cicd/lsan.supp"
## The CodeQL step: the query suites, the findings it lets by, and where the
## SARIF and its report go, rotated. CodeQL takes about 6 GB at this --ram.
CODEQL_SUITES=(
	"rust|codeql/rust-queries:codeql-suites/rust-security-and-quality.qls"
	"cpp|codeql/cpp-queries:codeql-suites/cpp-security-and-quality.qls"
)
CODEQL_SUPP="cicd/codeql.supp"
CODEQL_DIR="cicd/artifacts/codeql"
CODEQL_RAM_MB=8000

## The Nix step: cicd/nix/check.bash in this image, as its root. The store is
## a docker volume named for the image, kept between runs, since the first
## build fetches about 5 GB. Past NIX_STORE_CAP_MB a run collects it down to
## what it used.
NIX_IMAGE="nixos/nix:2.35.4"
NIX_STORE_CAP_MB=12000

## Rotated lint logs, gitignored. utility/lint-report.bash reads them.
LINT_LOG_DIR="cicd/artifacts/lint"

## The build image: CTR_DIR plus CTR_CONTEXT_EXTRA, tagged with a hash of them
## all. The steps in CTR_STEPS run in it, and the rest on the host. A test that
## needs a real panel or display gets a step of its own, left out of the list.
CTR_IMAGE="tukzmon-cicd"
CTR_DIR="cicd/container"
CTR_CONTEXT_EXTRA=(rust-toolchain.toml)
## NAME=value, passed to docker build and part of the tag's hash.
CTR_BUILD_ARGS=("RUST_NIGHTLY=${RUST_NIGHTLY}")
CTR_STEPS=(fStepFormat fStepBuild fStepLint fStepAdvisories fStepTests fStepRelease fStepReleaseArm64 fStepRepro fStepPackage fStepSanitizers fStepMiri fStepSoak fStepWindowSoak fStepCodeql)
## The image steps that get the network. The rest run with none.
CTR_NET_STEPS=(fStepAdvisories)


##	History:
##		- 2026-10-25: Created.
##		- 2026-10-25: The build image's settings.
##		- 2026-10-25: cargo-deny pin, and the advisory step in the image.
##		- 2026-10-25: The nightly pin, the leak checks and their lengths, and
##		  the image's build args.
##		- 2026-10-25: Miri.
##		- 2026-10-25: The soak test.
##		- 2026-10-25: Packages: nfpm's pin, and where they go.
##		- 2026-10-25: The profiler.
##		- 2026-10-28: The Nix step's image and store cap.
##		- 2026-10-30: clang-format, clang-tidy, black and ruff pins.
##		- 2026-11-01: license.txt isn't a docs path, since packages include it.
##		- 2026-11-05: A time limit per Miri test, which TUKZMON_MIRI_MINUTES
##		  changes, then per module, at 480 minutes.
##		- 2026-11-06: assets/ is a docs path.
##		- 2026-12-01: The Miri module limit is 720 minutes.
##		- 2026-12-02: A Miri module past MIRI_SPLIT_MINUTES last time is split.
##		- 2026-11-10: The demo is a heavy step.
##		- 2026-11-10: CodeQL, a long leak check, with its suites and suppressions.
##		- 2026-11-10: The Reproducible step runs in the image.
##		- 2026-11-17: The content scrub's path, and whether it fails.
##		- 2026-11-19: The content scrub's findings fail.
##		- 2026-11-19: The arm64 release build runs in the image.
##		- 2026-11-29: The arm64 test box, its ssh targets and its wait.
