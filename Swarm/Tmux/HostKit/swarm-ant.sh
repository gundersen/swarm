#!/bin/sh
# Runs Pi on a Desert Ant language model through the Desert Ant CLI.
#   swarm-ant <model> [session name]  downloads the model, uses the machine's model server or
#                                     starts one, and opens Pi on the model
#   swarm-ant --resume <session id>   opens that Pi session again, on the model it last used
#   swarm-ant --status                prints what --prepare would do, or nothing when ready
#   swarm-ant --prepare               installs or updates the CLI, and installs Pi
# A server keeps its model in memory until it stops, so the last session using a server this
# script started stops it. A server started some other way is used and left running.
set -u
min_cli=1.0.2
installer=https://raw.githubusercontent.com/Desert-Ant-Labs/desert-ant-cli/main/install.sh
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
dir="$HOME/.cache/swarm/ant"
config="$HOME/.pi/agent/models.json"
mkdir -p "$dir/users"

# MARK: Setup

cli_version() { da --version 2>/dev/null | awk 'NR == 1 { print $1 }'; }
# Whether version $1 is older than $2.
older() { [ "$(printf '%s\n%s\n' "$1" "$2" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" != "$2" ]; }
cli_ready() { v=$(cli_version); [ -n "$v" ] && ! older "$v" "$min_cli"; }
has() { command -v "$1" >/dev/null 2>&1; }

needs() {
  if ! has da; then echo "Installing the Desert Ant CLI"
  elif ! cli_ready; then echo "Updating the Desert Ant CLI"
  elif ! has pi; then
    if has npm; then echo "Installing Pi"; else echo "Installing Node.js and Pi"; fi
  fi
}

# Homebrew's copy updates through Homebrew; any other, or one Homebrew can't bring up to date,
# is replaced by the official installer in ~/.local/bin, which comes first on PATH here.
prepare() {
  if ! cli_ready; then
    if p=$(command -v da 2>/dev/null) && readlink "$p" 2>/dev/null | grep -q '/Cellar/desertant/'; then
      echo "Updating the Desert Ant CLI with Homebrew..."
      brew upgrade desert-ant-labs/tap/desertant
      hash -r 2>/dev/null
    fi
    if ! cli_ready; then
      has curl || { echo "Installing the Desert Ant CLI needs curl." >&2; return 1; }
      echo "Installing the Desert Ant CLI..."
      curl -fsSL "$installer" | sh
      hash -r 2>/dev/null
    fi
    cli_ready || { echo "Swarm needs the Desert Ant CLI $min_cli or later, and ${v:-none} is installed." >&2; return 1; }
  fi
  if ! has pi; then
    if ! has npm; then
      has brew || { echo "Pi needs Node.js. Install Node.js, then start the session again." >&2; return 1; }
      echo "Installing Node.js..."
      brew install node || return 1
    fi
    echo "Installing Pi..."
    npm install -g @earendil-works/pi-coding-agent || { echo "npm couldn't install Pi." >&2; return 1; }
  fi
}

case ${1:-} in
  --status) needs; exit 0 ;;
  --prepare)
    prepare >"$dir/prepare.log" 2>&1 && exit 0
    tail -n 1 "$dir/prepare.log"
    exit 1 ;;
  --resume) [ -n "${2:-}" ] || { echo "Usage: swarm-ant --resume <session id>" >&2; exit 2; } ;;
  ""|-*) echo "Usage: swarm-ant <model> [session name]" >&2; exit 2 ;;
esac
model=$1
name=${2:-}
session=""
if [ "$model" = --resume ]; then
  session=$(ls "$HOME"/.pi/agent/sessions/*/*_"${2:-}".jsonl 2>/dev/null | head -n 1)
  [ -n "$session" ] || { echo "No Pi session ${2:-} on this machine." >&2; exit 1; }
  model=$(grep '"type":"model_change"' "$session" | tail -n 1 | sed -n 's/.*"modelId":"\([^"]*\)".*/\1/p')
  [ -n "$model" ] || { echo "The Pi session ${2:-} names no model." >&2; exit 1; }
  name=""
fi

# MARK: Model server

# Pi's settings as JSON, through Node, which Pi runs on.
#   base           the address Pi's desert-ant provider points at
#   ensure <url>   points the provider at <url> and lists the model in it, so Pi can pick it;
#                  the server loads any model on disk when a request names it
pi_config() {
  node -e '
    const fs = require("fs"), path = require("path"), { execFileSync } = require("child_process");
    const [op, file, model, url] = process.argv.slice(1);
    let root = {};
    if (fs.existsSync(file)) {
      try { root = JSON.parse(fs.readFileSync(file, "utf8")); }
      catch { console.error("Pi settings in " + file + " are not valid JSON."); process.exit(1); }
    }
    const providers = root.providers || {};
    const p = providers["desert-ant"];
    if (op === "base") { if (p && p.baseUrl) console.log(p.baseUrl.replace(/\/v1\/?$/, "")); process.exit(0); }
    const provider = p || { api: "openai-completions", apiKey: "local", models: [],
      compat: { supportsStore: false, supportsDeveloperRole: false, supportsReasoningEffort: false, maxTokensField: "max_tokens" } };
    let changed = !p;
    const base = url + "/v1";
    if (provider.baseUrl !== base) { provider.baseUrl = base; changed = true; }
    provider.models = provider.models || [];
    if (!provider.models.some(m => m.id === model)) {
      let name = model;
      try {
        const all = JSON.parse(execFileSync("da", ["models", "--group", "llm", "--json"], { encoding: "utf8" }));
        name = (all.find(m => m.id === model) || {}).name || model;
      } catch {}
      const like = provider.models[0] || { input: ["text"], contextWindow: 32768, maxTokens: 16384,
        cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 } };
      // The server lists the window and output limit of every model it serves.
      let served = {};
      try {
        const list = JSON.parse(execFileSync("curl", ["-fsS", "-m", "5", base + "/models"], { encoding: "utf8" })).data || [];
        const m = list.find(m => m.id === model) || {};
        if (m.context_window) served.contextWindow = m.context_window;
        if (m.max_tokens) served.maxTokens = m.max_tokens;
      } catch {}
      provider.models.push({ ...like, ...served, id: model, name: name + " (local)", reasoning: /qwen|gemma|inkling/.test(model) });
      changed = true;
    }
    if (!changed) process.exit(0);
    providers["desert-ant"] = provider;
    root.providers = providers;
    fs.mkdirSync(path.dirname(file), { recursive: true });
    // Other providers keep their keys here, so the file keeps its permissions.
    const mode = fs.existsSync(file) ? fs.statSync(file).mode & 0o777 : 0o600;
    fs.writeFileSync(file + ".swarm", JSON.stringify(root, null, 2) + "\n", { mode });
    fs.renameSync(file + ".swarm", file);
  ' "$1" "$config" "$model" "${2:-}"
}

# Pi's agent folder for the model: Pi's own, with settings that compact in time for the model's
# context window. Pi reads compaction settings only globally or per project, never per model,
# and its defaults suit a window of 128k or more: in a 32k window it keeps more than fits. So a
# folder per window links to everything in Pi's (logins, models, extensions, sessions) beside a
# settings.json made from Pi's own each launch, with compaction scaled down. Prints the folder.
pi_agent() {
  src="$HOME/.pi/agent"
  mkdir -p "$src/sessions"
  window=$(node -e '
    const fs = require("fs");
    try {
      const p = JSON.parse(fs.readFileSync(process.argv[1], "utf8")).providers["desert-ant"];
      console.log((p.models.find(m => m.id === process.argv[2]) || {}).contextWindow || 0);
    } catch { console.log(0); }
  ' "$config" "$model")
  case $window in ''|*[!0-9]*) window=0 ;; esac
  [ "$window" -gt 0 ] && [ "$window" -lt 131072 ] || { echo "$src"; return; }
  agent="$dir/pi-agent-$window"
  mkdir -p "$agent"
  for entry in "$src"/* "$src"/.[!.]*; do
    [ -e "$entry" ] || continue
    n=${entry##*/}
    [ "$n" = settings.json ] && continue
    [ -e "$agent/$n" ] && [ ! -L "$agent/$n" ] && continue
    ln -sfn "$entry" "$agent/$n"
  done
  node -e '
    const fs = require("fs");
    const [from, to, window] = process.argv.slice(1);
    let settings = {};
    try { settings = JSON.parse(fs.readFileSync(from, "utf8")); } catch {}
    const w = Number(window);
    // Compacts once the context passes 5/8 of the window and keeps the last 3/16 of it: after
    // the system prompt, tools and summary that leaves room for a turn of file reads.
    settings.compaction = { ...(settings.compaction || {}),
      reserveTokens: Math.min(16384, Math.floor(w * 3 / 8)),
      keepRecentTokens: Math.min(20000, Math.floor(w * 3 / 16)) };
    fs.writeFileSync(to + ".swarm", JSON.stringify(settings, null, 2) + "\n");
    fs.renameSync(to + ".swarm", to);
  ' "$src/settings.json" "$agent/settings.json" "$window"
  echo "$agent"
}

procs() { ps -axo pid=,args= 2>/dev/null || ps -o pid,args 2>/dev/null; }
# The pids of the running `da serve` processes.
servers() { procs | awk '{ n = $2; sub(/.*\//, "", n) } (n == "da" || n == "desertant") && $3 == "serve" { print $1 }'; }
args_of() { procs | awk -v p="$1" '$1 == p { $1 = ""; print; exit }'; }
ours() { p=$(cat "$dir/server.pid" 2>/dev/null) && [ -n "$p" ] && servers | grep -qx "$p"; }
stop() { ours && kill "$(cat "$dir/server.pid")" 2>/dev/null; rm -f "$dir/server.pid"; }
# A model server answers its health check with its model's edition.
answers() { curl -sf --max-time 5 "$1/health" 2>/dev/null | grep -q '"edition"'; }
# The TCP ports pid $1 listens on: its sockets in /proc on Linux, where lsof is often missing;
# lsof on macOS.
ports_of() {
  if [ -d "/proc/$1/fd" ]; then for fd in /proc/"$1"/fd/*; do readlink "$fd" 2>/dev/null; done | sed -n 's/^socket:\[\([0-9]*\)\]$/\1/p' | while read -r i; do awk -v i="$i" '$4 == "0A" && $10 == i { n = split($2, a, ":"); print a[n] }' /proc/net/tcp /proc/net/tcp6 2>/dev/null; done | while read -r h; do printf '%d\n' "0x$h"; done; else lsof -nP -a -p "$1" -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR > 1 { sub(/.*:/, "", $9); print $9 }'; fi
}
# Where the `da serve` with pid $1 answers: its --host and --port, else the address it gave
# Pi, else a port it listens on.
address() {
  a=$(args_of "$1")
  port=$(printf '%s\n' "$a" | sed -n 's/.*--port[= ]*\([0-9][0-9]*\).*/\1/p')
  host=$(printf '%s\n' "$a" | sed -n 's/.*--host[= ]*\([^ ]*\).*/\1/p')
  case $host in ""|0.0.0.0|::) host=127.0.0.1 ;; esac
  for url in "http://$host:${port:-8080}" "$(pi_config base)" $(ports_of "$1" | sed 's|^|http://127.0.0.1:|'); do
    [ -n "$url" ] && answers "$url" && { echo "$url"; return 0; }
  done
  return 1
}

# Leaves the lock if this run holds it, and stops this script's server once no other run is left.
locked=0
cleanup() {
  [ "$locked" = 1 ] && rmdir "$dir/lock" 2>/dev/null
  rm -f "$dir/users/$$"
  for f in "$dir/users"/*; do
    [ -e "$f" ] || continue
    kill -0 "${f##*/}" 2>/dev/null && return
    rm -f "$f"
  done
  stop
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

[ -z "$(needs)" ] || prepare || exit 1
da pull "$model" || exit 1

# One run at a time decides on the server, so two sessions starting at once share one. A lock
# older than a model load is left over from a run that was killed.
waited=0
until mkdir "$dir/lock" 2>/dev/null; do
  [ "$waited" = 0 ] && echo "Waiting for another session to start the model server..."
  sleep 1; waited=$((waited + 1))
  [ "$waited" -lt 330 ] || { rmdir "$dir/lock" 2>/dev/null; waited=1; }
done
locked=1
touch "$dir/users/$$"

# Where server $1 answers, given a few tries, since one busy with a long reply can be slow to.
reach() { for _ in 1 2 3; do address "$1" && return 0; sleep 2; done; return 1; }

# This script's server first, then any other. One that never answers is stuck: this script's
# is replaced, and another is left for whoever started it.
mine=$(cat "$dir/server.pid" 2>/dev/null)
url=""
if [ -n "$mine" ] && ours; then
  url=$(reach "$mine") || { echo "The model server stopped answering. Starting it again..."; stop; url=""; }
fi
if [ -z "$url" ]; then
  for pid in $(servers); do
    [ "$pid" = "$mine" ] && continue
    url=$(reach "$pid") && break
    echo "A model server is running (pid $pid) but doesn't answer. Stop it, then start the session again." >&2
    exit 1
  done
fi

if [ -z "$url" ]; then
  echo "Loading $model..."
  nohup da serve "$model" --configure-pi --no-ui >"$dir/serve.log" 2>&1 &
  echo $! >"$dir/server.pid"
  waited=0
  until url=$(address "$(cat "$dir/server.pid")"); do
    if ! ours || [ "$waited" -ge 300 ]; then
      echo "The model server didn't start. The end of its log:" >&2
      tail -n 20 "$dir/serve.log" >&2
      exit 1
    fi
    sleep 1; waited=$((waited + 1))
  done
fi
pi_config ensure "$url" || exit 1
rmdir "$dir/lock"
locked=0

# Ctrl-C is Pi's from here. A handler rather than an ignore, so Pi still gets it.
trap : INT
set -- --agent-dir "$(pi_agent)" --provider desert-ant --model "$model"
[ -n "$name" ] && set -- "$@" -n "$name"
[ -n "$session" ] && set -- "$@" --session "$session"
pi "$@"
