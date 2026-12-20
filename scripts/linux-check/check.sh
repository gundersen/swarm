#!/bin/sh
# Runs inside a container, as its user: starts tmux sessions with fake agents in them, runs each
# host script the way the app does, checks what only the shell can see (stderr, exit status,
# exits on a closed reader) and leaves the output in /check/out for the app's parsers.
# Usage: check.sh <scripts folder> <out folder>
S=$1 O=$2
fail=0
pass() { echo "  ok    $*"; }
bad() { echo "  FAIL  $*"; fail=1; }
LOGIN=$(awk -F: -v u="$(id -un)" '$1 == u { print $7 }' /etc/passwd)
[ -x "$LOGIN" ] || LOGIN=/bin/sh

# A script as the app sends it: base64 through the login shell into sh.
run_script() {
  b64=$(base64 < "$1" | tr -d '\n')
  "$LOGIN" -c "echo $b64 | base64 -d | sh"
}
# A one-line command as the app sends it: the login shell runs it as it is.
run_line() { "$LOGIN" -c "$(cat "$1")"; }
# A copy of a script with its placeholders filled in.
fill() { sed -e "s|@PATH@|$2|g" -e "s|@INO@|$3|g" -e "s|987654321|$4|g" -e "s|123456789|$5|g" -e "s|11111|$6|g" "$S/$1" > "$O/$1.filled"; echo "$O/$1.filled"; }
# Runs a check whose stderr must stay empty and whose status must be 0.
quiet() {
  name=$1; shift
  "$@" > "$O/$name.out" 2> "$O/$name.err"; rc=$?
  if [ -s "$O/$name.err" ]; then bad "$name wrote to stderr: $(head -c 300 "$O/$name.err")"
  elif [ $rc -ne 0 ]; then bad "$name exited $rc"
  else pass "$name"; fi
}
# Waits up to $2 seconds for file $1 to appear.
wait_for() { n=0; while [ ! -e "$1" ] && [ $n -lt "$2" ]; do sleep 1; n=$((n + 1)); done; [ -e "$1" ]; }
field() { printf '%s\n' "$1" | awk -F'~[|]~' -v i="$2" '{ print $i }'; }

echo "== $(. /etc/os-release; echo "$PRETTY_NAME"), sh is $(readlink -f /bin/sh), login shell $LOGIN"

# ---- Fixtures ----------------------------------------------------------------------------------
P="$HOME/proj"
mkdir -p "$P" "$HOME/.cache/swarm" "$HOME/.local/state/swarm" "$HOME/.claude/sessions" "$HOME/.claude/projects/-home-swarm-proj"
(cd "$P" && git init -q 2>/dev/null && git checkout -q -b feature 2>/dev/null)
tmux new-session -d -s agent -c "$P" "sh -c 'sleep 100000 & echo \$! > $HOME/agent.pid; wait'"
tmux new-session -d -s loop 'echo started; while :; do sleep 1; done'
tmux new-session -d -s 'my work' -c "$P"
tmux new-session -d -s codex -c "$P" "perl -e '\$0 = \"codex\"; sleep 100000'"
tmux new-session -d -s pi -c "$P" "perl -e '\$0 = \"pi\"; sleep 100000'"
tmux -L swarmcheck new-session -d -s idle
wait_for "$HOME/agent.pid" 5
apid=$(cat "$HOME/agent.pid")
tm=$(tmux display-message -p -t '=agent:' '#{session_name}:#{window_id}.#{pane_id}')
sid=1111aaaa-0000-4000-8000-000000000001
T="$HOME/.claude/projects/-home-swarm-proj/$sid.jsonl"
printf '{"pid":%s,"sessionId":"%s","cwd":"%s","tmux":"%s","status":"busy","name":"fake run"}\n' "$apid" "$sid" "$P" "$tm" > "$HOME/.claude/sessions/$apid.json"
img=$(head -c 3000 /dev/zero | tr '\0' 'A')
{
  printf '{"type":"user","message":{"role":"user","content":"Say hi"},"uuid":"u1","timestamp":"2026-12-05T10:00:00.000Z"}\n'
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Hi there.\\nSecond line."}]},"uuid":"a1","timestamp":"2026-12-05T10:00:05.000Z"}\n'
  printf '{"type":"user","message":{"role":"user","content":[{"type":"image","source":{"type":"base64","media_type":"image/png","data":"%s"}}]},"uuid":"u2","timestamp":"2026-12-05T10:00:06.000Z"}\n' "$img"
  printf '{"type":"ai-title","aiTitle":"Fake \\"title\\""}\n'
} > "$T"
mkdir -p "$HOME/.codex/sessions/2026/12/05" "$HOME/.pi/agent/sessions/--home-swarm-proj--"
CX="$HOME/.codex/sessions/2026/12/05/rollout-2026-12-05T10-00-00-2222bbbb-0000-4000-8000-000000000002.jsonl"
printf '{"timestamp":"2026-12-05T10:00:00.000Z","type":"session_meta","payload":{"id":"2222bbbb-0000-4000-8000-000000000002","cwd":"%s"}}\n' "$P" > "$CX"
PI="$HOME/.pi/agent/sessions/--home-swarm-proj--/2026-12-05T10-00-00-000Z_3333cccc-0000-4000-8000-000000000003.jsonl"
printf '{"type":"session","cwd":"%s","timestamp":"2026-12-05T10:00:00.000Z"}\n' "$P" > "$PI"
sleep 1
printf '%s\n%s\n%s\n' "$apid" "$sid" "$tm" > "$O/fixture"

# ---- One scan ----------------------------------------------------------------------------------
quiet scan run_script "$S/scan.sh"
quiet scan-skip run_script "$S/scan-skip.sh"
grep -q '^@L' "$O/scan-skip.out" && bad "scan-skip read the log" || pass "scan-skip leaves the log alone"

# ---- The state log -----------------------------------------------------------------------------
quiet statelog-append run_line "$S/statelog-append.line"
quiet log-whole run_script "$S/scan.sh"
L=$(grep '^@L' "$O/log-whole.out"); ino=$(field "$L" 2); end=$(field "$L" 3)
[ "$(field "$L" 4)" = 0 ] && [ "$end" = "$(wc -c < "$HOME/.local/state/swarm/state.log" | tr -d ' ')" ] \
  && pass "log read whole: $L" || bad "log read whole: $L"
# A line being written: no newline yet, so the read stops before it.
printf 'tag~|~/agent~|~red~|~300' >> "$HOME/.local/state/swarm/state.log"
quiet log-partial run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
[ "$(grep '^@L' "$O/log-partial.out")" = "@L~|~$ino~|~$end~|~$end" ] && ! grep -q '^@S' "$O/log-partial.out" \
  && pass "log stops before a partial line" || bad "partial line: $(grep '^@[LS]' "$O/log-partial.out" | tr '\n' ' ')"
printf '\n' >> "$HOME/.local/state/swarm/state.log"
quiet log-next run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
[ "$(grep -c '^@S' "$O/log-next.out")" = 1 ] && grep -q '^@S~|~tag~|~/agent~|~red~|~300$' "$O/log-next.out" \
  && pass "log reads only the new line" || bad "new line: $(grep '^@[LS]' "$O/log-next.out" | tr '\n' ' ')"
L=$(grep '^@L' "$O/log-next.out"); end=$(field "$L" 3)
# Shrunk in place: same inode, so the read starts over.
: > "$HOME/.local/state/swarm/state.log"; echo 'seen~|~/loop~|~1~|~x' >> "$HOME/.local/state/swarm/state.log"
quiet log-shrunk run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
[ "$(field "$(grep '^@L' "$O/log-shrunk.out")" 4)" = 0 ] && pass "log read whole after it shrank" || bad "shrunk: $(grep '^@L' "$O/log-shrunk.out")"
# Folded: a new file, a new inode.
quiet statelog-rewrite run_line "$S/statelog-rewrite.line"
L=$(grep '^@L' "$O/log-shrunk.out"); end=$(field "$L" 3)
quiet log-folded run_script "$(fill scan-cursor.sh x "$ino" "$end" 0 0)"
L2=$(grep '^@L' "$O/log-folded.out")
[ "$(field "$L2" 2)" != "$ino" ] && [ "$(field "$L2" 4)" = 0 ] && pass "log read whole after a fold" || bad "folded: $L2 (was $L)"

# ---- The stream --------------------------------------------------------------------------------
( run_script "$S/stream.sh" > "$O/stream.out" 2> "$O/stream.err"; echo $? > "$O/stream.rc" ) &
sleep 4
tmux new-session -d -s late
sleep 3
echo 'icon~|~/late~|~star~|~400' >> "$HOME/.local/state/swarm/state.log"
sleep 19
frames=$(grep -c '^@F' "$O/stream.out"); beats=$(grep -c '^@H' "$O/stream.out")
[ "$frames" -ge 3 ] && pass "stream sent $frames frames" || bad "stream sent $frames frames, wanted 3: first, new session, log line"
[ "$beats" -ge 1 ] && pass "stream sent $beats heartbeats" || bad "stream sent no heartbeat in 19 quiet seconds"
[ -s "$O/stream.err" ] && bad "stream wrote to stderr: $(head -c 300 "$O/stream.err")" || pass "stream stderr empty"
tmux kill-session -t =late
# A closed reader: the loop must notice by its next write and end.
rm -f "$O/stream-closed.rc"
{ run_script "$S/stream.sh" 2> "$O/stream-closed.err"; echo $? > "$O/stream-closed.rc"; } | head -n 1 > /dev/null &
if wait_for "$O/stream-closed.rc" 25; then pass "stream ends on a closed reader"; else bad "stream still running 25s after its reader closed"; fi
[ -s "$O/stream-closed.err" ] && bad "closed stream wrote to stderr: $(head -c 300 "$O/stream-closed.err")"

# ---- The commands listener ---------------------------------------------------------------------
echo "1~|~/agent~|~open~|~/tmp/x" >> "$HOME/.cache/swarm/commands"
rm -f "$O/commands.rc"
{ run_script "$S/commands.sh" 2> "$O/commands.err"; echo $? > "$O/commands.rc"; } | head -n 1 > "$O/commands.out" &
if wait_for "$O/commands.rc" 40; then pass "commands listener ends on a closed reader"; else bad "commands listener still running 40s after its reader closed"; fi
grep -q 'open~|~/tmp/x' "$O/commands.out" && pass "commands listener prints the last lines" || bad "commands listener printed: $(cat "$O/commands.out")"
[ -s "$O/commands.err" ] && bad "commands listener wrote to stderr: $(head -c 300 "$O/commands.err")"
sleep 1
pgrep -f 'tail -n 50 -F' > /dev/null && bad "commands listener left its tail running" || pass "commands listener's tail is gone"

# ---- The transcript follow ---------------------------------------------------------------------
size=$(wc -c < "$T" | tr -d ' ')
f=$(fill follow.sh "$T" x x 0 0)
( run_script "$f" > "$O/follow.out" 2> "$O/follow.err"; echo $? > "$O/follow.rc" ) &
sleep 3
printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Later."}]},"uuid":"a2","timestamp":"2026-12-05T10:01:00.000Z"}\n' >> "$T"
printf '{"type":"user","message":{"role":"user","content":"half' >> "$T"
sleep 7
cp "$T" "$T.keep"; head -c 100 "$T.keep" > "$T"
if wait_for "$O/follow.rc" 5; then pass "follow ends when the file shrinks"; else bad "follow still running after the file shrank"; fi
mv "$T.keep" "$T"
printf '"},"uuid":"u3","timestamp":"2026-12-05T10:01:01.000Z"}\n' >> "$T"
printf '%s\n' "$size" > "$O/follow.size"
[ -s "$O/follow.err" ] && bad "follow wrote to stderr: $(head -c 300 "$O/follow.err")" || pass "follow stderr empty"
cp "$T" "$O/transcript.jsonl"
# A file that goes away.
cp "$T" "$HOME/gone.jsonl"
f=$(fill follow.sh "$HOME/gone.jsonl" x x 0 0)
( run_script "$f" > "$O/follow-gone.out" 2> "$O/follow-gone.err"; echo $? > "$O/follow-gone.rc" ) &
sleep 2; rm -f "$HOME/gone.jsonl"
wait_for "$O/follow-gone.rc" 5 && tail -n 1 "$O/follow-gone.out" | grep -q '^G$' && pass "follow says G when the file goes" || bad "follow on a removed file: $(tail -c 100 "$O/follow-gone.out")"
# A closed reader.
f=$(fill follow.sh "$T" x x 0 0)
rm -f "$O/follow-closed.rc"
{ run_script "$f" 2> "$O/follow-closed.err"; echo $? > "$O/follow-closed.rc"; } | head -c 10 > /dev/null &
wait_for "$O/follow-closed.rc" 10 && pass "follow ends on a closed reader" || bad "follow still running after its reader closed"

# ---- Transcript reads --------------------------------------------------------------------------
quiet file-whole run_line "$(fill file-whole.line "$T" x x 0 0)"
quiet file-recent run_line "$(fill file-recent.line "$T" x x 0 0)"
quiet file-history run_line "$(fill file-history.line "$T" x x 0 "$(wc -c < "$T" | tr -d ' ')")"
ref=$(grep -o 'swarm-ref:[0-9]*:[0-9]*' "$O/file-recent.out" | head -n 1)
off=$(echo "$ref" | cut -d: -f2); len=$(echo "$ref" | cut -d: -f3)
if [ -n "$off" ]; then
  quiet file-bytes run_line "$(fill file-bytes.line "$T" x x "$off" "$len")"
  [ "$(cat "$O/file-bytes.out")" = "$img" ] && pass "image stand-in points at its bytes" || bad "image bytes at $off:$len differ"
else
  bad "no image stand-in in the recent read"
fi

# ---- Locating transcripts ----------------------------------------------------------------------
# A newer run with the agent's pane id from another tmux server, where pane ids also start at %0.
dpid=$(tmux display-message -p -t '=loop:' '#{pane_pid}')
printf '{"pid":%s,"sessionId":"9999ffff-0000-4000-8000-000000000009","cwd":"%s","tmux":"elsewhere:@0.%s","status":"idle"}\n' "$dpid" "$P" "${tm##*.}" > "$HOME/.claude/sessions/$dpid.json"
quiet claude-locate run_script "$S/claude-locate.sh"
rm -f "$HOME/.claude/sessions/$dpid.json"
[ "$(sed -n 1p "$O/claude-locate.out")" = "$sid" ] && [ "$(sed -n 3p "$O/claude-locate.out")" = "$T" ] \
  && pass "claude locate finds the transcript" || bad "claude locate printed: $(tr '\n' ' ' < "$O/claude-locate.out")"
quiet codex-locate run_script "$S/codex-locate.sh"
[ "$(sed -n 1p "$O/codex-locate.out")" = 2222bbbb-0000-4000-8000-000000000002 ] && [ "$(sed -n 3p "$O/codex-locate.out")" = "$CX" ] \
  && pass "codex locate finds the rollout" || bad "codex locate printed: $(tr '\n' ' ' < "$O/codex-locate.out")"
quiet pi-locate run_script "$S/pi-locate.sh"
[ "$(sed -n 1p "$O/pi-locate.out")" = 3333cccc-0000-4000-8000-000000000003 ] && [ "$(sed -n 3p "$O/pi-locate.out")" = "$PI" ] \
  && pass "pi locate finds the session" || bad "pi locate printed: $(tr '\n' ' ' < "$O/pi-locate.out")"
sleep 1
N="$HOME/.claude/projects/-home-swarm-proj/newer.jsonl"; echo '{}' > "$N"
quiet claude-newer run_script "$(fill claude-newer.sh "$T" x x 0 0)"
[ "$(cat "$O/claude-newer.out")" = "$N" ] && pass "claude finds a newer transcript" || bad "claude newer printed: $(cat "$O/claude-newer.out")"
NC="$HOME/.codex/sessions/2026/12/05/rollout-2026-12-05T11-00-00-4444dddd-0000-4000-8000-000000000004.jsonl"
printf '{"timestamp":"2026-12-05T11:00:00.000Z","type":"session_meta","payload":{"id":"4444dddd-0000-4000-8000-000000000004","cwd":"%s"}}\n' "$P" > "$NC"
quiet codex-newer run_script "$(fill codex-newer.sh "$CX" x x 0 0)"
[ "$(cat "$O/codex-newer.out")" = "$NC" ] && pass "codex finds a newer rollout" || bad "codex newer printed: $(cat "$O/codex-newer.out")"
NP="$HOME/.pi/agent/sessions/--home-swarm-proj--/2026-12-05T11-00-00-000Z_5555eeee-0000-4000-8000-000000000005.jsonl"
echo '{}' > "$NP"
quiet pi-newer run_script "$(fill pi-newer.sh "$PI" x x 0 0)"
[ "$(cat "$O/pi-newer.out")" = "$NP" ] && pass "pi finds a newer session" || bad "pi newer printed: $(cat "$O/pi-newer.out")"
rm -f "$N" "$NC" "$NP"

# ---- Daily cleanup (in the container only: it deletes files) -----------------------------------
c="$HOME/.cache/swarm"; mkdir -p "$c/usage" "$c/scan"
touch -t 202001010000 "$c/image-old.png" "$c/usage/old.json" "$c/usage/limits.json" "$c/scan/old"
touch "$c/image-new.png"
quiet scan-cleanup run_script "$S/scan-cleanup.sh"
[ ! -e "$c/image-old.png" ] && [ ! -e "$c/usage/old.json" ] && [ ! -e "$c/scan/old" ] && [ -e "$c/usage/limits.json" ] \
  && [ -e "$c/image-new.png" ] && [ -e "$c/.cleaned" ] && pass "cleanup drops old files only" || bad "cleanup left: $(ls -a "$c" "$c/usage" "$c/scan" | tr '\n' ' ')"
touch -t 202001010000 "$c/image-old2.png"
run_script "$S/scan-cleanup.sh" > /dev/null 2>&1
[ -e "$c/image-old2.png" ] && pass "cleanup runs once a day" || bad "cleanup ran twice in a day"

# ---- swarm, the sh build for hosts without the Swift one -------------------------------------
if [ -f "$S/swarm-command.sh" ]; then
  W="$HOME/swarm"; cp "$S/swarm-command.sh" "$W"; chmod 700 "$W"
  quiet swarm-list "$W" list
  grep -q "^my work	" "$O/swarm-list.out" && pass "swarm list keeps its columns" || bad "swarm list printed: $(head -c 200 "$O/swarm-list.out")"
  quiet swarm-read "$W" read loop 5
  grep -q started "$O/swarm-read.out" && pass "swarm read shows the screen" || bad "swarm read printed: $(head -c 200 "$O/swarm-read.out")"
  # A request for another host, answered the way the app does: claim it, then write the reply.
  c="$HOME/.cache/swarm/commands"; r="$HOME/.cache/swarm/replies"
  before=$(wc -l < "$c" | tr -d ' ')
  rm -f "$O/swarm-request.rc"
  ( "$W" list --all > "$O/swarm-request.out" 2> "$O/swarm-request.err"; echo $? > "$O/swarm-request.rc" ) &
  n=0; while [ "$(wc -l < "$c" | tr -d ' ')" -le "$before" ] && [ $n -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
  line=$(tail -n 1 "$c")
  req=$(field "$line" 4)
  id=$(printf '%s' "$req" | base64 -d | perl -MJSON::PP -e 'local $/; my $r = decode_json(<STDIN>); print "$r->{id} $r->{verb}"')
  if [ "$(field "$line" 3)" = request ] && [ "${id#* }" = list ]; then
    pass "swarm sends a request the app can read: ${id% *}"
    mkdir "$r/${id% *}.claim"
    printf '{"out":"far\\tagent\\tclaude\\t/home\\t","err":"","code":0}' > "$r/${id% *}.tmp" && mv "$r/${id% *}.tmp" "$r/${id% *}"
  else
    bad "swarm request line: $line"
  fi
  wait_for "$O/swarm-request.rc" 10
  [ "$(cat "$O/swarm-request.rc" 2>/dev/null)" = 0 ] && grep -q "^far	agent" "$O/swarm-request.out" && [ ! -s "$O/swarm-request.err" ] \
    && pass "swarm prints the app's reply" || bad "swarm reply: rc $(cat "$O/swarm-request.rc" 2>/dev/null), out $(cat "$O/swarm-request.out"), err $(cat "$O/swarm-request.err")"
  [ ! -e "$r/${id% *}" ] && [ ! -e "$r/${id% *}.claim" ] && pass "swarm removes the reply" || bad "swarm left its reply behind"
  # No app to answer: it gives up after 15 seconds and says why.
  "$W" hosts > "$O/swarm-noapp.out" 2> "$O/swarm-noapp.err"; rc=$?
  [ $rc = 1 ] && grep -q "isn't open" "$O/swarm-noapp.err" && pass "swarm says when no app answers" || bad "swarm with no app: rc $rc, $(cat "$O/swarm-noapp.err")"
fi

# A final scan with everything in place, for the parsers.
quiet scan-final run_script "$S/scan.sh"

exit $fail
