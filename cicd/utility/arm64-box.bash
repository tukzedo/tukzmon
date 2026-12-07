#!/usr/bin/env bash

#  shellcheck disable=2016  ## 'Expressions don't expand in single quotes.' The remote part expands on the box.
#  shellcheck enable=require-variable-braces  ## Every expansion braced: "${var}", not "$var".

##	Purpose:
##		- Installs the arm64 .deb on the arm64 test box with apt, starts
##		  xfce4-panel there on a private Xvfb with tukzmon as its only plugin,
##		  checks the panel loaded it and kept running, then opens the settings
##		  window with --snapshot, which saves a picture of each tab.
##		- apt's dry run says what the install will add first. An install that
##		  would upgrade or remove a package fails before anything is
##		  installed, since a purge can't put that back.
##		- Then purges what the dry run said the install adds, or removes
##		  one that had only its config files before, and checks that the
##		  box's packages, with their versions and states, are the ones from
##		  before.
##		- Root steps go over ssh as root, never sudo. Writes only into
##		  OUT_DIR here, and into a run folder of its own under the box's
##		  /tmp/tukzmon, which it removes.
##		- Run it holding the box, such as under the VM state script's wrap,
##		  which also puts the VM back as it found it. It writes OUT_DIR/ran
##		  first, so the caller can tell a run from a wrap that never started it.
##	Syntax:
##		arm64-box.bash DEB OUT_DIR
##		ARM64_BOX_SSH is the ssh target for the steps that don't need root,
##		ARM64_BOX_ROOT_SSH the one for those that do.
##	Exit: 0 every check passed, 1 one failed, 2 usage, 3 the box doesn't answer.
##	History: At bottom of script.

##	Copyright © 2026 t00mietum (CryptogID: ปʬϝღถɔ4რఠΔթะ9ƾǝu)
##	Licensed under The MIT License (MIT). Full text at:
##		https://mit-license.org/
##	SPDX-License-Identifier: MIT


set -Euo pipefail

usage="usage: arm64-box.bash DEB OUT_DIR"
deb="${1:-}"; out="${2:-}"
[[ -f "${deb}" && -d "${out}" ]] || { echo "${usage}" >&2; exit 2; }
user="${ARM64_BOX_SSH:?needs the ssh target of the box}"; rootUser="${ARM64_BOX_ROOT_SSH:?needs the ssh target for root on the box}"
: > "${out}/ran"
log="${out}/box.log"; : > "${log}"
fSsh() { ssh -n -o BatchMode=yes -o ConnectTimeout=20 "${user}" "$@"; }
fSshRoot() { ssh -n -o BatchMode=yes -o ConnectTimeout=20 "${rootUser}" "$@"; }
fSay() { printf '%s\n' "$*" | tee -a "${log}"; }
failed=0
fFail() { fSay "FAIL: $*"; failed=1; }

## The run folder on the box, with the same counter rule as a run folder here.
rdir="$(fSsh 'b=/tmp/tukzmon; mkdir -p "${b}" || exit 1; s="$(date +%Y%m%d-%H%M%S)"; for n in 001 002 003 004 005 006 007 008 009; do mkdir "${b}/${s}_${n}" 2> /dev/null && { echo "${b}/${s}_${n}"; exit 0; }; done; exit 1' 2> /dev/null)" \
	|| { fSay "SKIP: ${user} doesn't answer over ssh"; exit 3; }
[[ "${rdir}" =~ ^/tmp/tukzmon/[0-9]{8}-[0-9]{6}_[0-9]{3}$ ]] || { fSay "SKIP: no run folder on ${user}: '${rdir}'"; exit 3; }
fSshRoot true 2> /dev/null || { fSay "SKIP: ${rootUser} doesn't answer over ssh"; fSsh "find '${rdir}' -xdev -depth -delete"; exit 3; }
fSay "box: ${user}, in ${rdir}"

## The part that runs on the box, as the test user: bash check.bash RUN_DIR.
## It runs itself again under env -i, with an empty home, for the panel and
## the settings window. Each result is a "CHECK ok|fail" line.
## bash check.bash list FILE writes the box's packages, with their state and version, leaving out the ones dpkg knows of but that aren't there.
## bash check.bash plan RUN_DIR PACKAGE..., as root, for the install of tukzmon.deb and those, writes the dry run's packages to purge.txt, or remove.txt for one with only its config files in before.txt, and what it would upgrade or remove to cant.txt.
fRemoteScript() {
	cat <<'EOF'
set -u
if [[ "${1:-}" == list ]]; then
set -o pipefail
dpkg-query -W -f '${db:Status-Abbrev}\t${binary:Package}\t${Version}\n' | awk -F '\t' 'substr($1, 2, 1) != "n"' | LC_ALL=C sort > "$2"
exit
fi
if [[ "${1:-}" == plan ]]; then
cd "$2" || exit 1
DEBIAN_FRONTEND=noninteractive apt-get install -s -y --no-install-recommends "${PWD}/tukzmon.deb" "${@:3}" > dry-run.log 2>&1 || exit 1
## "Inst NAME (NEW ...)" is a new one, "Inst NAME [OLD] (NEW ...)" an upgrade, and "Remv NAME ..." a removal.
awk '($1 == "Inst" && $3 ~ /^\[/) || $1 == "Remv" { print $1, $2 }' dry-run.log > cant.txt
: > purge.txt; : > remove.txt
awk -F '\t' 'NR == FNR { if ($1 ~ /^.c/) cfg[$2] = 1; next } { print > (($0 in cfg) ? "remove.txt" : "purge.txt") }' before.txt <(awk '$1 == "Inst" { print $2 }' dry-run.log)
exit
fi
if [[ "${1:-}" == inner ]]; then
R="$2"; d="$3"; lib="$4"
Xvfb ":${d}" -screen 0 1280x800x24 > "${R}/xvfb.log" 2>&1 & xp=$!
for _ in {1..30}; do xdpyinfo > /dev/null 2>&1 && break; sleep 1; done
dbus-run-session -- bash -c '
	R="$1"
	xfconf-query -c xfce4-panel -p /panels -n -a -t int -s 1
	xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids -n -a -t int -s 1
	xfconf-query -c xfce4-panel -p /plugins/plugin-1 -n -t string -s tukzmon
	xfce4-panel > "${R}/panel.log" 2>&1 & pp=$!
	for _ in {1..120}; do grep -q "new module tukzmon" "${R}/panel.log" && break; kill -0 "${pp}" 2> /dev/null || break; sleep 1; done
	sleep 15
	if kill "${pp}" 2> /dev/null; then echo "CHECK ok the panel was still running"; else echo "CHECK fail the panel stopped: $(tail -n 3 "${R}/panel.log" | tr "\n" " ")"; fi
	wait "${pp}" 2> /dev/null
' _ "${R}"
if grep -q "new module tukzmon" "${R}/panel.log"; then echo "CHECK ok the panel loaded the tukzmon module"; else echo "CHECK fail the panel never loaded the tukzmon module"; fi
bad="$(grep -iE 'critical|failed|error' "${R}/panel.log" | grep -i tukzmon | head -n 3)"
if [[ -z "${bad}" ]]; then echo "CHECK ok the panel logged no tukzmon errors"; else echo "CHECK fail the panel logged: ${bad}"; fi
timeout 300 "${lib}/tukzmon-settings" --snapshot "${R}/settings.png" > "${R}/settings.log" 2>&1; rc=$?
pics="$(find "${R}" -maxdepth 1 -name 'settings-*.png' -size +0 | wc -l)"
if ((rc == 0 && pics > 0)); then echo "CHECK ok tukzmon-settings --snapshot saved ${pics} pictures"; else echo "CHECK fail tukzmon-settings --snapshot exited ${rc} with ${pics} pictures: $(tail -n 3 "${R}/settings.log" | tr '\n' ' ')"; fi
v="$("${lib}/tukzmon-settings" --version 2> /dev/null | head -n 1)"
echo "version: ${v}"
kill "${xp}" 2> /dev/null; wait "${xp}" 2> /dev/null
exit 0
fi
R="$1"; cd "${R}" || exit 1
lib=/usr/lib/aarch64-linux-gnu/xfce4/panel/plugins
arch="$(dpkg-query -W -f '${Architecture}' tukzmon 2> /dev/null)"
if [[ "${arch}" == arm64 ]]; then echo "CHECK ok tukzmon is installed, Architecture arm64"; else echo "CHECK fail tukzmon's Architecture is '${arch}'"; fi
H="${R}/home"; mkdir -p "${H}" "${R}/run"; chmod 700 "${R}/run"
for d in {137..160}; do [[ -e "/tmp/.X11-unix/X${d}" || -e "/tmp/.X${d}-lock" ]] || break; done
env -i PATH=/usr/bin:/bin HOME="${H}" XDG_CONFIG_HOME="${H}/.config" XDG_CACHE_HOME="${H}/.cache" XDG_RUNTIME_DIR="${R}/run" DISPLAY=":${d}" PANEL_DEBUG=all bash "${R}/check.bash" inner "${R}" "${d}" "${lib}" < /dev/null
EOF
}

## Only this run's folder, by the name made above.
fRemoteRm() { fSsh "d='${rdir}'; [[ \"\${d}\" =~ ^/tmp/tukzmon/[0-9]{8}-[0-9]{6}_[0-9]{3}\$ && -d \"\${d}\" && ! -L \"\${d}\" ]] && find \"\${d}\" -xdev -depth -delete"; }

fRemoteScript > "${out}/check.bash"
if ! scp -q -o BatchMode=yes "${out}/check.bash" "${user}:${rdir}/check.bash" || ! scp -q -o BatchMode=yes "${deb}" "${user}:${rdir}/tukzmon.deb"; then fFail "couldn't copy ${deb##*/} to the box"; fRemoteRm; exit 1; fi
fSsh "bash '${rdir}/check.bash' list '${rdir}/before.txt'" || { fFail "couldn't list the box's packages"; fRemoteRm; exit 1; }
## The test tools the checks on the box need, beside the .deb.
tools="xvfb x11-utils dbus xfconf"
fSshRoot "bash '${rdir}/check.bash' plan '${rdir}' ${tools}" || { fFail "apt-get's dry run of the install failed: $(fSsh "tail -n 3 '${rdir}/dry-run.log'" 2> /dev/null | tr '\n' ' ')"; fRemoteRm; exit 1; }
cant="$(fSsh "cat '${rdir}/cant.txt'" 2> /dev/null | tr '\n' ' ')"
[[ -z "${cant// /}" ]] || { fFail "the install would change packages already on the box, which a purge can't put back, so it didn't run: ${cant}"; fRemoteRm; exit 1; }

## Removes what the dry run said the install adds, tukzmon included, and
## nothing else. A package someone else put on the box meanwhile stays, and
## fails the check. A TERM or Ctrl+C runs this too, since the wrap waits for
## it before it puts the VM back. An apt-get stopped here keeps running on the
## box, so this waits for the box's apt and dpkg to finish.
fPutBack() {
	fSshRoot 'for _ in $(seq 1 180); do pgrep -x "apt-get|apt|dpkg" > /dev/null || exit 0; sleep 5; done; exit 1' || fFail "apt or dpkg is still running on the box after 15 minutes"
	local n=''
	n="$(fSsh "cat '${rdir}/purge.txt' '${rdir}/remove.txt' | wc -l" 2> /dev/null || echo 0)"
	fSay "apt-get purge of the ${n} packages the install added, or remove of one that had only its config files"
	fSshRoot "cd '${rdir}' && xargs -r -a purge.txt env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 purge -y && xargs -r -a remove.txt env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=300 remove -y" > "${out}/purge.log" 2>&1 \
		|| fFail "apt-get purge or remove failed: $(tail -n 3 "${out}/purge.log" | tr '\n' ' ')"
	if fSsh "bash '${rdir}/check.bash' list '${rdir}/final.txt' && cmp -s '${rdir}/before.txt' '${rdir}/final.txt'"; then fSay "ok: the box's packages, versions, and states are back as they were"
	else fFail "the box's packages differ from before, as state, name and version: $(fSsh "cd '${rdir}' && LC_ALL=C comm -3 before.txt final.txt | head -n 5 | tr '\n' ' '" 2> /dev/null)"; fi
	fRemoteRm || fSay "WARNING: couldn't remove ${rdir} on the box"
}
trap 'trap - INT TERM; fFail "stopped"; fPutBack; exit 1' INT TERM

fSay "apt-get install ${deb##*/}, which takes minutes under emulation"
t0="${SECONDS}"
if fSshRoot "DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends '${rdir}/tukzmon.deb' ${tools}" > "${out}/apt.log" 2>&1; then
	fSay "apt-get install passed in $((SECONDS - t0)) s"
	fSsh "bash '${rdir}/check.bash' '${rdir}'" > "${out}/remote.log" 2>&1
	grep -E '^(CHECK|version:)' "${out}/remote.log" | sed 's/^CHECK ok /ok: /; s/^CHECK fail /FAIL: /' | tee -a "${log}"
	grep -q '^CHECK fail' "${out}/remote.log" && failed=1
	grep -q '^CHECK ok tukzmon-settings' "${out}/remote.log" || { grep -q '^CHECK fail tukzmon-settings' "${out}/remote.log" || fFail "the checks on the box didn't finish: $(tail -n 3 "${out}/remote.log" | tr '\n' ' ')"; }
else
	fFail "apt-get install failed: $(tail -n 3 "${out}/apt.log" | tr '\n' ' ')"
fi
scp -q -o BatchMode=yes "${user}:${rdir}/settings-*.png" "${user}:${rdir}/panel.log" "${out}/" 2> /dev/null || true

fPutBack
exit "${failed}"


##	History:
##		- 2026-11-29: Created from the hand check of the arm64 .deb on the
##		  arm64 test box.
##		- 2026-12-02: Packages are compared with their state and version, and
##		  the purge takes only what apt's dry run said the install adds.
