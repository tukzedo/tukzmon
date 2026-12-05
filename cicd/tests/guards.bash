#!/usr/bin/env bash
#  shellcheck disable=1091  ## 'source is valid here, but shellcheck doesn't know the path to it.'
#  shellcheck disable=2016  ## 'Expressions don't expand in single quotes.' The $(...) given to check.bash mustn't expand here.
#  shellcheck disable=2154  ## 'referenced but not assigned.' runTmp is set by fRunTmpMake in the sourced run-tmp.bash.
#  shellcheck disable=2329  ## 'This function is never invoked.' The tests run by name, from this file's own list.
#  shellcheck enable=require-variable-braces  ## Every expansion braced: "${var}", not "$var".

##	Purpose:
##		Tests of the pipeline's own guards. Each fTest_ function is a test,
##		with its ID on the line above, and each gets a "PASS|FAIL ID name"
##		line. The tests work in a folder of their own under the run's temp
##		folder, or under <HOST_TEMP>/tukzmon when run by hand.
##	Syntax: cicd/tests/guards.bash
##	Exit: 0 every test passed, 1 any failed.
##	History: At bottom of file.

##	Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT


set -Eeuo pipefail

cicd="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
projectName="tukzmon"
source "${cicd}/utility/include/run-tmp.bash"
fRunTmpMake || { echo "guards: couldn't make a temp folder under ${HOST_TEMP}/${projectName}" >&2; exit 1; }
work="${runTmp}"
## Some tests run cicd.bash from this checkout, and its cleanup would prune the live target folder.
export TUKZMON_TARGET_PRUNE=0
trap 'fSafeRm "${work}" || true' EXIT

fWhy() { printf '    %s\n' "$*"; }
## Sets up a test's own repos so the box's git config and identity don't apply. Only in a subshell, so the rest of the tests keep the box's.
fGitAlone() {
	((BASH_SUBSHELL)) || { echo "fGitAlone: not in a subshell, so it would affect every test after this one" >&2; return 1; }
	export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
	unset GIT_CONFIG_COUNT GIT_DIR GIT_WORK_TREE
}

## Test ID: den8d
fTest_safe_rm_scope() {
	local root="${work}/host" run='' p='' ok=0
	run="${root}/${projectName}/20261030-000000_001"
	mkdir -p -- "${run}/sub"
	## A subshell, so the guard sees this test's temp root rather than the run's.
	(
		HOST_TEMP="${root}"
		source "${cicd}/utility/include/run-tmp.bash"
		for p in "${HOST_TEMP}" "${HOST_TEMP}/" "${HOST_TEMP}/${projectName}" "${HOST_TEMP}/${projectName}/"; do
			if fSafeRm "${p}" 2> /dev/null; then fWhy "took ${p}"; exit 1; fi
			[[ -d "${run}" ]] || { fWhy "the run folder went with ${p}"; exit 1; }
		done
		fSafeRm "${run}" || { fWhy "refused the run folder ${run}"; exit 1; }
		[[ ! -e "${run}" ]] || { fWhy "the run folder is still there"; exit 1; }
		[[ -d "${HOST_TEMP}/${projectName}" ]] || { fWhy "the project folder went with the run folder"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: den8e
fTest_nix_env_numbers_only() {
	local mark="${work}/ran" out='' bad=''
	for bad in 'x[$(touch '"${mark}"')]' '8 9' '0'; do
		## check.bash stops on a refused value before it makes a folder or calls nix.
		if out="$(TUKZMON_JOBS=1 TUKZMON_NIX_CAP_MB="${bad}" bash "${cicd}/nix/check.bash" 2>&1)"; then fWhy "took cap '${bad}'"; return 1; fi
		[[ "${out}" == *"TUKZMON_NIX_CAP_MB isn't a size in MB"* ]] || { fWhy "cap '${bad}': ${out}"; return 1; }
		if out="$(TUKZMON_JOBS="${bad}" TUKZMON_NIX_CAP_MB=100 bash "${cicd}/nix/check.bash" 2>&1)"; then fWhy "took jobs '${bad}'"; return 1; fi
		[[ "${out}" == *"TUKZMON_JOBS isn't a job count"* ]] || { fWhy "jobs '${bad}': ${out}"; return 1; }
	done
	[[ ! -e "${mark}" ]] || { fWhy "a \$(...) in a value ran"; return 1; }
}

## Test ID: den97
fTest_test_ids_per_file() {
	local t="${work}/ids" out='' want=''
	mkdir -p -- "${t}/cicd/utility" "${t}/cicd/tests" "${t}/a/src" "${t}/a/tests"
	cp -- "${cicd}/utility/test-ids.bash" "${t}/cicd/utility/"
	printf '[workspace]\nmembers = ["a"]\n' > "${t}/Cargo.toml"
	printf '[package]\nname = "a-pkg"\n' > "${t}/a/Cargo.toml"
	printf 'mod tests {\n\t// Test ID: dek00\n\t#[test]\n\tfn one() {}\n}\n' > "${t}/a/src/lib.rs"
	## Ends inside its mod, with a fn past where the next file's lines stop.
	printf 'mod deep {\n\t// Test ID: dek01\n\t#[test]\n\tfn two() {}\n\tfn stale() {}\n' > "${t}/a/src/m.rs"
	: > "${t}/a/src/n.rs"
	printf '#[test]\n' > "${t}/a/src/o.rs"
	printf '// Test ID: dek02\n#[test]\nfn three() {}\n' > "${t}/a/tests/t.rs"
	printf 'fTest_x() { :; }\n## Test ID: dek03\n' > "${t}/cicd/tests/w.bash"
	printf 'fTest_four() { :; }\n' > "${t}/cicd/tests/x.bash"
	want="$(printf '%s\n' 'dek00 tests::one' 'dek01 m::deep::two' '- o::?' 'dek02 three' '- fTest_x' '- fTest_four')"
	out="$(bash "${t}/cicd/utility/test-ids.bash" list 2>&1)" || { fWhy "list failed: ${out}"; return 1; }
	[[ "${out}" == "${want}" ]] || { fWhy "got:"; printf '%s\n' "${out}" | sed 's/^/      /'; return 1; }
}

## Test ID: deqrb
fTest_run_pids_vanished_process() {
	local dir="${work}/pids" live='' out='' ok=0
	mkdir -p -- "${dir}"
	TMPDIR="${dir}" sleep 30 &
	live="$!"
	## Its environ is the fork's until sleep starts.
	for _ in 1 2 3 4 5 6 7 8 9 10; do ! grep -qszF -- "TMPDIR=${dir}" "/proc/${live}/environ" || break; sleep 0.1; done
	## A bash of its own, since the if that runs each test turns off errexit
	## and the ERR trap for everything under it. It runs as cicd.bash does,
	## and its stand-in grep names a process that's gone, then a live one.
	printf '%s\n' 'set -Eeuo pipefail' "trap 'echo ABORTED; exit 1' ERR" 'projectName=tukzmon' \
		'source "${1}/utility/include/run-tmp.bash"' \
		'live="${3}"' 'grep() { printf "%s\n" /proc/999999999/environ "/proc/${live}/environ"; }' 'fRunPids "${2}"' > "${dir}/scan.bash"
	out="$(bash "${dir}/scan.bash" "${cicd}" "${dir}" "${live}" 2>&1)" && ok=1
	kill "${live}" 2> /dev/null || true
	wait "${live}" 2> /dev/null || true
	((ok)) || { fWhy "the scan failed: ${out}"; return 1; }
	[[ "${out}" == "${live}" ]] || { fWhy "got '${out}' in place of the live pid ${live}"; return 1; }
}

## Test ID: dg3ry
fTest_settings_build_watches_only_what_exists() {
	local t="${work}/build-rs" ok=0
	mkdir -p -- "${t}/repo/settings"
	## Without the qt feature, so it builds with no crates.
	rustc --edition 2024 --crate-name build_script -o "${t}/bs" "${cicd}/../settings/build.rs" 2> "${t}/rustc.log" || { fWhy "build.rs didn't build: $(tail -n 5 "${t}/rustc.log")"; return 1; }
	(
		fGitAlone || exit 1
		local p='' ref='' covered=0 common='' state=''
		local -a watched=()
		cd "${t}/repo" && git init --quiet -b dev . && echo 1 > settings/a && git add settings/a && git commit --quiet -m a || { fWhy "setup failed"; exit 1; }
		common="$(git rev-parse --path-format=absolute --git-common-dir)"
		ref="${common}/refs/heads/dev"
		## Cargo reruns a build script on every build while a path it watches is missing. Loose refs only, then all packed.
		for state in loose packed; do
			[[ "${state}" == loose ]] || git pack-refs --all || exit 1
			mapfile -t watched < <(cd settings && env -u SOURCE_DATE_EPOCH "${t}/bs" | sed -n 's/^cargo:rerun-if-changed=\(\/.*\)$/\1/p')
			((${#watched[@]})) || { fWhy "${state}: watched no git path"; exit 1; }
			covered=0
			for p in "${watched[@]}"; do
				[[ -e "${p}" ]] || { fWhy "${state}: watched ${p}, which isn't there"; exit 1; }
				[[ "${p%/}" != "${common%/}" ]] || { fWhy "${state}: watched the whole git dir"; exit 1; }
				[[ "${ref}" == "${p}" || "${ref}" == "${p}/"* ]] && covered=1
			done
			## A commit writes the loose ref, so it has to be at or under a watched path.
			((covered)) || { fWhy "${state}: no watched path covers ${ref}: ${watched[*]}"; exit 1; }
		done
	) && ok=1
	((ok))
}

## Test ID: deqrc
fTest_file_lists_fail_with_git() {
	local t="${work}/tree" ok=0
	mkdir -p -- "${t}/none" "${t}/repo"
	(
		## As cicd.bash has them, since sourcing it runs it.
		fGitAlone || exit 1
		eval "$(awk '/^(fTreeFiles|fSomeOf)\(\)/, /^}/' "${cicd}/cicd.bash")"
		fEcho_Clean() { :; }
		local -a got=()
		## No repo above it, so git fails the same way it does on a repo it refuses.
		cd "${t}/none" && export GIT_CEILING_DIRECTORIES="${t}"
		if fTreeFiles got 2> /dev/null; then fWhy "listed ${#got[@]} file(s) with no repo"; exit 1; fi
		cd "${t}/repo" && git init -q . && printf 'x\n' > a.md && printf 'y\n' > b.py && git add a.md
		fTreeFiles got '*.md' '*.py' || { fWhy "failed in a repo"; exit 1; }
		[[ "$(printf '%s\n' "${got[@]}" | LC_ALL=C sort | paste -sd ' ')" == "a.md b.py" ]] || { fWhy "listed '${got[*]}'"; exit 1; }
		fSomeOf Python 1 || { fWhy "refused a kind with 1 file"; exit 1; }
		if fSomeOf Python 0; then fWhy "took a kind with none"; exit 1; fi
	) && ok=1
	((ok))
}

## Test ID: deqrd
fTest_test_ids_git_failure() {
	local t="${work}/ids-nogit" out=''
	mkdir -p -- "${t}/cicd/utility" "${t}/a/src"
	cp -- "${cicd}/utility/test-ids.bash" "${t}/cicd/utility/"
	printf '[workspace]\nmembers = ["a"]\n' > "${t}/Cargo.toml"
	printf '[package]\nname = "a-pkg"\n' > "${t}/a/Cargo.toml"
	printf 'mod tests {\n\t// Test ID: dek00\n\t#[test]\n\tfn one() {}\n}\n' > "${t}/a/src/lib.rs"
	if out="$(GIT_CEILING_DIRECTORIES="${work}" bash "${t}/cicd/utility/test-ids.bash" check 2>&1)"; then fWhy "passed with no repo: ${out}"; return 1; fi
	[[ "${out}" == *"so none was checked for a stray test"* ]] || { fWhy "got: ${out}"; return 1; }
}

## Test ID: deqre
fTest_nix_keeps_pinned_stores() {
	local t="${work}/nix-stores" ok=0
	mkdir -p -- "${t}/a/cicd" "${t}/b/cicd"
	printf 'NIX_IMAGE="nixos/nix:1.0"\n' > "${t}/a/cicd/config.bash"
	printf '## a note\nNIX_IMAGE="nixos/nix:2.0"\n' > "${t}/b/cicd/config.bash"
	(
		eval "$(awk '/^(fNixStore|fNixStoresPinned|fNixStoresUnused)\(\)/, /^}/' "${cicd}/cicd.bash")"
		## 2 checkouts, and one that's gone.
		git() {
			if [[ "${1}" != worktree ]]; then command git "$@"; return; fi
			((! gitFails)) || return 128
			printf 'worktree %s\nHEAD 0\n\n' "${t}/a" "${t}/b" "${t}/gone"
		}
		local gitFails=0 keep='' one='' two='' old='' would=''
		one="$(fNixStore nixos/nix:1.0)"; two="$(fNixStore nixos/nix:2.0)"; old="$(fNixStore nixos/nix:0.9)"
		keep="$(fNixStoresPinned)" || { fWhy "the pins failed"; exit 1; }
		[[ "${keep}" == "${one}"$'\n'"${two}" ]] || { fWhy "pinned: ${keep//$'\n'/ }"; exit 1; }
		would="$(fNixStoresUnused "${keep//$'\n'/ }" "${one}" "${old}" tukzmon-cache "${two}" tukzmon-nix-notahash)"
		[[ "${would}" == "${old}" ]] || { fWhy "would remove: ${would//$'\n'/ }"; exit 1; }
		gitFails=1
		if fNixStoresPinned > /dev/null; then fWhy "listed pins when git failed"; exit 1; fi
	) && ok=1
	((ok))
}

## Test ID: deqvk
fTest_packaged_files_arent_docs() {
	local f='' pat='' n=0 ok=0
	(
		source "${cicd}/config.bash"
		## Only literal paths, since a ${TUKZMON_*} one is a build output.
		while IFS= read -r f; do
			[[ -n "${f}" && "${f}" != *'${'* ]] || continue
			n=$((n + 1))
			for pat in "${DOCS_PATHS[@]}"; do
				# shellcheck disable=2053  ## The pattern is meant to glob, as in the hook.
				if [[ "${f}" == ${pat} ]]; then fWhy "${f} goes in a package, and matches DOCS_PATHS '${pat}'"; exit 1; fi
			done
		done < <(sed -n 's/^[[:space:]]*-[[:space:]]*src:[[:space:]]*//p' "${cicd}/packaging/nfpm.yaml")
		((n)) || { fWhy "found no src in nfpm.yaml"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: df38w
fTest_package_settings_link() {
	local entries='' pkgr='' lib='' bin='' link='' src=''
	## One "dst|src|type|packager" line per contents entry.
	entries="$(awk '
		function flush() { if (dst != "") print dst "|" src "|" type "|" pk; dst = src = type = pk = "" }
		/^contents:/ { on = 1; next }
		on && /^[^ #]/ { flush(); on = 0 }
		!on { next }
		/^  - src:/ { flush(); src = $3 }
		/^    dst:/ { dst = $2 }
		/^    type:/ { type = $2 }
		/^    packager:/ { pk = $2 }
		END { flush() }' "${cicd}/packaging/nfpm.yaml")"
	bin="$(awk -F'|' '$1 ~ /\/tukzmon-settings$/ && $3 == "" && $4 == "" { print $1 }' <<< "${entries}")"
	[[ "${bin}" == /usr/bin/tukzmon-settings ]] || { fWhy "tukzmon-settings goes to '${bin}'"; return 1; }
	for pkgr in deb rpm; do
		lib="$(awk -F'|' -v p="${pkgr}" '$1 ~ /\/libtukzmon\.so$/ && $4 == p { print $1 }' <<< "${entries}")"
		[[ -n "${lib}" ]] || { fWhy "no libtukzmon.so for the ${pkgr}"; return 1; }
		link="$(dirname -- "${lib}")/tukzmon-settings"
		src="$(awk -F'|' -v d="${link}" -v p="${pkgr}" '$1 == d && $3 == "symlink" && ($4 == p || $4 == "") { print $2 }' <<< "${entries}")"
		[[ -n "${src}" ]] || { fWhy "the ${pkgr} has no link at ${link}"; return 1; }
		[[ "$(realpath -m -- "$(dirname -- "${link}")/${src}")" == "${bin}" ]] || { fWhy "the ${pkgr}'s ${link} -> ${src} isn't ${bin}"; return 1; }
	done
}

## Test ID: dfh54
fTest_package_arch_names() {
	local t="${work}/package-arch" arch='' want='' multi='' out=''
	mkdir -p -- "${t}/rel" "${t}/out" "${t}/work"
	## Any linked ELF will do for the symbol and library reads.
	cp -- /bin/true "${t}/rel/libtukzmon.so"; cp -- /bin/true "${t}/rel/tukzmon-settings"
	## Keeps the config and the output name, then stops the script.
	printf '#!/bin/sh\nwhile [ $# -gt 0 ]; do case "$1" in -f) cp "$2" "%s/yaml"; shift 2 ;; -t) echo "$2" > "%s/name"; shift 2 ;; *) shift ;; esac; done\nexit 1\n' "${t}" "${t}" > "${t}/nfpm"
	chmod +x "${t}/nfpm"
	for arch in x86_64 arm64; do
		case "${arch}" in x86_64) want=amd64; multi=x86_64-linux-gnu ;; arm64) want=arm64; multi=aarch64-linux-gnu ;; esac
		rm -f -- "${t}/yaml" "${t}/name"
		out="$(NFPM="${t}/nfpm" SOURCE_DATE_EPOCH=1700000000 bash "${cicd}/utility/package.bash" "${t}/rel" 1.2.3 "${t}/out" "${t}/work" "${arch}" 2>&1)" && { fWhy "${arch}: the stand-in nfpm's failure didn't stop it"; return 1; }
		[[ -f "${t}/yaml" ]] || { fWhy "${arch}: nfpm never ran: ${out}"; return 1; }
		[[ "$(sed -n 's/^arch: //p' "${t}/yaml")" == "${want}" ]] || { fWhy "${arch}: arch is $(sed -n 's/^arch: //p' "${t}/yaml")"; return 1; }
		grep -qx "    dst: /usr/lib/${multi}/xfce4/panel/plugins/libtukzmon.so" "${t}/yaml" || { fWhy "${arch}: no library in /usr/lib/${multi}"; return 1; }
		! grep -q '^[^#]*\${TUKZMON_' "${t}/yaml" || { fWhy "${arch}: a name left unfilled"; return 1; }
		[[ "$(cat -- "${t}/name")" == "${t}/work/tukzmon-1.2.3-linux-${arch}.deb" ]] || { fWhy "${arch}: named $(cat -- "${t}/name")"; return 1; }
	done
	out="$(NFPM="${t}/nfpm" SOURCE_DATE_EPOCH=1700000000 bash "${cicd}/utility/package.bash" "${t}/rel" 1.2.3 "${t}/out" "${t}/work" i386 2>&1)" && { fWhy "took arch i386"; return 1; }
	[[ "${out}" == *"no arch 'i386'"* ]] || { fWhy "i386: ${out}"; return 1; }
}

## Test ID: deqvm
fTest_hook_isnt_another_run() {
	local t="${work}/other-run" live='' out='' ok=0
	mkdir -p -- "${t}/tukzmon/20261101-000000_001" "${t}/tukzmon/20261101-000000_002" "${t}/tukzmon/20261101-000000_003"
	## _001 is the test's own bash, which starts the scan as the hook starts
	## the gate. _002 is a live run that isn't above it. _003 is the scan's own.
	fPidStamp "$$" > "${t}/tukzmon/20261101-000000_001/run.pid"
	sleep 30 &
	live="$!"
	fPidStamp "${live}" > "${t}/tukzmon/20261101-000000_002/run.pid"
	printf '%s\n' 'set -Eeuo pipefail' 'HOST_TEMP="${2}"; projectName=tukzmon' \
		'source "${1}/utility/include/run-tmp.bash"' \
		"eval \"\$(awk '/^fOtherRun\\(\\)/, /^}/' \"\${1}/cicd.bash\")\"" \
		'fCtrOthers() { :; }' 'runTmp="${HOST_TEMP}/tukzmon/20261101-000000_003"' \
		'fPidStamp "${BASHPID}" > "${runTmp}/run.pid"' 'fOtherRun' > "${t}/scan.bash"
	out="$(bash "${t}/scan.bash" "${cicd}" "${t}" 2>&1)" && ok=1
	((ok)) && [[ "${out}" == 20261101-000000_002 ]] || ok=0
	kill "${live}" 2> /dev/null || true
	wait "${live}" 2> /dev/null || true
	((ok)) || { fWhy "with a live run beside it, got '${out}', not 20261101-000000_002"; return 1; }
	fSafeRm "${t}/tukzmon/20261101-000000_002" || return 1
	out="$(bash "${t}/scan.bash" "${cicd}" "${t}" 2>&1)" || { fWhy "the scan failed: ${out}"; return 1; }
	[[ -z "${out}" ]] || { fWhy "counted '${out}' as another run, with only the one above it live"; return 1; }
}

## Test ID: deqvn
fTest_hook_skip_value() {
	local t="${work}/skip" v='' out=''
	mkdir -p -- "${t}/bin"
	## The hook's first git call comes right after the skip, so a git that
	## leaves a mark says it went on.
	printf '#!/bin/sh\necho went-on >> "%s"\n' "${t}/mark" > "${t}/bin/git"
	chmod +x "${t}/bin/git"
	for v in '' 0 yes 1; do
		: > "${t}/mark"
		out="$(TUKZMON_SKIP_HOOK="${v}" PATH="${t}/bin:${PATH}" bash "${cicd}/hooks/pre-push" < /dev/null 2>&1)" || { fWhy "'${v}' failed: ${out}"; return 1; }
		if [[ "${v}" == 1 ]]; then
			[[ ! -s "${t}/mark" ]] || { fWhy "1 didn't skip"; return 1; }
		else
			[[ -s "${t}/mark" ]] || { fWhy "'${v}' skipped"; return 1; }
		fi
		if [[ "${v}" == yes ]]; then [[ "${out}" == *'not 1, so the gate still runs'* ]] || { fWhy "yes gave no note: ${out}"; return 1; }; fi
	done
}

## Test ID: df32x
fTest_hook_gates_the_commit() (
	fGitAlone || exit 1
	local t="${work}/pushed" r="${work}/pushed/repo" sha='' out='' rc=0 v=''
	local -a g=(git -C "${r}")
	mkdir -p -- "${r}/cicd/hooks" "${r}/cicd/utility/include" "${t}/tmp"
	cp -- "${cicd}/hooks/pre-push" "${r}/cicd/hooks/"
	cp -- "${cicd}/config.bash" "${r}/cicd/"
	cp -- "${cicd}/utility/include/run-tmp.bash" "${cicd}/utility/include/lint-markdown.bash" "${cicd}/utility/include/content-scrub.bash" "${r}/cicd/utility/include/"
	## The stand-in gate passes on its tree's verdict, after another session
	## writes the opposite one into the checkout.
	printf '%s\n' '#!/usr/bin/env bash' 'echo "${GATE_EDIT}" > "${GATE_CHECKOUT}/verdict"' \
		'[[ "$(< "$(dirname "$0")/../verdict")" == pass ]]' > "${r}/cicd/cicd.bash"
	chmod +x "${r}/cicd/cicd.bash"
	"${g[@]}" init -q || { fWhy "git init failed"; return 1; }
	for v in fail pass; do
		echo "${v}" > "${r}/verdict"
		{ "${g[@]}" add -- verdict cicd && "${g[@]}" commit -qm "${v}"; } || { fWhy "commit failed"; return 1; }
		sha="$("${g[@]}" rev-parse HEAD)"
		[[ -z "$("${g[@]}" status --porcelain)" ]] || { fWhy "the checkout isn't clean"; return 1; }
		rc=0
		out="$(printf 'refs/heads/main %s refs/heads/main %040d\n' "${sha}" 0 \
			| HOST_TEMP="${t}/tmp" GATE_CHECKOUT="${r}" GATE_EDIT="$([[ "${v}" == pass ]] && echo fail || echo pass)" \
			bash "${r}/cicd/hooks/pre-push" 2>&1)" || rc=$?
		[[ "$(< "${r}/verdict")" != "${v}" ]] || { fWhy "the stand-in gate never ran: ${out}"; return 1; }
		if [[ "${v}" == fail ]]; then
			((rc)) || { fWhy "a commit that fails the gate went through, on the checkout's edit"; return 1; }
		else
			((rc == 0)) || { fWhy "a commit that passes the gate was refused, on the checkout's edit: ${out}"; return 1; }
		fi
	done
)

## Test ID: df543
fTest_hook_checks_docs() (
	fGitAlone || exit 1
	local t="${work}/docs" r="${work}/docs/repo" base='' sha='' f='' out='' c='' what='' want='' wantRc=0 gotRc=0
	local -a g=(git -C "${r}")
	mkdir -p -- "${r}/cicd/hooks" "${r}/cicd/utility/include" "${r}/project" "${r}/assets" "${t}/tmp" "${t}/bin"
	cp -- "${cicd}/hooks/pre-push" "${r}/cicd/hooks/"
	cp -- "${cicd}/config.bash" "${r}/cicd/"
	cp -- "${cicd}/utility/include/run-tmp.bash" "${cicd}/utility/include/lint-markdown.bash" "${cicd}/utility/include/content-scrub.bash" "${r}/cicd/utility/include/"
	## Stand-ins: the gate leaves a mark, markdownlint fails a doc that says
	## bad, and the ID check fails a backlog that names an unknown ID.
	printf '%s\n' '#!/usr/bin/env bash' 'echo gate >> "${DOCS_MARKS}"' > "${r}/cicd/cicd.bash"
	printf '%s\n' '#!/usr/bin/env bash' 'cd "$(dirname "$0")/../.."' 'echo ids >> "${DOCS_MARKS}"' '! grep -q unknown-id project/backlog.md' > "${r}/cicd/utility/test-ids.bash"
	printf '%s\n' '#!/usr/bin/env bash' 'echo "lint $*" >> "${DOCS_MARKS}"' 'while [[ "$1" != -- ]]; do shift; done; shift' '! grep -q bad -- "$@"' > "${t}/bin/markdownlint"
	chmod +x "${r}/cicd/cicd.bash" "${r}/cicd/utility/test-ids.bash" "${t}/bin/markdownlint"
	echo fine > "${r}/project/backlog.md"; echo fine > "${r}/README.md"
	"${g[@]}" init -q || { fWhy "git init failed"; return 1; }
	{ "${g[@]}" add -- cicd project README.md && "${g[@]}" commit -qm base; } || { fWhy "commit failed"; return 1; }
	base="$("${g[@]}" rev-parse HEAD)"
	## "what|file|text|exit|marks", each a docs-only commit on base.
	for c in 'good doc|README.md|better|0|lint --disable MD013 -- README.md,ids' \
		'bad doc|README.md|bad|1|lint --disable MD013 -- README.md,ids' \
		'bad ID|project/backlog.md|unknown-id|1|lint --disable MD013 MD036 -- project/backlog.md,ids' \
		'no doc|assets/x.png|png|0|ids'; do
		IFS='|' read -r what f want wantRc out <<< "${c}"
		"${g[@]}" checkout -q --detach "${base}" || return 1
		echo "${want}" > "${r}/${f}"
		{ "${g[@]}" add -- "${f}" && "${g[@]}" commit -qm "${what}"; } || { fWhy "commit failed"; return 1; }
		sha="$("${g[@]}" rev-parse HEAD)"; want="${out//,/$'\n'}"; : > "${t}/marks"
		out="$(printf 'refs/heads/main %s refs/heads/main %s\n' "${sha}" "${base}" \
			| HOST_TEMP="${t}/tmp" DOCS_MARKS="${t}/marks" PATH="${t}/bin:${PATH}" bash "${r}/cicd/hooks/pre-push" 2>&1)" && gotRc=0 || gotRc=$?
		[[ "$(< "${t}/marks")" == "${want}" ]] || { fWhy "${what}: ran '$(< "${t}/marks")', not '${want}': ${out}"; return 1; }
		{ ((wantRc)) && ((gotRc)); } || { ((! wantRc)) && ((! gotRc)); } || { fWhy "${what}: exit ${gotRc}, not ${wantRc}: ${out}"; return 1; }
	done
	[[ "$("${g[@]}" worktree list --porcelain | grep -c '^worktree ')" == 1 ]] || { fWhy "left a worktree"; return 1; }
)

## Test ID: dfen5
fTest_content_scrub() (
	fGitAlone || exit 1
	local t="${work}/scrub" r="${work}/scrub/repo" ok=0
	local -a g=(git -C "${r}")
	mkdir -p -- "${r}" "${t}/private/hooks"
	{ "${g[@]}" init -q && echo x > "${r}/a" && "${g[@]}" add a && "${g[@]}" commit -qm a; } || { fWhy "git setup failed"; return 1; }
	"${g[@]}" worktree add -q --detach "${t}/linked" || { fWhy "worktree add failed"; return 1; }
	(
		unset TUKZMON_CONTENT_SCRUB
		source "${cicd}/config.bash"
		source "${cicd}/utility/include/content-scrub.bash"
		local out='' want="${t}/private/hooks/scrub.bash" d=''
		## A fresh clone has no script, and passes with one line.
		out="$(fContentScrub "${r}")" || { fWhy "failed with no script: ${out}"; exit 1; }
		[[ "${out}" == "content scrub: no script at ${want}, so it's skipped" ]] || { fWhy "no script: ${out}"; exit 1; }
		## The stand-in finds what's in its tree's a, and says which tree.
		printf '%s\n' '#!/usr/bin/env bash' 'echo "tree $1" >> "$(dirname "$0")/calls"' '! grep -H bad "$1/a"' > "${want}"
		for d in "${r}" "${t}/linked"; do
			[[ "$(fContentScrubPath "${d}")" == "${want}" ]] || { fWhy "${d}: path $(fContentScrubPath "${d}")"; exit 1; }
		done
		out="$(fContentScrub "${t}/linked")" || { fWhy "failed on a clean tree: ${out}"; exit 1; }
		[[ "${out}" == "content scrub: clean" && "$(< "${t}/private/hooks/calls")" == "tree ${t}/linked" ]] || { fWhy "clean: ${out}"; exit 1; }
		echo bad > "${r}/a"
		CONTENT_SCRUB_FAILS=1
		if out="$(fContentScrub "${r}" "${t}/log")"; then fWhy "passed a finding: ${out}"; exit 1; fi
		[[ "${out}" == "${r}/a:bad"$'\n'"content scrub: exit 1, 1 line(s) of findings" ]] || { fWhy "fails: ${out}"; exit 1; }
		[[ "$(< "${t}/log")" == "${r}/a:bad" ]] || { fWhy "the findings file while failing: $(< "${t}/log")"; exit 1; }
		echo stale > "${t}/log"
		# shellcheck disable=2034  ## Read by fContentScrub.
		CONTENT_SCRUB_FAILS=0
		out="$(fContentScrub "${r}" "${t}/log")" || { fWhy "failed while CONTENT_SCRUB_FAILS is 0: ${out}"; exit 1; }
		[[ "${out}" == *"1 line(s) of findings, in ${t}/log, not failing"* && "$(< "${t}/log")" == "${r}/a:bad" ]] || { fWhy "report only: ${out}"; exit 1; }
		out="$(TUKZMON_CONTENT_SCRUB="${t}/elsewhere.bash" fContentScrub "${r}")" || { fWhy "failed on a named script that's missing: ${out}"; exit 1; }
		[[ "${out}" == *"no script at ${t}/elsewhere.bash"* ]] || { fWhy "named script: ${out}"; exit 1; }
	) && ok=1
	"${g[@]}" worktree remove --force "${t}/linked" || true
	((ok))
)

## Test ID: dfen6
fTest_hook_runs_content_scrub() (
	fGitAlone || exit 1
	local t="${work}/hookscrub" r="${work}/hookscrub/repo" base='' sha='' out='' fails='' rc=0
	local -a g=(git -C "${r}")
	mkdir -p -- "${r}/cicd/hooks" "${r}/cicd/utility/include" "${t}/tmp" "${t}/bin" "${t}/private/hooks"
	cp -- "${cicd}/hooks/pre-push" "${r}/cicd/hooks/"
	cp -- "${cicd}/utility/include/run-tmp.bash" "${cicd}/utility/include/lint-markdown.bash" "${cicd}/utility/include/content-scrub.bash" "${r}/cicd/utility/include/"
	printf '%s\n' '#!/usr/bin/env bash' 'exit 1' > "${r}/cicd/cicd.bash"
	printf '%s\n' '#!/usr/bin/env bash' 'exit 0' > "${t}/bin/markdownlint"
	## The stand-in scrub finds what's in the tree it's handed.
	printf '%s\n' '#!/usr/bin/env bash' 'echo "$1" > "$(dirname "$0")/tree"' '! grep -H bad "$1/README.md"' > "${t}/private/hooks/scrub.bash"
	chmod +x "${r}/cicd/cicd.bash" "${t}/bin/markdownlint"
	echo fine > "${r}/README.md"
	"${g[@]}" init -q || { fWhy "git init failed"; return 1; }
	cp -- "${cicd}/config.bash" "${r}/cicd/"
	{ "${g[@]}" add -- cicd README.md && "${g[@]}" commit -qm base; } || { fWhy "commit failed"; return 1; }
	base="$("${g[@]}" rev-parse HEAD)"
	echo bad > "${r}/README.md"
	{ "${g[@]}" add -- README.md && "${g[@]}" commit -qm doc; } || { fWhy "commit failed"; return 1; }
	sha="$("${g[@]}" rev-parse HEAD)"
	## The checkout's own README has "fine" in it, so a scrub of it would pass.
	echo fine > "${r}/README.md"
	for fails in 1 0; do
		sed -i "s/^CONTENT_SCRUB_FAILS=.*/CONTENT_SCRUB_FAILS=${fails}/" "${r}/cicd/config.bash"
		rm -f -- "${t}/private/hooks/tree"
		rc=0
		out="$(printf 'refs/heads/main %s refs/heads/main %s\n' "${sha}" "${base}" \
			| env -u TUKZMON_CONTENT_SCRUB HOST_TEMP="${t}/tmp" PATH="${t}/bin:${PATH}" bash "${r}/cicd/hooks/pre-push" 2>&1)" || rc=$?
		[[ -s "${t}/private/hooks/tree" && "$(< "${t}/private/hooks/tree")" != "${r}" ]] || { fWhy "fails=${fails}: didn't scrub the pushed commit's tree: ${out}"; return 1; }
		if ((fails)); then ((rc)) || { fWhy "a finding didn't refuse the push: ${out}"; return 1; }
		else ((rc == 0)) || { fWhy "refused with CONTENT_SCRUB_FAILS=0 (${rc}): ${out}"; return 1; }; fi
	done
	[[ "$("${g[@]}" worktree list --porcelain | grep -c '^worktree ')" == 1 ]] || { fWhy "left a worktree"; return 1; }
)

## Test ID: dfeq1
fTest_content_scrub_lint_log_clean() {
	local t="${work}/scrub-log" ok=0
	mkdir -p -- "${t}/lint"
	## Quoted repo lines with the word in them, and the scrub's own stderr.
	printf '%s\n' '#!/usr/bin/env bash' 'echo "contrast: a.bash:1: fEcho \"WARNING: no pin\""' \
		'echo "line 49: warning: command substitution: ignored null byte in input" >&2' 'exit 1' > "${t}/scrub.bash"
	(
		source "${cicd}/config.bash"
		source "${cicd}/utility/include/content-scrub.bash"
		# shellcheck disable=2034  ## Read by fContentScrub.
		{ TUKZMON_CONTENT_SCRUB="${t}/scrub.bash"; CONTENT_SCRUB_FAILS=0; }
		local log="${t}/lint/lint_20261118-000000.log" out=''
		## As fStepLint calls it.
		lintLog="${log}"
		fLintRun() { local rc=0; "$@" 2>&1 | tee -a "${lintLog}" || rc=$?; return "${rc}"; }
		fLintRun fContentScrub "${t}" "$(fContentScrubFindings "${t}/lint")" > /dev/null || { fWhy "failed while CONTENT_SCRUB_FAILS is 0"; exit 1; }
		printf '[ lint: done, 0 failed ]\n' >> "${log}"
		out="$(bash "${cicd}/utility/lint-report.bash" --file "${log}" --no-mark)"
		[[ "${out}" == "CLEAN "* ]] || { fWhy "lint-report: ${out}"; exit 1; }
		grep -q 'WARNING: no pin' -- "$(fContentScrubFindings "${t}/lint")" || { fWhy "the findings aren't in their own file"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: deqvr
fTest_dev_install_copies_build() {
	local t="${work}/dev-install" out='' f='' lib=''
	mkdir -p -- "${t}/home" "${t}/bin" "${t}/target"
	## A cargo whose target dir is elsewhere, and an ldconfig on an arm64 box.
	printf '%s\n' '#!/bin/sh' 'case "$1" in' \
		"metadata) printf '{\"target_directory\":\"%s\"}\\n' '${t}/target' ;;" \
		"build) echo \"\$*\" > '${t}/build-args'; mkdir -p '${t}/target/release'; for f in libtukzmon.so tukzmon-settings; do echo built > '${t}/target/release/'\"\$f\"; done ;;" \
		'*) exit 1 ;;' 'esac' > "${t}/bin/cargo"
	printf '%s\n' '#!/bin/sh' 'printf "\tlibxfce4panel-2.0.so.4 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libxfce4panel-2.0.so.4\n"' > "${t}/bin/ldconfig"
	printf '#!/bin/sh\n' > "${t}/bin/xfconf-query"
	chmod +x "${t}/bin/"*
	out="$(env -u XDG_DATA_HOME -u CARGO_TARGET_DIR HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${cicd}/../utility/dev-install.bash" --no-restart 2>&1)" || { fWhy "failed: ${out}"; return 1; }
	lib="${t}/home/.local/lib/aarch64-linux-gnu/xfce4/panel/plugins"
	for f in "${lib}/libtukzmon.so" "${lib}/tukzmon-settings"; do
		cmp -s -- "${f}" <(echo built) || { fWhy "${f} isn't what cargo built: ${out}"; return 1; }
	done
	[[ -s "${t}/home/.local/share/xfce4/panel/plugins/tukzmon.desktop" ]] || { fWhy "no .desktop file"; return 1; }
	[[ " $(cat -- "${t}/build-args") " == *' --locked '* ]] || { fWhy "built without --locked: $(cat -- "${t}/build-args")"; return 1; }
	## A relative XDG_DATA_HOME is ignored. It would be read from the repo, since the script changes to it.
	out="$(env -u CARGO_TARGET_DIR XDG_DATA_HOME=xrel/share HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${cicd}/../utility/dev-install.bash" --no-restart 2>&1)" || { fWhy "a relative XDG_DATA_HOME failed: ${out}"; return 1; }
	[[ "${out}" == *"Installed to ${lib} and ${t}/home/.local/share/xfce4/panel/plugins"* ]] || { fWhy "took a relative XDG_DATA_HOME: ${out}"; return 1; }
	## Again with a Debian user's PATH and the box's own ldconfig, if that
	## ldconfig knows the panel's library.
	mv -- "${t}/bin/ldconfig" "${t}/ldconfig.off"
	for f in /usr/sbin/ldconfig /sbin/ldconfig; do
		if [[ ! -x "${f}" ]] || ! grep -qF 'libxfce4panel-2.0.so.4 ' <<< "$("${f}" -p 2> /dev/null || true)"; then continue; fi
		out="$(env -u XDG_DATA_HOME HOME="${t}/home" PATH="${t}/bin:/usr/bin:/bin" bash "${cicd}/../utility/dev-install.bash" --no-restart 2>&1)" || { fWhy "failed with a user PATH: ${out}"; return 1; }
		[[ "${out}" != *'libxfce4panel-2.0.so.4 not found'* ]] || { fWhy "didn't find ldconfig with a user PATH: ${out}"; return 1; }
		break
	done
}

## A release folder whose tukzmon-settings prints a version line of its own.
fDogfoodRelease() {   ## fDogfoodRelease DIR BUILD
	mkdir -p -- "${1}"
	echo "lib ${2}" > "${1}/libtukzmon.so"
	printf '#!/bin/sh\necho "tukzmon-settings v0.0.0 build %s (2026-11-20)"\n' "${2}" > "${1}/tukzmon-settings"
	chmod +x -- "${1}/tukzmon-settings"
}

## Test ID: dfjx6
fTest_dogfood_sync_copies() {
	local t="${work}/dogfood-sync" out='' f='' app='' util=''
	app="${t}/home/synced/0-0/common/exec/app/linux/tukzmon"; util="${t}/home/synced/0-0/common/exec/util/linux/bash"
	fDogfoodRelease "${t}/rel" b1
	## No synced folder: one line, and nothing made.
	mkdir -p -- "${t}/home"
	out="$(HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" 2>&1)" || { fWhy "failed with no synced folder: ${out}"; return 1; }
	[[ "${out}" == *"no synced exec folder"* && -z "$(ls -A -- "${t}/home")" ]] || { fWhy "with no synced folder: ${out}"; return 1; }
	mkdir -p -- "${t}/home/synced/0-0/common/exec"
	out="$(HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" 2>&1)" || { fWhy "failed: ${out}"; return 1; }
	for f in "${t}/rel/libtukzmon.so" "${t}/rel/tukzmon-settings" "${cicd}/../xfce/tukzmon.desktop"; do
		cmp -s -- "${f}" "${app}/${f##*/}" || { fWhy "${app}/${f##*/} isn't the build's"; return 1; }
	done
	[[ "$(head -n 1 -- "${app}/build.txt")" == "tukzmon-settings v0.0.0 build b1 (2026-11-20)" ]] || { fWhy "stamp: $(head -n 1 -- "${app}/build.txt")"; return 1; }
	(cd -- "${app}" && tail -n +2 build.txt | sha256sum --check --status --strict) || { fWhy "the stamp's sums don't match"; return 1; }
	[[ -x "${util}/dogfood_tukzmon" ]] || { fWhy "no dogfood_tukzmon in ${util}"; return 1; }
	cmp -s -- "${cicd}/../utility/dogfood_tukzmon.bash" "${util}/dogfood_tukzmon" || { fWhy "${util}/dogfood_tukzmon isn't the repo's"; return 1; }
	for f in "${app}"/* "${util}"/*; do [[ "${f}" != *.new.* ]] || { fWhy "left ${f}"; return 1; }; done
	out="$(HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" 2>&1)" || { fWhy "second run failed: ${out}"; return 1; }
	[[ "${out}" == *"is already tukzmon-settings v0.0.0 build b1"* ]] || { fWhy "second run: ${out}"; return 1; }
	fDogfoodRelease "${t}/rel" b2
	out="$(HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" 2>&1)" || { fWhy "new build failed: ${out}"; return 1; }
	cmp -s -- "${t}/rel/libtukzmon.so" "${app}/libtukzmon.so" || { fWhy "didn't take the new build: ${out}"; return 1; }
	[[ "$(head -n 1 -- "${app}/build.txt")" == *"build b2 "* ]] || { fWhy "didn't stamp the new build: ${out}"; return 1; }
}

## Test ID: dfjx7
fTest_dogfood_installs_synced() {
	local t="${work}/dogfood-install" out='' exec='' lib='' share='' f=''
	exec="${t}/home/synced/0-0/common/exec"
	lib="${t}/home/.local/lib/aarch64-linux-gnu/xfce4/panel/plugins"; share="${t}/home/.local/share/xfce4/panel/plugins"
	mkdir -p -- "${exec}" "${t}/bin"
	fDogfoodRelease "${t}/rel" b1
	HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" > /dev/null 2>&1 || { fWhy "dogfood-sync failed"; return 1; }
	## dev-install.bash's arm64 ldconfig, and a live panel that only logs.
	printf '%s\n' '#!/bin/sh' 'printf "\tlibxfce4panel-2.0.so.4 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libxfce4panel-2.0.so.4\n"' > "${t}/bin/ldconfig"
	printf '#!/bin/sh\n' > "${t}/bin/xfconf-query"
	printf '#!/bin/sh\nexit 0\n' > "${t}/bin/pgrep"
	printf '#!/bin/sh\necho "$*" >> "%s"\n' "${t}/restarts" > "${t}/bin/xfce4-panel"
	chmod +x -- "${t}/bin/"*
	fRun() { out="$(cd / && env -u XDG_DATA_HOME HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${exec}/util/linux/bash/dogfood_tukzmon" "$@" 2>&1)"; }
	fRun || { fWhy "failed: ${out}"; return 1; }
	for f in libtukzmon.so tukzmon-settings; do cmp -s -- "${t}/rel/${f}" "${lib}/${f}" || { fWhy "${lib}/${f} isn't the synced build: ${out}"; return 1; }; done
	cmp -s -- "${cicd}/../xfce/tukzmon.desktop" "${share}/tukzmon.desktop" || { fWhy "no .desktop file in ${share}: ${out}"; return 1; }
	[[ "$(cat -- "${t}/restarts" 2> /dev/null)" == "--restart" ]] || { fWhy "didn't restart the panel once: ${out}"; return 1; }
	[[ "${out}" == *"Installed tukzmon-settings v0.0.0 build b1"* ]] || { fWhy "didn't say what it installed: ${out}"; return 1; }
	## The same build again: says so, and leaves the panel alone.
	fRun || { fWhy "second run failed: ${out}"; return 1; }
	[[ "${out}" == *"Already installed: tukzmon-settings v0.0.0 build b1"* && "$(wc -l < "${t}/restarts")" -eq 1 ]] || { fWhy "second run: ${out}"; return 1; }
	## A build only half synced, whose library isn't the one its stamp sums.
	fDogfoodRelease "${t}/rel" b2
	HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" > /dev/null 2>&1 || { fWhy "dogfood-sync of b2 failed"; return 1; }
	echo "lib b3" > "${exec}/app/linux/tukzmon/libtukzmon.so"
	if fRun; then fWhy "installed a build that doesn't match its stamp: ${out}"; return 1; fi
	[[ "${out}" == *"may still be syncing"* ]] || { fWhy "half synced: ${out}"; return 1; }
	cmp -s -- "${lib}/libtukzmon.so" <(echo "lib b1") || { fWhy "half synced, it replaced the installed build"; return 1; }
	cp -- "${t}/rel/libtukzmon.so" "${exec}/app/linux/tukzmon/libtukzmon.so"
	fRun --no-restart || { fWhy "b2 failed: ${out}"; return 1; }
	cmp -s -- "${lib}/libtukzmon.so" <(echo "lib b2") || { fWhy "b2 with --no-restart wasn't installed: ${out}"; return 1; }
	[[ "$(wc -l < "${t}/restarts")" -eq 1 ]] || { fWhy "b2 with --no-restart restarted the panel"; return 1; }
	fRun --bogus && { fWhy "took --bogus"; return 1; }
	[[ "${out}" == *"unknown option"* ]] || { fWhy "--bogus: ${out}"; return 1; }
	## A relative XDG_DATA_HOME is ignored, so it finds b2 in ~/.local, and puts nothing under the current folder.
	out="$(cd "${t}" && env XDG_DATA_HOME=xrel/share HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${exec}/util/linux/bash/dogfood_tukzmon" --no-restart 2>&1)" || { fWhy "a relative XDG_DATA_HOME failed: ${out}"; return 1; }
	[[ "${out}" == *"Already installed"* && ! -e "${t}/xrel" ]] || { fWhy "took a relative XDG_DATA_HOME: ${out}"; return 1; }
}

## Test ID: dezax
fTest_dev_install_cargo_choice() {
	local t="${work}/dev-install-pin" out='' pin='' repo=''
	repo="$(cd "${cicd}/.." && pwd)"
	pin="$(sed -n 's/^channel *= *"\(.*\)"/\1/p' "${repo}/rust-toolchain.toml")"
	mkdir -p -- "${t}/home/.cargo/bin" "${t}/bin" "${t}/target"
	## A rustup cargo that records where it ran, and a Debian one ahead of it in PATH.
	printf '%s\n' '#!/bin/sh' 'case "$1" in' \
		"metadata) printf '{\"target_directory\":\"%s\"}\\n' '${t}/target' ;;" \
		"build) pwd > '${t}/build-dir'; mkdir -p '${t}/target/release'; for f in libtukzmon.so tukzmon-settings; do echo built > '${t}/target/release/'\"\$f\"; done ;;" \
		'*) exit 1 ;;' 'esac' > "${t}/home/.cargo/bin/cargo"
	printf '#!/bin/sh\necho "rustc %s (stub)"\n' "${pin}" > "${t}/home/.cargo/bin/rustc"
	printf '#!/bin/sh\ntouch "%s"\nexit 1\n' "${t}/debian-ran" > "${t}/bin/cargo"
	printf '#!/bin/sh\necho "rustc 1.95.0 (debian)"\n' > "${t}/bin/rustc"
	printf '%s\n' '#!/bin/sh' 'printf "\tlibxfce4panel-2.0.so.4 (libc6,x86-64) => /usr/lib/x86_64-linux-gnu/libxfce4panel-2.0.so.4\n"' > "${t}/bin/ldconfig"
	printf '#!/bin/sh\n' > "${t}/bin/xfconf-query"
	chmod +x "${t}/bin/"* "${t}/home/.cargo/bin/"*
	out="$(cd / && env -u XDG_DATA_HOME -u CARGO_TARGET_DIR HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${repo}/utility/dev-install.bash" --no-restart 2>&1)" || { fWhy "failed: ${out}"; return 1; }
	[[ ! -e "${t}/debian-ran" ]] || { fWhy "ran the cargo ahead of ~/.cargo/bin"; return 1; }
	[[ "$(cat -- "${t}/build-dir")" == "${repo}" ]] || { fWhy "built in $(cat -- "${t}/build-dir"), not ${repo}"; return 1; }
	[[ "${out}" != *WARNING* ]] || { fWhy "warned on the pinned ${pin}: ${out}"; return 1; }
	## No rustup rustc, so the build isn't on the pinned version.
	mv -- "${t}/home/.cargo/bin/rustc" "${t}/rustc.off"
	out="$(cd / && env -u XDG_DATA_HOME -u CARGO_TARGET_DIR HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${repo}/utility/dev-install.bash" --no-restart 2>&1)" || { fWhy "failed off the pin: ${out}"; return 1; }
	[[ "${out}" == *"building with 'rustc 1.95.0 (debian)' in place of the pinned ${pin}"* ]] || { fWhy "no warning off the pin: ${out}"; return 1; }
}

## Test ID: dg3mr
fTest_dev_install_restarts_on_change() {
	local t="${work}/dev-install-restart" out='' lib=''
	lib="${t}/home/.local/lib/aarch64-linux-gnu/xfce4/panel/plugins"
	mkdir -p -- "${t}/home" "${t}/bin" "${t}/target"
	## A cargo that builds what ${t}/lib and ${t}/settings say, and a live panel that only logs.
	printf '%s\n' '#!/bin/sh' 'case "$1" in' \
		"metadata) printf '{\"target_directory\":\"%s\"}\\n' '${t}/target' ;;" \
		"build) mkdir -p '${t}/target/release'; cp '${t}/lib' '${t}/target/release/libtukzmon.so'; cp '${t}/settings' '${t}/target/release/tukzmon-settings' ;;" \
		'*) exit 1 ;;' 'esac' > "${t}/bin/cargo"
	printf '%s\n' '#!/bin/sh' 'printf "\tlibxfce4panel-2.0.so.4 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libxfce4panel-2.0.so.4\n"' > "${t}/bin/ldconfig"
	printf '#!/bin/sh\n' > "${t}/bin/xfconf-query"
	printf '#!/bin/sh\nexit 0\n' > "${t}/bin/pgrep"
	printf '#!/bin/sh\necho "$*" >> "%s"\n' "${t}/restarts" > "${t}/bin/xfce4-panel"
	chmod +x -- "${t}/bin/"*
	fRun() { out="$(cd / && env -u XDG_DATA_HOME -u CARGO_TARGET_DIR HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${cicd}/../utility/dev-install.bash" "$@" 2>&1)"; }
	fRestarts() { if [[ -e "${t}/restarts" ]]; then wc -l < "${t}/restarts"; else echo 0; fi; }
	echo "lib 1" > "${t}/lib"; echo "settings 1" > "${t}/settings"
	fRun || { fWhy "first install failed: ${out}"; return 1; }
	(($(fRestarts) == 1)) || { fWhy "a first install restarted the panel $(fRestarts) times: ${out}"; return 1; }
	fRun || { fWhy "same bytes failed: ${out}"; return 1; }
	(($(fRestarts) == 1)) || { fWhy "the same bytes restarted the panel: ${out}"; return 1; }
	## Only the settings program: installed, and no restart, since the plugin looks it up at each Properties.
	echo "settings 2" > "${t}/settings"
	fRun || { fWhy "a new settings program failed: ${out}"; return 1; }
	cmp -s -- "${t}/settings" "${lib}/tukzmon-settings" || { fWhy "the new settings program wasn't installed: ${out}"; return 1; }
	(($(fRestarts) == 1)) || { fWhy "a new settings program alone restarted the panel: ${out}"; return 1; }
	[[ "${out}" == *"isn't restarted"* ]] || { fWhy "didn't say why it left the panel alone: ${out}"; return 1; }
	echo "lib 2" > "${t}/lib"
	fRun --no-restart || { fWhy "a new library with --no-restart failed: ${out}"; return 1; }
	(($(fRestarts) == 1)) || { fWhy "--no-restart restarted the panel: ${out}"; return 1; }
	echo "lib 3" > "${t}/lib"
	fRun || { fWhy "a new library failed: ${out}"; return 1; }
	(($(fRestarts) == 2)) || { fWhy "a new library didn't restart the panel: ${out}"; return 1; }
	## A changed .desktop file, here one edited in place.
	echo "edited" >> "${t}/home/.local/share/xfce4/panel/plugins/tukzmon.desktop"
	fRun || { fWhy "a changed .desktop file failed: ${out}"; return 1; }
	(($(fRestarts) == 3)) || { fWhy "a changed .desktop file didn't restart the panel: ${out}"; return 1; }
}

## Test ID: dg3ms
fTest_dogfood_restarts_on_change() {
	local t="${work}/dogfood-restart" out='' exec='' app='' lib=''
	exec="${t}/home/synced/0-0/common/exec"; app="${exec}/app/linux/tukzmon"
	lib="${t}/home/.local/lib/aarch64-linux-gnu/xfce4/panel/plugins"
	mkdir -p -- "${exec}" "${t}/bin"
	printf '%s\n' '#!/bin/sh' 'printf "\tlibxfce4panel-2.0.so.4 (libc6,AArch64) => /usr/lib/aarch64-linux-gnu/libxfce4panel-2.0.so.4\n"' > "${t}/bin/ldconfig"
	printf '#!/bin/sh\n' > "${t}/bin/xfconf-query"
	printf '#!/bin/sh\nexit 0\n' > "${t}/bin/pgrep"
	printf '#!/bin/sh\necho "$*" >> "%s"\n' "${t}/restarts" > "${t}/bin/xfce4-panel"
	chmod +x -- "${t}/bin/"*
	fSync() { HOME="${t}/home" bash "${cicd}/utility/dogfood-sync.bash" "${t}/rel" > /dev/null 2>&1; }
	fRun() { out="$(cd / && env -u XDG_DATA_HOME HOME="${t}/home" PATH="${t}/bin:${PATH}" bash "${exec}/util/linux/bash/dogfood_tukzmon" "$@" 2>&1)"; }
	fRestarts() { if [[ -e "${t}/restarts" ]]; then wc -l < "${t}/restarts"; else echo 0; fi; }
	fDogfoodRelease "${t}/rel" b1
	fSync || { fWhy "dogfood-sync of b1 failed"; return 1; }
	fRun || { fWhy "b1 failed: ${out}"; return 1; }
	(($(fRestarts) == 1)) || { fWhy "b1 restarted the panel $(fRestarts) times: ${out}"; return 1; }
	## A new settings program with the same library: installed, and no restart.
	printf '#!/bin/sh\necho "tukzmon-settings v0.0.0 build b2 (2026-12-02)"\n' > "${t}/rel/tukzmon-settings"
	fSync || { fWhy "dogfood-sync of b2 failed"; return 1; }
	fRun || { fWhy "b2 failed: ${out}"; return 1; }
	cmp -s -- "${t}/rel/tukzmon-settings" "${lib}/tukzmon-settings" || { fWhy "b2's settings program wasn't installed: ${out}"; return 1; }
	(($(fRestarts) == 1)) || { fWhy "a new settings program alone restarted the panel: ${out}"; return 1; }
	[[ "${out}" == *"isn't restarted"* ]] || { fWhy "didn't say why it left the panel alone: ${out}"; return 1; }
	fDogfoodRelease "${t}/rel" b3
	fSync || { fWhy "dogfood-sync of b3 failed"; return 1; }
	fRun || { fWhy "b3 failed: ${out}"; return 1; }
	(($(fRestarts) == 2)) || { fWhy "a new library didn't restart the panel: ${out}"; return 1; }
	cmp -s -- "${app}/libtukzmon.so" "${lib}/libtukzmon.so" || { fWhy "b3's library wasn't installed: ${out}"; return 1; }
}

## Test ID: dg3mq
fTest_no_dogfood_flag() {
	local out='' rc=0
	out="$(env -u TUKZMON_IN_IMAGE bash "${cicd}/cicd.bash" --no-dogfood -m x --list 2>&1)" || rc=$?
	((rc == 0)) || { fWhy "exit ${rc}: ${out}"; return 1; }
	[[ "${out}" == *"Dogfood: --no-dogfood"* ]] || { fWhy "didn't list Dogfood as off: ${out}"; return 1; }
	[[ "$(sed -n '/^Steps:/,/^Off:/p' <<< "${out}")" != *Dogfood* ]] || { fWhy "still plans Dogfood: ${out}"; return 1; }
	out="$(env -u TUKZMON_IN_IMAGE bash "${cicd}/cicd.bash" --help 2>&1)" || { fWhy "--help failed"; return 1; }
	[[ "${out}" == *"--no-dogfood"* ]] || { fWhy "--help doesn't name --no-dogfood"; return 1; }
}

## Test ID: df50f
fTest_release_path_maps() {
	local ok=0
	(
		source "${cicd}/../utility/path-maps.bash"
		local -a maps=()
		local badPath=''
		## The target dir and the cargo home inside the repo, as in the image.
		CARGO_HOME=/r/t/ch RUSTFLAGS='-Cx=1' CFLAGS='' CXXFLAGS='-O1' fPathMaps maps /r /r/t || { fWhy "refused good paths"; exit 1; }
		[[ "${maps[0]}" == 'RUSTFLAGS=-Cx=1 --remap-path-prefix=/r=/src --remap-path-prefix=/r/t=/target --remap-path-prefix=/r/t/ch=/cargo' ]] || { fWhy "${maps[0]}"; exit 1; }
		[[ "${maps[1]}" == 'CFLAGS=-ffile-prefix-map=/r=/src -ffile-prefix-map=/r/t=/target -ffile-prefix-map=/r/t/ch=/cargo' ]] || { fWhy "${maps[1]}"; exit 1; }
		[[ "${maps[2]}" == 'CXXFLAGS=-O1 -ffile-prefix-map=/r=/src -ffile-prefix-map=/r/t=/target -ffile-prefix-map=/r/t/ch=/cargo' ]] || { fWhy "${maps[2]}"; exit 1; }
		for badPath in r '/r x'; do
			if CARGO_HOME=/ch fPathMaps maps "${badPath}" /t 2> /dev/null; then fWhy "took '${badPath}'"; exit 1; fi
		done
	) && ok=1
	((ok))
}

## Test ID: dezay
fTest_step_output_lines() {
	local t="${work}/step-lines" out='' rc=0 rule='' f='' result=''
	mkdir -p -- "${t}/home/.cargo/bin" "${t}/host"
	## Stand-ins for Format's tools exit STUB_RC, in a temp root of the test's own.
	## cicd.bash puts ~/.cargo/bin first, so they go there, under a HOME of
	## the test's own, or the real cargo fmt checks the live tree.
	for f in cargo clang-format black; do printf '#!/bin/sh\nexit "${STUB_RC:-0}"\n' > "${t}/home/.cargo/bin/${f}"; done
	chmod +x -- "${t}/home/.cargo/bin/"*
	rule="$(printf '%.0s•' {1..79})"
	for result in PASS FAIL; do
		rc=0
		out="$(env -u TUKZMON_IN_IMAGE STUB_RC="$([[ "${result}" == PASS ]] && echo 0 || echo 1)" HOST_TEMP="${t}/host" HOME="${t}/home" PATH="${t}/home/.cargo/bin:${PATH}" \
			bash "${cicd}/cicd.bash" --backlog-run-quick format --no-container 2>&1)" || rc=$?
		[[ "${result}" == PASS ]] && ((rc != 0)) && { fWhy "a passing Format gave exit ${rc}: ${out}"; return 1; }
		[[ "${result}" == FAIL ]] && ((rc == 0)) && { fWhy "a failing Format passed: ${out}"; return 1; }
		## The rule, then the start line, and the result in the same form.
		grep -A1 -xF -- "${rule}" <<< "${out}" | grep -qE '^\[ [0-9]{8}-[0-9]{6}\.[0-9]{2}: Step 1 of 1; Starting Format \]$' \
			|| { fWhy "${result}: no rule and start line: ${out}"; return 1; }
		grep -qE "^\[ [0-9]{8}-[0-9]{6}\.[0-9]{2}: Step 1 of 1; ${result} Format \]$" <<< "${out}" || { fWhy "no ${result} line: ${out}"; return 1; }
	done
}

## Test ID: der4k
fTest_all_checks_off_fails() {
	local out='' rc=0
	## cicd.bash stops while planning, before it makes a run folder or calls docker.
	out="$(env -u TUKZMON_IN_IMAGE bash "${cicd}/cicd.bash" --backlog-run-quick miri --no-leakcheck 2>&1)" || rc=$?
	((rc == 2)) || { fWhy "exit ${rc}, not 2: ${out}"; return 1; }
	[[ "${out}" == *"every check is off"* ]] || { fWhy "got: ${out}"; return 1; }
	out="$(env -u TUKZMON_IN_IMAGE bash "${cicd}/cicd.bash" --backlog-run-quick miri --no-leakcheck --list 2>&1)" || { fWhy "--list failed: ${out}"; return 1; }
	[[ "${out}" == *"Fails: every check is off"* ]] || { fWhy "--list didn't say it fails: ${out}"; return 1; }
	out="$(env -u TUKZMON_IN_IMAGE bash "${cicd}/cicd.bash" --backlog-run-quick miri --list 2>&1)" || { fWhy "--list with Miri on failed: ${out}"; return 1; }
	[[ "${out}" != *"Fails:"* ]] || { fWhy "--list with Miri on says it fails: ${out}"; return 1; }
}

## Test ID: dexn3
fTest_miri_names_stuck_test() {
	local dir="${work}/miri-group" log='' rc=0 c=''
	mkdir -p -- "${dir}/bin"
	## A cargo stand-in for Miri prints STUB_OUT, with a warning on stderr at
	## its first |, and exits STUB_RC.
	printf '#!/usr/bin/env bash\nprintf "     Running unittests (x/pkg-0a1b)\\n" >&2\nprintf "%%b" "${STUB_OUT%%%%|*}"\nprintf "warning: files in /proc\\nerror: memory leaked\\n" >&2\nprintf "%%b" "${STUB_OUT#*|}"\nexit "${STUB_RC}"\n' > "${dir}/bin/cargo"
	chmod +x -- "${dir}/bin/cargo"
	fRun() {   ## fRun NUM OUT RC -> the group's exit in rc, its log in log
		rc=0; log="${dir}/$1.log"
		PATH="${dir}/bin:${PATH}" STUB_OUT="$2" STUB_RC="$3" NIGHTLY=x LOCKED='' MINUTES=1 \
			bash "${cicd}/utility/miri-group.bash" "${dir}" "$1" pkg --lib m::a m::b m::c || rc=$?
	}
	fRun 0001 'test m::a ... |ok\ntest m::b ... ok\ntest m::c ... ignored\n' 0
	((rc == 0)) || { fWhy "a clean run failed: $(cat -- "${log}")"; return 1; }
	## a warning between a test and its result doesn't split it, and the
	## crate's line comes first, with no error text on a clean run
	[[ "$(cat -- "${log}")" == "     Running unittests (x/pkg-0a1b)"$'\n'"test m::a ... ok"$'\n'* ]] || { fWhy "a clean run's log: $(cat -- "${log}")"; return 1; }
	grep -q '^error' "${log}" && { fWhy "a clean run has error text"; return 1; }
	## Past the limit: b was running, and c never ran.
	fRun 0002 'test m::a ... ok\ntest m::b ... |' 124
	((rc == 1)) || { fWhy "past the limit gave ${rc}"; return 1; }
	for c in 'm::b ran past 1 min under Miri, with the rest of m' 'test m::b ... FAILED' 'test m::c ... ignored, not run since m::b stopped Miri'; do
		grep -qxF -- "${c}" "${log}" || { fWhy "past the limit, no '${c}' in: $(cat -- "${log}")"; return 1; }
	done
	grep -qF 'test m::a ... FAILED' "${log}" && { fWhy "a, which finished, failed too"; return 1; }
	## b was cut off mid-line, and what follows still starts a line of its own
	grep -qx 'error: memory leaked' "${log}" || { fWhy "b's cut-off line ran on: $(cat -- "${log}")"; return 1; }
	## A leak comes after every test, so the module fails.
	fRun 0003 'test m::a ... ok\ntest m::b ... ok\ntest m::c ... ok\n|' 1
	((rc == 1)) || { fWhy "a leak gave ${rc}"; return 1; }
	grep -qx 'error: memory leaked' "${log}" || { fWhy "a leak's error isn't in: $(cat -- "${log}")"; return 1; }
	grep -qF 'FAIL ----- m: Miri failed after its tests, exit 1' "${log}" || { fWhy "a leak: $(cat -- "${log}")"; return 1; }
	## A failed assert has its own line, and nothing is added.
	fRun 0004 'test m::a ... FAILED\ntest m::b ... ok\ntest m::c ... ok\n|' 101
	((rc == 1)) || { fWhy "a failed test gave ${rc}"; return 1; }
	## the Running line, 3 results and the stand-in's error line, then the time
	(($(grep -vc '^## ' "${log}") == 5)) || { fWhy "a failed test got more lines: $(cat -- "${log}")"; return 1; }
	[[ "$(tail -n 1 -- "${log}")" =~ ^'## m: 3 test(s), 1 Miri(s), '[0-9]+m\ [0-9]{2}s,\ CPU\ [0-9]+m\ [0-9]{2}s$ ]] || { fWhy "no time line last: $(cat -- "${log}")"; return 1; }
}

## Test ID: dfsfv
fTest_miri_goes_on_after_a_stop() {
	local dir="${work}/miri-stop" log='' rc=0 c=''
	mkdir -p -- "${dir}/bin"
	## A cargo stand-in for Miri that stops on m::b, as on an fsync it can't
	## do, and runs clean when m::a isn't among its tests.
	cat > "${dir}/bin/cargo" <<- 'EOF'
		#!/usr/bin/env bash
		printf '     Running unittests (x/pkg-0a1b)\n' >&2
		echo "$*" >> "${STUB_CALLS}"
		if [[ " $* " == *" m::a "* ]]; then
			printf 'test m::a ... ok\ntest m::b ... '
			printf 'error: unsupported operation: fsync\n' >&2
			exit 1
		fi
		for t in m::c m::d; do [[ " $* " != *" ${t} "* ]] || printf 'test %s ... ok\n' "${t}"; done
	EOF
	chmod +x -- "${dir}/bin/cargo"
	log="${dir}/0001.log"
	PATH="${dir}/bin:${PATH}" STUB_CALLS="${dir}/calls" NIGHTLY=x LOCKED='' MINUTES=1 \
		bash "${cicd}/utility/miri-group.bash" "${dir}" 0001 pkg --lib m::a m::b m::c m::d || rc=$?
	((rc == 1)) || { fWhy "a stop gave ${rc}"; return 1; }
	(($(wc -l < "${dir}/calls") == 2)) || { fWhy "Miri ran $(wc -l < "${dir}/calls") time(s): $(cat -- "${dir}/calls")"; return 1; }
	[[ "$(tail -n 1 -- "${dir}/calls")" == *"--exact --test-threads=1 m::c m::d" ]] || { fWhy "the second Miri ran: $(tail -n 1 -- "${dir}/calls")"; return 1; }
	for c in 'm::b stopped Miri, exit 1' 'test m::b ... FAILED' 'test m::c ... ok' 'test m::d ... ok' 'error: unsupported operation: fsync'; do
		grep -qxF -- "${c}" "${log}" || { fWhy "no '${c}' in: $(cat -- "${log}")"; return 1; }
	done
	grep -qF 'not run' "${log}" && { fWhy "a test is still listed as not run: $(cat -- "${log}")"; return 1; }
	(($(grep -c 'Running ' "${log}") == 1)) || { fWhy "the crate's line isn't there once: $(cat -- "${log}")"; return 1; }
	## the crate's line still comes first, for test-ids.bash
	[[ "$(head -n 1 -- "${log}")" == *"Running unittests"* ]] || { fWhy "the log starts: $(head -n 1 -- "${log}")"; return 1; }
}

## Test ID: df39n
fTest_miri_list_failure() {
	local t="${work}/miri-list" ok=0
	mkdir -p -- "${t}/bin"
	## cargo lists 3 tests in 2 modules of the package it's given, with a
	## warning on stderr, or fails on the one STUB_FAIL names.
	printf '#!/usr/bin/env bash\nwhile [[ "$1" != -p ]]; do shift; done\nif [[ "$2" == "${STUB_FAIL:-}" ]]; then echo "error: could not compile $2" >&2; exit 101; fi\necho "warning: files in /proc" >&2\nprintf "%%s::a::x: test\\n%%s::b::y: test\\n%%s::b::z: test\\n" "$2" "$2" "$2"\n' > "${t}/bin/cargo"
	chmod +x -- "${t}/bin/cargo"
	(
		eval "$(awk '/^fMiriList\(\)/, /^}/' "${cicd}/cicd.bash")"
		fEcho_Clean() { printf '%s\n' "$*"; }
		# shellcheck disable=2034  ## Read by fMiriList, from cicd.bash.
		{ MIRI_TARGETS=("p1 --lib" "p2 --lib" "p3 --bins"); miriEnv=(X=1); locked=(); RUST_NIGHTLY=x; }
		local d='' out='' n=''
		d="${t}/all"; mkdir -- "${d}"
		out="$(PATH="${t}/bin:${PATH}" fMiriList "${d}" 2>&1)" || { fWhy "failed with every target listed: ${out}"; exit 1; }
		read -r n < "${d}/count"
		[[ "${n}" == 9 && "$(wc -l < "${d}/list")" == 6 ]] || { fWhy "every target listed gave ${n} test(s) in: $(cat -- "${d}/list")"; exit 1; }
		[[ "$(head -n 1 -- "${d}/list")" == "0001 p1 --lib p1::b::y p1::b::z" ]] || { fWhy "the biggest module isn't first: $(cat -- "${d}/list")"; exit 1; }
		[[ -z "${out}" ]] || { fWhy "a clean list printed: ${out}"; exit 1; }
		d="${t}/filter"; mkdir -- "${d}"
		PATH="${t}/bin:${PATH}" TUKZMON_MIRI_FILTER=z fMiriList "${d}" > /dev/null 2>&1 || { fWhy "failed with a filter"; exit 1; }
		read -r n < "${d}/count"
		[[ "${n}" == 3 ]] || { fWhy "a filter gave ${n} test(s) in: $(cat -- "${d}/list")"; exit 1; }
		## p2 won't build, and p3 still gets its try.
		d="${t}/bad"; mkdir -- "${d}"
		if out="$(PATH="${t}/bin:${PATH}" STUB_FAIL=p2 fMiriList "${d}" 2>&1)"; then fWhy "passed with p2's list failing: ${out}"; exit 1; fi
		[[ "${out}" == *"error: could not compile p2"* ]] || { fWhy "p2's error isn't shown: ${out}"; exit 1; }
		[[ "${out}" == *"couldn't list the tests of p2 --lib under Miri, exit 101"* ]] || { fWhy "p2 isn't named: ${out}"; exit 1; }
		[[ -s "${d}/target-3.out" ]] || { fWhy "p3 wasn't tried after p2 failed"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dg3n0
fTest_miri_plan_by_last_times() {
	local t="${work}/miri-plan" ok=0
	mkdir -p -- "${t}/bin" "${t}/past"
	## cargo lists the tests in STUB/<package>.
	printf '#!/usr/bin/env bash\nwhile [[ "$1" != -p ]]; do shift; done\nsed "s/$/: test/" "${STUB}/$2"\n' > "${t}/bin/cargo"
	chmod +x -- "${t}/bin/cargo"
	printf '%s\n' a::t1 a::t2 big::b1 big::b2 big::b3 big::b4 big::b5 big::b6 tests::c1 > "${t}/core-x"
	printf '%s\n' new::n1 new::n2 new::n3 new::n4 tests::k1 tests::k2 tests::k3 > "${t}/kn"
	## The newest log has big in 2 parts, 500 min of CPU in all, and a and
	## the tests in the older form with only the wall time. kn's tests and
	## core-x's share a module name. The older log and a filtered one, newer
	## still, would each split big another way.
	printf '%s\n' '     Running unittests src/lib.rs (target/debug/deps/core_x-0123abcd)' '## big: 3 test(s), 1 Miri(s), 999m 00s, CPU 1000m 00s' > "${t}/past/miri_20261201-000000_first.log"
	printf '%s\n' '     Running unittests src/lib.rs (t/build/core-x/99/out/core_x-0123abcd)' '## big: 3 test(s), 1 Miri(s), 400m 00s, CPU 250m 00s, part 1 of 2' \
		'## a: 2 test(s), 1 Miri(s), 10m 00s' '## tests: 1 test(s), 1 Miri(s), 1m 00s' '     Running unittests src/lib.rs (t/build/kn/c0/out/kn-c03f1030)' '## tests: 3 test(s), 1 Miri(s), 300m 00s' \
		'     Running unittests src/lib.rs (target/debug/deps/core_x-0123abcd)' '## big: 3 test(s), 1 Miri(s), 400m 00s, CPU 250m 00s, part 2 of 2' > "${t}/past/miri_20261202-000000_latest.log"
	printf '%s\n' '## filter: big' '     Running unittests src/lib.rs (target/debug/deps/core_x-0123abcd)' '## big: 6 test(s), 1 Miri(s), 1m 00s, CPU 1m 00s' > "${t}/past/miri_20261203-000000.log"
	(
		eval "$(awk '/^fMiriList\(\)/, /^}/' "${cicd}/cicd.bash")"
		fEcho_Clean() { printf '%s\n' "$*"; }
		# shellcheck disable=2034  ## Read by fMiriList, from cicd.bash.
		{ MIRI_TARGETS=("core-x --lib" "kn --lib"); miriEnv=(X=1); locked=(); RUST_NIGHTLY=x; MIRI_SPLIT_MINUTES=240; }
		local d="${t}/out" n='' want=''
		mkdir -- "${d}"
		PATH="${t}/bin:${PATH}" STUB="${t}" fMiriList "${d}" "${t}/past" > /dev/null 2>&1 || { fWhy "failed: $(cat -- "${d}"/*.err 2> /dev/null)"; exit 1; }
		## kn's new module has no time, so it goes first. Then big, at 500 min
		## of CPU, as 3 Miris of every third test, kn's tests at 300 min as
		## 2, then a, then core-x's tests.
		want="$(printf '%s\n' '0001 kn --lib new::n1 new::n2 new::n3 new::n4' \
			'0002 core-x --lib --part 1/3 big::b1 big::b4' '0003 core-x --lib --part 2/3 big::b2 big::b5' '0004 core-x --lib --part 3/3 big::b3 big::b6' \
			'0005 kn --lib --part 1/2 tests::k1 tests::k3' '0006 kn --lib --part 2/2 tests::k2' '0007 core-x --lib a::t1 a::t2' '0008 core-x --lib tests::c1')"
		[[ "$(cat -- "${d}/list")" == "${want}" ]] || { fWhy "the plan: $(cat -- "${d}/list")"; exit 1; }
		read -r n < "${d}/count"
		[[ "${n}" == 16 ]] || { fWhy "${n} test(s), not 16"; exit 1; }
		## With no log, by test count, as before.
		d="${t}/none"; mkdir -- "${d}"
		PATH="${t}/bin:${PATH}" STUB="${t}" fMiriList "${d}" "${t}/nowhere" > /dev/null 2>&1 || { fWhy "failed with no log"; exit 1; }
		[[ "$(head -n 2 -- "${d}/list")" == "0001 core-x --lib big::b1 big::b2 big::b3 big::b4 big::b5 big::b6"$'\n'"0002 kn --lib new::n1 new::n2 new::n3 new::n4" ]] || { fWhy "with no log: $(cat -- "${d}/list")"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dg7g6
fTest_miri_skip_list() {
	local t="${work}/miri-skip" ok=0
	mkdir -p -- "${t}/bin"
	printf '#!/usr/bin/env bash\nwhile [[ "$1" != -p ]]; do shift; done\nsed "s/$/: test/" "${STUB}/$2"\n' > "${t}/bin/cargo"
	chmod +x -- "${t}/bin/cargo"
	printf '%s\n' a::t1 big::b1 big::sub::b2 bigger::x1 tests::c1 > "${t}/core-x"
	printf '%s\n' big::k0 tests::k1 > "${t}/kn"
	(
		eval "$(awk '/^fMiriList\(\)/, /^}/' "${cicd}/cicd.bash")"
		fEcho_Clean() { printf '%s\n' "$*"; }
		# shellcheck disable=2034  ## Read by fMiriList, from cicd.bash.
		{ MIRI_TARGETS=("core-x --lib" "kn --lib"); MIRI_SKIP=("core-x big" "kn tests"); miriEnv=(X=1); locked=(); RUST_NIGHTLY=x; MIRI_SPLIT_MINUTES=240; }
		local d="${t}/out" n=''
		mkdir -- "${d}"
		PATH="${t}/bin:${PATH}" STUB="${t}" fMiriList "${d}" "${t}/nowhere" > /dev/null 2>&1 || { fWhy "failed"; exit 1; }
		## big goes from core-x with its submodule, but bigger stays, and kn keeps its big and loses its tests.
		[[ "$(cut -d' ' -f2- -- "${d}/list" | sort)" == "$(printf '%s\n' 'core-x --lib a::t1' 'core-x --lib bigger::x1' 'core-x --lib tests::c1' 'kn --lib big::k0' | sort)" ]] || { fWhy "the plan: $(cat -- "${d}/list")"; exit 1; }
		read -r n < "${d}/count"
		[[ "${n}" == 4 ]] || { fWhy "${n} test(s), not 4"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dg3n1
fTest_miri_part_and_cpu_time() {
	local dir="${work}/miri-part" log='' rc=0 cpu=''
	mkdir -p -- "${dir}/bin"
	## A cargo stand-in that spins until /proc shows it has used 1.05 s of CPU, then passes its tests. On a busy box 2 s of wall time can be well under 1 s of CPU. The 5 min limit is for a starved box, where 1 s of CPU at nice 19 took 40 s.
	cat > "${dir}/bin/cargo" <<- 'EOF'
		#!/usr/bin/env bash
		printf '     Running unittests (x/pkg-0a1b)\n' >&2
		echo "args: $*" >&2
		want=$(($(getconf CLK_TCK) * 21 / 20)) used=0 st='' f=()
		while ((used < want)); do
			for _ in {1..2000}; do :; done
			st="$(< "/proc/$$/stat")"; read -r -a f <<< "${st##*) }"; used=$((f[11] + f[12]))
		done
		for t in "$@"; do [[ "${t}" != m::* ]] || printf 'test %s ... ok\n' "${t}"; done
	EOF
	chmod +x -- "${dir}/bin/cargo"
	log="${dir}/0002.log"
	PATH="${dir}/bin:${PATH}" NIGHTLY=x LOCKED='' MINUTES=5 bash "${cicd}/utility/miri-group.bash" "${dir}" 0002 pkg --lib --part 2/3 m::b m::e || rc=$?
	((rc == 0)) || { fWhy "a clean part gave ${rc}: $(cat -- "${log}")"; return 1; }
	[[ "$(tail -n 1 -- "${log}")" =~ ^'## m: 2 test(s), 1 Miri(s), '[0-9]+m\ [0-9]{2}s,\ CPU\ 0m\ ([0-9]{2})s,\ part\ 2\ of\ 3$ ]] || { fWhy "the time line: $(tail -n 1 -- "${log}")"; return 1; }
	cpu="${BASH_REMATCH[1]#0}"
	((cpu >= 1)) || { fWhy "the stand-in's CPU time isn't counted: $(tail -n 1 -- "${log}")"; return 1; }
	grep -qx -- 'args: .* --exact --test-threads=1 m::b m::e' "${dir}/0002.1.err" || { fWhy "Miri was given: $(cat -- "${dir}/0002.1.err")"; return 1; }
	rc=0; PATH="${dir}/bin:${PATH}" NIGHTLY=x LOCKED='' MINUTES=1 bash "${cicd}/utility/miri-group.bash" "${dir}" 0003 pkg --lib --part 'x[$(id)]' m::b > /dev/null 2>&1 || rc=$?
	((rc == 2)) || { fWhy "a bad --part gave ${rc}"; return 1; }
}

## A tree of one crate in a repo of its own, for test-ids.bash check.
fIdsTree() {   ## fIdsTree DIR LIB_RS
	mkdir -p -- "$1/cicd/utility" "$1/a/src" "$1/project"
	cp -- "${cicd}/utility/test-ids.bash" "$1/cicd/utility/"
	printf '[workspace]\nmembers = ["a"]\n' > "$1/Cargo.toml"
	printf '[package]\nname = "a-pkg"\n' > "$1/a/Cargo.toml"
	printf '%b' "$2" > "$1/a/src/lib.rs"
	git -C "$1" init -q . && git -C "$1" add -- Cargo.toml a
}

## Test ID: dezan
fTest_bad_test_ids() (
	fGitAlone || exit 1
	local t="${work}/ids-bad" out='' lib='' want=''
	local -a cases=(
		'mod tests {\n\t#[test]\n\tfn one() {}\n}\n|has no Test ID line'
		'mod tests {\n\t// Test ID: dek00\n\t#[test]\n\tfn one() {}\n\t// Test ID: dek00\n\t#[test]\n\tfn two() {}\n}\n|dek00 is already used at'
		'mod tests {\n\t// Test ID: DEK00\n\t#[test]\n\tfn one() {}\n}\n|DEK00 isn'"'"'t lower-case Crockford base 32'
		'mod tests {\n\t// Test ID: 00000\n\t#[test]\n\tfn one() {}\n}\n|00000 stands for 2000-01-01'
	)
	fIdsTree "${t}/good" 'mod tests {\n\t// Test ID: dek00\n\t#[test]\n\tfn one() {}\n}\n'
	out="$(bash "${t}/good/cicd/utility/test-ids.bash" check 2>&1)" || { fWhy "a good tree failed: ${out}"; return 1; }
	for lib in "${!cases[@]}"; do
		want="${cases[lib]#*|}"
		fIdsTree "${t}/${lib}" "${cases[lib]%%|*}"
		if out="$(bash "${t}/${lib}/cicd/utility/test-ids.bash" check 2>&1)"; then fWhy "passed, not '${want}': ${out}"; return 1; fi
		[[ "${out}" == *"${want}"* ]] || { fWhy "no '${want}' in: ${out}"; return 1; }
	done
	## A tracked test outside src/ and tests/, where nothing reads its ID.
	mkdir -p -- "${t}/good/a/benches"
	printf '// Test ID: dek01\n#[test]\nfn far() {}\n' > "${t}/good/a/benches/b.rs"
	git -C "${t}/good" add -- a/benches/b.rs
	if out="$(bash "${t}/good/cicd/utility/test-ids.bash" check 2>&1)"; then fWhy "passed with a stray test: ${out}"; return 1; fi
	[[ "${out}" == *"a/benches/b.rs:2: a test outside every src/"* ]] || { fWhy "the stray test: ${out}"; return 1; }
)

## Test ID: dezap
fTest_backlog_test_case_rows() (
	fGitAlone || exit 1
	local t="${work}/ids-backlog" out='' row=''
	fIdsTree "${t}" 'mod tests {\n\t// Test ID: dek00\n\t#[test]\n\tfn one() {}\n}\n'
	## STATUS is Closed:REASON for a closed item
	fItem() {
		printf -- '- %s\n\t- ID: %s\n\t- Status: %s\n' "$1" "$2" "${3%%:*}"
		[[ "$3" != *:* ]] || printf '\t- Closed reason: %s\n' "${3#*:}"
		[[ -z "$4" ]] || printf '\t- Test case: %s\n' "$4"
	}
	## A queued or moot item needs no row, and nothing under the template counts.
	## A test name's words, such as "depth", aren't IDs.
	{ fItem Named 1001 Closed:Done '`one` (dek00)'; fItem Asked 1002 Closed:Done 'none, since it was a question.'; fItem Later 1003 Queued ''
		fItem Deep 1006 Closed:Done '`keeps_its_depth` (dek00)'; fItem Gone 1007 Closed:Moot ''; fItem Ticked 1008 Closed:Done '`one` (`dek00`)'
		printf '\n## Template\n\n'; fItem Title 1004 Closed:Done ''; } > "${t}/project/backlog.md"
	out="$(bash "${t}/cicd/utility/test-ids.bash" check 2>&1)" || { fWhy "a good backlog failed: ${out}"; return 1; }
	## An ID in backticks is checked as one written bare is.
	for row in '' dek07 '`dek07`'; do
		## The last item, with no template under it, so the end of the file closes it.
		{ fItem Named 1001 Closed:Done '`one` (dek00)'; fItem Bad 1005 Closed:Done "${row:+\`two\` (${row})}"; } > "${t}/project/backlog.md"
		if out="$(bash "${t}/cicd/utility/test-ids.bash" check 2>&1)"; then fWhy "passed with row '${row}': ${out}"; return 1; fi
		if [[ -z "${row}" ]]; then
			[[ "${out}" == *"1005 is closed as Done with no Test case row"* ]] || { fWhy "no row: ${out}"; return 1; }
		else
			[[ "${out}" == *"1005 names dek07, which no test has"* ]] || { fWhy "an unknown ID: ${out}"; return 1; }
		fi
	done
)

## Test ID: dezaq
fTest_job_counts() {
	local dir="${work}/jobs" ok=0
	mkdir -p -- "${dir}"
	(
		## As cicd.bash has it, reading a load of this test's.
		eval "$(awk '/^fJobs\(\)/, /^}/' "${cicd}/cicd.bash" | sed "s|/proc/loadavg|${dir}/loadavg|")"
		fCase() {   ## fCase CORES LOAD CAP KIND WANT
			cores="$1"; printf '%s 0.00 0.00 1/100 1\n' "$2" > "${dir}/loadavg"
			CICD_MAX_JOBS="$3" fJobs "$4"
			[[ "${jobs}" == "$5" && "${CARGO_BUILD_JOBS}" == "$5" ]] || { fWhy "${cores} CPUs, load $2, cap '$3' $4: ${jobs} jobs, not $5"; return 1; }
		}
		## Busy is a load over half the CPUs.
		fCase 16 1.00 '' '' 8 && fCase 16 8.00 '' '' 8 && fCase 16 8.01 '' '' 4 \
			&& fCase 16 0.50 '' heavy 4 && fCase 16 12.00 '' heavy 4 \
			&& fCase 3 9.00 '' '' 1 && fCase 1 0.10 '' '' 1 && fCase 1 0.10 '' heavy 1 \
			&& fCase 16 1.00 3 '' 3 && fCase 16 1.00 3 heavy 3 && fCase 16 1.00 0 '' 8 \
			&& fCase 16 1.00 'x[$(touch '"${dir}/ran"')]' '' 8 || exit 1
		[[ ! -e "${dir}/ran" ]] || { fWhy "a \$(...) in CICD_MAX_JOBS ran"; exit 1; }
		fCase 16 8.01 '' '' 4 && [[ "${loadNote}" == "4 of 16 CPUs, load 8.01, busy" ]] || { fWhy "busy note: '${loadNote}'"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dezar
fTest_shared_flags() {
	local out='' rc=0 flags='' mode='' want=''
	fCicd() { rc=0; out="$(env -u TUKZMON_IN_IMAGE bash "${cicd}/cicd.bash" "$@" 2>&1)" || rc=$?; }
	## Each with the run it names, and --list so nothing runs.
	for flags in ':default' '--quick:quick' '--long:long' '--slow:long' '--leakcheck:default' '--no-leakcheck:default' \
		'--backlog-run-quick format lint:backlog-run-quick' '--gate:backlog-run-quick' '--backlog-run-full:backlog-run-full' \
		'--merge-gate:merge-gate' '--ci:merge-gate' '--no-container --no-remote --no-sync --keep-temp --quiet:default' \
		'--message x:default' '-m x:default' '--msg=x:default'; do
		mode="${flags##*:}"; flags="${flags%:*}"
		# shellcheck disable=2086  ## Split on purpose, into its flags.
		fCicd ${flags} --list
		((rc == 0)) || { fWhy "'${flags} --list' gave exit ${rc}: ${out}"; return 1; }
		[[ "${out}" == *"[ tukzmon cicd: ${mode} ]"* ]] || { fWhy "'${flags}' isn't a ${mode} run: ${out}"; return 1; }
		[[ "${mode}" == backlog-run-* || "${mode}" == merge-gate ]] || continue
		for want in "--${mode} never syncs" "--${mode} never dogfoods"; do
			[[ "${out}" == *"${want}"* ]] || { fWhy "'${flags}' doesn't say '${want}': ${out}"; return 1; }
		done
	done
	for flags in '--bogus:unknown option' '--quick --long:are separate runs' '--leakcheck --no-leakcheck:are opposites' \
		'--merge-gate --message x:takes no --message' '--backlog-run-quick nope:no area' '--message:needs a message'; do
		want="${flags#*:}"; flags="${flags%%:*}"
		# shellcheck disable=2086  ## Split on purpose, into its flags.
		fCicd --list ${flags}
		((rc == 2)) && [[ "${out}" == *"${want}"* ]] || { fWhy "'${flags}' gave exit ${rc}, not 2 with '${want}': ${out}"; return 1; }
	done
	fCicd --help
	((rc == 0)) && [[ "${out}" == *"--backlog-run-quick"* ]] || { fWhy "--help gave exit ${rc}: ${out}"; return 1; }
}

## Test ID: dezas
fTest_no_build_cache_prune() {
	local hits=''
	## The build cache is shared by every project, and docker trims it itself.
	hits="$(find "${cicd}" "${cicd}/../utility" -type f \( -name '*.bash' -o -path '*/hooks/*' \) \
		-exec awk '!/^[ \t]*#/ && /(builder|buildx|system)[ \t]+prune/ { print FILENAME ":" FNR ": " $0 }' {} +)"
	[[ -z "${hits}" ]] || { fWhy "prunes it:"; printf '      %s\n' "${hits}"; return 1; }
}

## Test ID: dezat
fTest_run_folders_and_sweep() {
	local root="${work}/sweep" live='' ok=0
	mkdir -p -- "${root}/${projectName}"
	(
		HOST_TEMP="${root}"
		source "${cicd}/utility/include/run-tmp.bash"
		local base="${HOST_TEMP}/${projectName}" old='' now='' stamp='' d='' n=''
		fRun() {   ## fRun NAME RUN_PID|none [keep]
			mkdir -p -- "${base}/$1"
			[[ "$2" == none ]] || printf '%s' "$2" > "${base}/$1/run.pid"
			[[ -z "${3:-}" ]] || : > "${base}/$1/keep"
		}
		printf -v old '%(%Y%m%d-%H%M%S)T' "$((EPOCHSECONDS - 3 * 86400))"
		printf -v now '%(%Y%m%d-%H%M%S)T' "$((EPOCHSECONDS - 60))"
		fRun "${old}_001" '999999999 1'
		fRun "${old}_002" none
		fRun "${old}_003" '999999999 1' keep
		## Killed, kept by --keep-temp, live, gone but a process runs on in
		## it, and starting, with no pid written yet.
		fRun "${now}_001" '999999999 1'
		fRun "${now}_002" '999999999 1' keep
		fRun "${now}_003" "$(fPidStamp "$$")"
		fRun "${now}_004" '999999999 1'
		fRun "${now}_005" ''
		TMPDIR="${base}/${now}_004" sleep 30 &
		live="$!"
		trap 'kill "${live}" 2> /dev/null || true' EXIT
		for _ in 1 2 3 4 5 6 7 8 9 10; do ! grep -qszF -- "TMPDIR=${base}/${now}_004" "/proc/${live}/environ" || break; sleep 0.1; done
		## A name that's taken gets the next number.
		printf -v stamp '%(%Y%m%d-%H%M%S)T' -1
		mkdir -- "${base}/${stamp}_001"
		fRunTmpMake || { fWhy "made no run folder"; exit 1; }
		[[ "${runTmp}" == "${base}/${stamp}_002" || ( "${runTmp}" != "${base}/${stamp}_"* && "${runTmp}" == *_001 ) ]] || { fWhy "made ${runTmp}"; exit 1; }
		[[ "$(cat -- "${runTmp}/run.pid")" == "$(fPidStamp "$$")" ]] || { fWhy "run.pid is '$(cat -- "${runTmp}/run.pid")'"; exit 1; }
		n="$(fSweepStale)"
		kill "${live}" 2> /dev/null || true
		wait "${live}" 2> /dev/null || true
		for d in "${old}_001" "${old}_003" "${now}_001"; do [[ ! -e "${base}/${d}" ]] || { fWhy "left ${d}"; exit 1; }; done
		for d in "${old}_002" "${now}_002" "${now}_003" "${now}_004" "${now}_005" "${runTmp##*/}"; do [[ -d "${base}/${d}" ]] || { fWhy "took ${d}"; exit 1; }; done
		[[ "${n}" == 3 ]] || { fWhy "counted ${n} gone, not 3"; exit 1; }
	) && ok=1
	((ok))
}

## Loads cicd.bash's container cleanup, with docker as a function that logs
## each call to DIR/calls. Its ps output comes from STUB_PS, the project's
## containers as "id|run|stamp" lines. Call it in a subshell.
fCtrRig() {   ## fCtrRig DIR
	dir="$1"
	mkdir -p -- "${dir}/host/${projectName}"
	HOST_TEMP="${dir}/host"
	source "${cicd}/utility/include/run-tmp.bash"
	eval "$(awk '/^(fCtrCleanup|fOtherRun|fCtrOthers|fCtrRunLive|fCtrSweepGone|fCtrImagesBytes)\(\)/, /^}/' "${cicd}/cicd.bash")"
	fEcho_Clean() { printf '%s\n' "$*" >> "${dir}/said"; }
	docker() {
		printf '%s\n' "$*" >> "${dir}/calls"
		case "$*" in
			"ps -aq "*"label=dev.run=${runName}"*) echo c-mine ;;
			"ps -a "*) printf '%s\n' "c-mine|${runName}|$(fPidStamp "$$")" "${STUB_PS:-}" | sed '/^$/d' ;;
			"image ls -q "*dangling=true*) echo sha256:0123456789abcdef ;;
			"image ls ${CTR_IMAGE} "*) printf '%s\n' "${CTR_IMAGE}":{a,b,c,d,e} ;;
			"image inspect "*) printf '%s\n' 100 300 200 '' 50 ;;
		esac
	}
	# shellcheck disable=2034  ## Read by the cleanup, from cicd.bash.
	{ CTR_IMAGE=tukzmon-ci; ctrTag="${CTR_IMAGE}:c"; ctrPassed=1; keepTemp=0; staleGone=0; }
	fRunTmpMake || return 1
	runName="${runTmp##*/}"
	: > "${dir}/calls"; : > "${dir}/said"
}

## Test ID: dezav
fTest_cleanup_takes_own_only() {
	local t="${work}/ctr-cleanup" live='' ok=0
	(
		local dir='' calls='' other=''
		fCtrRig "${t}/quiet" || exit 1
		fCtrCleanup
		calls="$(cat -- "${dir}/calls")"
		## Newest first is b, c, a, e, d: c is this run's, a the one before
		## it, b is newer, and d has no stamp, so it's the oldest.
		[[ "$(grep '^rmi' <<< "${calls}")" == "$(printf 'rmi %s\n' sha256:0123456789abcdef tukzmon-ci:e tukzmon-ci:d)" ]] || { fWhy "removed: ${calls}"; exit 1; }
		grep -qx 'stop -t 5 c-mine' <<< "${calls}" && grep -qx 'rm c-mine' <<< "${calls}" || { fWhy "left its own container: ${calls}"; exit 1; }
		if grep -E '^(ps|image ls)' <<< "${calls}" | grep -qvF 'label=dev.project=tukzmon'; then fWhy "looked past the label: ${calls}"; exit 1; fi
		if grep -qE -- ' -f( |$)|prune' <<< "${calls}"; then fWhy "forced or pruned: ${calls}"; exit 1; fi
		## Another run, live in a folder here, then in a container only.
		sleep 30 &
		live="$!"
		trap 'kill "${live}" 2> /dev/null || true' EXIT
		for other in folder container; do
			fCtrRig "${t}/${other}" || exit 1
			if [[ "${other}" == folder ]]; then
				mkdir -- "${HOST_TEMP}/${projectName}/20990101-000000_001"
				fPidStamp "${live}" > "${HOST_TEMP}/${projectName}/20990101-000000_001/run.pid"
			else
				STUB_PS="c-other|20990101-000000_001|$(fPidStamp "${live}")"
			fi
			fCtrCleanup
			calls="$(cat -- "${dir}/calls")"
			if grep -q '^rmi' <<< "${calls}"; then fWhy "another run in a ${other}, and it removed: ${calls}"; exit 1; fi
			grep -qx 'left the images alone, since run 20990101-000000_001 is live' "${dir}/said" || { fWhy "said: $(cat -- "${dir}/said")"; exit 1; }
			unset STUB_PS
		done
		## --keep-temp keeps the run's containers.
		fCtrRig "${t}/kept" || exit 1
		# shellcheck disable=2034  ## As above.
		keepTemp=1; fCtrCleanup
		if grep -qE '^(stop|rm) ' "${dir}/calls"; then fWhy "--keep-temp, and it removed: $(cat -- "${dir}/calls")"; exit 1; fi
	) && ok=1
	((ok))
}

## Test ID: dezaw
fTest_orphan_containers_stopped() {
	local t="${work}/ctr-gone" live='' ok=0
	(
		local dir='' base=''
		fCtrRig "${t}" || exit 1
		base="${HOST_TEMP}/${projectName}"
		sleep 30 &
		live="$!"
		trap 'kill "${live}" 2> /dev/null || true' EXIT
		mkdir -- "${base}/20990101-000000_003" "${base}/20990101-000000_004"
		: > "${base}/20990101-000000_003/keep"
		fPidStamp "${live}" > "${base}/20990101-000000_004/run.pid"
		## Gone, live, a kept run's, one with no labels, and one from before
		## dev.pid whose run folder is live.
		STUB_PS="$(printf '%s\n' 'c-gone|20990101-000000_001|999999999 1' "c-live|20990101-000000_002|$(fPidStamp "${live}")" \
			'c-kept|20990101-000000_003|999999999 1' 'c-bare||' 'c-older|20990101-000000_004|')"
		fCtrSweepGone
		[[ "$(grep -E '^(stop|rm) ' "${dir}/calls")" == "$(printf '%s\n' 'stop -t 5 c-gone c-bare' 'rm c-gone c-bare')" ]] || { fWhy "calls: $(cat -- "${dir}/calls")"; exit 1; }
		[[ -d "${runTmp}" ]] || { fWhy "swept this run's folder"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dezf4
fTest_sweep_scans_once() {
	local root="${work}/sweep-once" live='' ok=0
	mkdir -p -- "${root}/${projectName}"
	(
		HOST_TEMP="${root}"
		source "${cicd}/utility/include/run-tmp.bash"
		local base="${HOST_TEMP}/${projectName}" d='' n=''
		for d in 20990101-000000_00{1..4}; do mkdir -- "${base}/${d}"; printf '999999999 1' > "${base}/${d}/run.pid"; done
		TMPDIR="${base}/20990101-000000_003/sub" sleep 30 &
		live="$!"
		trap 'kill "${live}" 2> /dev/null || true' EXIT
		for _ in 1 2 3 4 5 6 7 8 9 10; do ! grep -qszF -- "TMPDIR=${base}/20990101-000000_003" "/proc/${live}/environ" || break; sleep 0.1; done
		grep() { echo x >> "${root}/greps"; command grep "$@"; }
		n="$(fSweepStale)"
		[[ "$(wc -l < "${root}/greps")" == 1 ]] || { fWhy "scanned $(wc -l < "${root}/greps") times"; exit 1; }
		[[ "${n}" == 3 && -d "${base}/20990101-000000_003" ]] || { fWhy "took ${n}: $(ls -- "${base}")"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dezf5
fTest_markdownlint_per_rule_set() {
	local t="${work}/mdlint" ok=0
	mkdir -p -- "${t}"
	(
		source "${cicd}/utility/include/lint-markdown.bash"
		fLintRun() { "$@"; }
		markdownlint() { printf '%s\n' "$*" >> "${t}/calls"; [[ " $* " != *" ${bad:-} "* ]]; }
		# shellcheck disable=2034  ## Read by fLintMarkdown.
		{ MARKDOWNLINT_DISABLE=(MD013); MARKDOWNLINT_DISABLE_FOR=("b.md|MD036" "c.md|MD001 MD002" "c.md|MD003"); }
		local want='' bad=''
		want="$(printf '%s\n' '--disable MD013 -- a.md d.md' '--disable MD013 MD036 -- b.md' '--disable MD013 MD001 MD002 MD003 -- c.md')"
		fLintMarkdown a.md b.md c.md d.md || { fWhy "failed with nothing wrong"; exit 1; }
		[[ "$(cat -- "${t}/calls")" == "${want}" ]] || { fWhy "calls: $(cat -- "${t}/calls")"; exit 1; }
		: > "${t}/calls"; bad=b.md
		if fLintMarkdown a.md b.md c.md d.md; then fWhy "passed with b.md failing"; exit 1; fi
		[[ "$(cat -- "${t}/calls")" == "${want}" ]] || { fWhy "stopped at the failure: $(cat -- "${t}/calls")"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: df2sr
fTest_memory_cap_values() {
	local dir="${work}/memcap" ok=0
	mkdir -p -- "${dir}"
	(
		## As cicd.bash has it, reading a meminfo of this test's.
		eval "$(awk '/^fMemCap\(\)/, /^}/' "${cicd}/cicd.bash" | sed "s|/proc/meminfo|${dir}/meminfo|")"
		fCase() {   ## fCase MEMTOTAL_KB CAP WANT
			if [[ -n "$1" ]]; then printf 'MemTotal:       %s kB\nMemFree:  1 kB\n' "$1" > "${dir}/meminfo"; else printf 'MemFree:  1 kB\n' > "${dir}/meminfo"; fi
			memCap="unset"
			CICD_MEM_CAP="$2" fMemCap || { fWhy "${1:-no} kB, cap '$2': refused"; return 1; }
			[[ "${memCap}" == "$3" ]] || { fWhy "${1:-no} kB, cap '$2': '${memCap}', not '$3'"; return 1; }
		}
		## 125, 48 and 8 GiB, and no MemTotal at all.
		fCase 131072000 '' 32g && fCase 50331648 '' 16g && fCase 8388608 '' 4g && fCase '' '' 4g \
			&& fCase 50331648 7g 7g && fCase 50331648 7G 7g && fCase 50331648 512m 512m && fCase 50331648 none '' || exit 1
		local bad=''
		for bad in 'x[$(touch '"${dir}/ran"')]' '0' '07g' '7gb' '7 g' '-1' 'None' '1.5g'; do
			if CICD_MEM_CAP="${bad}" fMemCap; then fWhy "took '${bad}' as '${memCap}'"; exit 1; fi
		done
		[[ ! -e "${dir}/ran" ]] || { fWhy "a \$(...) in CICD_MEM_CAP ran"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: df2ss
fTest_containers_capped_no_swap() {
	local dir="${work}/ctrmem" ok=0 hits=''
	mkdir -p -- "${dir}"
	printf 'MemTotal:       50331648 kB\n' > "${dir}/meminfo"
	(
		## fMemCap and the lines that make ctrMem from it, as cicd.bash has them.
		eval "$(awk '/^fMemCap\(\)/, /^}/' "${cicd}/cicd.bash" | sed "s|/proc/meminfo|${dir}/meminfo|")"
		eval "$(awk '/^fCtrRun\(\)/, /^}/' "${cicd}/cicd.bash")"
		local ctrMemLines=''
		ctrMemLines="$(awk '/^memCap=""$/, /ctrMem=\(--memory/' "${cicd}/cicd.bash")"
		[[ -n "${ctrMemLines}" ]] || { fWhy "cicd.bash makes no ctrMem"; exit 1; }
		fDie() { printf 'DIE %s\n' "$*" >> "${dir}/calls"; return 1; }
		docker() { printf '%s\n' "$*" >> "${dir}/calls"; }
		# shellcheck disable=2034  ## Read by fCtrRun, from cicd.bash.
		{ keepTemp=0; runName=run; ctrLabels=(--label dev.project=tukzmon); jobs=2; }
		fCase() {   ## fCase CAP WANT
			: > "${dir}/calls"
			# shellcheck disable=2034  ## Read by fMemCap, from cicd.bash.
			CICD_MEM_CAP="$1"
			eval "${ctrMemLines}"
			fCtrRun build img true
			if [[ -n "$2" ]]; then
				[[ " $(cat -- "${dir}/calls") " == *" --memory $2 --memory-swap $2 --oom-score-adj 1000 "* ]] || { fWhy "cap '$1': $(cat -- "${dir}/calls")"; return 1; }
			else
				[[ " $(cat -- "${dir}/calls") " != *" --memory"* && " $(cat -- "${dir}/calls") " != *"--oom-score-adj"* ]] || { fWhy "cap '$1' is capped: $(cat -- "${dir}/calls")"; return 1; }
			fi
		}
		fCase '' 16g && fCase 7g 7g && fCase none '' || exit 1
	) && ok=1
	((ok)) || return 1
	## Every docker or podman run and create in cicd.bash, continuation lines
	## joined, takes ctrMem, Nix's too.
	hits="$(awk '!/^[ \t]*#/ { line = line $0; if (/\\$/) { sub(/\\$/, "", line); next }
		if (line ~ /(docker|podman)[ \t]+(run|create)[ \t]/ && index(line, "${ctrMem[@]}") == 0) print FNR ": " line; line = "" }' "${cicd}/cicd.bash")"
	[[ -z "${hits}" ]] || { fWhy "uncapped:"; printf '      %s\n' "${hits}"; return 1; }
}

## Test ID: df2st
fTest_capped_scope_rerun() {
	local t="${work}/memscope" out='' rc=0 f='' want=''
	mkdir -p -- "${t}/bin" "${t}/home" "${t}/host/${projectName}"
	## Format's tools stand in, and systemd-run logs its arguments and exits
	## STUB_SR_RC without running anything.
	for f in cargo clang-format black choom; do printf '#!/bin/sh\nexit 0\n' > "${t}/bin/${f}"; done
	printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexit "${STUB_SR_RC:-0}"\n' "${t}/calls" > "${t}/bin/systemd-run"
	chmod +x -- "${t}/bin/"*
	fRun() {   ## fRun CAP [ENV...]
		local cap="$1"; shift
		rc=0; : > "${t}/calls"
		out="$(env -u TUKZMON_IN_IMAGE -u TUKZMON_MEM_SCOPE CICD_MEM_CAP="${cap}" HOME="${t}/home" HOST_TEMP="${t}/host" PATH="${t}/bin:${PATH}" "$@" \
			bash "${cicd}/cicd.bash" --backlog-run-quick format --no-container 2>&1)" || rc=$?
	}
	fRun 7g
	want="--user --scope --quiet -p MemoryMax=7G -p MemorySwapMax=0 -p OOMPolicy=continue choom -n 1000 -- bash ${cicd}/cicd.bash --backlog-run-quick format --no-container"
	((rc == 0)) && [[ "$(cat -- "${t}/calls")" == "$(printf '%s\n' '--user --scope --quiet true' "${want}")" ]] \
		|| { fWhy "7g, exit ${rc}, systemd-run got: $(cat -- "${t}/calls")"; return 1; }
	[[ "${out}" != *"Starting Format"* ]] || { fWhy "7g ran Format outside the scope: ${out}"; return 1; }
	for f in 'x[$(touch '"${t}/ran"')]' 0 24gb; do
		fRun "${f}"
		((rc != 0)) && [[ "${out}" == *"CICD_MEM_CAP '${f}' isn't a size like 24g, or none"* ]] || { fWhy "'${f}' gave exit ${rc}: ${out}"; return 1; }
		[[ ! -s "${t}/calls" && "${out}" != *"Starting"* ]] || { fWhy "'${f}' started something: ${out}"; return 1; }
		[[ -z "$(ls -A -- "${t}/host/${projectName}")" ]] || { fWhy "'${f}' made a run folder"; return 1; }
	done
	[[ ! -e "${t}/ran" ]] || { fWhy "a \$(...) in CICD_MEM_CAP ran"; return 1; }
	## none, a run already in its scope, and a box with no user systemd run
	## Format here, with no scope.
	for f in none 'scope' 'no-systemd'; do
		case "${f}" in
			none) fRun none ;;
			scope) fRun 7g TUKZMON_MEM_SCOPE=7g ;;
			no-systemd) fRun 7g STUB_SR_RC=1 ;;
		esac
		((rc == 0)) && [[ "${out}" == *"PASS Format"* ]] || { fWhy "${f} gave exit ${rc}: ${out}"; return 1; }
		[[ "$(cat -- "${t}/calls")" != *MemoryMax* ]] || { fWhy "${f} reran in a scope: $(cat -- "${t}/calls")"; return 1; }
	done
}

## Test ID: df31j
fTest_demo_env_isolated() {
	local out=''
	## numpy and python-xlib are stubbed, since the image has neither and only
	## the env is checked.
	if ! out="$(SESSION_MANAGER='local/x:@/tmp/.ICE-unix/1' DBUS_SESSION_BUS_ADDRESS='unix:path=/run/x' SSH_AUTH_SOCK=/run/x/ssh \
		XDG_SESSION_ID=2 XAUTHORITY=/run/x/xa WAYLAND_DISPLAY=wayland-0 GTK_MODULES=atk-bridge TUKZMON_STRAY=1 LANG=C.UTF-8 LC_TIME=C.UTF-8 \
		python3 -I -B - "${cicd}/utility/demo/demo-video.py" 2>&1 <<- 'EOF'
			import importlib.util, sys, types
			from pathlib import Path
			stub = types.ModuleType("stub")
			stub.__getattr__ = lambda name: object
			sys.modules.update({"numpy": stub, "Xlib": stub, "Xlib.X": stub, "Xlib.display": stub})
			spec = importlib.util.spec_from_file_location("demo", sys.argv[1])
			demo = importlib.util.module_from_spec(spec)
			spec.loader.exec_module(demo)
			profile = types.SimpleNamespace(scale=1, size=(960, 540), band=0)
			screen = demo.Screen(":89", profile, types.SimpleNamespace(path=Path("/nowhere")))
			panel = demo.Panel(screen, Path("/nowhere"), Path("/nowhere"))
			for name, env in (("Screen.env", screen.env()), ("Panel.desk_env", panel.desk_env())):
			    live = sorted(k for k in env if k in ("SESSION_MANAGER", "DBUS_SESSION_BUS_ADDRESS", "SSH_AUTH_SOCK", "XDG_SESSION_ID", "XAUTHORITY", "WAYLAND_DISPLAY", "GTK_MODULES", "TUKZMON_STRAY"))
			    if live or env.get("DISPLAY") != ":89" or "PATH" not in env or env.get("LC_TIME") != "C.UTF-8":
			        sys.exit(f"{name}: live {live}, DISPLAY {env.get('DISPLAY')}, PATH {'PATH' in env}, LC_TIME {env.get('LC_TIME')}")
		EOF
	)"; then
		fWhy "${out}"
		return 1
	fi
}

## Test ID: df336
fTest_demo_cleanup_on_term() {
	local root="${work}/demo-term" pid='' rc=0 base='' sig='' ok=0
	mkdir -p -- "${root}"
	## The take is a stand-in that waits, so only the run folder and the
	## signal are checked.
	cat > "${root}/take.py" <<- 'EOF'
		import importlib.util, sys, time, types
		from pathlib import Path
		stub = types.ModuleType("stub")
		stub.__getattr__ = lambda name: object
		sys.modules.update({"numpy": stub, "Xlib": stub, "Xlib.X": stub, "Xlib.display": stub})
		spec = importlib.util.spec_from_file_location("demo", sys.argv[1])
		demo = importlib.util.module_from_spec(spec)
		spec.loader.exec_module(demo)
		ready = Path(sys.argv[2])
		demo.parse_args = lambda: types.SimpleNamespace(display=":89", takes=["gif"], shot=None, keep_work=False)
		def record(opts, take, base):
		    ready.write_text(str(base))
		    time.sleep(30)
		demo.record = record
		demo.main()
	EOF
	for sig in TERM KILL; do
		: > "${root}/ready"
		env -u TMPDIR HOST_TEMP="${root}" python3 -I -B "${root}/take.py" "${cicd}/utility/demo/demo-video.py" "${root}/ready" > /dev/null 2>&1 &
		pid="$!"
		for _ in $(seq 50); do [[ ! -s "${root}/ready" ]] || break; sleep 0.1; done
		base="$(cat -- "${root}/ready" 2> /dev/null || true)"
		[[ -n "${base}" ]] || { kill -KILL "${pid}" 2> /dev/null || true; fWhy "${sig}: the take never started"; return 1; }
		if [[ "${sig}" == TERM ]]; then
			( source "${cicd}/utility/include/run-tmp.bash"; fRunLive "${base}" ) || { fWhy "run.pid doesn't name the live run: $(cat -- "${base}/run.pid" 2> /dev/null || true)"; kill -KILL "${pid}" 2> /dev/null || true; return 1; }
		fi
		kill "-${sig}" "${pid}"
		## quiet, or bash reports the KILL
		rc=0; wait "${pid}" 2> /dev/null || rc=$?
		if [[ "${sig}" == TERM ]]; then
			((rc == 143)) && [[ ! -e "${base}" ]] || { fWhy "TERM gave exit ${rc}, folder $(find "${base}" -mindepth 1 -maxdepth 1 -printf '%f ' 2> /dev/null || true)"; return 1; }
			continue
		fi
		[[ -d "${base}" ]] || { fWhy "KILL left no folder to sweep"; return 1; }
		(
			HOST_TEMP="${root}"
			source "${cicd}/utility/include/run-tmp.bash"
			n="$(fSweepStale)"
			[[ "${n}" == 1 && ! -e "${base}" ]] || { fWhy "the sweep took ${n}: $(find "${base}" -mindepth 1 -maxdepth 1 -printf '%f ' 2> /dev/null || true)"; exit 1; }
		) && ok=1
	done
	((ok))
}

## Test ID: df3a6
fTest_demo_encode_jobs() {
	local out=''
	[[ " $(source "${cicd}/config.bash" && echo "${HEAVY_STEPS[*]}") " == *" fStepDemo "* ]] || { fWhy "fStepDemo isn't in HEAVY_STEPS"; return 1; }
	grep -Fq 'demo-video.py" --lib-dir "${rel}" --history-bin "${rel}/examples/demo-history" --jobs "${jobs}"' -- "${cicd}/cicd.bash" \
		|| { fWhy "fStepDemo doesn't pass --jobs"; return 1; }
	## Every ffmpeg command in the file, so a new one can't miss it.
	if ! out="$(python3 -I -B - "${cicd}/utility/demo/demo-video.py" 2>&1 <<- 'EOF'
			import argparse, ast, importlib.util, sys, types
			src = open(sys.argv[1], encoding="utf-8").read()
			calls = [n for n in ast.walk(ast.parse(src)) if isinstance(n, ast.List) and n.elts
			         and isinstance(n.elts[0], ast.Constant) and n.elts[0].value == "ffmpeg"]
			if len(calls) < 6:
			    sys.exit(f"found only {len(calls)} ffmpeg commands")
			for n in calls:
			    text = ast.get_source_segment(src, n)
			    if '"-threads"' not in text:
			        sys.exit(f"line {n.lineno}: an ffmpeg with no -threads")
			    if '"libx265"' in text and "pools={jobs}" not in text:
			        sys.exit(f"line {n.lineno}: x265 with no pools")
			stub = types.ModuleType("stub")
			stub.__getattr__ = lambda name: object
			sys.modules.update({"numpy": stub, "Xlib": stub, "Xlib.X": stub, "Xlib.display": stub})
			spec = importlib.util.spec_from_file_location("demo", sys.argv[1])
			demo = importlib.util.module_from_spec(spec)
			spec.loader.exec_module(demo)
			if demo.job_count("3") != 3 or demo.quarter_of_cpus() < 1:
			    sys.exit("job_count or quarter_of_cpus")
			for bad in ("0", "x[$(true)]", "8 9", "-1"):
			    try:
			        demo.job_count(bad)
			    except argparse.ArgumentTypeError:
			        continue
			    sys.exit(f"took jobs '{bad}'")
		EOF
	)"; then
		fWhy "${out}"
		return 1
	fi
}

## Test ID: df3a7
fTest_demo_display_taken() {
	local out='' root="${work}/demo-x"
	mkdir -p -- "${root}/.X11-unix"
	if ! out="$(python3 -I -B - "${cicd}/utility/demo/demo-video.py" "${root}" 2>&1 <<- 'EOF'
			import importlib.util, os, socket, sys, types
			from pathlib import Path
			stub = types.ModuleType("stub")
			stub.__getattr__ = lambda name: object
			sys.modules.update({"numpy": stub, "Xlib": stub, "Xlib.X": stub, "Xlib.display": stub})
			spec = importlib.util.spec_from_file_location("demo", sys.argv[1])
			demo = importlib.util.module_from_spec(spec)
			spec.loader.exec_module(demo)
			demo.X_TMP = root = Path(sys.argv[2])
			def listen(addr):
			    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
			    s.bind(addr)
			    s.listen(1)
			    return s
			def want(num, taken, why):
			    if demo.display_taken(num) != taken:
			        sys.exit(f":{num} {why}: taken is {not taken}")
			want(89, False, "with nothing")
			with listen(str(root / ".X11-unix/X89")):
			    want(89, True, "with a socket")
			    if demo.pick_display(":89", False) != ":88":
			        sys.exit("pick_display didn't step past a taken :89")
			want(89, False, "with a stale socket file")
			with listen("\0" + str(root / ".X11-unix/X88")):
			    want(88, True, "with an abstract socket")
			(root / ".X87-lock").write_text(f"{os.getpid()}\n")
			want(87, True, "with a live lock")
			(root / ".X86-lock").write_text("999999999\n")
			want(86, False, "with a dead lock")
		EOF
	)"; then
		fWhy "${out}"
		return 1
	fi
}

## Test ID: df53t
fTest_demo_asset_every_scene() {
	local out='' root="${work}/demo-asset"
	mkdir -p -- "${root}/assets"
	## The take is a stand-in gif, so only which runs replace the asset is checked.
	if ! out="$(python3 -I -B - "${cicd}/utility/demo/demo-video.py" "${root}" 2>&1 <<- 'EOF'
			import importlib.util, sys, types
			from pathlib import Path
			stub = types.ModuleType("stub")
			stub.__getattr__ = lambda name: object
			sys.modules.update({"numpy": stub, "Xlib": stub, "Xlib.X": stub, "Xlib.display": stub})
			spec = importlib.util.spec_from_file_location("demo", sys.argv[1])
			demo = importlib.util.module_from_spec(spec)
			spec.loader.exec_module(demo)
			demo.REPO = root = Path(sys.argv[2])
			demo.place = lambda *_: (1.0, 10.0)
			asset, gif = root / "assets/demo.gif", root / "take.gif"
			gif.write_bytes(b"new")
			some, every = ["days"], list(demo.SCENES)
			for scenes, forced, never, replaced in (
			    (some, False, False, False),
			    (some, True, False, True),
			    ([], False, False, True),
			    (every, False, False, True),
			    ([], False, True, False),
			):
			    asset.write_bytes(b"old")
			    opts = types.SimpleNamespace(scenes=scenes, asset=forced, no_asset=never, out_dir=root, no_rotate=True)
			    demo.place_gif(gif, opts)
			    if (asset.read_bytes() == b"new") != replaced:
			        sys.exit(f"scenes {scenes}, --asset {forced}, --no-asset {never}: replaced is {not replaced}")
		EOF
	)"; then
		fWhy "${out}"
		return 1
	fi
}

## Test ID: df4ks
fTest_codeql_report_failures() {
	local t="${work}/codeql-report" out='' rc=0
	mkdir -p -- "${t}/src/a"
	printf 'fn main() {\n    let p = &*q;\n    let x = 1;\n}\n' > "${t}/src/a/m.rs"
	## SARIF as codeql writes it, cut down to what the report reads.
	fSarif() {   ## fSarif FILE LINES_OF_OURS [LINE...]
		local f="$1" loc="$2" results='' n=''
		shift 2
		for n in "$@"; do
			results+="${results:+,}{\"ruleId\":\"rust/x\",\"message\":{\"text\":\"bad\"},\"locations\":[{\"physicalLocation\":{\"artifactLocation\":{\"uri\":\"a/m.rs\"},\"region\":{\"startLine\":${n}}}}]}"
		done
		printf '{"runs":[{"tool":{"driver":{"rules":[{"id":"rust/x"}]}},"properties":{"metricResults":[{"ruleId":"rust/summary/lines-of-user-code","value":%s}]},"results":[%s]}]}\n' "${loc}" "${results}" > "${f}"
	}
	fReport() { rc=0; out="$(python3 -I "${cicd}/utility/codeql-report.py" --root "${t}/src" --supp "${t}/supp" "$@" 2>&1)" || rc=$?; }
	printf '# why\nrust/x a/m.rs let p = &*q;\ncpp/y b.cpp delete p;\n' > "${t}/supp"
	fSarif "${t}/one.sarif" 4 2
	fReport "${t}/one.sarif"
	((rc == 0)) || { fWhy "a suppressed finding, and one of another language, failed (${rc}): ${out}"; return 1; }
	fSarif "${t}/two.sarif" 4 2 3
	fReport "${t}/two.sarif"
	((rc == 1)) && [[ "${out}" == *"a/m.rs:3: rust/x: bad"* && "${out}" != *"a/m.rs:2:"* ]] || { fWhy "an unsuppressed finding (${rc}): ${out}"; return 1; }
	fSarif "${t}/none.sarif" 4
	fReport "${t}/none.sarif"
	((rc == 1)) && [[ "${out}" == *"matches nothing, so it can go: rust/x a/m.rs"* && "${out}" != *"cpp/y"* ]] || { fWhy "a stale suppression (${rc}): ${out}"; return 1; }
	fSarif "${t}/empty.sarif" 0 2
	fReport "${t}/empty.sarif"
	((rc == 1)) && [[ "${out}" == *"no lines of our code"* ]] || { fWhy "an empty database (${rc}): ${out}"; return 1; }
	printf 'rust/x a/m.rs\n' > "${t}/supp"
	fReport "${t}/one.sarif"
	((rc == 2)) || { fWhy "a suppression with no line text (${rc}): ${out}"; return 1; }
}

## Test ID: df4xa
fTest_installer_version_order() {
	local picked='' ok=0
	(
		source "${cicd}/../install.bash"
		fRows() { printf '%s\n' "$@"; }
		picked="$(fRows 'v1.0.0-rc.1 - pre' 'v1.0.0 - full' 'v1.0.0-beta.2 - pre' 'v0.9.9 - full' 'v1.1.0 draft full' | fPickTag stable)"
		[[ "${picked}" == v1.0.0 ]] || { fWhy "stable took '${picked}', not v1.0.0"; exit 1; }
		picked="$(fRows 'v1.0.0-rc.1 - pre' 'v1.0.0 - full' 'v1.0.0-beta.2 - pre' 'v1.1.0 draft full' | fPickTag dev)"
		[[ "${picked}" == v1.0.0 ]] || { fWhy "dev took '${picked}', not v1.0.0 over its prereleases"; exit 1; }
		picked="$(fRows 'v1.0.0-alpha.2 - pre' 'v1.0.0-beta.10 - pre' 'v1.0.0-beta.9 - pre' 'v1.0.0-beta - pre' | fPickTag dev)"
		[[ "${picked}" == v1.0.0-beta.10 ]] || { fWhy "dev took '${picked}', not v1.0.0-beta.10"; exit 1; }
		picked="$(fRows 'v1.0.0-beta.1 - pre' | fPickTag stable)"
		[[ -z "${picked}" ]] || { fWhy "stable took the prerelease '${picked}'"; exit 1; }
		picked="$(fRows 'v1.10.0 - full' 'v1.9.0 - full' 'v1.2.0 - full' | fPickTag stable)"
		[[ "${picked}" == v1.10.0 ]] || { fWhy "took '${picked}', not v1.10.0"; exit 1; }
		picked="$(printf '[{"tag_name": "v2.0.0", "body": "a \\"tag_name\\": \\"v9\\"", "draft": true, "prerelease": false},\n {"tag_name":"v1.0.0-beta.1","draft":false,\n"prerelease":true}]' | fReleaseRows)"
		[[ "${picked}" == $'v2.0.0 draft full\nv1.0.0-beta.1 - pre' ]] || { fWhy "release rows: ${picked}"; exit 1; }
	) && ok=1
	((ok))
}

## The installer's stand-in release, tools and box, in folder T. Sets the caller's tag, deb and pkgRoot.
fInstallerRig() {
	local t="${1}" sums=''
	tag=v1.0.0-beta.10; deb=tukzmon-1.0.0-beta.10-linux-x86_64.deb
	mkdir -p -- "${t}/bin" "${t}/home" "${t}/tmp" "${t}/srv/${tag}"
	## A release list with only a draft and prereleases, served by a curl
	## that reads files.
	printf '[{"tag_name":"v1.0.0","draft":true,"prerelease":false},{"tag_name":"v1.0.0-beta.2","draft":false,"prerelease":true},{"tag_name":"%s","draft":false,"prerelease":true}]\n' "${tag}" > "${t}/srv/releases.json"
	cat > "${t}/bin/curl" << 'SHIM'
#!/bin/sh
out=''; w=''; url=''
while [ $# -gt 0 ]; do case "$1" in
	-o) out="$2"; shift 2 ;; -w) w="$2"; shift 2 ;;
	--proto|--proto-redir|--config) shift 2 ;; -*) shift ;; *) url="$1"; shift ;;
esac; done
case "${url}" in
	https://api.github.com/repos/tukzedo/tukzmon/releases?per_page=100) f="${FAKE_SRV}/releases.json" ;;
	https://github.com/tukzedo/tukzmon/releases/download/*) f="${FAKE_SRV}/${url#https://github.com/tukzedo/tukzmon/releases/download/}" ;;
	*) f='' ;;
esac
if [ -n "${f}" ] && [ -f "${f}" ]; then cp "${f}" "${out}"; [ -z "${w}" ] || printf 200; exit 0; fi
[ -z "${w}" ] || { printf 404; exit 0; }
exit 22
SHIM
	printf '#!/bin/sh\ncase "$1" in -s) echo Linux ;; *) echo x86_64 ;; esac\n' > "${t}/bin/uname"
	printf '#!/bin/sh\nprintf "\\tlibxfce4panel-2.0.so.4 (libc6,x86-64) => /usr/lib64/libxfce4panel-2.0.so.4\\n"\n' > "${t}/bin/ldconfig"
	printf '#!/bin/sh\nexit 0\n' > "${t}/bin/pgrep"
	## The panel says it's 4.20.7, or FAKE_PANEL's version, or nothing when that's empty.
	printf '#!/bin/sh\nif [ "$1" = --version ]; then [ -z "${FAKE_PANEL-4.20.7}" ] || echo "xfce4-panel ${FAKE_PANEL-4.20.7} (Xfce x)"; exit 0; fi\necho "$*" >> "%s/panel.log"\n' "${t}" > "${t}/bin/xfce4-panel"
	printf '#!/bin/sh\n' > "${t}/bin/xfconf-query"
	printf '#!/bin/sh\nexit 1\n' > "${t}/bin/rpm"
	## dpkg-query prints dpkg-<package> for the package it's asked about.
	printf '#!/bin/sh\nfor a; do p="$a"; done\n[ -f "%s/dpkg-$p" ] || exit 1\ncat "%s/dpkg-$p"\n' "${t}" "${t}" > "${t}/bin/dpkg-query"
	## ldd prints ldd.out when there is one, as glibc's ldd does on a system that's too old.
	printf '#!/bin/sh\nif [ -f "%s/ldd.out" ]; then cat "%s/ldd.out"; else exec %s "$@"; fi\n' "${t}" "${t}" "$(command -v ldd)" > "${t}/bin/ldd"
	printf '#!/bin/sh\necho "glibc 2.36"\n' > "${t}/bin/getconf"
	printf '#!/bin/sh\necho "$*" >> "%s/apt.log"\n' "${t}" > "${t}/bin/apt-get"
	printf '#!/bin/sh\nexec "$@"\n' > "${t}/bin/sudo"
	chmod +x "${t}/bin/"*
	pkgRoot="${t}/pkg"
	mkdir -p -- "${pkgRoot}/DEBIAN" "${pkgRoot}/usr/lib/x86_64-linux-gnu/xfce4/panel/plugins" "${pkgRoot}/usr/bin" "${pkgRoot}/usr/share/xfce4/panel/plugins"
	printf 'Package: tukzmon\nVersion: 1.0.0~beta.10\nArchitecture: amd64\nMaintainer: x <x@example.com>\nDescription: x\n' > "${pkgRoot}/DEBIAN/control"
	echo 'lib 10' > "${pkgRoot}/usr/lib/x86_64-linux-gnu/xfce4/panel/plugins/libtukzmon.so"
	echo 'settings 10' > "${pkgRoot}/usr/bin/tukzmon-settings"
	echo 'desktop 10' > "${pkgRoot}/usr/share/xfce4/panel/plugins/tukzmon.desktop"
	dpkg-deb --root-owner-group -b "${pkgRoot}" "${t}/srv/${tag}/${deb}" > /dev/null || { fWhy "couldn't build the stand-in .deb"; return 1; }
	sums="${t}/srv/${tag}/tukzmon-1.0.0-beta.10-sha256sums.txt"
	(cd "${t}/srv/${tag}" && sha256sum -- "${deb}" > "${sums}")
}

## Test ID: df4xb
fTest_installer_installs() {
	local t="${work}/installer" out='' rc=0 f='' lib='' share='' pkgRoot='' tag='' deb=''
	fInstallerRig "${t}" || return 1
	## setsid, so a run by hand doesn't ask on its terminal.
	fRun() { rc=0; out="$(cd / && env -u XDG_DATA_HOME FAKE_SRV="${t}/srv" HOME="${1}" TMPDIR="${t}/tmp" PATH="${t}/bin:${PATH}" setsid -w bash "${cicd}/../install.bash" "${@:2}" < "${feed}" 2>&1)" || rc=$?; }
	local feed=/dev/null
	fRun "${t}/home" --target=bogus
	((rc == 2)) || { fWhy "a bad --target gave ${rc}: ${out}"; return 1; }
	fRun "${t}/home"
	((rc == 1)) && [[ "${out}" == *"no terminal to ask on"* && ! -e "${t}/home/.local" ]] || { fWhy "nobody to ask still installed (${rc}): ${out}"; return 1; }
	feed="${t}/no"; echo n > "${feed}"
	fRun "${t}/home"
	((rc == 0)) && [[ "${out}" == *"Stopped. Nothing was touched."* && ! -e "${t}/home/.local" ]] || { fWhy "a no still installed (${rc}): ${out}"; return 1; }
	feed=/dev/null
	fRun "${t}/home" --yes
	((rc == 0)) || { fWhy "the user install failed (${rc}): ${out}"; return 1; }
	[[ "${out}" == *"${tag}, the newest prerelease, since there's no stable release yet"* ]] || { fWhy "didn't take the newest prerelease: ${out}"; return 1; }
	[[ "${out}" == *"From:      https://github.com/tukzedo/tukzmon/releases/tag/${tag}"* ]] || { fWhy "the plan doesn't name the release page: ${out}"; return 1; }
	## In the folders the panel pairs with its own lib folder, lib64 here.
	lib="${t}/home/.local/lib64/xfce4/panel/plugins"; share="${t}/home/.local/share/xfce4/panel/plugins"
	for f in "${pkgRoot}/usr/lib/x86_64-linux-gnu/xfce4/panel/plugins/libtukzmon.so" "${pkgRoot}/usr/bin/tukzmon-settings"; do
		cmp -s -- "${lib}/${f##*/}" "${f}" || { fWhy "${lib}/${f##*/} isn't the package's: ${out}"; return 1; }
	done
	[[ -x "${lib}/tukzmon-settings" ]] || { fWhy "tukzmon-settings isn't executable"; return 1; }
	cmp -s -- "${share}/tukzmon.desktop" "${pkgRoot}/usr/share/xfce4/panel/plugins/tukzmon.desktop" || { fWhy "no .desktop file in ${share}"; return 1; }
	[[ "$(cat -- "${t}/panel.log")" == --restart ]] || { fWhy "the panel log: $(cat -- "${t}/panel.log")"; return 1; }
	fRun "${t}/home" --yes
	((rc == 0)) && [[ "${out}" == *"Already up to date"* ]] || { fWhy "a second run (${rc}): ${out}"; return 1; }
	[[ "$(wc -l < "${t}/panel.log")" -eq 1 ]] || { fWhy "a second run restarted the panel"; return 1; }

	## The system install goes through apt-get, once, and names the user copy
	## that shadows it.
	echo 'installed 1.0.0~beta.2' > "${t}/dpkg-tukzmon"
	fRun "${t}/home" --target system --yes
	((rc == 0)) && [[ "${out}" == *"over 1.0.0~beta.2"* && "${out}" == *"is a user install"* ]] || { fWhy "the system install (${rc}): ${out}"; return 1; }
	[[ "$(cat -- "${t}/apt.log")" == "install -y "*"/${deb}" ]] || { fWhy "apt-get got: $(cat -- "${t}/apt.log")"; return 1; }
	echo 'installed 1.0.0~beta.10' > "${t}/dpkg-tukzmon"
	fRun "${t}/home" --target system --yes
	((rc == 0)) && [[ "${out}" == *"Already up to date"* ]] || { fWhy "a second system run (${rc}): ${out}"; return 1; }
	[[ "$(wc -l < "${t}/apt.log")" -eq 1 ]] || { fWhy "a second system run ran apt-get"; return 1; }

	## A package that doesn't match its sum installs nothing.
	echo 'tampered' >> "${t}/srv/${tag}/${deb}"
	mkdir -- "${t}/home2"
	fRun "${t}/home2" --yes
	((rc == 1)) && [[ "${out}" == *"checksum doesn't match"* && ! -e "${t}/home2/.local" ]] || { fWhy "a bad sum (${rc}): ${out}"; return 1; }
	[[ -z "$(ls -A -- "${t}/tmp")" ]] || { fWhy "left in its temp folder: $(ls -A -- "${t}/tmp")"; return 1; }
}

## Test ID: dg3pd
fTest_installer_refuses_what_cant_load() {
	local t="${work}/installer-old" out='' rc=0 pkgRoot='' tag='' deb='' at='/x/unpacked/usr/lib/x86_64-linux-gnu/xfce4/panel/plugins/libtukzmon.so' bin='/x/unpacked/usr/bin/tukzmon-settings'
	fInstallerRig "${t}" || return 1
	fRun() { rc=0; out="$(cd / && env -u XDG_DATA_HOME FAKE_SRV="${t}/srv" HOME="${t}/${1}" TMPDIR="${t}/tmp" PATH="${t}/bin:${PATH}" setsid -w bash "${cicd}/../install.bash" --yes < /dev/null 2>&1)" || rc=$?; }
	## As glibc 2.36's ldd prints it for this build.
	printf '%s:\n%s: /lib/x86_64-linux-gnu/libc.so.6: version `GLIBC_2.38'"'"' not found (required by %s)\n%s: /lib/x86_64-linux-gnu/libc.so.6: version `GLIBC_2.39'"'"' not found (required by %s)\n\tlibc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007f9cde460000)\n%s:\n%s: /lib/x86_64-linux-gnu/libc.so.6: version `GLIBC_2.34'"'"' not found (required by %s)\n\tlibQt6Core.so.6 => not found\n' \
		"${at}" "${at}" "${at}" "${at}" "${at}" "${bin}" "${bin}" "${bin}" > "${t}/ldd.out"
	fRun home1
	((rc == 1)) && [[ "${out}" == *"needs glibc 2.39 or later, and this system has 2.36"* && ! -e "${t}/home1/.local" && ! -e "${t}/panel.log" ]] || { fWhy "an old glibc (${rc}): ${out}"; return 1; }
	printf '%s:\n%s: /lib/x86_64-linux-gnu/libstdc++.so.6: version `GLIBCXX_3.4.32'"'"' not found (required by %s)\n' "${bin}" "${bin}" "${bin}" > "${t}/ldd.out"
	fRun home1
	((rc == 1)) && [[ "${out}" == *"needs newer libraries than this system has: GLIBCXX_3.4.32 in libstdc++.so.6"* && ! -e "${t}/home1/.local" ]] || { fWhy "an old libstdc++ (${rc}): ${out}"; return 1; }
	## A missing library is only noted, by its own name.
	printf '%s:\n\tlibc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007f9cde460000)\n%s:\n\tlibQt6Core.so.6 => not found\n' "${at}" "${bin}" > "${t}/ldd.out"
	fRun home1
	((rc == 0)) && [[ "${out}" == *"These libraries aren't installed: libQt6Core.so.6 tukzmon needs"* && -e "${t}/home1/.local" ]] || { fWhy "a missing library (${rc}): ${out}"; return 1; }
	: > "${t}/ldd.out"
	## The panel's version, from the panel or from dpkg when it can't say.
	FAKE_PANEL=4.18.6 fRun home2
	((rc == 1)) && [[ "${out}" == *"needs the XFCE 4.20 panel or later, and this one is 4.18.6"* && ! -e "${t}/home2/.local" ]] || { fWhy "a 4.18 panel (${rc}): ${out}"; return 1; }
	echo 'installed 4.18.6-1' > "${t}/dpkg-xfce4-panel"
	FAKE_PANEL='' fRun home2
	((rc == 1)) && [[ "${out}" == *"this one is 4.18.6"* && ! -e "${t}/home2/.local" ]] || { fWhy "a 4.18 panel by dpkg (${rc}): ${out}"; return 1; }
	echo 'installed 1:4.20.4-1' > "${t}/dpkg-xfce4-panel"
	FAKE_PANEL='' fRun home2
	((rc == 0)) && [[ -e "${t}/home2/.local" ]] || { fWhy "a 4.20 panel by dpkg (${rc}): ${out}"; return 1; }
	FAKE_PANEL=4.20 fRun home3
	((rc == 0)) || { fWhy "a 4.20 panel (${rc}): ${out}"; return 1; }
	[[ -z "$(ls -A -- "${t}/tmp")" ]] || { fWhy "left in its temp folder: $(ls -A -- "${t}/tmp")"; return 1; }
}

## Test ID: dg3pe
fTest_installer_relative_tmpdir() {
	local t="${work}/installer-reltmp" out='' rc=0 pkgRoot='' tag='' deb='' rpm='' c=''
	fInstallerRig "${t}" || return 1
	: > "${t}/ldd.out"
	mkdir -- "${t}/reltmp" "${t}/rbin"
	fRun() { rc=0; out="$(cd "${t}" && env -u XDG_DATA_HOME FAKE_SRV="${t}/srv" HOME="${t}/${1}" TMPDIR=reltmp PATH="${2}" setsid -w bash "${cicd}/../install.bash" --yes < /dev/null 2>&1)" || rc=$?; }
	fRun home1 "${t}/bin:${PATH}"
	((rc == 0)) && [[ -e "${t}/home1/.local/share/xfce4/panel/plugins/tukzmon.desktop" ]] || { fWhy "a .deb with a relative TMPDIR (${rc}): ${out}"; return 1; }
	[[ -z "$(ls -A -- "${t}/reltmp")" ]] || { fWhy "left in its relative temp folder: $(ls -A -- "${t}/reltmp")"; return 1; }
	## The rpm, with no dpkg-deb on the PATH. It extracts in another folder, and the stand-in rpm is a tar.
	rpm="${deb%.deb}.rpm"
	tar -C "${pkgRoot}" -cf "${t}/srv/${tag}/${rpm}" usr
	(cd "${t}/srv/${tag}" && sha256sum -- "${rpm}" >> "tukzmon-${tag#v}-sha256sums.txt")
	printf '#!/bin/sh\nexec cat "$1"\n' > "${t}/bin/rpm2cpio"
	printf '#!/bin/sh\nexec %s -xf -\n' "$(command -v tar)" > "${t}/bin/cpio"
	chmod +x -- "${t}/bin/rpm2cpio" "${t}/bin/cpio"
	for c in bash env setsid sha256sum mktemp tr sed awk grep cp chmod mv mkdir find head sort id rm cat; do ln -s -- "$(command -v "${c}")" "${t}/rbin/${c}"; done
	fRun home2 "${t}/bin:${t}/rbin"
	((rc == 0)) && [[ "${out}" == *"${rpm}"* && -e "${t}/home2/.local/share/xfce4/panel/plugins/tukzmon.desktop" ]] || { fWhy "an rpm with a relative TMPDIR (${rc}): ${out}"; return 1; }
	[[ -z "$(ls -A -- "${t}/reltmp")" ]] || { fWhy "the rpm left in its relative temp folder: $(ls -A -- "${t}/reltmp")"; return 1; }
}

## Test ID: dg3r3
fTest_installer_relative_data_home() {
	local t="${work}/installer-reldata" out='' rc=0 pkgRoot='' tag='' deb=''
	fInstallerRig "${t}" || return 1
	: > "${t}/ldd.out"
	fRun() { rc=0; out="$(cd "${t}" && env XDG_DATA_HOME=x/share FAKE_SRV="${t}/srv" HOME="${t}/home" TMPDIR="${t}/tmp" PATH="${t}/bin:${PATH}" setsid -w bash "${cicd}/../install.bash" "$@" < /dev/null 2>&1)" || rc=$?; }
	## The XDG spec says a relative path is ignored, so the plugin goes to ~/.local, where the panel looks, rather than under the current folder.
	fRun --yes
	((rc == 0)) && [[ -e "${t}/home/.local/share/xfce4/panel/plugins/tukzmon.desktop" && ! -e "${t}/x" ]] || { fWhy "a relative XDG_DATA_HOME (${rc}): ${out}"; return 1; }
	## The system install names that user copy as the one the panel loads first.
	echo 'installed 1.0.0~beta.2' > "${t}/dpkg-tukzmon"
	fRun --target system --yes
	((rc == 0)) && [[ "${out}" == *"~/.local/share/xfce4/panel/plugins/tukzmon.desktop is a user install"* ]] || { fWhy "the system install (${rc}): ${out}"; return 1; }
}

## Test ID: dg3pf
fTest_installer_script_on_stdin() {
	local t="${work}/installer-stdin" out='' rc=0 pkgRoot='' tag='' deb=''
	fInstallerRig "${t}" || return 1
	: > "${t}/ldd.out"
	## As curl | bash with no terminal, so the next line of the script is all there is to read.
	fRun() { rc=0; out="$(cd / && cat -- "${cicd}/../install.bash" | env -u XDG_DATA_HOME FAKE_SRV="${t}/srv" HOME="${t}/home" TMPDIR="${t}/tmp" PATH="${t}/bin:${PATH}" setsid -w bash "$@" 2>&1)" || rc=$?; }
	fRun
	((rc == 1)) && [[ "${out}" == *"no terminal to ask on"* && ! -e "${t}/home/.local" ]] || { fWhy "with the script on stdin (${rc}): ${out}"; return 1; }
	fRun -s -- --yes
	((rc == 0)) && [[ -e "${t}/home/.local/share/xfce4/panel/plugins/tukzmon.desktop" ]] || { fWhy "with the script on stdin and --yes (${rc}): ${out}"; return 1; }
}

## Test ID: dfz1s
fTest_sync_merges_diverged() {
	local t="${work}/sync" ok=0
	mkdir -p -- "${t}"
	(
		fGitAlone || exit 1
		eval "$(awk '/^fStepSync\(\)/, /^}/' "${cicd}/cicd.bash")"
		fGitRemote() { git "$@"; }
		fEcho_Clean() { printf '%s\n' "$*"; }
		fNow() { echo now; }
		fCommit() { printf '%s\n' "$2" > "$1" && git add -- "$1" && git commit --quiet -m "$1"; }
		local out='' rc=0 head=''
		git init --quiet -b dev "${t}/a" && cd "${t}/a" && fCommit base 1 && git clone --quiet --bare . "${t}/up.git" \
			&& git remote add origin "${t}/up.git" && git fetch --quiet origin && git branch --quiet -u origin/dev \
			&& git clone --quiet "${t}/up.git" "${t}/b" && fCommit theirs 1 && git push --quiet origin dev || { fWhy "setup failed"; exit 1; }
		## Both sides have a commit, with a local edit and a new file in the way.
		cd "${t}/b" && fCommit mine 1 && echo edit >> base && echo wip > new.txt || exit 1
		out="$(fStepSync 2>&1)" || { fWhy "a clean merge failed: ${out}"; exit 1; }
		[[ "${out}" == *"merged 1 commit(s)"* && "$(git rev-list --parents -n 1 HEAD | wc -w)" == 3 ]] || { fWhy "no merge commit: ${out}"; exit 1; }
		[[ -f theirs && -f mine && "$(tail -n 1 base)" == edit && -f new.txt && -z "$(git stash list)" ]] || { fWhy "the tree after the merge: $(git status --short)"; exit 1; }
		## Both sides change one file, so it conflicts and has to come back out.
		cd "${t}/a" && fCommit clash a && git push --quiet origin dev && cd "${t}/b" && fCommit clash b || exit 1
		head="$(git rev-parse HEAD)"
		out="$(fStepSync 2>&1)" && rc=0 || rc=$?
		((rc == 1)) && [[ "${out}" == *"don't merge cleanly"* ]] || { fWhy "a conflict gave exit ${rc}: ${out}"; exit 1; }
		[[ "$(git rev-parse HEAD)" == "${head}" && ! -e .git/MERGE_HEAD && "$(cat clash)" == b ]] || { fWhy "the merge wasn't backed out: $(git status --short)"; exit 1; }
		[[ "$(tail -n 1 base)" == edit && -f new.txt && -z "$(git stash list)" ]] || { fWhy "the local edits didn't come back: $(git status --short)"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dfz63
fTest_publish_takes_run_files() {
	local t="${work}/publish" ok=0
	mkdir -p -- "${t}"
	(
		fGitAlone || exit 1
		for fn in fBlobSums fStepSync fRunChanged fStepPublish; do eval "$(awk "/^${fn}\\(\\)/, /^}/" "${cicd}/cicd.bash")"; done
		declare -A runChanged=()
		fGitRemote() { git "$@"; }
		fEcho_Clean() { printf '%s\n' "$*"; }
		fNow() { echo now; }
		fCommit() { printf '%s\n' "$2" > "$1" && git add -- "$1" && git commit --quiet -m "$1"; }
		fStep() { echo fmt >> mine && echo fmt >> theirs; }
		#  shellcheck disable=2034  ## 'appears unused.' The eval'd fStepPublish reads publishMsg and runChanged.
		local out='' head='' root="${t}/a" publishMsg="cicd run"
		git init --quiet -b dev "${root}" && cd "${root}" && fCommit mine 1 && fCommit theirs 1 && fCommit stray 1 \
			&& git clone --quiet --bare . "${t}/up.git" && git remote add origin "${t}/up.git" && git fetch --quiet origin \
			&& git branch --quiet -u origin/dev || { fWhy "setup failed"; exit 1; }
		## theirs was edited before the step, so it may be someone else's work, and stray changes outside any step.
		echo edit >> theirs
		fRunChanged '*' -- fStep || { fWhy "the step failed"; exit 1; }
		echo later >> stray
		out="$(fStepPublish 2>&1)" || { fWhy "publish failed: ${out}"; exit 1; }
		[[ "$(git log -1 --format=%s)" == "cicd run" && "$(git show --name-only --format= HEAD)" == mine ]] || { fWhy "committed $(git show --name-only --format=%s HEAD | xargs)"; exit 1; }
		[[ "$(git -C "${t}/up.git" rev-parse dev)" == "$(git rev-parse HEAD)" ]] || { fWhy "not pushed: ${out}"; exit 1; }
		[[ "$(git diff --name-only HEAD | xargs)" == "stray theirs" ]] || { fWhy "the other edits: $(git status --short | xargs)"; exit 1; }
		## Nothing of the run's left: no commit, and nothing to push.
		#  shellcheck disable=2034  ## As above.
		runChanged=(); head="$(git rev-parse HEAD)"
		out="$(fStepPublish 2>&1)" || { fWhy "an empty publish failed: ${out}"; exit 1; }
		[[ "$(git rev-parse HEAD)" == "${head}" && "${out}" == *"changed nothing"* && "${out}" == *"nothing to push"* ]] || { fWhy "an empty publish: ${out}"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dg3nc
fTest_publish_takes_only_what_the_run_wrote() {
	local t="${work}/publish-bytes" ok=0
	mkdir -p -- "${t}"
	(
		fGitAlone || exit 1
		for fn in fPublishPaths fBlobSums fStepSync fRunChanged fStepPublish; do eval "$(awk "/^${fn}\\(\\)/, /^}/" "${cicd}/cicd.bash")"; done
		declare -A runChanged=()
		fGitRemote() { git "$@"; }
		fEcho_Clean() { printf '%s\n' "$*"; }
		fNow() { echo now; }
		fCommit() { printf '%s\n' "$2" > "$1" && git add -- "$1" && git commit --quiet -m "$1"; }
		fFormat() { echo fmt >> early.rs && echo fmt >> twice.rs; }
		fAgain() { echo again >> twice.rs; }
		fResolve() { echo resolved >> Cargo.lock; }
		#  shellcheck disable=2034  ## 'appears unused.' The eval'd fStepPublish reads publishMsg and runChanged.
		local out='' fn='' n=0 root="${t}/a" publishMsg="cicd run"
		## Only Format, Build and Demo write files the repo keeps, and only Build is the run's first resolve of Cargo.lock.
		while read -r fn; do
			n=$((n + 1)); out="$(fPublishPaths "${fn}" | xargs)"
			case "${fn}" in
				fStepBuild) [[ "${out}" == Cargo.lock ]] || { fWhy "${fn} gives '${out}'"; exit 1; } ;;
				fStepFormat|fStepDemo) [[ -n "${out}" && "${out}" != *Cargo.lock* ]] || { fWhy "${fn} gives '${out}'"; exit 1; } ;;
				*) [[ -z "${out}" ]] || { fWhy "${fn} gives '${out}'"; exit 1; } ;;
			esac
		done < <(sed -n 's/^\(fStep[A-Za-z0-9_]*\)().*/\1/p' "${cicd}/cicd.bash")
		((n >= 15)) || { fWhy "found only ${n} steps"; exit 1; }
		git init --quiet -b dev "${root}" && cd "${root}" && fCommit Cargo.toml 1 && fCommit Cargo.lock 1 && fCommit early.rs 1 && fCommit twice.rs 1 \
			&& git clone --quiet --bare . "${t}/up.git" && git remote add origin "${t}/up.git" && git fetch --quiet origin \
			&& git branch --quiet -u origin/dev || { fWhy "setup failed"; exit 1; }
		## Format fixes 2 files, someone types into one of them, and a later step changes the other again.
		fRunChanged '*.rs' -- fFormat > /dev/null || { fWhy "Format failed"; exit 1; }
		echo typed >> early.rs
		fRunChanged '*.rs' -- fAgain > /dev/null || { fWhy "the later step failed"; exit 1; }
		## A Cargo.toml edit from before the run, which the build resolves the lock against.
		echo dep >> Cargo.toml
		fRunChanged Cargo.lock -- fResolve > "${t}/lock.txt" || { fWhy "the build failed"; exit 1; }
		[[ -z "${runChanged[Cargo.lock]:-}" && "$(< "${t}/lock.txt")" == *"leaves out Cargo.lock"*"Cargo.toml"* ]] || { fWhy "took the lock with its manifest edited: $(< "${t}/lock.txt")"; exit 1; }
		out="$(fStepPublish 2>&1)" || { fWhy "publish failed: ${out}"; exit 1; }
		[[ "$(git show --name-only --format= HEAD)" == twice.rs && "$(git show HEAD:twice.rs | xargs)" == "1 fmt again" ]] || { fWhy "committed $(git show --name-only --format=%s HEAD | xargs): ${out}"; exit 1; }
		[[ "${out}" == *"left out early.rs"* && "$(git -C "${t}/up.git" rev-parse dev)" == "$(git rev-parse HEAD)" ]] || { fWhy "publish said: ${out}"; exit 1; }
		[[ "$(git diff --name-only HEAD | xargs)" == "Cargo.lock Cargo.toml early.rs" && "$(xargs < early.rs)" == "1 fmt typed" ]] || { fWhy "the other edits: $(git status --short | xargs)"; exit 1; }
		## Once the manifest is committed, the lock Build resolves is the run's.
		git add -- Cargo.toml && git commit --quiet -m dep && git show HEAD:Cargo.lock > Cargo.lock || { fWhy "couldn't commit the manifest"; exit 1; }
		runChanged=()
		fRunChanged Cargo.lock -- fResolve > /dev/null || { fWhy "the second build failed"; exit 1; }
		out="$(fStepPublish 2>&1)" || { fWhy "the second publish failed: ${out}"; exit 1; }
		[[ "$(git show --name-only --format= HEAD)" == Cargo.lock ]] || { fWhy "the lock wasn't committed: ${out}"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dg3nd
fTest_sync_keeps_what_was_staged() {
	local t="${work}/sync-index" ok=0
	mkdir -p -- "${t}"
	(
		fGitAlone || exit 1
		eval "$(awk '/^fStepSync\(\)/, /^}/' "${cicd}/cicd.bash")"
		fGitRemote() { git "$@"; }
		fEcho_Clean() { printf '%s\n' "$*"; }
		fNow() { echo now; }
		fCommit() { printf '%b' "$2" > "$1" && git add -- "$1" && git commit --quiet -m "$1"; }
		local out=''
		git init --quiet -b dev "${t}/a" && cd "${t}/a" && fCommit f '1\n2\n3\n4\n5\n' && fCommit g 'g\n' && git clone --quiet --bare . "${t}/up.git" \
			&& git remote add origin "${t}/up.git" && git fetch --quiet origin && git branch --quiet -u origin/dev \
			&& git clone --quiet "${t}/up.git" "${t}/b" && fCommit u 'up\n' && git push --quiet origin dev || { fWhy "setup failed"; exit 1; }
		## A staged edit with an unstaged one on top, and a new file, while upstream is ahead.
		cd "${t}/b" && echo staged >> g && git add -- g && echo unstaged >> g && echo wip > new.txt || exit 1
		out="$(fStepSync 2>&1)" || { fWhy "the sync failed: ${out}"; exit 1; }
		[[ "${out}" == *"fast-forwarded 1"* && -f u && -z "$(git stash list)" ]] || { fWhy "no fast-forward: ${out}"; exit 1; }
		[[ "$(git diff --cached --name-only | xargs)" == g && "$(git show :g | xargs)" == "g staged" && "$(xargs < g)" == "g staged unstaged" && -f new.txt ]] || { fWhy "the index after: $(git status --short | xargs)"; exit 1; }
		## Upstream changes a line near a staged one, so the index can't go back as it was. The edits come back unstaged, with a warning.
		git add -- g && git commit --quiet -m g && git push --quiet origin dev && cd "${t}/a" && git pull --quiet --ff-only && fCommit f '1\n2\nU\n4\n5\n' && git push --quiet origin dev || { fWhy "setup 2 failed"; exit 1; }
		cd "${t}/b" && printf 'S\n2\n3\n4\n5\n' > f && git add -- f || exit 1
		out="$(fStepSync 2>&1)" || { fWhy "the second sync failed: ${out}"; exit 1; }
		[[ "${out}" == *"no longer staged"* && -z "$(git stash list)" && -z "$(git diff --cached --name-only)" && "$(xargs < f)" == "S 2 U 4 5" ]] || { fWhy "the second sync: ${out}: $(git status --short | xargs)"; exit 1; }
	) && ok=1
	((ok))
}

## Test ID: dfzk3
fTest_arm64_box_skips_or_fails() {
	local t="${work}/arm64-box" ok=0
	mkdir -p -- "${t}/root/pkg" "${t}/here/utility" "${t}/tmp"
	(
		eval "$(awk '/^fStepArm64Box\(\)/, /^}/' "${cicd}/cicd.bash")"
		fEcho_Clean() { printf '%s\n' "$*"; }
		#  shellcheck disable=2034  ## 'appears unused.' The eval'd fStepArm64Box reads them.
		local root="${t}/root" here="${t}/here" TMPDIR="${t}/tmp" PACKAGE_DIR=pkg projectName=tukzmon handsOff=0 \
			ARM64_BOX=box ARM64_BOX_SSH=box ARM64_BOX_ROOT_SSH=root@box ARM64_BOX_WAIT=5 stepSkip='' rc=0 out='' c=''
		printf '[workspace.package]\nversion = "1.2.3"\n' > "${root}/Cargo.toml"
		: > "${root}/pkg/tukzmon-1.2.3-linux-arm64.deb"
		## This run's Packages step lists what it made in its work folder.
		mkdir -p -- "${TMPDIR}/packages"
		printf '%s  tukzmon-1.2.3-linux-arm64.deb\n' "$(sha256sum < /dev/null | cut -d ' ' -f 1)" > "${TMPDIR}/packages/tukzmon-1.2.3-sha256sums.txt"
		## The check stands in for the box, exiting CHECK_RC once it has written ran.
		printf '#!/usr/bin/env bash\n: > "$2/ran"; exit "${CHECK_RC}"\n' > "${here}/utility/arm64-box.bash"
		## The wrap runs the command unless WRAP_RC says it never got that far.
		printf '#!/usr/bin/env bash\nwhile [[ "$1" != -- ]]; do shift; done; shift\n[[ -z "${WRAP_RC:-}" ]] || exit "${WRAP_RC}"\nexec "$@"\n' > "${t}/vm-state"
		chmod +x "${here}/utility/arm64-box.bash" "${t}/vm-state"
		## "VM_STATE|WRAP_RC|CHECK_RC|rc|skips"
		for c in "|||0|1" "${t}/vm-state|1||0|1" "${t}/vm-state|3||0|1" "${t}/vm-state|2||1|0" "${t}/vm-state||3|0|1" "${t}/vm-state||1|1|0" "${t}/vm-state||0|0|0"; do
			IFS='|' read -r VM_STATE WRAP_RC CHECK_RC want skips <<< "${c}"
			export WRAP_RC CHECK_RC
			[[ ! -e "${TMPDIR}/arm64-box/ran" ]] || rm -f -- "${TMPDIR}/arm64-box/ran"
			stepSkip=''; rc=0
			fStepArm64Box > "${t}/out.txt" 2>&1 || rc=$?
			out="$(tr '\n' ' ' < "${t}/out.txt")"
			[[ "${rc}" == "${want}" ]] || { fWhy "${c}: exit ${rc}, not ${want}: ${out}"; exit 1; }
			if ((skips)); then [[ -n "${stepSkip}" ]] || { fWhy "${c}: no SKIP: ${out}"; exit 1; }
			else [[ -z "${stepSkip}" ]] || { fWhy "${c}: a SKIP: ${stepSkip}"; exit 1; }; fi
		done
		#  shellcheck disable=2034  ## As above.
		VM_STATE="${t}/vm-state"; WRAP_RC=''; CHECK_RC=0; stepSkip=''
		## A .deb in the package folder that isn't the one this run's sums list fails, and never goes on the box.
		printf 'old' > "${root}/pkg/tukzmon-1.2.3-linux-arm64.deb"; rm -f -- "${TMPDIR}/arm64-box/ran"
		if fStepArm64Box > /dev/null 2>&1 || [[ -e "${TMPDIR}/arm64-box/ran" ]]; then fWhy "a .deb this run didn't make went on the box"; exit 1; fi
		## An earlier run's .deb with this run's sums listing none skips, as no .deb at all does, and neither goes on the box. A hands-off run fails on both.
		: > "${TMPDIR}/packages/tukzmon-1.2.3-sha256sums.txt"
		for c in old none; do
			[[ "${c}" == old ]] || rm -f -- "${root}/pkg/tukzmon-1.2.3-linux-arm64.deb"
			handsOff=0; stepSkip=''; rm -f -- "${TMPDIR}/arm64-box/ran"
			fStepArm64Box > /dev/null 2>&1 && [[ -n "${stepSkip}" && ! -e "${TMPDIR}/arm64-box/ran" ]] || { fWhy "${c}: this run's lack of a .deb didn't skip"; exit 1; }
			#  shellcheck disable=2034  ## As above.
			handsOff=1; stepSkip=''
			if fStepArm64Box > /dev/null 2>&1; then fWhy "${c}: no .deb from this run passed a hands-off run"; exit 1; fi
		done
	) && ok=1
	((ok))
}

## Test ID: dg3ny
fTest_arm64_box_puts_back_as_found() {
	local t="${work}/arm64-box-put-back" ok=0
	mkdir -p -- "${t}/bin"
	(
		## Stand-ins for the box: ssh and scp run here with the box's /tmp/tukzmon under BOX, and apt-get and dpkg-query work on BOX/status, as "state<TAB>name<TAB>version" lines.
		cat > "${t}/bin/ssh" <<-'EOS'
			#!/usr/bin/env bash
			set -o pipefail
			while [[ "$1" == -* ]]; do if [[ "$1" == -o ]]; then shift 2; else shift; fi; done; shift
			c="$*"; bash -c "${c//\/tmp\/tukzmon/${BOX}/tmp/tukzmon}" | sed "s#${BOX}##g"
		EOS
		cat > "${t}/bin/scp" <<-'EOS'
			#!/usr/bin/env bash
			a=(); for x in "$@"; do case "${x}" in -o) skip=1 ;; -*) ;; *) if ((${skip:-0})); then skip=0; else [[ "${x}" != *:* ]] || x="${BOX}${x#*:}"; a+=("${x}"); fi ;; esac; done
			exec cp -- "${a[@]}"
		EOS
		printf '#!/usr/bin/env bash\nexit 1\n' > "${t}/bin/pgrep"
		printf '#!/usr/bin/env bash\nif [[ "$*" == *Status-Abbrev* ]]; then cat "${BOX}/status"; else cut -f 2 "${BOX}/status"; fi\n' > "${t}/bin/dpkg-query"
		cat > "${t}/bin/apt-get" <<-'EOS'
			#!/usr/bin/env bash
			a=(); for x in "$@"; do case "${x}" in -o) skip=1 ;; -*) [[ "${x}" != -s ]] || dry=1 ;; *) if ((${skip:-0})); then skip=0; else a+=("${x}"); fi ;; esac; done
			if ((${dry:-0})); then cat "${BOX}/dry-run"; exit 0; fi
			case "${a[0]}" in
				install) : > "${BOX}/installed"; awk -F '\t' 'NR == FNR { n[$2] = 1; print; next } !($2 in n)' "${BOX}/adds" "${BOX}/status" > "${BOX}/s"; mv "${BOX}/s" "${BOX}/status"; exit 1 ;;
				purge) for p in "${a[@]:1}"; do awk -F '\t' -v p="${p}" '$2 != p' "${BOX}/status" > "${BOX}/s"; mv "${BOX}/s" "${BOX}/status"; done ;;
				remove) for p in "${a[@]:1}"; do awk -F '\t' -v OFS='\t' -v p="${p}" '$2 == p { $1 = "rc " } 1' "${BOX}/status" > "${BOX}/s"; mv "${BOX}/s" "${BOX}/status"; done ;;
			esac
		EOS
		chmod +x "${t}/bin/"*
		export PATH="${t}/bin:${PATH}"
		: > "${t}/tukzmon.deb"
		local before c box out rc
		before="$(printf '%s\t%s\t%s\n' 'ii ' base 1.0 'ii ' libdep 1.0 'rc ' libcfg 2.0 'un ' ghost '')"
		## "case|extra dry run line|extra package the install adds"
		for c in "clean||" "upgrade|Inst libdep [1.0] (2.0 Debian [arm64])|" "meanwhile||ii 	intruder	1.0"; do
			IFS='|' read -r c extra adds <<< "${c}"
			box="${t}/${c}"; out="${t}/${c}-out"; mkdir -p -- "${box}" "${out}"; export BOX="${box}"
			printf '%s\n' "${before}" > "${box}/status"
			printf '%s\n' 'Inst tukzmon (1.2.3 local-deb [arm64])' 'Inst libnew (1.0 Debian [arm64])' 'Inst libcfg (2.0 Debian [arm64])' ${extra:+"${extra}"} > "${box}/dry-run"
			printf '%s\t%s\t%s\n' 'ii ' tukzmon 1.2.3 'ii ' libnew 1.0 'ii ' libcfg 2.0 > "${box}/adds"; [[ -z "${adds}" ]] || printf '%s\n' "${adds}" >> "${box}/adds"
			rc=0; env ARM64_BOX_SSH=u@box ARM64_BOX_ROOT_SSH=root@box bash "${cicd}/utility/arm64-box.bash" "${t}/tukzmon.deb" "${out}" > /dev/null 2>&1 || rc=$?
			[[ "${rc}" == 1 ]] || { fWhy "${c}: exit ${rc}, not 1: $(tr '\n' ' ' < "${out}/box.log")"; exit 1; }
			[[ -z "$(find "${box}/tmp/tukzmon" -mindepth 1 -print -quit 2> /dev/null)" ]] || { fWhy "${c}: left its run folder on the box"; exit 1; }
			case "${c}" in
				clean) [[ "$(sort "${box}/status")" == "$(sort <<< "${before}")" ]] && grep -q '^ok: the box.s packages' "${out}/box.log" \
					|| { fWhy "clean: not back as found: $(tr '\n' ' ' < "${box}/status") / $(tr '\n' ' ' < "${out}/box.log")"; exit 1; } ;;
				upgrade) [[ ! -e "${box}/installed" ]] && grep -q 'would change packages' "${out}/box.log" || { fWhy "upgrade: installed anyway: $(tr '\n' ' ' < "${out}/box.log")"; exit 1; } ;;
				meanwhile) grep -q 'intruder' "${box}/status" && ! grep -q '^ok: the box.s packages' "${out}/box.log" \
					|| { fWhy "meanwhile: took or passed over what someone else installed: $(tr '\n' ' ' < "${out}/box.log")"; exit 1; } ;;
			esac
		done
	) && ok=1
	((ok))
}

## Test ID: dfzkw
fTest_own_repos_skip_box_git_config() {
	local bare=''
	## Every test here that makes a repo, by hand or through fIdsTree, sets fGitAlone first.
	bare="$(awk '
		/^fTest_[A-Za-z0-9_]+\(\)/ { fn = $0; sub(/\(.*/, "", fn); makes = alone = 0; next }
		fn == "" { next }
		/^[})]$/ { if (makes && !alone) print fn; fn = ""; next }
		/fGitAlone/ { alone = 1 }
		/git (-C [^ ]+ )?(init|clone)|[}]" init|fIdsTree / { makes = 1 }' "${BASH_SOURCE[0]}")"
	[[ -z "${bare}" ]] || { fWhy "makes a repo under the box's git config: ${bare//$'\n'/ }"; return 1; }
	## Outside a subshell it would affect every test after it, so it refuses.
	if bash -c "$(declare -f fGitAlone); fGitAlone; [[ \${GIT_CONFIG_GLOBAL:-} == /dev/null ]]" 2> /dev/null; then fWhy "ran outside a subshell"; return 1; fi
	( fGitAlone && [[ "${GIT_CONFIG_GLOBAL}" == /dev/null && -n "${GIT_CONFIG_NOSYSTEM}" ]] ) || { fWhy "didn't set the git env in a subshell"; return 1; }
}

## Test ID: dfzm4
fTest_target_prune_keeps_current() {
	local t="${work}/prune" p="${work}/prune/target/debug" out='' rc=0 left=''
	local -a kept=(aa-00000000000000a1 bb-00000000000000b5) gone=(aa-00000000000000a2 aa-00000000000000a3 bb-00000000000000b4 cc-00000000000000c6)
	## fUnit PROFILE NAME-HASH RUSTC OWN_HEX DEPS [REGISTRY_DIR]
	fUnit() {
		local d="$1/.fingerprint/$2" crate="${2%-*}" h="${2##*-}"
		mkdir -p -- "${d}" "$1/deps"
		printf '%s' "$4" > "${d}/lib-${crate}"
		printf '{"rustc":%s,"features":"[]","deps":[%s],"local":[]}' "$3" "$5" > "${d}/lib-${crate}.json"
		: > "$1/deps/lib${crate}-${h}.rlib"
		printf '%s/deps/lib%s-%s.rlib: %s\n' "$1" "${crate}" "${h}" "${6:+/x/registry/src/idx/$6/src/lib.rs}" > "$1/deps/${crate}-${h}.d"
	}
	printf '[[package]]\nname = "aa"\nversion = "1.0.0"\n\n[[package]]\nname = "bb"\nversion = "0.1.0"\n' > "${t}.lock"
	## Kept: the current aa, and bb built on it. Gone: an older toolchain's aa, an aa the lockfile has moved past, and bb built on that one.
	fUnit "${p}" aa-00000000000000a2 999 0200000000000000 '' aa-1.0.0
	touch -d '10 days ago' "${p}/.fingerprint/aa-00000000000000a2/lib-aa.json"
	fUnit "${p}" aa-00000000000000a1 111 0100000000000000 '' aa-1.0.0
	fUnit "${p}" aa-00000000000000a3 111 0300000000000000 '' aa-0.9.0
	fUnit "${p}" bb-00000000000000b4 111 0400000000000000 '[7,"aa",false,3]'
	fUnit "${p}" bb-00000000000000b5 111 0500000000000000 '[7,"aa",false,1]'
	## An older toolchain's unit whose rlib is a link out of the tree, which stays where it points.
	fUnit "${p}" cc-00000000000000c6 999 0600000000000000 ''
	echo keep > "${t}/outside"; ln -sf -- "${t}/outside" "${p}/deps/libcc-00000000000000c6.rlib"
	## The old toolchain is past the 7 days, and isn't the newest unit's.
	touch -d '10 days ago' "${p}/.fingerprint/cc-00000000000000c6/lib-cc.json"
	## An incremental folder goes with its toolchain. One from a toolchain that built something lately stays, and so does one with no header.
	fInc() {
		local s="${p}/incremental/$1/s-x-$2"
		mkdir -p -- "${s}"
		printf "RSIC\\0\\0\\$(printf '%03o' "${#2}")%s" "$2" > "${s}/dep-graph.bin"
		[[ -z "${3:-}" ]] || touch -d "$3" "${s}" "${s}/dep-graph.bin"
	}
	fInc aa-0oldinc0001 '0.9.0 (old 2025-01-01)' '10 days ago'
	fInc aa-0lateinc001 '0.9.5 (late 2026-01-01)' '3 days ago'
	fInc aa-0nowinc0001 '1.0.0 (now 2026-11-01)'
	mkdir -p -- "${p}/incremental/aa-0noheader01/s-x-y"
	## A folder a build has locked keeps its old unit.
	fUnit "${t}/target/busy" aa-00000000000000a8 999 0800000000000000 '' aa-1.0.0
	touch -d '10 days ago' "${t}/target/busy/.fingerprint/aa-00000000000000a8/lib-aa.json"
	fUnit "${t}/target/busy" aa-00000000000000a9 111 0900000000000000 '' aa-1.0.0
	: > "${t}/target/busy/.cargo-lock"
	[[ "${TUKZMON_TARGET_PRUNE:-}" == 0 ]] || { fWhy "the cicd.bash runs these tests start would prune the live target folder"; return 1; }
	if out="$(bash "${cicd}/utility/target-prune.bash" "${t}/target/../target" "${t}.lock" 2>&1)"; then fWhy "took a path with .."; return 1; fi
	out="$(flock "${t}/target/busy/.cargo-lock" bash "${cicd}/utility/target-prune.bash" "${t}/target" "${t}.lock" 2>&1)" || rc=$?
	((rc == 1)) && [[ "${out}" == *"refused, a link"* && "${out}" == *"Left 1 in folders a build has locked"* ]] || { fWhy "exit ${rc}: ${out}"; return 1; }
	for left in "${kept[@]}"; do [[ -d "${p}/.fingerprint/${left}" && -e "${p}/deps/lib${left%-*}-${left##*-}.rlib" ]] || { fWhy "removed ${left}: ${out}"; return 1; }; done
	for left in "${gone[@]}"; do [[ ! -e "${p}/.fingerprint/${left}" ]] || { fWhy "kept ${left}: ${out}"; return 1; }; done
	[[ ! -e "${p}/incremental/aa-0oldinc0001" && -d "${p}/incremental/aa-0lateinc001" && -d "${p}/incremental/aa-0nowinc0001" && -d "${p}/incremental/aa-0noheader01" ]] || { fWhy "the incremental folders: $(cd "${p}/incremental" && echo *)"; return 1; }
	for left in aa-00000000000000a2 aa-00000000000000a3 bb-00000000000000b4; do [[ ! -e "${p}/deps/lib${left%-*}-${left##*-}.rlib" && ! -e "${p}/deps/${left%-*}-${left##*-}.d" ]] || { fWhy "kept ${left}'s deps entries"; return 1; }; done
	[[ "$(< "${t}/outside")" == keep && -d "${t}/target/busy/.fingerprint/aa-00000000000000a8" ]] || { fWhy "went past the link, or into a folder a build has locked"; return 1; }
	## A rustc that's given is kept, even where it isn't the folder's newest.
	out="$(bash "${cicd}/utility/target-prune.bash" --dry-run --rustc 999 "${t}/target" "${t}.lock" 2>&1)" || { fWhy "the dry run failed: ${out}"; return 1; }
	[[ "${out}" != *aa-00000000000000a8* && -d "${t}/target/busy/.fingerprint/aa-00000000000000a8" ]] || { fWhy "a given rustc wasn't kept: ${out}"; return 1; }
}

## Test ID: dg3r2
fTest_target_prune_new_layout() {
	local t="${work}/prune-new" p="${work}/prune-new/target/nl/debug" out='' rc=0 left=''
	local -a kept=(aa/00000000000000a1 bb/00000000000000b5 cc/00000000000000c7) gone=(aa/00000000000000a2 aa/00000000000000a3 bb/00000000000000b4)
	## fUnit PROFILE PKG HASH RUSTC OWN_HEX DEPS [REGISTRY_DIR] [FEATURES], in cargo's newer layout, with all of a unit in build/<package>/<hash>/.
	fUnit() {
		local d="$1/build/$2/$3"
		mkdir -p -- "${d}/fingerprint" "${d}/out"
		printf '%s' "$5" > "${d}/fingerprint/lib-$2"
		printf '{"rustc":%s,"features":"[%s]","declared_features":"[\\"rustc-dep-of-std\\"]","deps":[%s],"local":[]}' "$4" "${8:-}" "$6" > "${d}/fingerprint/lib-$2.json"
		: > "${d}/out/lib$2-$3.rlib"
		printf '%s/out/lib%s-%s.rlib: %s\n' "${d}" "$2" "$3" "${7:+/x/registry/src/idx/$7/src/lib.rs}" > "${d}/out/$2-$3.d"
	}
	printf '[[package]]\nname = "aa"\nversion = "1.0.0"\n\n[[package]]\nname = "bb"\nversion = "0.1.0"\n' > "${t}.lock"
	## Kept: the current aa, bb built on it, and a crate of std at a version only the toolchain's own lockfile has. Gone: an older toolchain's aa, an aa the lockfile has moved past, and bb built on that one.
	fUnit "${p}" aa 00000000000000a2 999 0200000000000000 '' aa-1.0.0
	touch -d '10 days ago' "${p}/build/aa/00000000000000a2/fingerprint/lib-aa.json"
	fUnit "${p}" aa 00000000000000a1 111 0100000000000000 '' aa-1.0.0
	fUnit "${p}" aa 00000000000000a3 111 0300000000000000 '' aa-0.9.0
	fUnit "${p}" bb 00000000000000b4 111 0400000000000000 '[7,"aa",false,3]'
	fUnit "${p}" bb 00000000000000b5 111 0500000000000000 '[7,"aa",false,1]'
	fUnit "${p}" cc 00000000000000c7 111 0700000000000000 '' cc-9.9.9 '\"core\", \"rustc-dep-of-std\"'
	## A folder cargo locked, in a layout it doesn't know, gets a warning.
	mkdir -p -- "${t}/target/odd/debug/build/zz-units/zz"; : > "${t}/target/odd/debug/.cargo-lock"
	[[ "${TUKZMON_TARGET_PRUNE:-}" == 0 ]] || { fWhy "the cicd.bash runs these tests start would prune the live target folder"; return 1; }
	out="$(bash "${cicd}/utility/target-prune.bash" "${t}/target" "${t}.lock" 2>&1)" || rc=$?
	((rc == 0)) && [[ "${out}" == *"removed 3 unit(s)"* && "${out}" == *"warning: can't read the build layout in ${t}/target/odd/debug"* ]] || { fWhy "exit ${rc}: ${out}"; return 1; }
	for left in "${kept[@]}"; do [[ -e "${p}/build/${left}/fingerprint/lib-${left%/*}.json" && -e "${p}/build/${left}/out/lib${left%/*}-${left#*/}.rlib" ]] || { fWhy "removed ${left}: ${out}"; return 1; }; done
	for left in "${gone[@]}"; do [[ ! -e "${p}/build/${left}" ]] || { fWhy "kept ${left}: ${out}"; return 1; }; done
	[[ -d "${t}/target/odd/debug/build/zz-units/zz" ]] || { fWhy "removed from the folder it can't read"; return 1; }
	## A second run finds nothing more.
	out="$(bash "${cicd}/utility/target-prune.bash" --dry-run "${t}/target" "${t}.lock" 2>&1)" || { fWhy "the dry run failed: ${out}"; return 1; }
	[[ "${out}" != *"a unit"* ]] || { fWhy "a second run found more: ${out}"; return 1; }
}

failed=0
while read -r id fn; do
	if "${fn}"; then echo "PASS ${id} ${fn#fTest_}"; else echo "FAIL ${id} ${fn#fTest_}"; failed=1; fi
done < <(awk '/^fTest_[A-Za-z0-9_]+\(\)/ { fn = $0; sub(/\(.*/, "", fn); id = "-----"; if (prev ~ /^## Test ID:/) id = prev; sub(/^## Test ID:[ \t]*/, "", id); print id, fn } { prev = $0 }' "${BASH_SOURCE[0]}")
exit "${failed}"


##	History:
##		- 2026-10-30: Created, with the safe removal guard and the Nix check's
##		  env values.
##		- 2026-10-30: test-ids.bash keeps each file's modules and lines to
##		  itself.
##		- 2026-11-01: fRunPids skips a process that exits while it scans.
##		- 2026-11-01: The lists of files fail when git can't list them.
##		- 2026-11-01: The Nix step keeps the stores other checkouts pin.
##		- 2026-11-01: No file in a package counts as docs for the hook.
##		- 2026-11-01: The gate doesn't count the hook that started it as another
##		  run, and only 1 skips the hook.
##		- 2026-11-01: dev-install.bash copies what cargo built and finds the
##		  panel's library.
##		- 2026-11-01: A run with every check off fails.
##		- 2026-11-05: A Miri module names the test that stopped it.
##		- 2026-11-06: The test ID check's faults and backlog rows, the job
##		  counts, the shared flags, no build cache prune, the stale sweep, the
##		  container cleanup, dev-install's cargo, and the step lines.
##		- 2026-11-07: One process scan per stale sweep, and one markdownlint
##		  per set of skipped rules.
##		- 2026-11-09: The memory cap: its default and values, on every
##		  container, and the run's rerun in a capped scope.
##		- 2026-11-09: The demo's WM, panel and settings window get nothing of
##		  the live session's env.
##		- 2026-11-09: The pre-push hook gates the commit rather than the checkout.
##		- 2026-11-09: A demo stopped by TERM cleans up, and one killed leaves a
##		  folder the stale sweep takes.
##		- 2026-11-09: Each package links tukzmon-settings beside the library.
##		- 2026-11-09: A Miri target that can't list its tests fails the step.
##		- 2026-11-10: The demo's encodes get the run's job count, and a display
##		  that takes a connection counts as taken without a lock file.
##		- 2026-11-10: codeql-report.py fails what isn't suppressed, a stale
##		  suppression, and an empty database.
##		- 2026-11-10: install.bash's version order, and its sum check, user
##		  and system installs, and second runs.
##		- 2026-11-11: A test name in a Test case row isn't read for IDs.
##		- 2026-11-11: The release build's path maps.
##		- 2026-11-11: Shorter test names. Each keeps its ID.
##		- 2026-11-11: A docs-only push still gets its docs checks.
##		- 2026-11-17: The content scrub, alone and in the pre-push hook.
##		- 2026-11-18: The content scrub's findings don't count as lint warnings.
##		- 2026-11-19: Each arch's packages get its own arch, library folder and
##		  name.
##		- 2026-11-20: The Dogfood step's copy to the synced folder, and
##		  dogfood_tukzmon's install from it.
##		- 2026-11-25: A test that stops Miri on an error, and the rest of its
##		  module still run.
##		- 2026-11-29: Remote sync merges a diverged upstream, and backs out one
##		  that conflicts. Publish commits only the files the run changed.
##		- 2026-11-29: The installer's plan names the release page.
##		- 2026-11-29: The arm64 box step's SKIP and FAIL cases.
##		- 2026-11-29: Every test that makes a repo runs git without the box's config.
##		- 2026-12-02: The panel restarts only for a new library or .desktop file,
##		  and --no-dogfood.
##		- 2026-12-02: Miri's plan by the last log's times, and a module's parts.
##		- 2026-12-02: dg3n1's stand-in spins to a CPU time.
##		- 2026-12-02: Remote sync keeps what was staged.
##		- 2026-12-02: Publish takes only the bytes the run wrote, and Cargo.lock only from Build with no manifest edits.
##		- 2026-12-02: The installer refuses an old panel, glibc or library,
##		  takes a relative TMPDIR, and doesn't read its answer from the script
##		  on stdin.
##		- 2026-12-02: An ID in backticks on a Test case row.
##		- 2026-12-02: target-prune in cargo's newer build layout.
##		- 2026-12-02: The installers ignore a relative XDG_DATA_HOME.
##		- 2026-12-02: The settings build script watches only git paths that are there.
##		- 2026-12-05: Miri leaves out the modules MIRI_SKIP names.
