#!/usr/bin/env bash
#  shellcheck disable=2034  ## 'appears unused.' fLeToDec sets its caller's variable through a nameref.
#  shellcheck enable=require-variable-braces  ## Every expansion braced: "${var}", not "$var".

##	Purpose:
##		Removes what an older toolchain or lockfile built, from every cargo profile folder (each one with a .fingerprint/) under one target folder. The warm cache for the current toolchain and Cargo.lock stays.
##		A toolchain counts as current in a folder when it's one given with --rustc or --version, built the folder's newest entry, or built anything there in the last 7 days. So a person's own cargo beside the pinned one keeps its cache too.
##		A build unit goes when any of these is true:
##		- Its rustc isn't current in its folder.
##		- It's a registry crate at a version Cargo.lock no longer has, read from its dep-info.
##		- A unit it was built against is gone, or was rebuilt since, so cargo would build it again anyway.
##		With a unit go its .fingerprint/, build/, deps/ and examples/ entries.
##		An incremental/ folder goes when the rustc named in its newest session's header isn't current in its profile folder. One with no header it can read stays.
##		A profile folder that a cargo build has locked is read but not touched.
##	Syntax: target-prune.bash [--dry-run] [--rustc HASH]... [--version TEXT]... TARGET CARGO_LOCK
##		--rustc HASH     the "rustc" value in a unit's fingerprint .json, as the current toolchain writes it
##		--version TEXT   rustc -V without its "rustc ", as the current toolchain writes it into an incremental session
##	Output: one line saying what went and about what it freed. --dry-run lists each path instead, and removes nothing.
##	Exit: 0 fine, 1 a removal failed, 2 bad arguments.
##	History: At bottom of file.

##	Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT


set -Eeuo pipefail

dryRun=0; recentDays=7
declare -A keepRustc=() keepVersion=()
while (($#)); do
	case "$1" in
		--dry-run) dryRun=1; shift ;;
		--rustc) [[ "${2:-}" =~ ^[0-9]{1,20}$ ]] || { echo "target-prune: not a rustc hash: ${2:-}" >&2; exit 2; }; keepRustc["*$2"]=1; shift 2 ;;
		--version) [[ -n "${2:-}" ]] || { echo "target-prune: --version takes a version" >&2; exit 2; }; keepVersion["*$2"]=1; shift 2 ;;
		--*) echo "target-prune: unknown option $1" >&2; exit 2 ;;
		*) break ;;
	esac
done
(($# == 2)) || { echo "Syntax: target-prune.bash [--dry-run] [--rustc HASH]... [--version TEXT]... TARGET CARGO_LOCK" >&2; exit 2; }
parent="${1%/}"; lock="$2"; shift 2
recentSince=$(($(date +%s) - recentDays * 86400))
[[ "${parent}" == /* && "${parent}" != *..* && "${parent}" != *//* && "${parent}" != *$'\n'* ]] || { echo "target-prune: TARGET has to be a plain absolute path: ${parent}" >&2; exit 2; }
[[ -d "${parent}" && ! -L "${parent}" && "$(realpath -e -- "${parent}")" == "${parent}" ]] || { echo "target-prune: TARGET isn't a folder, or goes through a link: ${parent}" >&2; exit 2; }
[[ -r "${lock}" ]] || { echo "target-prune: can't read ${lock}" >&2; exit 2; }

## The one parent it may remove under, and only a unit's own entry in one of the 4 folders cargo keeps them in, or an incremental folder.
fTargetRm() {
	local p="${1:-}" real=''
	if [[ "${#}" -ne 1 || "${p}" == *..* || "${p}" == *//* || "${p}" == *$'\n'* || "${p}" != "${parent}"/* ]]; then
		printf 'target-prune: refused, not under %s: "%s"\n' "${parent}" "${p}" >&2; return 1
	fi
	if ! [[ "${p#"${parent}"/}" =~ ^(.+/)?(\.fingerprint|build|deps|examples)/[^/]+-[0-9a-f]{16}(\.[A-Za-z0-9_.]+)?$ || "${p#"${parent}"/}" =~ ^(.+/)?incremental/[A-Za-z0-9_]+-[0-9a-z]{6,}$ ]]; then
		printf 'target-prune: refused, an entry of no build unit: %s\n' "${p}" >&2; return 1
	fi
	if [[ -L "${p}" ]]; then printf 'target-prune: refused, a link: %s\n' "${p}" >&2; return 1; fi
	real="$(realpath -e -- "${p}" 2> /dev/null)" || return 0
	if [[ "${real}" != "${p}" ]]; then printf 'target-prune: refused, goes through a link: %s\n' "${p}" >&2; return 1; fi
	rm -rf --one-file-system -- "${p}"
}

## pkg-version for every package in the lockfile.
declare -A inLock=()
while read -r pv; do [[ -z "${pv}" ]] || inLock["${pv}"]=1; done < <(awk '/^\[\[package\]\]/ { n = "" } /^name = "/ { n = $3; gsub(/"/, "", n) } /^version = "/ && n != "" { v = $3; gsub(/"/, "", v); print n "-" v; n = "" }' "${lock}")
## A lockfile it can't read would make every registry crate look stale.
((${#inLock[@]})) || { echo "target-prune: read no packages from ${lock}" >&2; exit 2; }

mapfile -t profiles < <(find "${parent}" -xdev -type d -name .fingerprint -not -path '*/cargo-home/*' -prune -printf '%h\n' | LC_ALL=C sort)
((${#profiles[@]})) || { echo "target: no cargo profile folders under ${parent}"; exit 0; }

## A profile folder a build has locked is left alone. This keeps the locks until it exits.
declare -A busy=()
## Newer cargo also keeps .cargo-build-lock and .cargo-artifact-lock there, so a lock on any of them counts.
for p in "${profiles[@]}"; do
	for f in "${p}"/.cargo-lock "${p}"/.cargo-build-lock "${p}"/.cargo-artifact-lock; do
		[[ -f "${f}" && ! -L "${f}" ]] || continue
		exec {fd}< "${f}"
		flock -n "${fd}" || busy["${p}"]=1
	done
done

## One line per unit: profile, unit dir name, rustc, mtime of its newest .json, its own fingerprints, the fingerprints it was built against, and the registry pkg-version its dep-info names.
fUnits() {
	local p="$1"
	(
		shopt -s nullglob
		local -a jsons=("${p}"/.fingerprint/*/*.json) dinfo=("${p}"/deps/*.d "${p}"/examples/*.d "${p}"/build/*/*.d)
		((${#jsons[@]})) || exit 0
		## Dep-info first, keyed by the unit's hash.
		awk -v prof="${p}" '
			FNR == 1 && FILENAME ~ /\.d$/ {
				h = FILENAME; sub(/\.d$/, "", h); if (!match(h, /-[0-9a-f]{16}$/)) { nextfile }
				h = substr(h, RSTART + 1); line = $0
				while (match(line, /\/registry\/src\/[^\/]+\/[^\/ ]+\//)) {
					seg = substr(line, RSTART, RLENGTH); sub(/^\/registry\/src\/[^\/]+\//, "", seg); sub(/\/$/, "", seg)
					pv[h] = pv[h] " " seg; line = substr(line, RSTART + RLENGTH)
				}
				nextfile
			}
			FILENAME ~ /\.json$/ {
				dir = FILENAME; sub(/\/[^\/]+$/, "", dir); name = dir; sub(/.*\//, "", name)
				own = FILENAME; sub(/\.json$/, "", own); hex = ""
				if ((getline hex < own) > 0) mine[name] = mine[name] " " hex
				close(own)
				if (match($0, /"rustc":[0-9]+/)) rustc[name] = substr($0, RSTART + 8, RLENGTH - 8)
				rest = $0
				if (match(rest, /"deps":\[/)) {
					rest = substr(rest, RSTART + RLENGTH)
					while (match(rest, /^\[[0-9]+,"[^"]*",(true|false),[0-9]+\],?/)) {
						d = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
						sub(/\],?$/, "", d); sub(/.*,/, "", d); deps[name] = deps[name] " " d
					}
				}
				names[name] = 1
			}
			END {
				for (n in names) {
					h = n; sub(/.*-/, "", h); pkg = n; sub(/-[0-9a-f]{16}$/, "", pkg); reg = ""
					split(pv[h], segs, " ")
					for (i in segs) if (index(segs[i], pkg "-") == 1 && substr(segs[i], length(pkg) + 2, 1) ~ /[0-9]/) reg = segs[i]
					printf "%s\037%s\037%s\037%s\037%s\037%s\n", prof, n, rustc[n], mine[n], deps[n], reg
				}
			}' "${dinfo[@]}" "${jsons[@]}"
	)
}

## fCurrent KEEP_VAR NEWEST_VAR: marks each toolchain current per folder, from NEWEST_VAR's "folder*toolchain" -> its newest mtime there.
fCurrent() {
	local -n keep_fc="$1" newest_fc="$2"; local k='' p=''; local -A top=()
	for k in "${!newest_fc[@]}"; do p="${k%%\**}"; ((${newest_fc["${k}"]} <= ${top["${p}"]:-0})) || top["${p}"]="${newest_fc["${k}"]}"; done
	for k in "${!newest_fc[@]}"; do
		p="${k%%\**}"
		if ((${newest_fc["${k}"]} >= recentSince || ${newest_fc["${k}"]} == ${top["${p}"]})); then keep_fc["${k}"]=1; fi
	done
}

## Each unit's toolchain, and when each toolchain last built anything in each folder, by the mtime of the unit's fingerprint .json.
declare -A stale=() ownOf=() depsOf=() ownLive=() rustcOf=() regOf=() mtimeOf=() newestRustc=()
units=()
for p in "${profiles[@]}"; do
	while read -r mt dir; do mt="${mt%.*}"; ((mt <= ${mtimeOf["${dir}"]:-0})) || mtimeOf["${dir}"]="${mt}"; done < <(find "${p}/.fingerprint" -mindepth 2 -maxdepth 2 -name '*.json' -printf '%T@ %h\n' 2> /dev/null)
	## Not a tab between fields, since read folds empty ones between tabs.
	while IFS=$'\037' read -r prof name rustc mine deps reg; do
		[[ "${name}" =~ -[0-9a-f]{16}$ ]] || continue
		key="${prof}/.fingerprint/${name}"; units+=("${key}")
		ownOf["${key}"]="${mine}"; depsOf["${key}"]="${deps}"; rustcOf["${key}"]="${rustc}"; regOf["${key}"]="${reg}"
		[[ -z "${rustc}" ]] || ((${mtimeOf["${key}"]:-0} <= ${newestRustc["${prof}*${rustc}"]:-0})) || newestRustc["${prof}*${rustc}"]="${mtimeOf["${key}"]:-0}"
	done < <(fUnits "${p}")
done
fCurrent keepRustc newestRustc
for key in "${units[@]}"; do
	p="${key%/.fingerprint/*}"; rustc="${rustcOf["${key}"]}"; reg="${regOf["${key}"]}"
	[[ -n "${rustc}" ]] || continue
	if [[ -z "${keepRustc["*${rustc}"]:-}" && -z "${keepRustc["${p}*${rustc}"]:-}" ]]; then stale["${key}"]="an older toolchain"; continue; fi
	if [[ -n "${reg}" && -z "${inLock["${reg}"]:-}" ]]; then stale["${key}"]="${reg}, not in Cargo.lock"; fi
done

## Cargo writes a unit's fingerprint as little-endian hex, and a dependent lists it as a decimal u64.
fLeToDec() {   ## fLeToDec VAR HEX
	local -n out_ltd="$1"; local h="$2" be='' i
	for ((i = 14; i >= 0; i -= 2)); do be+="${h:i:2}"; done
	printf -v out_ltd '%u' "0x${be}"
}
dec=''
for key in "${units[@]}"; do
	[[ -z "${stale["${key}"]:-}" ]] || continue
	for h in ${ownOf["${key}"]}; do [[ ! "${h}" =~ ^[0-9a-f]{16}$ ]] || { fLeToDec dec "${h}"; ownLive["${dec}"]="${key}"; }; done
done
## Until nothing else goes, since a unit built on one that went goes too.
changed=1
while ((changed)); do
	changed=0
	for key in "${units[@]}"; do
		[[ -z "${stale["${key}"]:-}" ]] || continue
		for d in ${depsOf["${key}"]}; do
			[[ -z "${ownLive["${d}"]:-}" ]] || continue
			stale["${key}"]="built on a unit that's gone"; changed=1
			for h in ${ownOf["${key}"]}; do [[ ! "${h}" =~ ^[0-9a-f]{16}$ ]] || { fLeToDec dec "${h}"; unset "ownLive[${dec}]"; }; done
			break
		done
	done
done

## The rustc that wrote each incremental folder's newest session: "RSIC", 2 bytes of format, 1 of length, then the version.
declare -A incVersion=() newestVersion=() keepInc=()
incs=()
for p in "${profiles[@]}"; do
	[[ -d "${p}/incremental" ]] || continue
	for d in "${p}"/incremental/*/; do
		d="${d%/}"; [[ -d "${d}" && ! -L "${d}" ]] || continue
		s="$(find "${d}" -mindepth 1 -maxdepth 1 -type d -name 's-*' -not -name '*-working' -printf '%T@ %p\n' 2> /dev/null | LC_ALL=C sort -n | tail -n 1)" || s=''
		[[ -n "${s}" && -r "${s#* }/dep-graph.bin" ]] || continue
		n="$(od -An -tu1 -j 6 -N 1 -- "${s#* }/dep-graph.bin" 2> /dev/null | tr -d ' ')" || n=''
		[[ "${n}" =~ ^[1-9][0-9]*$ && "$(head -c 4 -- "${s#* }/dep-graph.bin")" == RSIC ]] || continue
		v="$(head -c $((7 + n)) -- "${s#* }/dep-graph.bin" | tail -c "${n}")"
		mt="${s%% *}"; mt="${mt%.*}"
		incs+=("${d}"); incVersion["${d}"]="${v}"
		((mt <= ${newestVersion["${p}*${v}"]:-0})) || newestVersion["${p}*${v}"]="${mt}"
	done
done
fCurrent keepVersion newestVersion

nUnits=0; nSkipped=0; nInc=0; kb=0; failed=0
declare -A folders=()
doomed=()
for d in "${incs[@]}"; do
	p="${d%/incremental/*}"; v="${incVersion["${d}"]}"
	[[ -z "${keepVersion["*${v}"]:-}" && -z "${keepVersion["${p}*${v}"]:-}" ]] || continue
	if [[ -n "${busy["${p}"]:-}" ]]; then nSkipped=$((nSkipped + 1)); continue; fi
	if ((dryRun)); then printf 'incremental from %s: %s\n' "${v}" "${d#"${parent}/"}"; continue; fi
	doomed+=("${d}"); nInc=$((nInc + 1)); folders["${p}"]=1
done
for key in "${units[@]}"; do
	[[ -n "${stale["${key}"]:-}" ]] || continue
	p="${key%/.fingerprint/*}"; name="${key##*/}"; h="${name##*-}"
	if [[ -n "${busy["${p}"]:-}" ]]; then nSkipped=$((nSkipped + 1)); continue; fi
	paths=("${key}")
	[[ ! -e "${p}/build/${name}" ]] || paths+=("${p}/build/${name}")
	for f in "${p}"/deps/*-"${h}" "${p}"/deps/*-"${h}".* "${p}"/examples/*-"${h}" "${p}"/examples/*-"${h}".*; do [[ ! -e "${f}" && ! -L "${f}" ]] || paths+=("${f}"); done
	if ((dryRun)); then printf '%s: %s\n' "${stale["${key}"]}" "${paths[*]#"${parent}/"}"; continue; fi
	doomed+=("${paths[@]}"); nUnits=$((nUnits + 1)); folders["${p}"]=1
done
((dryRun)) && exit 0
if ((${#doomed[@]})); then
	kb="$(du -skc -- "${doomed[@]}" 2> /dev/null | tail -n 1 | cut -f 1)" || kb=0
	for f in "${doomed[@]}"; do fTargetRm "${f}" || failed=1; done
fi
line="target: removed ${nUnits} unit(s) and ${nInc} incremental folder(s) from older toolchains or lockfiles"
((nUnits + nInc == 0)) || line+=", in ${#folders[@]} folder(s), about $(((kb + 512) / 1024)) MB"
((nSkipped == 0)) || line+=". Left ${nSkipped} in folders a build has locked"
echo "${line}"
exit "${failed}"


##	History:
##		- 2026-11-29: Created.
