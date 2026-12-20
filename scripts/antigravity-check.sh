#!/bin/zsh
# Antigravity end to end: dumps the scripts the app sends, runs them where agy runs in a tmux
# session named agy-test, and reads what they print with the app's parsers (SwarmTests/AntigravityLive).
# Read-only against tmux and agy; the usage script caches `agy usage` in ~/.cache/swarm as the app does.
# Usage: scripts/antigravity-check.sh <folder agy runs in> [ssh host]
set -u
cd "${0:A:h}/.."
folder=${1:?the folder agy runs in}
host=${2:-}
work=$PWD/.build/antigravity-check
rm -rf "$work"; mkdir -p "$work/scripts" "$work/out"
export DERIVED=${DERIVED:-.build/dd-agy}

echo "== dumping the scripts"
export TEST_RUNNER_SWARM_AGY_DUMP="$work/scripts" TEST_RUNNER_SWARM_AGY_FOLDER="$folder"
scripts/test.sh -only-testing:SwarmTests/AntigravityLive | tail -n 1
unset TEST_RUNNER_SWARM_AGY_DUMP

# As sshd runs the app's scripts: a login shell with a bare environment and only the system tools.
run() {
  local b64; b64=$(base64 < "$1" | tr -d '\n')
  if [[ -n $host ]]; then
    ssh "$host" "echo $b64 | base64 -d | sh"
  else
    env -i HOME="$HOME" USER="$(id -un)" LOGNAME="$(id -un)" PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/zsh -c "echo $b64 | base64 -d | sh"
  fi
}
echo "== running them ${host:+on $host}"
run "$work/scripts/scan.sh" > "$work/out/scan.out" 2> "$work/out/scan.err"
grep '^@A~|~antigravity' "$work/out/scan.out" || echo "  no Antigravity run in the scan"
run "$work/scripts/locate.sh" > "$work/out/locate.out" 2> "$work/out/locate.err"
cat "$work/out/locate.out"
id=$(head -n 1 "$work/out/locate.out")
transcript=$(sed -n 3p "$work/out/locate.out")
[[ -n $id && -n $transcript ]] || { echo "  locate found nothing"; exit 1; }
sed "s|@ID@|$id|g" "$work/scripts/usage.sh" > "$work/scripts/usage-filled.sh"
run "$work/scripts/usage-filled.sh" > "$work/out/usage.out" 2> "$work/out/usage.err"
if [[ -n $host ]]; then scp -q "$host:$transcript" "$work/out/transcript.jsonl"; else cp "$transcript" "$work/out/transcript.jsonl"; fi
for f in "$work"/out/*.err; do [[ -s $f ]] && echo "  stderr from ${f:t}: $(head -c 300 "$f")"; done

echo "== reading them with the app's parsers"
export TEST_RUNNER_SWARM_AGY_RESULTS="$work/out"
scripts/test.sh -only-testing:SwarmTests/AntigravityLive
cat "$work/out/report.txt" 2>/dev/null
