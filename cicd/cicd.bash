#!/usr/bin/env bash

#  shellcheck disable=1091  ## 'source is valid here, but shellcheck doesn't know the path to it.'
#  shellcheck disable=2034  ## 'variable appears unused.' Complains about valid use of variable indirection.
#  shellcheck disable=2153  ## 'Possible misspelling.' False hit on vars assigned in the sourced config.bash.
#  shellcheck disable=2154  ## 'referenced but not assigned.' False hit on trap strings that assign the var they use (rc=$?).
#  shellcheck disable=2317  ## 'Can't reach.' False hits on functions that only run from a trap or by name.
#  shellcheck disable=2329  ## 'This function is never invoked.' The same, for the steps, which run by name from a list.
#  shellcheck enable=require-variable-braces  ## Every expansion braced: "${var}", not "$var".

##	- Purpose: tukzmon's local CI/CD pipeline. Settings are in config.bash.
##	- Steps, fail-fast:
##	   1. Remote sync     take upstream's commits before anything is built: a
##	                      fast-forward, or a merge when both sides have new
##	                      commits. One that conflicts is backed out and fails
##	   2. Container image build the image from cicd/container/ when this recipe
##	                      has none, and fetch the crates the steps need
##	   3. Format          cargo fmt, clang-format, and black, in place, or as
##	                      a check in the hands-off runs
##	   4. Build (debug)   every crate and test target, with qt.cpp's warnings
##	                      as errors
##	   5. Lint            clippy -D warnings, shellcheck, markdownlint,
##	                      clang-tidy, ruff, the test ID check, and the
##	                      content scrub when it's beside the repo, with the
##	                      output also rotated into cicd/artifacts/lint/
##	   6. Advisories      cargo deny check advisories, which checks the crates
##	                      in Cargo.lock against RustSec's database, per
##	                      deny.toml
##	   7. Tests           cargo test, with TMPDIR in the run's temp folder, and
##	                      the pipeline's own tests in cicd/tests/. Each test
##	                      gets a line with PASS, FAIL, or SKIP, its ID, and its
##	                      name. Each fuzz test runs its fixed seeds, then keeps
##	                      going for TUKZMON_FUZZ_SECONDS, which is 10 in the
##	                      default run, the merge gate, and --backlog-run-full,
##	                      and 300 in --long. The default and long runs start
##	                      at a new TUKZMON_FUZZ_SEED, and a failure names its
##	                      seed
##	   8. Release build   the plugin and tukzmon-settings, with the path maps
##	                      in utility/path-maps.bash
##	   9. Release (arm64) the same for arm64, cross-compiled in the image,
##	                      into the target dir's aarch64-unknown-linux-gnu/.
##	                      Not in --quick
##	  10. Reproducible    the release build again, from a copy of the tree in
##	                      another folder, into another target dir, and with
##	                      another path to the cargo home. A byte that differs
##	                      fails the step, which lists the paths only one build
##	                      has
##	  11. Packages        a .deb and an .rpm of the release build through nfpm,
##	                      for x86_64 and for arm64, with one sha256 sums file,
##	                      in cicd/artifacts/packages/
##	  12. arm64 box       the arm64 .deb on the arm64 test box: apt installs
##	                      it, xfce4-panel on a private Xvfb loads the plugin,
##	                      and tukzmon-settings --snapshot opens its window.
##	                      Then the packages the install added are purged,
##	                      and the box's package list must match the one from
##	                      before. It runs under VM_STATE's wrap, which takes
##	                      the box in the host lock and puts a VM back as it
##	                      found it. With no VM_STATE, or a box that doesn't
##	                      answer, it's a SKIP. Not in --quick
##	  13. Sanitizers      a leak check that runs the tests under ASan and LSan
##	                      on the nightly config.bash pins, std included, then
##	                      tukzmon-settings --snapshot, with its C++ under
##	                      ASan, LSan, and UBSan too
##	  14. Soak            a slow leak check. core/tests/soak.rs runs the
##	                      panel's work over days of skipped clock and reads the
##	                      heap at round N and 2N. Its report goes to
##	                      cicd/artifacts/soak/
##	  15. Window soak     a long leak check. tukzmon-settings' window runs off
##	                      screen under heaptrack, with its live graphs over days
##	                      of skipped clock, and the heap is read at round N and
##	                      2N. Its report goes to cicd/artifacts/soak/
##	  16. CodeQL          a long leak check. CodeQL's security and quality
##	                      queries run over the Rust and the C++, from a copy of
##	                      the tree with its crates vendored, and a build of
##	                      its own for the C++. A finding fails it unless
##	                      cicd/codeql.supp lets it by. The SARIF and a report
##	                      go to cicd/artifacts/codeql/
##	  17. Miri            a leak check that takes hours, so the last of them. It
##	                      runs the tests under Miri on the same nightly, one
##	                      Miri per module, longest first by the last log's
##	                      times, and a module past TUKZMON_MIRI_SPLIT_MINUTES
##	                      is split. MIRI_SKIP in config.bash lists the modules
##	                      it leaves out. TUKZMON_MIRI_FILTER=<text> runs only the
##	                      tests whose names contain it. A test that stops Miri fails, and a
##	                      new Miri runs the rest of its module. A module past
##	                      TUKZMON_MIRI_MINUTES fails. The log, with each
##	                      module's time, goes to cicd/artifacts/miri/
##	  18. Nix package     the flake's package, with the workspace tests, in a
##	                      nixos/nix container, then nixpkgs' xfce4-panel loads
##	                      it from a NixOS system with the module, on Xvfb. Its
##	                      store is a docker volume kept between runs
##	  19. Profiler        the panel's tick, core/examples/profile.rs, under
##	                      pprof's sampler, on this box. The flamegraph goes to
##	                      cicd/artifacts/profiling/, with a report on its hot
##	                      spots from utility/flame-report.py
##	  20. Demo            the README gif and a video, from
##	                      utility/demo/script.txt, on a private Xvfb. They go
##	                      to private/demo/ beside the repo, and the gif to
##	                      assets/demo.gif when it changed. It's a heavy step,
##	                      so it gets a quarter of the CPUs
##	  21. Dogfood         utility/dev-install.bash, which installs the build
##	                      under ~/.local and restarts the panel, then
##	                      cicd/utility/dogfood-sync.bash, which copies it to
##	                      the synced exec folder for dogfood_tukzmon on other
##	                      boxes
##	  22. Publish         commit the tracked files this run changed, such as
##	                      a format fix, assets/demo.gif or Cargo.lock, then
##	                      sync again and push. A file edited before the step
##	                      that changed it, or after, is left out, since it may
##	                      be someone else's work. So is Cargo.lock while a
##	                      Cargo.toml has edits. Only the default run, --quick,
##	                      and --long publish
##	  A step that's off isn't counted, and the first section says why it's off.
##	  A run whose options leave no check on fails, with exit 2.
##	  Cleanup comes last, on failure and Ctrl+C too.
##	- Syntax:
##	  cicd/cicd.bash [options]
##	  Options:
##	   (none)              the default run: every step
##	   --quick             the fast steps, which is the default run without the
##	                       packages, the profiler, the demo, and the slow leak
##	                       checks, so no Soak
##	   --long              every step, including Miri, the window soak, CodeQL,
##	                       and the Nix package, which only it runs. Also
##	                       --slow
##	   --leakcheck         add every leak check to any run
##	   --no-leakcheck      take every leak check out. The advisory scan and
##	                       clippy's leak lints aren't leak check steps, and stay
##	   --backlog-run-quick [AREA...]
##	                       what to run before committing backlog work. That's
##	                       the format check, build, lint, tests, and the fast
##	                       leak checks, or only the areas named:
##	                         format  cargo fmt, clang-format, and black,
##	                                 as checks
##	                         build   the debug build
##	                         lint    clippy, shellcheck, markdownlint,
##	                                 clang-tidy, ruff, and the test ID check
##	                         test    cargo test
##	                         advisories  the advisory scan, only when named
##	                         release the release build, only when named
##	                         repro   the release build twice, in 2 folders,
##	                                 only when named
##	                         arm64   the arm64 release build, only when named
##	                         package the packages and the release builds they
##	                                 come from, only when named
##	                         arm64-box  the arm64 box step and the packages
##	                                 it installs, only when named
##	                         sanitizers  the Sanitizers leak check
##	                         miri    the Miri leak check, only when named
##	                         soak    the Soak leak check, only when named
##	                         window-soak  the Window soak leak check, only
##	                                 when named
##	                         codeql  the CodeQL leak check, only when named
##	                         profile the profiler, only when named
##	                         nix     the Nix package, only when named. The
##	                                 first one fetches about 5 GB
##	   --gate [AREA...]    another name for --backlog-run-quick
##	   --backlog-run-full  what to run once after a batch of backlog work, which
##	                       is every check of the default run, so not Miri
##	   --merge-gate        the same checks, before a merge to main. The
##	                       pre-push hook runs it. Also --ci
##	                       None of those 3 syncs, dogfoods, installs, commits,
##	                       pushes, prompts, or rewrites a tracked file.
##	   --no-container      run every step on this box
##	   --no-remote         skip the arm64 box step
##	   --no-sync           skip the remote sync
##	   --no-demo           skip the demo
##	   --no-dogfood        skip the dogfood step
##	   --no-publish        skip the publish step
##	   --keep-temp         keep the run's temp folder and containers, and print
##	                       where they are
##	   --list              print the steps and test IDs the other options
##	                       would run, and run nothing
##	   -q, --quiet         quieter cargo, and no prompt. Step lines still print
##	   -m, --message MSG   the publish step's commit message. Without it, the run
##	                       asks at the start, and a blank answer, --quiet, or no
##	                       terminal means "cicd run". Also --msg MSG and -m=MSG
##	   -h, --help          show this help
##	- Jobs: half the logical CPUs, or a quarter when the 1-minute load is over
##	  half the CPU count, worked out before each step and passed to cargo's -j
##	  and --test-threads. The leak checks get a quarter either way.
##	  CICD_MAX_JOBS, when set, caps them all. The whole run is under nice 19
##	  and ionice idle.
##	- Memory: CICD_MEM_CAP, a docker size such as 24g, or none. The default
##	  is a third of the RAM, 4g to 32g. Each container gets it with no swap
##	  and --oom-score-adj 1000, and the run on the host gets it in a systemd
##	  user scope under choom 1000, where there is one. A step killed at the
##	  cap exits 137. Any other value fails the run before it starts.
##	- Temp: each run works in <HOST_TEMP>/tukzmon/<YYYYmmDD-HHMMSS>_<NNN>, with
##	  TMPDIR, TEMP, and TMP pointed into it. It's removed at the end, along with
##	  anything still running from it. A run folder whose run is gone, such as
##	  after a kill -9, is removed at the start of the next run once nothing
##	  runs from it, or 2 days later with --keep-temp.
##	- Container: format, build, lint, tests, and the release build run in the
##	  image, offline, as the caller's uid, with the repo and the temp folder
##	  at their own paths. It builds into target/container, beside the host's
##	  target/. A run that dogfoods builds the release on the host instead,
##	  since that's what gets installed. With no docker, or an image that won't
##	  build, the run says so in one line and runs on the host. At the end,
##	  only containers and images with the dev.project=tukzmon label are
##	  cleaned up. The shared build cache is left to docker.
##	  Images are left alone while another run is live. The image step stops
##	  containers whose run is gone.
##	- Target: at the end, utility/target-prune.bash removes what an older
##	  toolchain or Cargo.lock built, in each cargo profile folder under
##	  target/, the container's included. The current ones' cache stays, and
##	  a folder a build has locked is left alone. TUKZMON_TARGET_PRUNE=0 skips it.
##	- Lint: utility/lint-report.bash reports on the newest lint log, and its
##	  --check prints only what's new since the last look.
##	- Profiler: utility/flame-report.py reports on the newest flamegraph, and
##	  its --check prints only when there's a newer one than at the last look.
##	- Test IDs: utility/test-ids.bash makes, reads and checks them. A new test
##	  takes one from its "new" command.
##	- The pre-push hook, hooks/pre-push, runs --merge-gate on a push to main.
##	  Turn it on per clone with:
##	    git config core.hooksPath cicd/hooks

##	History: At bottom of script.

##	Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT


set -Eeuo pipefail

## All in one compound command, which bash reads to the end before running
## any of it, so an edit to this file during a run can't be read at the old
## offset.
{

## GIT_DIR and friends, from a hook run in a linked worktree, would point every
## git call here at the wrong repo.
for gitVar in $(git rev-parse --local-env-vars 2> /dev/null || true); do unset "${gitVar}"; done

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "${here}/.." && pwd)"

## rustup's cargo has to win over Debian's /bin/cargo, which ignores
## rust-toolchain.toml. A go-installed nfpm is a fallback for a host run.
export PATH="${HOME}/.cargo/bin:${PATH}"
[[ ! -d "${HOME}/.go/bin" ]] || PATH+=":${HOME}/.go/bin"
## settings/build.rs reads this and fails a cicd build on any warning in qt.cpp.
export TUKZMON_WERROR=1

source "${here}/config.bash"
source "${here}/utility/include/gfs-rotate.bash"
source "${here}/utility/include/lint-markdown.bash"
source "${here}/utility/include/content-scrub.bash"
source "${root}/utility/path-maps.bash"
cd "${root}"
started="${SECONDS}"


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Output

declare -i __wasLastEchoBlank=0
fEcho_ResetBlankCounter() { __wasLastEchoBlank=0; }
fEcho_Clean() {
	if [[ -n "${1:-}" ]]; then printf '%s\n' "$*"; __wasLastEchoBlank=0
	elif ((! __wasLastEchoBlank)); then echo; __wasLastEchoBlank=1; fi
}
fEcho() { if [[ -n "$*" ]]; then fEcho_Clean "[ $* ]"; else fEcho_Clean ""; fi; }
fEcho_Force() { fEcho_ResetBlankCounter; fEcho "$*"; }
__letterbox="•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••"
fSection() { fEcho_Clean; fEcho_Clean "${__letterbox}"; fEcho "$*"; }
fDie() { { fEcho_Force "FAILED: $*"; echo; } >&2; exit 1; }
fUsage() { fEcho_Clean "$* (try --help)" >&2; exit 2; }
## Local time to the hundredth. The locale can make the point a comma.
fNow() { local t="${EPOCHREALTIME/,/.}" u=''; u="${t#*.}"; printf '%(%Y%m%d-%H%M%S)T.%s' "${t%.*}" "${u:0:2}"; }
fMinSec() { printf '%dm %02ds' $(($1 / 60)) $(($1 % 60)); }

## Git that talks to the remote goes through gitsby where it's installed, so it
## uses the account the repo belongs to.
fGitRemote() { if command -v gitsby > /dev/null 2>&1; then gitsby raw git "$@"; else git "$@"; fi; }


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Options

## Each container step runs this script again in the image, with these.
cliArgs=("$@")
mode="default"; areas=(); aliasNote=""; quiet=0; keepTemp=0; listOnly=0; syncOn=1; demoOn=1; dogfoodOpt=1; leakOpt=""; noRemote=0; noContainer=0; cliMessage=""; publishOn=1
fMode() { [[ "${mode}" == default || "${mode}" == "$1" ]] || fUsage "${mode/#/--} and --$1 are separate runs, so give one"; mode="$1"; }
while (($#)); do case "$1" in
	--quick)              fMode quick; shift ;;
	--long|--slow)        fMode long; shift ;;
	--backlog-run-quick|--gate)
		[[ "$1" == --gate ]] && aliasNote="--gate is another name for --backlog-run-quick"
		fMode backlog-run-quick; shift
		while (($#)) && [[ "$1" != -* ]]; do areas+=("$1"); shift; done ;;
	--backlog-run-full)   fMode backlog-run-full; shift ;;
	--merge-gate|--ci)
		[[ "$1" == --ci ]] && aliasNote="--ci is another name for --merge-gate"
		fMode merge-gate; shift ;;
	--leakcheck|--no-leakcheck)
		[[ -z "${leakOpt}" || "${leakOpt}" == "$1" ]] || fUsage "--leakcheck and --no-leakcheck are opposites, so give one"
		leakOpt="$1"; shift ;;
	--no-container)       noContainer=1; shift ;;
	--no-remote)          noRemote=1; shift ;;
	--no-sync)            syncOn=0; shift ;;
	--no-demo)            demoOn=0; shift ;;
	--no-dogfood)         dogfoodOpt=0; shift ;;
	--no-publish)         publishOn=0; shift ;;
	--keep-temp)          keepTemp=1; shift ;;
	--list)               listOnly=1; shift ;;
	-q|--quiet)           quiet=1; shift ;;
	--message=*|--msg=*|-m=*) cliMessage="${1#*=}"; shift ;;
	-m|--message|--msg)   (($# >= 2)) || fUsage "$1 needs a message"; cliMessage="$2"; shift 2 ;;
	-h|--help)            sed -n '/^##	- Purpose:/,/^##	History:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^##	\{0,1\}//'; exit 0 ;;
	*) fUsage "unknown option: $1" ;;
esac; done

handsOff=0
case "${mode}" in backlog-run-quick|backlog-run-full|merge-gate) handsOff=1 ;; esac
allAreas=(format build lint test advisories release arm64 repro package arm64-box profile nix)
for entry in "${LEAK_CHECKS[@]}"; do entry="${entry%%|*}"; allAreas+=("${entry,,}"); done
namedAreas="${#areas[@]}"
if [[ "${mode}" == backlog-run-quick ]]; then
	for a in "${areas[@]}"; do [[ " ${allAreas[*]} " == *" ${a} "* ]] || fUsage "no area '${a}'. Areas: ${allAreas[*]}"; done
	((${#areas[@]})) || areas=(format build lint test)
fi
((handsOff)) && [[ -n "${cliMessage}" ]] && fUsage "--${mode} never publishes, so it takes no --message"
((quiet)) && export CARGO_TERM_QUIET=true
## The hands-off runs may not rewrite Cargo.lock.
locked=(); ((handsOff)) && locked=(--locked)
## A value set by hand wins.
case "${mode}" in
	default) : "${TUKZMON_FUZZ_SECONDS:=10}" "${TUKZMON_FUZZ_SEED:=${EPOCHSECONDS}}" ;;
	long)    : "${TUKZMON_FUZZ_SECONDS:=300}" "${TUKZMON_FUZZ_SEED:=${EPOCHSECONDS}}" ;;
	backlog-run-full|merge-gate) : "${TUKZMON_FUZZ_SECONDS:=10}" ;;
esac
export TUKZMON_FUZZ_SECONDS TUKZMON_FUZZ_SEED

## Plans which steps run, and records why each of the rest is off.
fAreaOn() { [[ "${mode}" != backlog-run-quick || " ${areas[*]} " == *" $1 "* ]]; }
declare -a planNames=() planFns=() offLines=()
fPlan() {   ## fPlan NAME FUNCTION AREA
	local name="$1" fn="$2" area="$3"
	if [[ -n "${area}" ]] && ! fAreaOn "${area}"; then offLines+=("${name}: not among the areas named"); return 0; fi
	planNames+=("${name}"); planFns+=("${fn}")
}
if ((handsOff)); then offLines+=("Remote sync: --${mode} never syncs")
elif ((! syncOn)); then offLines+=("Remote sync: --no-sync")
else fPlan "Remote sync" fStepSync ""; fi
if ((noContainer)); then offLines+=("Container: --no-container, so this runs on the host")
else fPlan "Container image" fStepImage ""; fi
fPlan "Format" fStepFormat format
fPlan "Build (debug)" fStepBuild build
fPlan "Lint" fStepLint lint
## The advisory scan needs the network and is about dependency changes, so
## --backlog-run-quick runs it only when it's named.
if [[ "${mode}" == backlog-run-quick ]] && [[ " ${areas[*]} " != *" advisories "* ]]; then offLines+=("Advisories: --backlog-run-quick runs it only when the advisories area is named")
else fPlan "Advisories" fStepAdvisories ""; fi
fPlan "Tests" fStepTests test
## The packages are made from the release build, so naming package runs it too.
## The arm64 box installs the arm64 package, so naming it runs the packages too.
fAreaNamed() { [[ " ${areas[*]} " == *" $1 "* ]]; }
if [[ "${mode}" == backlog-run-quick ]] && ! fAreaNamed release && ! fAreaNamed package && ! fAreaNamed repro && ! fAreaNamed arm64-box; then offLines+=("Release build: --backlog-run-quick runs it only when the release, package, repro, or arm64-box area is named")
else fPlan "Release build" fStepRelease ""; fi
## Only the packages use it, so it runs where they do.
if [[ "${mode}" == backlog-run-quick ]] && ! fAreaNamed arm64 && ! fAreaNamed package && ! fAreaNamed arm64-box; then offLines+=("Release (arm64): --backlog-run-quick runs it only when the arm64, package, or arm64-box area is named")
elif [[ "${mode}" == quick ]]; then offLines+=("Release (arm64): --quick")
else fPlan "Release (arm64)" fStepReleaseArm64 ""; fi
if [[ "${mode}" == backlog-run-quick ]] && [[ " ${areas[*]} " != *" repro "* ]]; then offLines+=("Reproducible: --backlog-run-quick runs it only when the repro area is named")
else fPlan "Reproducible" fStepRepro ""; fi
if [[ "${mode}" == backlog-run-quick ]] && ! fAreaNamed package && ! fAreaNamed arm64-box; then offLines+=("Packages: --backlog-run-quick runs it only when the package or arm64-box area is named")
elif [[ "${mode}" == quick ]]; then offLines+=("Packages: --quick")
else fPlan "Packages" fStepPackage ""; fi
if ((noRemote)); then offLines+=("arm64 box: --no-remote")
elif [[ "${mode}" == backlog-run-quick ]] && ! fAreaNamed arm64-box; then offLines+=("arm64 box: --backlog-run-quick runs it only when the arm64-box area is named")
elif [[ "${mode}" == quick ]]; then offLines+=("arm64 box: --quick")
else fPlan "arm64 box" fStepArm64Box ""; fi
## A leak check's length in LEAK_CHECKS sets which runs include it. Prints
## why when it's off.
fLeakWhyOff() {   ## fLeakWhyOff NAME LENGTH
	local area="${1,,}"
	[[ "${leakOpt}" != --no-leakcheck ]] || { echo "--no-leakcheck"; return 0; }
	[[ "${leakOpt}" != --leakcheck ]] || return 0
	if [[ "${mode}" == backlog-run-quick ]]; then
		[[ " ${areas[*]} " != *" ${area} "* ]] || return 0
		[[ "${2}" != fast ]] || ((namedAreas)) || return 0
		echo "--backlog-run-quick runs it only when the ${area} area is named, or with --leakcheck"; return 0
	fi
	case "${2}" in
		fast) ;;
		slow) [[ "${mode}" != quick ]] || echo "a slow leak check, so not in --quick without --leakcheck" ;;
		long) [[ "${mode}" == long ]] || echo "a long leak check, so only in --long or with --leakcheck" ;;
		hours) [[ "${mode}" == long ]] || echo "takes hours, so only in --long or with --leakcheck" ;;
	esac
}
for entry in "${LEAK_CHECKS[@]}"; do
	IFS='|' read -r leakName leakFn leakLength <<< "${entry}"
	[[ " fast slow long hours " == *" ${leakLength} "* ]] || fDie "LEAK_CHECKS: ${leakName} needs a length of fast, slow, long, or hours"
	leakWhy="$(fLeakWhyOff "${leakName}" "${leakLength}")"
	if [[ -n "${leakWhy}" ]]; then offLines+=("${leakName}: ${leakWhy}"); else fPlan "${leakName}" "${leakFn}" ""; fi
done
## The first Nix build fetches about 5 GB, so it runs only when asked for.
if [[ "${mode}" == backlog-run-quick ]]; then
	if [[ " ${areas[*]} " == *" nix "* ]]; then fPlan "Nix package" fStepNix ""
	else offLines+=("Nix package: --backlog-run-quick runs it only when the nix area is named"); fi
elif [[ "${mode}" == long ]]; then fPlan "Nix package" fStepNix ""
else offLines+=("Nix package: fetches about 5 GB the first time, so only in --long or the nix area"); fi
if [[ "${mode}" == backlog-run-quick ]] && [[ " ${areas[*]} " != *" profile "* ]]; then offLines+=("Profiler: --backlog-run-quick runs it only when the profile area is named")
elif [[ "${mode}" == quick ]]; then offLines+=("Profiler: --quick")
else fPlan "Profiler" fStepProfile ""; fi
if ((handsOff)); then offLines+=("Demo: --${mode} never records it, since it rewrites assets/demo.gif")
elif [[ "${mode}" == quick ]]; then offLines+=("Demo: --quick")
elif ((! demoOn)); then offLines+=("Demo: --no-demo")
else fPlan "Demo" fStepDemo ""; fi
if ((handsOff)); then offLines+=("Dogfood: --${mode} never dogfoods")
elif ((! dogfoodOpt)); then offLines+=("Dogfood: --no-dogfood")
else fPlan "Dogfood" fStepDogfood ""; fi
if ((handsOff)); then offLines+=("Publish: --${mode} never publishes")
elif ((! publishOn)); then offLines+=("Publish: --no-publish${cliMessage:+, so --message goes unused}")
else fPlan "Publish" fStepPublish ""; fi
publishOn=0; [[ " ${planFns[*]} " != *" fStepPublish "* ]] || publishOn=1

## True for a step that runs in the image. Dogfood installs the release build
## on this box, so a run that dogfoods builds it here, and the repro build too.
dogfoodOn=0; [[ " ${planFns[*]} " != *" fStepDogfood "* ]] || dogfoodOn=1
fInImage() {
	[[ " ${CTR_STEPS[*]} " == *" $1 "* ]] || return 1
	[[ "$1" != fStepRelease && "$1" != fStepRepro ]] || ((! dogfoodOn))
}
## Areas and options can turn every check off, such as the miri area with
## --no-leakcheck, which would leave a run that passes having checked nothing.
planChecks=0
for fn in "${planFns[@]}"; do case "${fn}" in fStepSync|fStepImage|fStepDemo|fStepDogfood|fStepPublish) ;; *) planChecks=$((planChecks + 1)) ;; esac; done
noChecksNote="every check is off, so this run would check nothing"

fShowPlan() {
	local i where=''
	fSection "${projectName} cicd: ${mode}"
	[[ -z "${aliasNote}" ]] || fEcho_Clean "${aliasNote}"
	fEcho_Clean "Steps:"
	for i in "${!planNames[@]}"; do
		where=''
		if [[ "${planFns[i]}" == fStepNix ]]; then where=" (${NIX_IMAGE})"
		elif ((! noContainer)) && [[ "${planFns[i]}" != fStepImage ]] && ! fInImage "${planFns[i]}"; then where=" (host)"; fi
		fEcho_Clean "	$((i + 1)). ${planNames[i]}${where}"
	done
	fEcho_Clean "Off:"
	for i in "${offLines[@]}"; do fEcho_Clean "	${i}"; done
}
if ((listOnly)); then
	fShowPlan
	if [[ " ${planFns[*]} " == *" fStepTests "* ]]; then
		fEcho_Clean "Test IDs:"
		"${here}/utility/test-ids.bash" list | sed 's/^/	/'
	fi
	((planChecks)) || { fEcho_Clean; fEcho_Clean "Fails: ${noChecksNote}"; }
	fEcho_Clean; exit 0
fi
((planChecks)) || fUsage "${noChecksNote}. --list shows why"


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Steps. Each returns non-zero to fail. A step runs inside an if, so set -e
## is off in it, and every command that can fail needs || return 1.

fStepSync() {
	local branch='' upstream='' out='' popOut='' ahead=0 behind=0 dirty=0 ok=0
	branch="$(git symbolic-ref --quiet --short HEAD || true)"
	upstream="$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2> /dev/null || true)"
	if [[ -z "${branch}" ]]; then fEcho_Clean "WARNING: detached HEAD, so there's nothing to sync"; return 0; fi
	if [[ -z "${upstream}" ]]; then fEcho_Clean "WARNING: ${branch} doesn't track an upstream, so there's nothing to sync"; return 0; fi
	if ! out="$(fGitRemote fetch --quiet 2>&1)"; then
		fEcho_Clean "${out}"
		fEcho_Clean "WARNING: the fetch failed, maybe offline, so the run goes on with the local tree"
		return 0
	fi
	out="$(git rev-list --left-right --count "HEAD...${upstream}")" || { fEcho_Clean "git couldn't count the commits ahead of and behind ${upstream}"; return 1; }
	read -r ahead behind <<< "${out}"
	if ((! behind)); then
		if ((ahead)); then fEcho_Clean "${ahead} commit(s) ahead of ${upstream}, nothing to take"; else fEcho_Clean "level with ${upstream}"; fi
		return 0
	fi
	## A fast-forward refuses to touch a modified file, so stash around it.
	if ! git diff --quiet || ! git diff --cached --quiet || [[ -n "$(git ls-files --others --exclude-standard)" ]]; then dirty=1; fi
	if ((dirty)); then git stash push --quiet --include-untracked --message "cicd sync $(fNow)" || return 1; fi
	## When the branches diverged, a clean merge is made so the run tests both sides, and one that conflicts is backed out.
	if ((ahead)); then
		if out="$(git merge --no-ff --no-edit --quiet "${upstream}" 2>&1)"; then ok=1; else git merge --abort > /dev/null 2>&1 || true; fi
	elif git merge --ff-only --quiet "${upstream}"; then ok=1; fi
	## --index puts back what was staged. It refuses without touching anything when upstream moved the staged lines, and then a plain pop brings the edits back unstaged. git keeps the entry when a pop conflicts.
	if ((dirty)); then
		if popOut="$(git stash pop --index --quiet 2>&1)"; then :
		elif git diff --quiet && git diff --cached --quiet && [[ -z "$(git ls-files --others --exclude-standard)" ]] && git stash pop --quiet; then
			fEcho_Clean "WARNING: upstream changed lines near what was staged, so those edits are back in the tree but no longer staged"
		else
			[[ -z "${popOut}" ]] || fEcho_Clean "${popOut}"
			fEcho_Clean "the local changes conflict with ${upstream}, but they're safe in the stash. Resolve the conflict, then run 'git stash drop'"
			return 1
		fi
	fi
	if ((! ok && ahead)); then
		[[ -z "${out}" ]] || fEcho_Clean "${out}"
		fEcho_Clean "${branch} and ${upstream} have diverged, with ${ahead} local and ${behind} remote commit(s), and don't merge cleanly. The tree is back as it was, so reconcile them by hand"
		return 1
	fi
	((ok)) || { fEcho_Clean "fast-forward from ${upstream} failed"; return 1; }
	if ((ahead)); then fEcho_Clean "merged ${behind} commit(s) from ${upstream}, beside ${ahead} local one(s)"; else fEcho_Clean "fast-forwarded ${behind} commit(s) from ${upstream}"; fi
}

## Lists the tracked and untracked files into ARRAY, only of the kinds given
## if any. Untracked files count, since they go out with the next commit. A
## process substitution would hide a git failure, which an old git has on a
## worktree with relative paths.
fTreeFiles() {   ## fTreeFiles ARRAY [PATHSPEC...]
	local -n treeFiles_out="${1:?}"; shift
	local listed='' f=''
	treeFiles_out=()
	listed="$(git ls-files --cached --others --exclude-standard -- "$@")" || { fEcho_Clean "git couldn't list the files"; return 1; }
	while IFS= read -r f; do [[ ! -f "${f}" ]] || treeFiles_out+=("${f}"); done <<< "${listed}"
}

## Each kind a step checks is there because the repo has some, so none means
## the list is wrong.
fSomeOf() {   ## fSomeOf KIND COUNT
	(($2)) || { fEcho_Clean "no ${1} files were found. If that's on purpose, take its tools out of the step"; return 1; }
}

fStepFormat() {
	local -a cppFiles=() pyFiles=()
	fTreeFiles cppFiles '*.cpp' '*.h' && fTreeFiles pyFiles '*.py' || return 1
	fSomeOf C++ "${#cppFiles[@]}" && fSomeOf Python "${#pyFiles[@]}" || return 1
	if ((handsOff)); then
		fEcho_Clean "cargo fmt --all --check"
		cargo fmt --all --check || { fEcho_Clean "run cargo fmt --all and commit"; return 1; }
	else
		fEcho_Clean "cargo fmt --all"
		cargo fmt --all || return 1
	fi
	if ! command -v clang-format > /dev/null 2>&1; then
		((! handsOff)) || { fEcho_Clean "clang-format isn't installed"; return 1; }
		fEcho_Clean "WARNING: clang-format isn't installed, so the C++ isn't formatted"
	elif ((${#cppFiles[@]})); then
		if ((handsOff)); then
			fEcho_Clean "clang-format --dry-run: ${#cppFiles[@]} file(s)"
			clang-format --dry-run -Werror -- "${cppFiles[@]}" || { fEcho_Clean "run clang-format -i on them and commit"; return 1; }
		else
			fEcho_Clean "clang-format -i: ${#cppFiles[@]} file(s)"
			clang-format -i -- "${cppFiles[@]}" || return 1
		fi
	fi
	if ! command -v black > /dev/null 2>&1; then
		((! handsOff)) || { fEcho_Clean "black isn't installed"; return 1; }
		fEcho_Clean "WARNING: black isn't installed, so the Python isn't formatted"
	elif ((${#pyFiles[@]})); then
		if ((handsOff)); then
			fEcho_Clean "black --check: ${#pyFiles[@]} file(s)"
			black --check --quiet -- "${pyFiles[@]}" || { fEcho_Clean "run black on them and commit"; return 1; }
		else
			fEcho_Clean "black: ${#pyFiles[@]} file(s)"
			black --quiet -- "${pyFiles[@]}" || return 1
		fi
	fi
}

fStepBuild() {
	fEcho_Clean "cargo build --workspace --all-targets -j ${jobs}"
	cargo build --workspace --all-targets "${locked[@]}" -j "${jobs}" || return 1
}

## Runs one lint tool and copies its output into the lint log.
lintLog="/dev/null"
fLintRun() { local rc=0; "$@" 2>&1 | tee -a "${lintLog}" || rc=$?; return "${rc}"; }

## Runs clang-tidy over the C++, per .clang-tidy. It reads the cxx bridge's
## headers from the clippy build right before it. qt.cpp includes
## tukzmon-settings/src/qt.h, which resolves through a link to settings/
## under TMPDIR, in the image too.
fLintTidy() {
	local f out='' inc="${TMPDIR}/tidy-include" bridge="${CARGO_TARGET_DIR:-${root}/target}/clippy/cxxbridge" rc=0
	local -a qtFlags=()
	[[ -f "${bridge}/tukzmon-settings/src/bridge.rs.h" ]] || { fLintRun echo "clang-tidy: no bridge header in ${bridge}"; return 1; }
	read -r -a qtFlags <<< "$(pkg-config --cflags Qt6Widgets 2> /dev/null)" || true
	((${#qtFlags[@]})) || { fLintRun echo "clang-tidy: pkg-config has no Qt6Widgets"; return 1; }
	mkdir -p -- "${inc}" && ln -sfn -- "${root}/settings" "${inc}/tukzmon-settings" || return 1
	fEcho_Clean "clang-tidy: ${#cppFiles[@]} file(s)"
	for f in "${cppFiles[@]}"; do
		out="$(clang-tidy --quiet "${f}" -- -std=c++20 -x c++ -fPIC -I"${bridge}" -I"${inc}" "${qtFlags[@]}" 2>&1)" || rc=1
		## Drops clang-tidy's count of warnings in Qt's headers, which the
		## header filter hides anyway.
		out="$(grep -v -E '^[0-9]+ warnings? generated\.$' <<< "${out}" || true)"
		[[ -z "${out}" ]] || fLintRun printf '%s\n' "${out}"
	done
	((rc)) || fEcho_Clean "clang-tidy: clean"
	return "${rc}"
}

fStepLint() {
	local f pin pinName pinWant pinCmd have scrubFile=''
	local -a failed=() files=() shFiles=() mdFiles=() pinArgv=() cppFiles=() pyFiles=()
	if mkdir -p -- "${root}/${LINT_LOG_DIR}" 2> /dev/null; then
		lintLog="${root}/${LINT_LOG_DIR}/lint_$(printf '%(%Y%m%d-%H%M%S)T' -1).log"
		: > "${lintLog}"
	fi
	for pin in "${TOOL_PINS[@]}"; do
		pinName="${pin%%|*}"; pinWant="${pin#*|}"; pinCmd="${pinWant#*|}"; pinWant="${pinWant%%|*}"
		read -r -a pinArgv <<< "${pinCmd}"
		have="$("${pinArgv[@]}" 2> /dev/null || true)"
		if [[ -z "${have}" ]]; then fLintRun echo "WARNING: ${pinName} isn't installed (pinned ${pinWant})"
		elif [[ "${have}" != *"${pinWant}"* ]]; then fLintRun echo "WARNING: ${pinName} drifted from pin ${pinWant}: ${have//$'\n'/ }"; fi
	done
	fTreeFiles files || failed+=("git ls-files")
	for f in "${files[@]}"; do
		case "${f}" in
			*.bash|cicd/hooks/*) shFiles+=("${f}") ;;
			*.md) mdFiles+=("${f}") ;;
			*.cpp) cppFiles+=("${f}") ;;
			*.py) pyFiles+=("${f}") ;;
		esac
	done
	fSomeOf shell "${#shFiles[@]}" || failed+=("no shell files")
	fSomeOf Markdown "${#mdFiles[@]}" || failed+=("no Markdown files")
	fSomeOf C++ "${#cppFiles[@]}" || failed+=("no C++ files")
	fSomeOf Python "${#pyFiles[@]}" || failed+=("no Python files")

	fEcho_Clean "clippy -D warnings -j ${jobs}, the profiler's workload too"
	if CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-${root}/target}/clippy" fLintRun cargo clippy --workspace --all-targets --features tukzmon-core/profiling "${locked[@]}" -j "${jobs}" -- -D warnings; then
		fEcho_Clean "clippy: clean"
	else failed+=(clippy); fi
	if ! command -v shellcheck > /dev/null 2>&1; then
		((handsOff)) && failed+=("shellcheck (not installed)")
	elif ((${#shFiles[@]})); then
		fEcho_Clean "shellcheck: ${#shFiles[@]} file(s)"
		if fLintRun shellcheck -x "${shFiles[@]}"; then fEcho_Clean "shellcheck: clean"; else failed+=(shellcheck); fi
	fi
	if ! command -v markdownlint > /dev/null 2>&1; then
		((handsOff)) && failed+=("markdownlint (not installed)")
	else
		fEcho_Clean "markdownlint: ${#mdFiles[@]} file(s)"
		if fLintMarkdown "${mdFiles[@]}"; then fEcho_Clean "markdownlint: clean"; else failed+=(markdownlint); fi
	fi
	if ! command -v clang-tidy > /dev/null 2>&1; then
		((handsOff)) && failed+=("clang-tidy (not installed)")
	else
		fLintTidy || failed+=(clang-tidy)
	fi
	if ! command -v ruff > /dev/null 2>&1; then
		((handsOff)) && failed+=("ruff (not installed)")
	elif ((${#pyFiles[@]})); then
		fEcho_Clean "ruff: ${#pyFiles[@]} file(s)"
		if fLintRun ruff check --no-cache --quiet -- "${pyFiles[@]}"; then fEcho_Clean "ruff: clean"; else failed+=(ruff); fi
	fi
	fLintRun "${here}/utility/test-ids.bash" check || failed+=("test IDs")
	scrubFile=''; [[ "${lintLog}" == /dev/null ]] || scrubFile="$(fContentScrubFindings "${root}/${LINT_LOG_DIR}")"
	fLintRun fContentScrub "${root}" "${scrubFile}" || failed+=("content scrub")
	if [[ "${lintLog}" != /dev/null ]]; then
		printf '[ lint: done, %d failed ]\n' "${#failed[@]}" >> "${lintLog}"
		gfs_rotate "${root}/${LINT_LOG_DIR}" lint log > /dev/null 2>&1 || true
	fi
	lintLog="/dev/null"
	((${#failed[@]} == 0)) || { fEcho_Clean "lint failed: ${failed[*]}"; return 1; }
}

fStepTests() {
	local t=''
	fEcho_Clean "cargo test --workspace -j ${jobs} -- --test-threads ${jobs}  (TMPDIR=${TMPDIR})"
	fEcho_Clean "fuzz: ${TUKZMON_FUZZ_SECONDS:-0} s past the fixed seeds, from seed ${TUKZMON_FUZZ_SEED:-0}"
	## No test may touch the screen in use. A quiet cargo would quiet libtest
	## too, and test-ids.bash needs its per-test lines.
	env -u DISPLAY -u WAYLAND_DISPLAY -u CARGO_TERM_QUIET cargo test --workspace "${locked[@]}" -j "${jobs}" -- --test-threads "${jobs}" 2>&1 \
		| "${here}/utility/test-ids.bash" annotate || return 1
	for t in "${here}"/tests/*.bash; do
		fEcho_Clean "${t#"${root}/"}"
		"${t}" || return 1
	done
}

## The fetch and the check run apart, so a database that can't be fetched
## isn't read as a finding. Without any database the step warns and passes,
## like a sync that can't reach the remote. cargo-deny's fetch passes offline
## when it has a copy, so the date of the copy's newest commit shows whether
## it's stale. RustSec commits most days.
fStepAdvisories() {
	local out='' newest='' days=0
	local -a dbs=()
	if ! command -v cargo-deny > /dev/null 2>&1; then
		fEcho_Clean "cargo-deny isn't installed (pinned in config.bash)"
		((! handsOff)) || return 1
		return 0
	fi
	fEcho_Clean "cargo deny fetch db"
	out="$(cargo deny fetch db 2>&1)" || fEcho_Clean "${out}"
	dbs=("${CARGO_HOME:-${HOME}/.cargo}"/advisory-dbs/advisory-db-*/)
	newest="$(git -C "${dbs[0]}" log -1 --format=%ct 2> /dev/null || true)"
	if ! [[ "${newest}" =~ ^[0-9]+$ ]]; then fEcho_Clean "WARNING: there's no advisory database, maybe offline, so nothing was scanned"; return 0; fi
	days=$(( (EPOCHSECONDS - newest) / 86400 ))
	fEcho_Clean "advisory database as of $(printf '%(%Y-%m-%d)T' "${newest}")"
	((days <= 7)) || fEcho_Clean "WARNING: the advisory database is ${days} days old (offline?)"
	fEcho_Clean "cargo deny check --disable-fetch advisories"
	cargo deny --locked check --disable-fetch advisories || return 1
}

## Sets the path maps for a release build of this tree, per utility/path-maps.bash.
fReleaseMaps() {   ## fReleaseMaps ARRAY
	local t="${CARGO_TARGET_DIR:-${root}/target}"
	[[ "${t}" == /* ]] || t="${root}/${t}"
	fPathMaps "$1" "${root}" "${t}"
}

fStepRelease() {
	local -a maps=()
	fReleaseMaps maps || return 1
	fEcho_Clean "cargo build --release ${RELEASE_PACKAGES[*]} -j ${jobs}, with the path maps"
	env "${maps[@]}" cargo build --release "${locked[@]}" "${RELEASE_PACKAGES[@]}" -j "${jobs}" || return 1
}

## The release build for arm64, with the cross gcc and Debian's arm64 Qt, GTK
## and panel library, which the image has. The pkg-config and compiler
## variables are named for the target, so the build scripts, which run here,
## keep the host's.
armTarget="aarch64-unknown-linux-gnu"
fArmRelDir() { local t="${CARGO_TARGET_DIR:-${root}/target}"; [[ "${t}" == /* ]] || t="${root}/${t}"; echo "${t}/${armTarget}/release"; }
fStepReleaseArm64() {
	local u="${armTarget//-/_}"
	local -a maps=() cross=()
	if ! command -v aarch64-linux-gnu-gcc > /dev/null 2>&1 || [[ "$(rustup target list --installed 2> /dev/null || true)" != *"${armTarget}"* ]]; then
		fEcho_Clean "there's no aarch64-linux-gnu-gcc or ${armTarget} std here, which the image has"
		((! handsOff)) || return 1
		fEcho_Clean "WARNING: nothing was built for arm64"; return 0
	fi
	fReleaseMaps maps || return 1
	cross=("CARGO_TARGET_${u^^}_LINKER=aarch64-linux-gnu-gcc" "CC_${u}=aarch64-linux-gnu-gcc" "CXX_${u}=aarch64-linux-gnu-g++"
		"PKG_CONFIG_ALLOW_CROSS_${u}=1" "PKG_CONFIG_LIBDIR_${u}=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig")
	fEcho_Clean "cargo build --release --target ${armTarget} ${RELEASE_PACKAGES[*]} -j ${jobs}, with the path maps"
	env "${maps[@]}" "${cross[@]}" cargo build --release --target "${armTarget}" "${locked[@]}" "${RELEASE_PACKAGES[@]}" -j "${jobs}" || return 1
}

## Builds the release again from a copy of the tree in another folder, into
## another target dir, with the cargo home through a link, and checks that the
## bytes match. The copy isn't a git checkout, so it's given the first build's
## build number.
fStepRepro() {
	local t="${CARGO_TARGET_DIR:-${root}/target}" again="${TMPDIR}/repro" f='' line='' outDir='' min='' a='' b='' rc=0
	local -a maps=()
	[[ "${t}" == /* ]] || t="${root}/${t}"
	fReleaseMaps maps || return 1
	## Already built, so this cargo call only reports where the build script's
	## output is.
	while IFS= read -r line; do
		[[ "${line}" == *'"reason":"build-script-executed"'* && "${line}" == *'#tukzmon-settings@'* ]] || continue
		outDir="$(sed -n 's/.*"out_dir":"\([^"]*\)".*/\1/p' <<< "${line}")"
	done < <(env "${maps[@]}" cargo build --release "${locked[@]}" "${RELEASE_PACKAGES[@]}" -j "${jobs}" --message-format=json 2> /dev/null || true)
	min="$(sed -n 's/^cargo:rustc-env=TUKZMON_BUILT_MIN=//p' "${outDir%/out}/output" 2> /dev/null || true)"
	[[ "${min}" =~ ^[0-9]+$ ]] || { fEcho_Clean "no build number from the release build in ${outDir:-${t}/release}"; return 1; }
	mkdir -p -- "${again}/src" || return 1
	ln -sfn -- "${CARGO_HOME:-${HOME}/.cargo}" "${again}/cargo-home" || return 1
	## Untracked files too, as the first build had them.
	git ls-files -z -co --exclude-standard | while IFS= read -r -d '' f; do [[ ! -e "${f}" ]] || printf '%s\0' "${f}"; done \
		| tar --null -T - -cf - | tar -xpf - -C "${again}/src" || return 1
	fEcho_Clean "the same again, from ${again}/src into ${again}/target, at the first one's build time"
	(
		cd "${again}/src" && CARGO_HOME="${again}/cargo-home" fPathMaps maps "${again}/src" "${again}/target" \
			&& env "${maps[@]}" CARGO_HOME="${again}/cargo-home" CARGO_TARGET_DIR="${again}/target" SOURCE_DATE_EPOCH="$((946684800 + min * 60))" \
				cargo build --release "${locked[@]}" --offline "${RELEASE_PACKAGES[@]}" -j "${jobs}"
	) || return 1
	for f in libtukzmon.so tukzmon-settings; do
		a="$(sha256sum < "${t}/release/${f}")"; b="$(sha256sum < "${again}/target/release/${f}")"
		fEcho_Clean "${a%% *}  ${f}"
		[[ "${a}" != "${b}" ]] || continue
		fEcho_Clean "${b%% *}  ${f} from the copy, so it isn't reproducible. Paths only one of them has:"
		diff <(strings -n 8 "${t}/release/${f}" | grep -F / | LC_ALL=C sort -u) <(strings -n 8 "${again}/target/release/${f}" | grep -F / | LC_ALL=C sort -u) \
			| grep '^[<>]' | head -n 10 || true
		rc=1
	done
	return "${rc}"
}

## Makes a .deb and an .rpm of whichever release build the run made, which is
## the host's in a run that dogfoods, then of the arm64 one. The version comes
## from the workspace in Cargo.toml. A new set replaces the old set of the
## same version.
fStepPackage() {
	local ver='' rel="${TUKZMON_RELEASE_DIR:-${CARGO_TARGET_DIR:-${root}/target}/release}" work="${TMPDIR}/packages" arm='' f=''
	ver="$(sed -n '/^\[workspace\.package\]/,/^\[/s/^version *= *"\(.*\)"/\1/p' "${root}/Cargo.toml")"
	[[ -n "${ver}" ]] || { fEcho_Clean "no version under [workspace.package] in Cargo.toml"; return 1; }
	[[ "${rel}" == /* ]] || rel="${root}/${rel}"
	mkdir -p -- "${work}" "${root}/${PACKAGE_DIR}" || return 1
	fEcho_Clean "cicd/utility/package.bash, v${ver}, from ${rel#"${root}/"}"
	"${here}/utility/package.bash" "${rel}" "${ver}" "${root}/${PACKAGE_DIR}" "${work}" x86_64 || return 1
	## The arm64 build runs wherever this does, but skips with a warning on a
	## host without the cross tools, outside the hands-off runs.
	arm="$(fArmRelDir)"
	if [[ -f "${arm}/libtukzmon.so" ]] || ((handsOff)); then
		"${here}/utility/package.bash" "${arm}" "${ver}" "${root}/${PACKAGE_DIR}" "${work}" arm64 || return 1
	else
		fEcho_Clean "WARNING: no arm64 packages, since there's no arm64 build in ${arm#"${root}/"}"
	fi
	## One left from an earlier run, such as arm64's when its build was
	## skipped, would go out without a sum.
	for f in "${root}/${PACKAGE_DIR}/tukzmon-${ver}-linux-"*.deb "${root}/${PACKAGE_DIR}/tukzmon-${ver}-linux-"*.rpm; do
		[[ ! -f "${f}" ]] || grep -qF "  ${f##*/}" "${work}/tukzmon-${ver}-sha256sums.txt" || fEcho_Clean "WARNING: ${f##*/} is from an earlier run, and the sums don't list it"
	done
	fEcho_Clean "in ${PACKAGE_DIR}/"
}

## Installs the arm64 .deb on the arm64 test box, under VM_STATE's wrap, which
## takes the box in the host lock and puts a VM back as it found it. The
## check script writes a "ran" file first, so a wrap that never started it,
## such as for a box that's off and won't boot or one held past
## ARM64_BOX_WAIT, can be told apart from a check that failed. Those, and a
## box that doesn't answer ssh, are a SKIP, and stepSkip says why.
## Only a .deb this run's Packages step made goes on the box. A .deb an earlier run left in PACKAGE_DIR isn't in this run's sums file, which is in the Packages step's work folder under TMPDIR, shared with the image.
fStepArm64Box() {
	local ver='' deb='' out="${TMPDIR}/arm64-box" rc=0 name='' sums='' want='' got=''
	if [[ -z "${VM_STATE:-}" || ! -x "${VM_STATE}" ]]; then
		stepSkip="VM_STATE doesn't name the VM state script, which takes ${ARM64_BOX} for the step"; fEcho_Clean "SKIP: ${stepSkip}"; return 0
	fi
	ver="$(sed -n '/^\[workspace\.package\]/,/^\[/s/^version *= *"\(.*\)"/\1/p' "${root}/Cargo.toml")"
	name="tukzmon-${ver}-linux-arm64.deb"; deb="${root}/${PACKAGE_DIR}/${name}"; sums="${TMPDIR}/packages/tukzmon-${ver}-sha256sums.txt"
	[[ -z "${ver}" || ! -f "${sums}" ]] || want="$(awk -v n="${name}" '$2 == n { print $1 }' "${sums}")"
	if [[ -z "${want}" ]]; then
		fEcho_Clean "this run made no arm64 .deb, according to the sums in ${sums#"${TMPDIR}/"}"
		((! handsOff)) || return 1
		stepSkip="no arm64 .deb from this run, since there's no arm64 build"; fEcho_Clean "SKIP: ${stepSkip}"; return 0
	fi
	[[ ! -f "${deb}" ]] || got="$(sha256sum < "${deb}")"
	[[ "${got%% *}" == "${want}" ]] || { fEcho_Clean "${deb#"${root}/"} isn't the one this run made, according to its sum"; return 1; }
	mkdir -p -- "${out}" || return 1
	fEcho_Clean "${VM_STATE##*/} wrap ${ARM64_BOX} -- cicd/utility/arm64-box.bash ${deb#"${root}/"}"
	"${VM_STATE}" wrap "${ARM64_BOX}" --wait "${ARM64_BOX_WAIT}" --why "${projectName}: the arm64 .deb on ${ARM64_BOX}" -- \
		env ARM64_BOX_SSH="${ARM64_BOX_SSH}" ARM64_BOX_ROOT_SSH="${ARM64_BOX_ROOT_SSH}" nice -n 19 "${here}/utility/arm64-box.bash" "${deb}" "${out}" || rc=$?
	if [[ ! -e "${out}/ran" ]]; then
		## 1 is an up that gave up, and 3 a place still in line.
		[[ "${rc}" == 1 || "${rc}" == 3 ]] || { fEcho_Clean "${VM_STATE##*/} wrap exited ${rc} without running the check"; return 1; }
		stepSkip="${ARM64_BOX} wasn't there, or was held past ${ARM64_BOX_WAIT} s (wrap exited ${rc})"; fEcho_Clean "SKIP: ${stepSkip}"; return 0
	fi
	if [[ "${rc}" == 3 ]]; then stepSkip="${ARM64_BOX} doesn't answer ssh"; return 0; fi
	return "${rc}"
}

## Runs the tests under ASan and LSan on the pinned nightly, with std built
## too. The target is named so the flags don't apply to build scripts. clang
## builds the C++ with UBSan and the libstdc++ assertions as well. No test
## calls qt.cpp, so tukzmon-settings --snapshot runs it offscreen afterward.
## LSan reports at exit, so a leak fails a whole test binary. To find the
## test, rerun that binary with --test-threads=1 and a name filter.
fStepSanitizers() {
	local dir="${CARGO_TARGET_DIR:-${root}/target}/asan" cxx='' gccDir='' sym='' flags='' lib='' syms='' snap="${TMPDIR}/snapshot" pics=0
	local -a sanEnv=() runEnv=() target=(-Zbuild-std --target x86_64-unknown-linux-gnu)
	## Calling cargo through rustup would install a missing toolchain on the
	## spot, so the toolchain list is checked first.
	if [[ "$(rustup toolchain list 2> /dev/null || true)" != *"${RUST_NIGHTLY}-"* ]]; then
		fEcho_Clean "${RUST_NIGHTLY} isn't installed, so run rustup toolchain install ${RUST_NIGHTLY} --profile minimal --component rust-src"
		((! handsOff)) || return 1
		fEcho_Clean "WARNING: nothing was sanitized"; return 0
	fi
	## rustc's ASan runtime has no UBSan C++ part, so the vptr check won't link.
	flags="-fsanitize=address,undefined -fno-sanitize=vptr -fno-sanitize-recover=all -fno-omit-frame-pointer -D_GLIBCXX_ASSERTIONS -g"
	for cxx in clang++-{30..14} clang++; do command -v "${cxx}" > /dev/null 2>&1 && break; done
	## clang picks the newest GCC it finds, which may not have the C++ headers,
	## so then it's pointed at g++'s.
	if ! printf '#include <algorithm>\n' | "${cxx}" -x c++ -fsyntax-only - > /dev/null 2>&1; then
		gccDir="$(g++ -print-libgcc-file-name 2> /dev/null || true)"
		gccDir="--gcc-install-dir=${gccDir%/*}"
		if ! printf '#include <algorithm>\n' | "${cxx}" "${gccDir}" -x c++ -fsyntax-only - > /dev/null 2>&1; then
			fEcho_Clean "no clang++ here that builds C++ (tried ${cxx})"
			((! handsOff)) || return 1
			fEcho_Clean "WARNING: nothing was sanitized"; return 0
		fi
		flags+=" ${gccDir}"
	fi
	for sym in llvm-symbolizer-{30..14} llvm-symbolizer; do command -v "${sym}" > /dev/null 2>&1 && break; done
	sym="$(command -v "${sym}" 2> /dev/null || true)"
	sanEnv=(RUSTFLAGS="-Zsanitizer=address -Cforce-frame-pointers=yes"
		"CC_x86_64_unknown_linux_gnu=${cxx/clang++/clang}" "CXX_x86_64_unknown_linux_gnu=${cxx}"
		"CFLAGS_x86_64_unknown_linux_gnu=${flags}" "CXXFLAGS_x86_64_unknown_linux_gnu=${flags}")
	## No test exits 77, so a sanitizer report can't pass for a failed test.
	## The suppressions load for the tests too, so a planted leak shows they
	## don't hide any of ours.
	runEnv=(ASAN_OPTIONS="detect_leaks=1:exitcode=77:strict_string_checks=1:check_initialization_order=1${sym:+:external_symbolizer_path=${sym}}"
		LSAN_OPTIONS="exitcode=77:suppressions=${root}/${LSAN_SUPP}:print_suppressions=0"
		UBSAN_OPTIONS="print_stacktrace=1:halt_on_error=1" G_SLICE=always-malloc G_DEBUG=gc-friendly)
	fEcho_Clean "cargo +${RUST_NIGHTLY} test --workspace ${target[*]} -j ${jobs} -- --test-threads ${jobs}, in ${dir#"${root}/"}"
	## The tests step showed the passes, so only the rest shows here.
	env -u DISPLAY -u WAYLAND_DISPLAY -u CARGO_TERM_QUIET "${sanEnv[@]}" "${runEnv[@]}" cargo "+${RUST_NIGHTLY}" test --workspace "${locked[@]}" "${target[@]}" \
		--target-dir "${dir}" -j "${jobs}" -- --test-threads "${jobs}" 2>&1 \
		| "${here}/utility/test-ids.bash" annotate | awk '/^PASS / { n++; next } { print } END { printf "%d test(s) passed under ASan\n", n }' || return 1

	fEcho_Clean "tukzmon-settings --snapshot, offscreen"
	env "${sanEnv[@]}" cargo "+${RUST_NIGHTLY}" build -p tukzmon-settings "${locked[@]}" "${target[@]}" --target-dir "${dir}" -j "${jobs}" || return 1
	## The C++ library has to have the sanitizer calls, or qt.cpp went unchecked.
	lib="$(find "${dir}/x86_64-unknown-linux-gnu/debug/build" -name libtukzmon-settings-qt.a -printf '%T@ %p\n' 2> /dev/null | sort -n | tail -n 1)"
	lib="${lib#* }"
	syms="$(nm -u -- "${lib}" 2> /dev/null || true)"
	if [[ "${syms}" != *__asan_report_* || "${syms}" != *__ubsan_handle_* ]]; then
		fEcho_Clean "${lib:-libtukzmon-settings-qt.a} has no ASan or UBSan calls, so qt.cpp would go unchecked"; return 1
	fi
	mkdir -p -- "${snap}/config" "${snap}/data" || return 1
	env -u DISPLAY -u WAYLAND_DISPLAY "${runEnv[@]}" QT_QPA_PLATFORM=offscreen XDG_CONFIG_HOME="${snap}/config" XDG_DATA_HOME="${snap}/data" \
		"${dir}/x86_64-unknown-linux-gnu/debug/tukzmon-settings" --snapshot "${snap}/tab.png" 2>&1 || return 1
	pics="$(find "${snap}" -maxdepth 1 -name 'tab-*.png' | wc -l)"
	((pics > 0)) || { fEcho_Clean "--snapshot drew nothing, so qt.cpp went unchecked"; return 1; }
	fEcho_Clean "sanitizers: nothing reported, and ${pics} snapshot(s) drawn"
}

## Lists the tests of each of MIRI_TARGETS into DIR/list, a line per Miri as
## "NUM PKG KIND [--part I/K] NAME...", longest first, so the long ones don't
## start late and leave one slot busy for hours at the end. A module's time is
## from the newest log in PAST that has it, its CPU time where the log gives
## one, since load sets the wall time. A module with no time yet goes first,
## by test count, as every module does with no log. One that took over
## MIRI_SPLIT_MINUTES is split into enough Miris, every Kth test each, to
## take about that long. A filtered run's log is left out. The test count
## goes into DIR/count. A module in MIRI_SKIP isn't listed. A target that won't build or list fails the call,
## with its errors, once every target has had its try. fStepMiri calls it,
## and it reads fStepMiri's miriEnv.
fMiriList() {   ## fMiriList DIR [PAST]
	local dir="$1" past="${2:-}" sel pkg kind i=0 code bad=0 skip s sp sm
	local -a pastLogs=()
	: > "${dir}/modules" || return 1
	for sel in "${MIRI_TARGETS[@]}"; do
		read -r pkg kind <<< "${sel}"
		i=$((i + 1)); code=0; skip=''
		for s in "${MIRI_SKIP[@]}"; do read -r sp sm <<< "${s}"; [[ "${sp}" != "${pkg}" ]] || skip+=" ${sm}"; done
		env -u DISPLAY -u WAYLAND_DISPLAY "${miriEnv[@]}" cargo "+${RUST_NIGHTLY}" miri test -q "${locked[@]}" -p "${pkg}" "${kind}" -- --list --format terse \
			> "${dir}/target-${i}.out" 2> "${dir}/target-${i}.err" || code=$?
		if ((code != 0)); then
			cat -- "${dir}/target-${i}.err"
			fEcho_Clean "couldn't list the tests of ${sel} under Miri, exit ${code}"; bad=1; continue
		fi
		awk -v sel="${sel}" -v want="${TUKZMON_MIRI_FILTER:-}" -v skip="${skip}" '
			BEGIN { split(skip, a, " "); for (j in a) out[a[j]] = 1 }
			!/: test$/ { next }
			{ t = $0; sub(/: test$/, "", t); top = t; sub(/::.*/, "", top) }
			top in out { next }
			want != "" && !index(t, want) { next }
			{ m = t; sub(/::[^:]+$/, "", m); if (m == t) m = ""; if (!(m in names)) order[++k] = m; names[m] = names[m] " " t; count[m]++ }
			END { for (i = 1; i <= k; i++) print count[order[i]], sel names[order[i]] }' "${dir}/target-${i}.out" >> "${dir}/modules" || return 1
	done
	((! bad)) || return 1
	[[ -z "${past}" || ! -d "${past}" ]] || mapfile -t pastLogs < <(find "${past}" -maxdepth 1 -type f -name 'miri_*.log' | sort -r)
	## A log names its crate only on each Miri's Running line, as a path that
	## ends in the crate with - as _ and a hash. "tests" is a module of more
	## than one crate, so the crate is part of the key.
	awk -v cap="${MIRI_SPLIT_MINUTES:-240}" -v mods="${dir}/modules" '
		function crateOf(p) { gsub(/_/, "-", p); return p }
		function minutes(s,  a) { split(s, a, /[ms]/); return a[1] + a[2] / 60 }
		FNR == 1 { f++; crate = "" }
		FILENAME != mods && /^## filter/ { skipped[f] = 1; next }
		FILENAME != mods && / Running / { crate = $NF; sub(/\)$/, "", crate); sub(/.*\//, "", crate); sub(/-[0-9a-f]+$/, "", crate); crate = crateOf(crate); next }
		FILENAME != mods && /^## / {
			line = substr($0, 4); i = index(line, ": "); if (!i) next
			key = crate " " substr(line, 1, i - 1)
			if (match(line, /CPU [0-9]+m [0-9]+s/)) t = minutes(substr(line, RSTART + 4, RLENGTH - 4))
			else if (match(line, /[0-9]+m [0-9]+s/)) t = minutes(substr(line, RSTART, RLENGTH))
			else next
			took[f, key] += t; next
		}
		FILENAME != mods { next }
		{
			m = $4; if (sub(/::[^:]+$/, "", m) == 0) m = $2 " top level"
			key = crateOf($2) " " m; known = 0
			for (g = 1; g < f; g++) if (!(g in skipped) && ((g, key) in took)) { known = 1; t = took[g, key]; break }
			k = 1
			if (known && t > cap) { k = int(t / cap); if (k * cap < t) k++ }
			if (k > $1) k = $1
			for (p = 1; p <= k; p++) {
				names = ""; c = 0
				for (j = 3 + p; j <= NF; j += k) { names = names " " $j; c++ }
				printf "%d %.3f %d %s %s%s%s\n", !known, (known ? t / k : $1), c, $2, $3, (k > 1 ? " --part " p "/" k : ""), names
			}
		}' "${pastLogs[@]}" "${dir}/modules" > "${dir}/plan" || return 1
	sort -s -k1,1nr -k2,2gr -- "${dir}/plan" | awk '{ n += $3; sub(/^[^ ]+ [^ ]+ [^ ]+ /, ""); printf "%04d %s\n", NR, $0 } END { print n + 0 > "/dev/stderr" }' > "${dir}/list" 2> "${dir}/count"
}

## Runs the tests under Miri on the same nightly, with isolation off, since
## the collectors and the history file read the host's files and clock. Miri
## runs a test binary on one core, so each module gets a Miri of its own
## through miri-group.bash, or a few for a long one, the step's jobs at a time. A Miri per test would
## parse the settings spec every time, at minutes each. A test Miri can't
## run, such as one that calls C, gets cfg_attr(miri, ignore) with the
## reason. One that slips through fails, and a new Miri runs the tests after
## it, so one run finds them all. TUKZMON_MIRI_FILTER runs only the tests whose names contain it,
## such as to rerun one that failed. A module past MIRI_MINUTES fails and
## names the test it was on. timeout signals the whole process group, so the
## miri under cargo stops too.
fStepMiri() {
	local dir="${CARGO_TARGET_DIR:-${root}/target}" logs="${TMPDIR}/miri" art="${root}/${MIRI_DIR}" stamp='' skipped='' n=0 rc=0
	local -a miriEnv=()
	if [[ "$(rustup toolchain list 2> /dev/null || true)" != *"${RUST_NIGHTLY}-"* ]] \
		|| [[ "$(rustup component list --installed --toolchain "${RUST_NIGHTLY}" 2> /dev/null || true)" != *miri* ]]; then
		fEcho_Clean "${RUST_NIGHTLY} with miri isn't installed, so run rustup toolchain install ${RUST_NIGHTLY} --profile minimal --component rust-src,miri"
		((! handsOff)) || return 1
		fEcho_Clean "WARNING: nothing ran under Miri"; return 0
	fi
	## Miri gets its own sysroot, kept with the build, so a run doesn't rebuild
	## it. Miri rounds ln and friends a little differently each call, so without
	## deterministic floats the same axis worked out twice wouldn't compare
	## equal, as it does on the box.
	miriEnv=("MIRI_SYSROOT=${dir}/miri-sysroot" "MIRIFLAGS=-Zmiri-disable-isolation -Zmiri-deterministic-floats")
	mkdir -p -- "${logs}" || return 1
	fEcho_Clean "cargo +${RUST_NIGHTLY} miri setup, in ${dir#"${root}/"}/miri-sysroot"
	env "${miriEnv[@]}" cargo "+${RUST_NIGHTLY}" miri setup > "${logs}/setup.log" 2>&1 || { cat -- "${logs}/setup.log"; return 1; }
	fEcho_Clean "cargo +${RUST_NIGHTLY} miri test --no-run -j ${jobs}"
	env -u DISPLAY -u WAYLAND_DISPLAY "${miriEnv[@]}" cargo "+${RUST_NIGHTLY}" miri test --workspace "${locked[@]}" --no-run -j "${jobs}" || return 1
	fMiriList "${logs}" "${art}" || return 1
	if ((${#MIRI_SKIP[@]})); then printf -v skipped '%s, ' "${MIRI_SKIP[@]}"; fEcho_Clean "left out of Miri, per MIRI_SKIP: ${skipped%, }"; fi
	read -r n < "${logs}/count" || n=0
	[[ -z "${TUKZMON_MIRI_FILTER:-}" ]] || fEcho_Clean "only the tests with '${TUKZMON_MIRI_FILTER}' in their name"
	((n > 0)) || { fEcho_Clean "Miri found no tests"; return 1; }
	fEcho_Clean "${n} test(s) in $(wc -l < "${logs}/modules") module(s), as $(wc -l < "${logs}/list") Miri(s), longest first by the last log, ${jobs} at a time, ${MIRI_MINUTES} min at most each"
	env -u DISPLAY -u WAYLAND_DISPLAY -u CARGO_TERM_QUIET "${miriEnv[@]}" NIGHTLY="${RUST_NIGHTLY}" LOCKED="${locked[*]}" MINUTES="${MIRI_MINUTES}" \
		xargs -P "${jobs}" -L 1 bash "${here}/utility/miri-group.bash" "${logs}" < "${logs}/list" || rc=1
	## Kept, since a failure hours in is no use once the run folder is gone.
	stamp="$(printf '%(%Y%m%d-%H%M%S)T' -1)"
	mkdir -p -- "${art}" || return 1
	## A filtered run's times aren't its modules' whole times, so fMiriList
	## leaves its log out.
	{ [[ -z "${TUKZMON_MIRI_FILTER:-}" ]] || printf '## filter: %s\n' "${TUKZMON_MIRI_FILTER}"; cat -- "${logs}"/[0-9]*.log; } | "${here}/utility/test-ids.bash" annotate > "${art}/miri_${stamp}.log" || rc=1
	awk '
		/^PASS / { n++; next }
		/^ *(Running|Finished|Blocking waiting for file lock) |^running [0-9]+ tests?$|^test result: ok\.|has been running for over 60 seconds$|^## |^$/ { next }
		/^FAIL / { bad++ }
		{ print }
		END { printf "%d test(s) passed under Miri%s\n", n, bad ? ", " bad " failed" : "" }' "${art}/miri_${stamp}.log"
	## The rotation may add a tag to the name, such as _first.
	fEcho_Clean "log: ${MIRI_DIR}/miri_${stamp}*.log, with each module's time"
	gfs_rotate "${art}" miri log > /dev/null 2>&1 || true
	return "${rc}"
}

## Runs the soak test, core/tests/soak.rs, which runs the panel's work over
## days of skipped clock. It fails when the heap at round 2N is past round N's
## by more than its margin. It's a plain debug build, since ASan's allocator
## would hide the heap from dhat. The report, and dhat's profile on a failure,
## are kept in SOAK_DIR.
fStepSoak() {
	local out="${TMPDIR}/soak" art="${root}/${SOAK_DIR}" stamp='' rc=0
	mkdir -p -- "${out}" || return 1
	fEcho_Clean "cargo test -p tukzmon-core --test soak -j ${jobs} -- --ignored"
	env -u DISPLAY -u WAYLAND_DISPLAY -u CARGO_TERM_QUIET TUKZMON_SOAK_DIR="${out}" cargo test -p tukzmon-core --test soak "${locked[@]}" -j "${jobs}" \
		-- --ignored --test-threads 1 2>&1 | "${here}/utility/test-ids.bash" annotate || rc=1
	[[ -f "${out}/soak-heap.txt" ]] || { fEcho_Clean "the soak test wrote no report"; return 1; }
	tail -n 1 -- "${out}/soak-heap.txt"
	stamp="$(printf '%(%Y%m%d-%H%M%S)T' -1)"
	mkdir -p -- "${art}" || return 1
	cp -- "${out}/soak-heap.txt" "${art}/soak_${stamp}.log" || return 1
	## The rotation may add a tag to the name, such as _first.
	fEcho_Clean "report: ${SOAK_DIR}/soak_${stamp}*.log"
	if [[ -f "${out}/soak-heap.json" ]]; then
		cp -- "${out}/soak-heap.json" "${art}/soak_${stamp}.json" || return 1
		fEcho_Clean "dhat's profile: ${SOAK_DIR}/soak_${stamp}*.json, for dh_view.html, sorted by At t-end"
	fi
	gfs_rotate "${art}" soak log > /dev/null 2>&1 || true
	gfs_rotate "${art}" soak json > /dev/null 2>&1 || true
	return "${rc}"
}

## Runs the window soak, which drives tukzmon-settings' window off screen
## through its live graphs over days of skipped clock, tabs, a slider, a
## color, Randomize, the color picker, and saves. It fails when the heap at
## round 2N is past round N's by more than its margin. It runs under
## heaptrack, so a failure shows where the heap went. The report and
## heaptrack's summary are kept in SOAK_DIR, with heaptrack's recording on a
## failure.
fStepWindowSoak() {
	local out="${TMPDIR}/window-soak" art="${root}/${SOAK_DIR}" stamp='' bin='' rec='' ext='' rc=0
	local test="bridge::tests::heap_stops_growing"
	local -a wrap=()
	mkdir -p -- "${out}" || return 1
	fEcho_Clean "cargo test -p tukzmon-settings --bins --no-run -j ${jobs}"
	bin="$(cargo test -p tukzmon-settings --bins "${locked[@]}" -j "${jobs}" --no-run --message-format=json 2> "${out}/build.log" \
		| sed -n '/"kind":\["bin"\]/{/"test":true/s/.*"executable":"\([^"]*\)".*/\1/p}' | tail -n 1)" || true
	[[ -n "${bin}" && -x "${bin}" ]] || { cat -- "${out}/build.log"; fEcho_Clean "cargo gave no test binary for tukzmon-settings"; return 1; }
	if command -v heaptrack > /dev/null 2>&1; then wrap=(heaptrack -o "${out}/heaptrack")
	else fEcho_Clean "WARNING: heaptrack isn't installed, so the heap is read without any record of where it went"; fi
	fEcho_Clean "${wrap[0]:+heaptrack }${bin##*/} --ignored --exact ${test##*::}"
	## A Running line like cargo's, so test-ids.bash finds the test's ID by its
	## crate. Qt prints warnings between libtest's "test X ... " and its
	## result, so stderr is kept apart and shown only on a failure.
	{ printf '     Running unittests src/main.rs (%s)\n' "${bin}"
		env -u DISPLAY -u WAYLAND_DISPLAY QT_QPA_PLATFORM=offscreen TUKZMON_SOAK_DIR="${out}" XDG_CONFIG_HOME="${out}/config" XDG_DATA_HOME="${out}/data" \
			"${wrap[@]}" "${bin}" --ignored --exact "${test}" --test-threads 1 2> "${out}/stderr.log"
	} | "${here}/utility/test-ids.bash" annotate || rc=1
	((! rc)) || tail -n 200 -- "${out}/stderr.log"
	[[ -f "${out}/window-soak-heap.txt" ]] || { fEcho_Clean "the window soak wrote no report"; return 1; }
	tail -n 1 -- "${out}/window-soak-heap.txt"
	stamp="$(printf '%(%Y%m%d-%H%M%S)T' -1)"
	mkdir -p -- "${art}" || return 1
	cp -- "${out}/window-soak-heap.txt" "${art}/window-soak_${stamp}.log" || return 1
	## heaptrack.gz or heaptrack.zst, as heaptrack was built
	rec="$(compgen -G "${out}/heaptrack.*" | head -n 1 || true)"; ext="${rec##*.}"
	if [[ -n "${rec}" ]]; then
		{ printf '\nheaptrack_print, the 10 biggest peaks:\n'; heaptrack_print -f "${rec}" -p -a 0 -T 0 -n 10 -s 2 2>&1 || true; } >> "${art}/window-soak_${stamp}.log"
		grep -E '^(peak heap memory consumption|total memory leaked)' -- "${art}/window-soak_${stamp}.log" || true
		if ((rc)); then
			cp -- "${rec}" "${art}/window-soak_${stamp}.${ext}" || return 1
			fEcho_Clean "heaptrack's recording: ${SOAK_DIR}/window-soak_${stamp}*.${ext}, for heaptrack_gui"
		fi
	elif ((${#wrap[@]})); then fEcho_Clean "heaptrack wrote no recording"; rc=1; fi
	## The rotation may add a tag to the name, such as _first.
	fEcho_Clean "report: ${SOAK_DIR}/window-soak_${stamp}*.log"
	gfs_rotate "${art}" window-soak log > /dev/null 2>&1 || true
	gfs_rotate "${art}" window-soak gz > /dev/null 2>&1 || true
	gfs_rotate "${art}" window-soak zst > /dev/null 2>&1 || true
	return "${rc}"
}

## Runs CodeQL over the Rust and the C++, per CODEQL_SUITES. The tree is
## copied to a clean folder with its crates vendored beside it, outside the
## source root, so they're read as libraries rather than scanned. The C++
## database comes from a build into an empty target dir, since a build with
## nothing to compile gives CodeQL no C++. codeql-report.py fails on a finding
## CODEQL_SUPP doesn't list, on a line there that matches nothing, and on a
## database without any of our code.
fStepCodeql() {
	local work="${TMPDIR}/codeql" art="${root}/${CODEQL_DIR}" src='' stamp='' entry='' lang='' suite='' rc=0 t0=0
	local -a files=() sarifs=() cqArgs=()
	if ! command -v codeql > /dev/null 2>&1; then
		fEcho_Clean "codeql isn't installed. The image has it, at the version config.bash pins"
		((! handsOff)) || return 1
		fEcho_Clean "WARNING: nothing was scanned"; return 0
	fi
	src="${work}/src"
	mkdir -p -- "${src}/.cargo" || return 1
	fTreeFiles files ':(exclude)assets/*' || return 1
	cp --parents -t "${src}" -- "${files[@]}" || return 1
	fEcho_Clean "cargo vendor, beside a copy of the tree in ${work#"${TMPDIR}/"}/"
	cargo vendor --quiet --locked --manifest-path "${src}/Cargo.toml" "${work}/vendor" > /dev/null || return 1
	printf '[source.crates-io]\nreplace-with = "vendored-sources"\n\n[source.vendored-sources]\ndirectory = "%s"\n' "${work}/vendor" > "${src}/.cargo/config.toml" || return 1
	cqArgs=(--threads "${jobs}" --ram "${CODEQL_RAM_MB}")
	for entry in "${CODEQL_SUITES[@]}"; do
		lang="${entry%%|*}"; suite="${entry#*|}"; t0="${SECONDS}"
		case "${lang}" in
			rust) fEcho_Clean "codeql database create, rust, build mode none"
				(cd "${src}" && CARGO_TARGET_DIR="${work}/target-rust" codeql database create "${work}/db-rust" --language=rust --build-mode=none --source-root=. "${cqArgs[@]}") \
					> "${work}/db-rust.log" 2>&1 || rc=1 ;;
			cpp) fEcho_Clean "codeql database create, cpp, from cargo build -p tukzmon-settings into an empty target dir"
				(cd "${src}" && CARGO_TARGET_DIR="${work}/target-cpp" codeql database create "${work}/db-cpp" --language=cpp --source-root=. "${cqArgs[@]}" \
					--command="cargo build -p tukzmon-settings ${locked[*]} -j ${jobs}") > "${work}/db-cpp.log" 2>&1 || rc=1 ;;
			*) fEcho_Clean "CODEQL_SUITES: no database for ${lang}"; return 1 ;;
		esac
		((! rc)) || { tail -n 40 -- "${work}/db-${lang}.log"; fEcho_Clean "the ${lang} database failed"; return 1; }
		## A workspace that won't load still makes a database, of files read
		## with no names resolved, so its findings are noise.
		if [[ "${lang}" == rust ]] && grep -q ' ERROR ' "${work}/db-rust.log"; then
			grep ' ERROR ' "${work}/db-rust.log" | head -n 20
			fEcho_Clean "the rust extractor had errors, in ${work#"${TMPDIR}/"}/db-rust.log"; return 1
		fi
		fEcho_Clean "codeql database analyze, ${suite##*/}"
		codeql database analyze "${work}/db-${lang}" "${suite}" --format=sarif-latest --output="${work}/${lang}.sarif" "${cqArgs[@]}" \
			> "${work}/analyze-${lang}.log" 2>&1 || { tail -n 40 -- "${work}/analyze-${lang}.log"; fEcho_Clean "the ${lang} analysis failed"; return 1; }
		fEcho_Clean "${lang}: $(fMinSec $((SECONDS - t0)))"
		sarifs+=("${work}/${lang}.sarif")
	done
	stamp="$(printf '%(%Y%m%d-%H%M%S)T' -1)"
	mkdir -p -- "${art}" || return 1
	python3 -I "${here}/utility/codeql-report.py" --root "${src}" --supp "${root}/${CODEQL_SUPP}" "${sarifs[@]}" | tee "${art}/codeql_${stamp}.log" || rc=1
	for entry in "${sarifs[@]}"; do
		lang="${entry##*/}"; lang="${lang%.sarif}"
		cp -- "${entry}" "${art}/codeql-${lang}_${stamp}.sarif" || return 1
		gfs_rotate "${art}" "codeql-${lang}" sarif > /dev/null 2>&1 || true
	done
	## The rotation may add a tag to the name, such as _first.
	fEcho_Clean "report: ${CODEQL_DIR}/codeql_${stamp}*.log, with the SARIF beside it"
	gfs_rotate "${art}" codeql log > /dev/null 2>&1 || true
	return "${rc}"
}

## Prints the Nix store volume's name for an image pin.
fNixStore() { printf '%s-nix-%s\n' "${projectName}" "$(printf '%s' "${1:?}" | git hash-object --stdin | cut -c1-12)"; }

## Prints the stores the checkouts of this clone pin, from each one's
## config.bash. Fails when git can't list the checkouts, so no store is
## mistaken for unused.
fNixStoresPinned() {
	local listed='' line='' pin=''
	listed="$(git worktree list --porcelain)" || return 1
	while IFS= read -r line; do
		[[ "${line}" == "worktree "* ]] || continue
		pin="$(grep -m 1 -E '^NIX_IMAGE=' -- "${line#worktree }/cicd/config.bash" 2> /dev/null || true)"
		pin="${pin#NIX_IMAGE=}"; pin="${pin//\"/}"
		[[ -z "${pin}" ]] || fNixStore "${pin}"
	done <<< "${listed}"
}

## Prints the volumes named that are this step's stores and aren't in KEEP.
## The project's other volumes aren't this step's to remove.
fNixStoresUnused() {   ## fNixStoresUnused KEEP VOLUME...
	local keep=" ${1} " v=''; shift
	for v in "$@"; do
		[[ "${v}" =~ ^${projectName}-nix-[0-9a-f]{12}$ && "${keep}" != *" ${v} "* ]] || continue
		printf '%s\n' "${v}"
	done
}

## Checks the flake's package with cicd/nix/check.bash in NIX_IMAGE. It runs
## as root there, so it gets a read-only copy of the tracked files and can't
## write anything here. The store is a volume named for the image, so a run
## reuses what the last one fetched, and a new pin starts a new store. A store
## is removed once no checkout of this clone pins it. Without docker the step
## is skipped with a warning.
fStepNix() {
	local why='' vol='' src="${runTmp}/nix-src" old='' keep=''
	local -a rm=(--rm) vols=()
	why="$(fCtrWhyNot)"
	if [[ -n "${why}" ]]; then fEcho_Clean "WARNING: ${why}, so the Nix package went unchecked"; return 0; fi
	ctrTouched=1
	vol="$(fNixStore "${NIX_IMAGE}")"
	## What nix takes from a git checkout: the tracked files, as they are now.
	mkdir -p -- "${src}" || return 1
	git ls-files -z | while IFS= read -r -d '' f; do [[ ! -e "${f}" ]] || printf '%s\0' "${f}"; done \
		| tar --null -T - -cf - | tar -xpf - -C "${src}" || return 1
	if keep="$(fNixStoresPinned)"; then
		mapfile -t vols < <(docker volume ls -q --filter "label=dev.project=${projectName}" 2> /dev/null || true)
		while IFS= read -r old; do
			[[ -n "${old}" && "${old}" != "${vol}" ]] || continue
			## Not -f, so a store a container still uses stays.
			if docker volume rm "${old}" > /dev/null 2>&1; then fEcho_Clean "removed ${old}, a store no checkout pins"; fi
		done < <(fNixStoresUnused "${keep//$'\n'/ }" "${vols[@]}")
	else
		fEcho_Clean "WARNING: git couldn't list the worktrees, so no older store was removed"
	fi
	if ! docker volume inspect "${vol}" > /dev/null 2>&1; then
		fEcho_Clean "${vol} is a new store, so the first build fetches about 5 GB"
		docker volume create --label "dev.project=${projectName}" --label "dev.run=${runName}" "${vol}" > /dev/null || return 1
	fi
	((! keepTemp)) || rm=()
	fEcho_Clean "in ${projectName}-${runName}-nix, from ${NIX_IMAGE}"
	docker run "${rm[@]}" --init -e TINI_KILL_PROCESS_GROUP=1 --name "${projectName}-${runName}-nix" "${ctrLabels[@]}" \
		--cpus "${jobs}" --cpu-shares 256 "${ctrMem[@]}" -v "${vol}:/nix" -v "${src}:/src:ro" \
		-e "TUKZMON_JOBS=${jobs}" -e "TUKZMON_NIX_CAP_MB=${NIX_STORE_CAP_MB}" \
		"${NIX_IMAGE}" nice -n 19 bash /src/cicd/nix/check.bash || return 1
}

## Runs the panel's tick under pprof's sampler, in a release build with the
## names kept. It runs on this box rather than in the image, since the tick
## reads this box's /proc and the report needs python3. The report is only a
## summary, so it can't fail the step. flame-report.py's --check marker is
## left alone.
fStepProfile() {
	local out="${TMPDIR}/profile" art="${root}/${PROFILE_DIR}" stamp=''
	mkdir -p -- "${out}" "${art}" || return 1
	fEcho_Clean "cargo build --profile profiling --features profiling -p tukzmon-core --example profile -j ${jobs}"
	cargo build --profile profiling --features profiling -p tukzmon-core --example profile "${locked[@]}" -j "${jobs}" || return 1
	fEcho_Clean "${PROFILE_ROUNDS} ticks under the sampler"
	env -u DISPLAY -u WAYLAND_DISPLAY "${hostTarget}/profiling/examples/profile" "${out}/flame.svg" "${PROFILE_ROUNDS}" || return 1
	stamp="$(printf '%(%Y%m%d-%H%M%S)T' -1)"
	cp -- "${out}/flame.svg" "${art}/flame_${stamp}.svg" || return 1
	gfs_rotate "${art}" flame svg > /dev/null 2>&1 || true
	## The rotation may add a tag to the name, such as _first.
	fEcho_Clean "flamegraph: ${PROFILE_DIR}/flame_${stamp}*.svg"
	fEcho_Clean
	if ! command -v python3 > /dev/null 2>&1; then fEcho_Clean "WARNING: python3 isn't installed, so there's no report on the flamegraph"; return 0; fi
	python3 -I "${here}/utility/flame-report.py" --dir "${art}" || fEcho_Clean "WARNING: flame-report.py couldn't read the flamegraph"
}

## Records the demo with utility/demo/demo-video.py from the host's release
## build, since it runs a real panel and window manager on a private Xvfb.
## It takes about 3 minutes.
fStepDemo() {
	local rel="${hostTarget}/release"
	local -a maps=()
	## The release step's flags, so neither build rebuilds the other's.
	fReleaseMaps maps || return 1
	fEcho_Clean "cargo build --release ${RELEASE_PACKAGES[*]} -p tukzmon-core --example demo-history -j ${jobs}"
	env "${maps[@]}" cargo build --release "${locked[@]}" "${RELEASE_PACKAGES[@]}" -j "${jobs}" || return 1
	env "${maps[@]}" cargo build --release "${locked[@]}" -p tukzmon-core --example demo-history -j "${jobs}" || return 1
	fEcho_Clean "cicd/utility/demo/demo-video.py --jobs ${jobs}"
	python3 -I "${here}/utility/demo/demo-video.py" --lib-dir "${rel}" --history-bin "${rel}/examples/demo-history" --jobs "${jobs}" || return 1
}

fStepDogfood() {
	fEcho_Clean "${DOGFOOD_CMD[*]}"
	"${root}/${DOGFOOD_CMD[0]}" "${DOGFOOD_CMD[@]:1}" || return 1
	fEcho_Clean "cicd/utility/dogfood-sync.bash"
	"${here}/utility/dogfood-sync.bash" "${hostTarget}/release" || return 1
}

## Prints the paths a step may change that the publish step commits. Format rewrites the sources and Demo the gif. Build is the run's first cargo build, so it's the one that brings Cargo.lock in line with the manifests, and a later step that changes it is building on a manifest edited since.
fPublishPaths() {   ## fPublishPaths FUNCTION
	case "$1" in
		fStepFormat) printf '%s\n' '*.rs' '*.cpp' '*.h' '*.py' ;;
		fStepBuild)  printf '%s\n' Cargo.lock ;;
		fStepDemo)   printf '%s\n' assets/demo.gif ;;
	esac
}

## Puts in the SUMS array the blob hash of each tracked path in the PATHS array, or - for one that's gone.
fBlobSums() {   ## fBlobSums SUMS PATHS
	local -n sums_fbs="$1" paths_fbs="$2"
	local -a present=() at=() hashes=()
	local i=0 j=0
	sums_fbs=()
	for i in "${!paths_fbs[@]}"; do
		sums_fbs[i]="-"
		[[ ! -f "${root}/${paths_fbs[i]}" ]] || { present+=("${paths_fbs[i]}"); at+=("${i}"); }
	done
	((${#present[@]})) || return 0
	mapfile -t hashes < <(git -C "${root}" hash-object -- "${present[@]}")
	wait "$!" || return 1
	((${#hashes[@]} == ${#present[@]})) || return 1
	for j in "${!at[@]}"; do sums_fbs[at[j]]="${hashes[j]}"; done
}

## Runs the command, then puts in runChanged each tracked file under the pathspecs that it changed, with the hash of what it left there. A file counts only when it matched HEAD before the step, or still had the bytes an earlier step of the run left. Anything else was edited by someone else, so it's never taken. Neither is Cargo.lock while a Cargo.toml has edits, since the lock then goes with a manifest Publish doesn't commit.
declare -A runChanged=()
fRunChanged() {   ## fRunChanged PATHSPEC... -- COMMAND...
	local -a specs=() list=() sums=()
	local -A before=()
	local rc=0 i=0 manifests=''
	while (($#)) && [[ "$1" != -- ]]; do specs+=("$1"); shift; done
	shift
	((${#specs[@]})) || { "$@"; return; }
	## A failed list would count someone else's edits as the run's, so it stops the step.
	mapfile -d '' list < <(git -C "${root}" diff -z --name-only HEAD -- "${specs[@]}")
	wait "$!" || { fEcho_Clean "git couldn't list the edits before the step"; return 1; }
	fBlobSums sums list || { fEcho_Clean "git couldn't hash the edits before the step"; return 1; }
	for i in "${!list[@]}"; do [[ "${runChanged["${list[i]}"]:-}" == "${sums[i]}" ]] || before["${list[i]}"]=1; done
	manifests="$(git -C "${root}" diff --name-only HEAD -- ':(glob)**/Cargo.toml')" || { fEcho_Clean "git couldn't list the Cargo.toml edits before the step"; return 1; }
	"$@" || rc=$?
	mapfile -d '' list < <(git -C "${root}" diff -z --name-only HEAD -- "${specs[@]}")
	wait "$!" || { fEcho_Clean "git couldn't list the edits after the step"; return 1; }
	fBlobSums sums list || { fEcho_Clean "git couldn't hash the edits after the step"; return 1; }
	for i in "${!list[@]}"; do [[ -n "${before["${list[i]}"]:-}" ]] || runChanged["${list[i]}"]="${sums[i]}"; done
	if [[ -n "${runChanged[Cargo.lock]:-}" ]]; then
		[[ -n "${manifests}" ]] || manifests="$(git -C "${root}" diff --name-only HEAD -- ':(glob)**/Cargo.toml')" || { fEcho_Clean "git couldn't list the Cargo.toml edits after the step"; return 1; }
		if [[ -n "${manifests}" ]]; then
			unset 'runChanged[Cargo.lock]'
			fEcho_Clean "Publish leaves out Cargo.lock, since a manifest has edits that aren't committed: $(printf '%s' "${manifests}" | tr '\n' ' ')"
		fi
	fi
	return "${rc}"
}

## Commits only the files in runChanged that still have the bytes the run left there, then syncs, so the push doesn't race upstream, and pushes. --only leaves anything else that's staged as it was.
fStepPublish() {
	local upstream='' out='' ahead=0 behind=0 i=0
	local -a list=() sums=() files=()
	if ((${#runChanged[@]})); then
		mapfile -d '' list < <(git -C "${root}" --literal-pathspecs diff -z --name-only HEAD -- "${!runChanged[@]}")
		wait "$!" || { fEcho_Clean "git couldn't list what the run changed"; return 1; }
		fBlobSums sums list || { fEcho_Clean "git couldn't hash what the run changed"; return 1; }
		for i in "${!list[@]}"; do
			if [[ "${sums[i]}" == "${runChanged["${list[i]}"]}" ]]; then files+=("${list[i]}")
			else fEcho_Clean "left out ${list[i]}, since it was edited after the step that changed it"; fi
		done
	fi
	if ((${#files[@]})); then
		mapfile -t files < <(printf '%s\n' "${files[@]}" | LC_ALL=C sort)
		fEcho_Clean "commit \"${publishMsg}\": ${files[*]}"
		git -C "${root}" --literal-pathspecs commit --quiet --only -m "${publishMsg}" -- "${files[@]}" || return 1
	else
		fEcho_Clean "this run changed nothing to commit"
	fi
	fStepSync || return 1
	upstream="$(git -C "${root}" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2> /dev/null || true)"
	[[ -n "${upstream}" ]] || return 0
	out="$(git -C "${root}" rev-list --left-right --count "HEAD...${upstream}")" || { fEcho_Clean "git couldn't count the commits ahead of ${upstream}"; return 1; }
	read -r ahead behind <<< "${out}"
	((ahead)) || { fEcho_Clean "nothing to push"; return 0; }
	fGitRemote -C "${root}" push --quiet "${upstream%%/*}" "HEAD:${upstream#*/}" || return 1
	fEcho_Clean "pushed ${ahead} commit(s) to ${upstream}"
}


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## In the image. fCtrStep starts this script again in a container, with the
## step to run in TUKZMON_IN_IMAGE. The temp folder, step lines and cleanup
## stay with the run outside.

if [[ -n "${TUKZMON_IN_IMAGE:-}" ]]; then
	[[ " ${CTR_STEPS[*]} " == *" ${TUKZMON_IN_IMAGE} "* ]] || fDie "no container step '${TUKZMON_IN_IMAGE}'"
	[[ "${TUKZMON_JOBS:-}" =~ ^[1-9][0-9]{0,3}$ ]] || fDie "TUKZMON_JOBS isn't a job count: '${TUKZMON_JOBS:-}'"
	jobs="${TUKZMON_JOBS}"
	export CARGO_BUILD_JOBS="${jobs}" RUST_TEST_THREADS="${jobs}"
	if "${TUKZMON_IN_IMAGE}"; then exit 0; fi
	exit 1
fi


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Machine use

## A runaway step has to die alone, before the OOM killer picks the desktop.
## Every container gets the memory cap with no swap and goes first in line for
## the OOM killer, and so does this run on the host, in a user scope. A step
## killed at the cap exits 137 and fails. No step needs more than the default,
## since the peaks seen up to 2026-11-08 were Miri 13.3 GB, Soak 11.3 GB, Nix
## 5.8 GB, and Packages 3.5 GB, page cache included. Sets memCap, empty for
## none, and fails on a bad CICD_MEM_CAP.
fMemCap() {
	local kb=''
	memCap="${CICD_MEM_CAP:-}"
	if [[ "${memCap}" == none ]]; then memCap=""; return 0; fi
	if [[ -z "${memCap}" ]]; then
		kb="$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo 2> /dev/null || true)"
		[[ "${kb}" =~ ^[0-9]{1,12}$ ]] || kb=0
		memCap=$((kb / 3 / 1048576)); ((memCap <= 32)) || memCap=32; ((memCap >= 4)) || memCap=4
		memCap+="g"
	fi
	## Matched, never read as arithmetic, so x[$(cmd)] can't run.
	[[ "${memCap}" =~ ^[1-9][0-9]{0,14}[kmgKMG]?$ ]] || return 1
	memCap="${memCap,,}"
}
memCap=""
fMemCap || fDie "CICD_MEM_CAP '${CICD_MEM_CAP:-}' isn't a size like 24g, or none"
## Every docker run takes these.
ctrMem=()
[[ -z "${memCap}" ]] || ctrMem=(--memory "${memCap}" --memory-swap "${memCap}" --oom-score-adj 1000)
## The whole run starts again once in the scope, so the host steps are capped.
## The containers are dockerd's children rather than ours, so they're capped
## separately. Without a user systemd, as on a bare CI runner, the run goes on
## without the scope. With OOMPolicy=continue, a step the kernel kills fails
## and cleanup still runs.
if [[ -n "${memCap}" && -z "${TUKZMON_MEM_SCOPE:-}" ]] && command -v choom > /dev/null 2>&1 \
	&& systemd-run --user --scope --quiet true > /dev/null 2>&1; then
	export TUKZMON_MEM_SCOPE="${memCap}"
	exec systemd-run --user --scope --quiet -p "MemoryMax=${memCap^^}" -p MemorySwapMax=0 -p OOMPolicy=continue \
		choom -n 1000 -- bash "${here}/${BASH_SOURCE[0]##*/}" "${cliArgs[@]}"
fi

## Children inherit both.
renice -n 19 -p "$$" > /dev/null 2>&1 || true
if command -v ionice > /dev/null 2>&1; then ionice -c 3 -p "$$" > /dev/null 2>&1 || true; fi

## Half the CPUs, or a quarter when the box is busy or the step is heavy, and
## never under 1. Sets jobs, heavyJobs, and loadNote, with jobs set to
## heavyJobs when given "heavy".
cores="$(nproc 2> /dev/null || echo 2)"
jobs=1; heavyJobs=1; loadNote=""
fJobs() {
	local load='' busy=0
	read -r load _ < /proc/loadavg || load=0
	## Load against half the CPUs, both in hundredths, with no float math.
	load="${load%%.*}${load#*.}"
	if (( 10#${load} > cores * 50 )); then busy=1; fi
	jobs=$((busy ? cores / 4 : cores / 2)); ((jobs >= 1)) || jobs=1
	heavyJobs=$((cores / 4)); ((heavyJobs >= 1)) || heavyJobs=1
	## A caller sharing the box can set a lower cap. Digits only, since it goes
	## into arithmetic.
	if [[ "${CICD_MAX_JOBS:-}" =~ ^[1-9][0-9]{0,3}$ ]]; then
		((jobs <= CICD_MAX_JOBS)) || jobs="${CICD_MAX_JOBS}"
		((heavyJobs <= CICD_MAX_JOBS)) || heavyJobs="${CICD_MAX_JOBS}"
	fi
	[[ "${1:-}" != heavy ]] || jobs="${heavyJobs}"
	printf -v loadNote '%s of %s CPUs, load %d.%02d' "${jobs}" "${cores}" $((10#${load} / 100)) $((10#${load} % 100))
	if ((busy)); then loadNote+=", busy"; fi
	if [[ "${1:-}" == heavy ]]; then loadNote+=", a heavy step"; fi
	export CARGO_BUILD_JOBS="${jobs}" RUST_TEST_THREADS="${jobs}"
}


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Temp folder and cleanup

source "${here}/utility/include/run-tmp.bash"
staleGone="$(fSweepStale)"
fRunTmpMake || fDie "couldn't make a temp folder under ${HOST_TEMP}/${projectName}"
export TMPDIR="${runTmp}" TEMP="${runTmp}" TMP="${runTmp}"
## Marked at the start, so a kept run that was killed is kept too.
((! keepTemp)) || : > "${runTmp}/keep"
runStamp="$(fPidStamp "$$")"

## Removes build output in the repo's target folder from an older toolchain or Cargo.lock, through utility/target-prune.bash. The pinned toolchain counts as current. An empty crate built with it gives the rustc value a unit built now gets, and its rustc -V is what an incremental session records.
fTargetPrune() {
	local probe="${runTmp}/rustc-probe" want='' hash='' ver='' real=''
	local -a keep=()
	[[ -n "${hostTarget:-}" && -d "${hostTarget}" ]] || return 0
	if [[ "${TUKZMON_TARGET_PRUNE:-1}" == 0 ]]; then fEcho_Clean "target: not pruned, since TUKZMON_TARGET_PRUNE is 0"; return 0; fi
	if [[ "${hostTarget}" != "${root}/target" ]]; then fEcho_Clean "target: ${hostTarget} isn't this repo's own target folder, so it's left alone"; return 0; fi
	real="$(realpath -e -- "${hostTarget}")" || return 0
	want="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "${root}/rust-toolchain.toml" 2> /dev/null || true)"
	local -a toolchain=(); [[ -z "${want}" ]] || toolchain=("RUSTUP_TOOLCHAIN=${want}")
	if mkdir -p -- "${probe}/src" && printf '[package]\nname = "probe"\nversion = "0.0.0"\nedition = "2021"\n\n[workspace]\n' > "${probe}/Cargo.toml" && : > "${probe}/src/lib.rs" \
		&& (cd "${probe}" && env "${toolchain[@]}" cargo build -q --offline --target-dir "${probe}/target" > /dev/null 2>&1); then
		## Either of cargo's 2 build layouts.
		hash="$(grep -oh '"rustc":[0-9]*' "${probe}"/target/debug/.fingerprint/*/*.json "${probe}"/target/debug/build/*/*/fingerprint/*.json 2> /dev/null | head -n 1 | cut -d : -f 2 || true)"
		ver="$(cd "${probe}" && env "${toolchain[@]}" rustc -V 2> /dev/null || true)"
	fi
	[[ -z "${hash}" ]] || keep+=(--rustc "${hash}")
	[[ "${ver}" != "rustc "?* ]] || keep+=(--version "${ver#rustc }")
	"${here}/utility/target-prune.bash" "${keep[@]}" "${real}" "${root}/Cargo.lock" || fEcho_Clean "target: the prune didn't finish cleanly"
}

runSaid=0; cleaned=0; ctrTouched=0
fCleanup() {
	local stopped=0 kb=''
	((cleaned)) && return 0
	cleaned=1
	trap '' INT TERM HUP
	((runSaid)) || printf '\n[ CICD ABORTED (stopped) ]\n' >&2
	stopped="$(fStopLeftovers "${runTmp}")"
	fSection "$(fNow): Cleanup"
	((stopped == 0)) || fEcho_Clean "stopped ${stopped} process(es) still running from this run's temp folder"
	((! ctrTouched)) || fCtrCleanup
	fTargetPrune
	((staleGone == 0)) || fEcho_Clean "removed ${staleGone} stale run folder(s)"
	if ((keepTemp)); then
		fEcho_Clean "kept the temp folder: ${runTmp}"
	else
		kb="$(du -sk -- "${runTmp}" 2> /dev/null | cut -f1 || true)"
		if fSafeRm "${runTmp}"; then fEcho_Clean "removed this run's temp folder, about $(( (${kb:-0} + 512) / 1024 )) MB"; fi
	fi
}
trap 'fCleanup; fEcho_Clean' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
trap 'rc=$?; runSaid=1; printf "\n[ CICD ABORTED (exit %s) at line %s: %s ]\n" "${rc}" "${LINENO}" "${BASH_COMMAND}" >&2; exit "${rc}"' ERR


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Container. The image is built from CTR_DIR, and the CTR_STEPS run in it as
## this script again. Everything here gets the project's and the run's
## labels, and cleanup touches nothing without them.

runName="${runTmp##*/}"
ctrOn=0; ctrPassed=0; ctrTag=""
## The container gets its own target and cargo home. The paths inside differ
## from the host's, so sharing target/ would rebuild everything each time a
## run switched sides.
## docker reads a relative -v source as a named volume.
hostTarget="${CARGO_TARGET_DIR:-${root}/target}"
[[ "${hostTarget}" == /* ]] || hostTarget="${root}/${hostTarget}"
ctrBase="${hostTarget}/container"
## dev.pid is the run's "<pid> <start time>", so a later run can tell it's gone.
ctrLabels=(--label "dev.project=${projectName}" --label "dev.run=${runName}" --label "dev.pid=${runStamp}")

## Prints why docker can't be used, or nothing. A docker without a daemon
## behind it counts as missing. The timeout is for a DOCKER_HOST that never
## replies.
fCtrWhyNot() {
	local -a limit=()
	if [[ "$(uname -m)" != x86_64 ]]; then echo "the image is x86_64 only"; return 0; fi
	command -v docker > /dev/null 2>&1 || { echo "there's no docker here"; return 0; }
	if command -v timeout > /dev/null 2>&1; then limit=(timeout 30); fi
	"${limit[@]}" docker info > /dev/null 2>&1 || echo "docker doesn't respond"
	return 0
}

## True while the run behind a container is still going. It checks the
## dev.pid label, or the run folder for a container made before that label.
fCtrRunLive() {   ## fCtrRunLive RUN STAMP
	if [[ -n "${2}" ]]; then fStampLive "${2}"; return; fi
	[[ -n "${1}" ]] && fRunLive "${HOST_TEMP}/${projectName}/${1}"
}

## Lists the project's containers other than this run's, one "id|run|stamp" a line.
fCtrOthers() {
	docker ps -a --filter "label=dev.project=${projectName}" --format '{{.ID}}|{{.Label "dev.run"}}|{{.Label "dev.pid"}}' 2> /dev/null \
		| awk -F'|' -v me="${runName}" '$2 != me' || true
}

## Stops and removes containers whose run is gone, such as after a kill -9,
## unless their run folder is kept. Then it sweeps run folders again, since a
## container or the gone run's docker client can keep a folder from the first
## sweep.
fCtrSweepGone() {
	local id='' run='' stamp='' n=0 left=0
	local -a gone=() runs=()
	local -A inUse=()
	while IFS='|' read -r id run stamp; do
		[[ -n "${id}" ]] || continue
		! fCtrRunLive "${run}" "${stamp}" || continue
		[[ -z "${run}" || ! -e "${HOST_TEMP}/${projectName}/${run}/keep" ]] || continue
		gone+=("${id}"); [[ -z "${run}" ]] || runs+=("${run}")
	done < <(fCtrOthers)
	if ((${#gone[@]})); then
		docker stop -t 5 "${gone[@]}" > /dev/null 2>&1 || true
		docker rm "${gone[@]}" > /dev/null 2>&1 || true
		fEcho_Clean "stopped and removed ${#gone[@]} container(s) whose run is gone"
	fi
	## The gone run's docker client outlives its container by a moment.
	for n in {1..25}; do
		((${#runs[@]})) || break
		left=0; fRunsInUse inUse
		for run in "${runs[@]}"; do [[ -z "${inUse[${run}]:-}" ]] || left=1; done
		((left)) || break
		sleep 0.2
	done
	n="$(fSweepStale)"
	staleGone=$((staleGone + n))
}

## Prints the name of another live run of the project, or nothing. A run
## counts when it has a run folder here or a container, which catches one with
## another temp root. The run that started this one, such as the pre-push
## hook, doesn't count.
fOtherRun() {
	local d='' id='' run='' stamp=''
	for d in "${HOST_TEMP}/${projectName}"/*_[0-9][0-9][0-9]; do
		[[ "${d}" != "${runTmp}" && -d "${d}" ]] || continue
		! fRunAbove "${d}" || continue
		if fRunLive "${d}"; then echo "${d##*/}"; return 0; fi
	done
	while IFS='|' read -r id run stamp; do
		[[ -n "${id}" ]] || continue
		if fCtrRunLive "${run}" "${stamp}"; then echo "${run:-${id}}"; return 0; fi
	done < <(fCtrOthers)
}

## Copies the recipe to DIR and sets ctrTag from a hash of it and the build
## args, so an edit to any of them means a new image.
fCtrContext() {   ## fCtrContext DIR
	local ctx="$1" f
	local -a ctxFiles=()
	mkdir -p -- "${ctx}" || return 1
	cp -p -- "${root}/${CTR_DIR}"/* "${ctx}/" || return 1
	for f in "${CTR_CONTEXT_EXTRA[@]}"; do cp -p -- "${root}/${f}" "${ctx}/" || return 1; done
	mapfile -t ctxFiles < <(cd "${ctx}" && find . -type f | LC_ALL=C sort)
	ctrTag="${CTR_IMAGE}:$({ (cd "${ctx}" && for f in "${ctxFiles[@]}"; do echo "${f}"; cat "${f}"; done); printf 'build-arg %s\n' "${CTR_BUILD_ARGS[@]}"; } | git hash-object --stdin | cut -c1-12)"
}

## Starts every container but Nix's. nice on the client doesn't apply inside a
## container, so each one gets the run's job count at a low CPU share, and the
## ones that build run nice inside too. ctrMem has the memory cap. The init
## passes a Ctrl+C to the whole group inside, or cargo would run on to the end.
fCtrRun() {   ## fCtrRun STEP DOCKER_RUN_ARG...
	local step="$1"
	local -a rm=(--rm)
	shift
	((! keepTemp)) || rm=()
	docker run "${rm[@]}" --init -e TINI_KILL_PROCESS_GROUP=1 --name "${projectName}-${runName}-${step}" "${ctrLabels[@]}" \
		--cpus "${jobs}" --cpu-shares 256 "${ctrMem[@]}" --user "$(id -u):$(id -g)" "$@"
}

## Builds the image when this recipe has none, checks that it runs the pinned
## rustc, and fills its cargo home for the offline steps. Anything that goes
## wrong gets one line, and the run goes on on the host.
fStepImage() {
	local why='' have='' want='' got='' ch="${ctrBase}/cargo-home" i arg
	local -a inside=() buildArgs=()
	why="$(fCtrWhyNot)"
	if [[ -n "${why}" ]]; then fEcho_Clean "${why}, so this run is on the host"; return 0; fi
	ctrTouched=1
	fCtrSweepGone
	fCtrContext "${runTmp}/ctx" || { fEcho_Clean "couldn't copy the image's recipe, so this run is on the host"; return 0; }
	if docker image inspect "${ctrTag}" > /dev/null 2>&1; then
		fEcho_Clean "${ctrTag} is here"
	else
		fEcho_Clean "building ${ctrTag}, which takes several minutes the first time"
		## dev.built orders the tags for cleanup. Created can't, since a build
		## from cache gives every tag the same one.
		buildArgs=(); for arg in "${CTR_BUILD_ARGS[@]}"; do buildArgs+=(--build-arg "${arg}"); done
		if ! docker build --progress=plain "${ctrLabels[@]}" --label "dev.built=${EPOCHSECONDS}" "${buildArgs[@]}" -t "${ctrTag}" "${runTmp}/ctx" > "${runTmp}/image-build.log" 2>&1; then
			tail -n 25 "${runTmp}/image-build.log"
			fEcho_Clean "couldn't build ${ctrTag}, so this run is on the host"
			return 0
		fi
		fEcho_Clean "built ${ctrTag}"
	fi
	want="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "${root}/rust-toolchain.toml")"
	have="$(fCtrRun check --network none -e HOME=/tmp "${ctrTag}" rustc --version 2>&1 || true)"
	if [[ "${have}" != "rustc ${want} "* ]]; then
		fEcho_Clean "${ctrTag} says '${have}', not rustc ${want}, so this run is on the host"
		return 0
	fi
	ctrPassed=1
	mkdir -p -- "${ch}" "${ctrBase}/target" "${runTmp}/home" || return 1
	want="$(sha256sum < "${root}/Cargo.lock" | cut -c1-16) ${ctrTag}"
	{ read -r got < "${ch}/.fetched"; } 2> /dev/null || true
	if [[ "${got}" != "${want}" ]]; then
		## -Zbuild-std needs std's own crates too, from its Cargo.lock in rust-src.
		fEcho_Clean "cargo fetch --locked, for the steps, which run offline, and for std's build on ${RUST_NIGHTLY}"
		if fCtrRun fetch -v "${root}:${root}:ro" -v "${ch}:${ch}" -w "${root}" -e "HOME=${ch}" -e "CARGO_HOME=${ch}" \
			"${ctrTag}" nice -n 19 cargo fetch --locked --quiet \
			&& fCtrRun fetch-std -v "${ch}:${ch}" -e "HOME=${ch}" -e "CARGO_HOME=${ch}" "${ctrTag}" nice -n 19 cargo "+${RUST_NIGHTLY}" fetch --locked --quiet \
				--manifest-path "/opt/rustup/toolchains/${RUST_NIGHTLY}-x86_64-unknown-linux-gnu/lib/rustlib/src/rust/library/Cargo.toml"; then
			printf '%s\n' "${want}" > "${ch}/.fetched"
		else
			fEcho_Clean "WARNING: couldn't fetch crates, maybe offline, so the steps use what's cached"
		fi
	fi
	ctrOn=1
	for i in "${!planFns[@]}"; do fInImage "${planFns[i]}" && inside+=("${planNames[i]}"); done
	fEcho_Clean "in ${ctrTag}: ${inside[*]:-none of the steps}"
}

## Runs one step in the image, as this script with the run's own options. The
## repo, the run's temp folder and the image's target dir are mounted at their
## own paths, so every path reads the same inside.
fCtrStep() {   ## fCtrStep FUNCTION
	local fn="$1" step='' common='' scrub=''
	local -a mounts=() env=() net=()
	step="${fn#fStep}"; step="${step,,}"
	mounts=(-v "${root}:${root}" -v "${runTmp}:${runTmp}" -v "${ctrBase}:${ctrBase}")
	## A linked worktree's git dir is outside it, and lint lists files with git.
	common="$(git rev-parse --path-format=absolute --git-common-dir 2> /dev/null || true)"
	if [[ -n "${common}" && "${common}" != "${root}"/* ]]; then mounts+=(-v "${common}:${common}:ro"); fi
	env=(-e "TUKZMON_IN_IMAGE=${fn}" -e "TUKZMON_JOBS=${jobs}" -e "HOME=${runTmp}/home"
		-e "TMPDIR=${runTmp}" -e "TEMP=${runTmp}" -e "TMP=${runTmp}"
		-e "CARGO_HOME=${ctrBase}/cargo-home" -e "CARGO_TARGET_DIR=${ctrBase}/target" -e CARGO_NET_OFFLINE=true
		-e CARGO_TERM_QUIET -e SOURCE_DATE_EPOCH -e TUKZMON_RELEASE -e TUKZMON_MIRI_FILTER -e TUKZMON_MIRI_MINUTES -e TUKZMON_MIRI_SPLIT_MINUTES
		-e TUKZMON_FUZZ_SECONDS -e TUKZMON_FUZZ_SEED)
	[[ ! -t 1 ]] || env+=(-e CARGO_TERM_COLOR=always)
	## The content scrub is outside the repo, so Lint gets its folder too.
	if [[ "${fn}" == fStepLint ]] && scrub="$(fContentScrubPath "${root}")" && [[ -f "${scrub}" ]]; then
		mounts+=(-v "$(dirname -- "${scrub}"):$(dirname -- "${scrub}"):ro"); env+=(-e "TUKZMON_CONTENT_SCRUB=${scrub}")
	fi
	## A run that dogfoods built the release here, so the packages come from
	## that one.
	if [[ "${fn}" == fStepPackage ]] && ! fInImage fStepRelease; then
		env+=(-e "TUKZMON_RELEASE_DIR=${hostTarget}/release")
		[[ "${hostTarget}" == "${root}"/* ]] || mounts+=(-v "${hostTarget}/release:${hostTarget}/release:ro")
	fi
	net=(--network none)
	if [[ " ${CTR_NET_STEPS[*]} " == *" ${fn} "* ]]; then net=(); fi
	fEcho_Clean "in ${projectName}-${runName}-${step}"
	fCtrRun "${step}" "${net[@]}" "${mounts[@]}" -w "${root}" "${env[@]}" \
		"${ctrTag}" nice -n 19 ionice -c 3 bash "${root}/cicd/cicd.bash" "${cliArgs[@]}"
}

## Prints the images' total size from docker system df, in bytes. Layers are
## shared, so the sizes of what was removed would overstate what it freed.
fCtrImagesBytes() {
	docker system df --format '{{.Type}}|{{.Size}}' 2> /dev/null | awk -F'|' '$1 == "Images" {
		n = $2 + 0; u = $2; sub(/^[0-9.]+/, "", u)
		m = (u == "kB") ? 1e3 : (u == "MB") ? 1e6 : (u == "GB") ? 1e9 : (u == "TB") ? 1e12 : 1
		printf "%.0f\n", n * m }' || true
}

## Removes the run's containers, the project's dangling images, and its older
## tags once this run's image has passed its check, keeping it and the one
## before. The build cache is shared by every project, so the daemon's
## builder.gc trims it rather than this run. No image is removed while another
## run is live, since its half-built image has no tag yet, and it may run from
## an older tag.
fCtrCleanup() {
	local tag='' seen=0 kept=0 before=0 after=0 freed='' other='' i
	local -a ids=() doomed=() gone=() tags=() built=() order=()
	mapfile -t ids < <(docker ps -aq --filter "label=dev.project=${projectName}" --filter "label=dev.run=${runName}" 2> /dev/null || true)
	if ((keepTemp)); then
		((${#ids[@]} == 0)) || fEcho_Clean "kept ${#ids[@]} container(s): docker ps -a --filter label=dev.run=${runName}"
	elif ((${#ids[@]})); then
		## The --rm ones go away on the stop, so rm can find them gone.
		docker stop -t 5 "${ids[@]}" > /dev/null 2>&1 || true
		docker rm "${ids[@]}" > /dev/null 2>&1 || true
		fEcho_Clean "stopped and removed ${#ids[@]} container(s) left by this run"
	fi
	other="$(fOtherRun)"
	if [[ -n "${other}" ]]; then
		fEcho_Clean "left the images alone, since run ${other} is live"
	else
		mapfile -t doomed < <(docker image ls -q --no-trunc --filter dangling=true --filter "label=dev.project=${projectName}" 2> /dev/null | LC_ALL=C sort -u || true)
	fi
	if ((ctrPassed)) && [[ -z "${other}" ]]; then
		mapfile -t tags < <(docker image ls "${CTR_IMAGE}" --filter "label=dev.project=${projectName}" --format '{{.Repository}}:{{.Tag}}' 2> /dev/null || true)
		((${#tags[@]} == 0)) || mapfile -t built < <(docker image inspect --format '{{index .Config.Labels "dev.built"}}' "${tags[@]}" 2> /dev/null || true)
		## Newest first. One with no stamp counts as oldest.
		for i in "${!tags[@]}"; do
			[[ "${built[i]:-}" =~ ^[0-9]+$ ]] || built[i]=0
			order+=("${built[i]}|${tags[i]}")
		done
		while IFS='|' read -r _ tag; do
			if [[ "${tag}" == "${ctrTag}" ]]; then seen=1; continue; fi
			((seen)) || continue
			if ((! kept)); then kept=1; continue; fi
			doomed+=("${tag}")
		done < <(((${#order[@]} == 0)) || printf '%s\n' "${order[@]}" | sort -t '|' -k1,1nr)
	fi
	if ((${#doomed[@]})); then
		before="$(fCtrImagesBytes)"
		## Not -f, so an image a container still uses stays.
		for tag in "${doomed[@]}"; do
			if ! docker rmi "${tag}" > /dev/null 2>&1; then continue; fi
			if [[ "${tag}" == sha256:* ]]; then gone+=("<none> ${tag:7:12}"); else gone+=("${tag}"); fi
		done
		after="$(fCtrImagesBytes)"
		## Other projects may build meanwhile, so the number is rough.
		if ((${before:-0} > ${after:-0})); then freed=$((before - after)); else freed=0; fi
		freed=", about $((freed / 1000000)) MB"
	fi
	fEcho_Clean "docker: removed ${gone[*]:-no image}${freed}"
}


#•••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••••
## Run

fJobs
fShowPlan
fEcho_Clean "Jobs:	${loadNote}"
fEcho_Clean "Temp:	${runTmp}"
publishMsg="${cliMessage}"
if ((publishOn)) && [[ -z "${publishMsg}" ]]; then
	if ((! quiet)) && [[ -t 0 ]]; then read -r -p "Commit message for Publish (blank is \"cicd run\", Ctrl+C stops the run): " publishMsg || true; fi
	: "${publishMsg:=cicd run}"
fi
((! publishOn)) || fEcho_Clean "Publish:	\"${publishMsg}\""
fEcho_Clean

## A step that sets stepSkip and returns 0, such as when a test box isn't
## there, is a SKIP, and the end of the run lists it.
stepCount="${#planNames[@]}"; lastNote=""; stepSkip=""; skipped=()
for i in "${!planNames[@]}"; do
	n=$((i + 1)); name="${planNames[i]}"
	if [[ " ${HEAVY_STEPS[*]} " == *" ${planFns[i]} "* ]]; then fJobs heavy; else fJobs; fi
	fEcho_Clean; fEcho_Clean "${__letterbox}"
	fEcho "$(fNow): Step ${n} of ${stepCount}; Starting ${name}"
	if [[ "${loadNote}" != "${lastNote}" ]]; then fEcho_Clean "jobs: ${loadNote}"; lastNote="${loadNote}"; fi
	stepRun=("${planFns[i]}")
	if ((ctrOn)) && fInImage "${planFns[i]}"; then stepRun=(fCtrStep "${planFns[i]}"); fi
	pubPaths=(); ((! publishOn)) || mapfile -t pubPaths < <(fPublishPaths "${planFns[i]}")
	stepSkip=""
	if fRunChanged "${pubPaths[@]}" -- "${stepRun[@]}"; then
		fEcho_ResetBlankCounter
		if [[ -n "${stepSkip}" ]]; then
			fEcho "$(fNow): Step ${n} of ${stepCount}; SKIP ${name}"
			skipped+=("${name}: ${stepSkip}")
		else
			fEcho "$(fNow): Step ${n} of ${stepCount}; PASS ${name}"
		fi
		fEcho_Clean
	else
		fEcho_ResetBlankCounter
		fEcho "$(fNow): Step ${n} of ${stepCount}; FAIL ${name}"
		fEcho_Clean
		runSaid=1
		exit 1
	fi
done

runSaid=1
fCleanup
fSection "${projectName} CI/CD: done. ($(fMinSec $((SECONDS - started))))"
for i in "${skipped[@]}"; do fEcho_Clean "SKIP ${i}"; done
exit 0
}


##	History:
##		- 2026-10-25: Created from tukfs-hash's engine and gitsby's flags: the
##		  shared flags, step lines, CPU caps under nice and ionice, a temp
##		  folder per run behind fSafeRm, lint logs, and the pre-push hook.
##		- 2026-10-25: Format, build, lint, tests and release in the image from
##		  cicd/container/, with labeled containers and their cleanup.
##		- 2026-10-25: Test IDs on each test's line, checked with lint, and in
##		  --list.
##		- 2026-10-25: Containers and run folders a killed run left are cleaned
##		  up by the next run, and no image goes while another run is live.
##		- 2026-10-25: The known-advisory scan, in the image with the network.
##		- 2026-10-25: The Sanitizers leak check on a pinned nightly, leak check
##		  lengths, and a quarter of the CPUs for heavy steps.
##		- 2026-10-25: The Miri leak check.
##		- 2026-10-25: The Soak leak check.
##		- 2026-10-25: .deb and .rpm packages, with sha256 sums.
##		- 2026-10-25: The profiler, with a report on each flamegraph.
##		- 2026-10-28: The Nix package, in --long and the nix area.
##		- 2026-10-30: The Tests step runs cicd/tests/ too.
##		- 2026-10-30: clang-format and black in Format, clang-tidy and ruff in
##		  Lint, and qt.cpp's warnings fail a build.
##		- 2026-11-01: Format and Lint fail when git can't list the files, or
##		  lists none of a kind they check.
##		- 2026-11-01: The Nix store gets the dev.run label, and the Nix step
##		  removes only its own stores that no checkout pins.
##		- 2026-11-01: Cleanup doesn't count the run that started this one, such
##		  as the pre-push hook, as another live run.
##		- 2026-11-01: A run whose options turn every check off fails.
##		- 2026-11-06: The demo step, with --no-demo.
##		- 2026-11-07: One markdownlint per set of skipped rules, and one
##		  process scan per stale sweep.
##		- 2026-11-09: A memory cap with no swap, CICD_MEM_CAP, on every
##		  container and on the run in a user scope.
##		- 2026-11-09: A Miri target that can't build or list its tests fails
##		  the step, with its errors, rather than losing its tests.
##		- 2026-11-10: The demo is a heavy step, and gets its job count.
##		- 2026-11-10: The Window soak leak check, under heaptrack, in --long,
##		  --leakcheck and the window-soak area.
##		- 2026-11-10: The CodeQL leak check, over the Rust and the C++, in
##		  --long, --leakcheck and the codeql area.
##		- 2026-11-10: The release build's path maps, and the Reproducible
##		  step, with the repro area.
##		- 2026-11-11: fLintMarkdown is in utility/include, for the pre-push hook.
##		- 2026-11-17: Lint runs the content scrub when it's beside the repo.
##		- 2026-11-18: Its findings go to content-scrub.txt beside the lint logs,
##		  so they aren't read as lint warnings.
##		- 2026-11-19: The arm64 release build, in the image, and its packages,
##		  with the arm64 area.
##		- 2026-11-20: Dogfood also copies the build to the synced exec folder,
##		  for dogfood_tukzmon on other boxes.
##		- 2026-11-25: Miri runs last of the leak checks, goes on past a test
##		  that stops it, and keeps its log in cicd/artifacts/miri/.
##		- 2026-11-29: Remote sync merges a diverged upstream when it merges
##		  clean, and backs out one that doesn't.
##		- 2026-11-29: A Publish step ends the default run, --quick and --long, and
##		  commits only the files the run changed.
##		- 2026-11-29: The arm64 box step installs the arm64 .deb on the arm64
##		  test box, with the arm64-box area, and a step can end as a SKIP.
##		- 2026-11-29: Cleanup prunes what an older toolchain or Cargo.lock built from the target folders.
##		- 2026-12-02: --no-dogfood skips the dogfood step.
##		- 2026-12-02: Miri starts its modules longest first by the last log,
##		  and splits a long one.
##		- 2026-12-02: Remote sync puts back what was staged.
##		- 2026-12-02: Publish leaves out a file edited after the step that changed it, and takes Cargo.lock only from Build, and only while no Cargo.toml has edits.
##		- 2026-12-02: The prune's toolchain probe reads cargo's newer build layout too.
