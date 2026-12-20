#!/bin/bash
# Sets up Swarm from start to finish: checks Xcode and tools, picks your signing team and
# machines from Tailscale, checks SSH access, installs the Mac app with its own key, and
# installs Swarm on your iPhone or iPad. Writes .env and runs scripts/setup.sh.
# Safe to run again: starts from what .env already says.
# Usage: scripts/configure.sh
set -eu
cd "$(dirname "$0")/.."

[ -t 0 ] && [ -t 1 ] || { echo "Run this in a terminal."; exit 1; }

# Pick up Homebrew if installed in its default Apple silicon or Intel location.
for p in /opt/homebrew/bin /usr/local/bin; do
  [ -d "$p" ] && case ":$PATH:" in *":$p:"*) ;; *) PATH="$p:$PATH" ;; esac
done
export PATH

# Standard ANSI colors stay legible on both macOS Terminal's default light theme and dark themes.
if [ -z "${NO_COLOR:-}" ]; then
  bold=$'\e[1m' dim=$'\e[2m' reset=$'\e[0m'
  green=$'\e[32m' red=$'\e[31m' yellow=$'\e[33m'
else
  bold='' dim='' reset='' green='' red='' yellow=''
fi

rule="───────────────────────────────────────────────────────"

step=0
heading() {
  step=$((step + 1))
  printf '\n%s%s%d%s  %s%s%s\n' "$green" "$bold" "$step" "$reset" "$bold" "$1" "$reset"
  [ -n "${2:-}" ] && printf '   %s%s%s\n' "$dim" "$2" "$reset"
  return 0
}
done_line() { printf '   %s✓%s %s\n' "$green" "$reset" "$1"; }
note() { printf '   %s%s%s\n' "$dim" "$1" "$reset"; }
warn() { printf '   %s!%s %s\n' "$yellow" "$reset" "$1"; }
fail_line() { printf '   %s✗%s %s\n' "$red" "$reset" "$1"; }
die() { printf '\n   %s✗ %s%s\n\n' "$red" "$1" "$reset" >&2; exit 1; }

cursor_hide() { printf '\e[?25l'; }
cursor_show() { printf '\e[?25h'; }
trap 'cursor_show; stty echo 2>/dev/null || true' EXIT
trap 'echo; exit 130' INT

# One key: up, down, space, enter, a (all), n (none), q, or another character.
read_key() {
  local k rest
  IFS= read -rsn1 k </dev/tty
  case $k in
    $'\e') IFS= read -rsn2 rest </dev/tty; case $rest in '[A') echo up ;; '[B') echo down ;; *) echo other ;; esac ;;
    '') echo enter ;;
    ' ') echo space ;;
    k) echo up ;;
    j) echo down ;;
    *) echo "$k" ;;
  esac
}

# Picks several items. Labels in LABELS, details in DETAILS, preselected 1/0 in PICKED.
# Collapses the menu when done so only the chosen summary remains.
choose_many() {
  local n=${#LABELS[@]} at=0 top=0 i key mark line count
  local rows=$(($(tput lines 2>/dev/null || echo 24) - 8))
  [ $rows -lt 5 ] && rows=5
  [ $rows -gt $n ] && rows=$n
  cursor_hide
  note "↑↓ move · space select · a all · n none · enter done"
  while :; do
    [ $at -lt $top ] && top=$at
    [ $at -ge $((top + rows)) ] && top=$((at - rows + 1))
    for ((i = top; i < top + rows; i++)); do
      if [ "${PICKED[$i]}" = 1 ]; then mark="${green}◉${reset}"; else mark="${dim}○${reset}"; fi
      if [ $i = $at ]; then line="${bold}${LABELS[$i]}${reset}"; else line="${LABELS[$i]}"; fi
      printf '\e[2K   %s %s %s  %s%s%s\n' "$([ $i = $at ] && printf '%s›%s' "$green" "$reset" || printf ' ')" "$mark" "$line" "$dim" "${DETAILS[$i]}" "$reset"
    done
    count=0
    for ((i = 0; i < n; i++)); do [ "${PICKED[$i]}" = 1 ] && count=$((count + 1)); done
    printf '\e[2K   %s%d selected%s%s\n' "$dim" "$count" "$([ $rows -lt $n ] && printf ' · %d-%d of %d' $((top + 1)) $((top + rows)) $n)" "$reset"
    key=$(read_key)
    case $key in
      up) at=$(((at - 1 + n) % n)) ;;
      down) at=$(((at + 1) % n)) ;;
      space) if [ "${PICKED[$at]}" = 1 ]; then PICKED[$at]=0; else PICKED[$at]=1; fi ;;
      a) for ((i = 0; i < n; i++)); do PICKED[$i]=1; done ;;
      n) for ((i = 0; i < n; i++)); do PICKED[$i]=0; done ;;
      enter) break ;;
      q) cursor_show; echo; exit 130 ;;
    esac
    printf '\e[%dA' $((rows + 1))
  done
  printf '\e[%dA\e[J' $((rows + 2))
  cursor_show
}

# Picks one of LABELS, starting at $1. Collapses the menu on Enter and leaves the index in CHOSEN.
choose_one() {
  local n=${#LABELS[@]} at=${1:-0} i key
  cursor_hide
  note "↑↓ move · enter choose"
  while :; do
    for ((i = 0; i < n; i++)); do
      if [ $i = $at ]; then
        printf '\e[2K   %s›%s %s%s%s  %s%s%s\n' "$green" "$reset" "$bold" "${LABELS[$i]}" "$reset" "$dim" "${DETAILS[$i]:-}" "$reset"
      else
        printf '\e[2K     %s  %s%s%s\n' "${LABELS[$i]}" "$dim" "${DETAILS[$i]:-}" "$reset"
      fi
    done
    key=$(read_key)
    case $key in
      up) at=$(((at - 1 + n) % n)) ;;
      down) at=$(((at + 1) % n)) ;;
      enter) break ;;
      q) cursor_show; echo; exit 130 ;;
    esac
    printf '\e[%dA' "$n"
  done
  printf '\e[%dA\e[J' $((n + 1))
  cursor_show
  CHOSEN=$at
}

# Asks for text with a default. Leaves it in ANSWER.
ask() {
  local reply
  if [ -n "${2:-}" ]; then
    printf '   %s %s[%s]%s ' "$1" "$dim" "$2" "$reset"
  else
    printf '   %s ' "$1"
  fi
  IFS= read -r reply </dev/tty
  ANSWER=${reply:-${2:-}}
}

# Prints the value of KEY in .env, unquoted, or nothing.
env_value() {
  [ -f .env ] || return 0
  sed -n "s/^$1=//p" .env | tail -n 1 | sed 's/^"\(.*\)"$/\1/'
}

contains() { case ",$1," in *",$2,"*) return 0 ;; esac; return 1; }

# Runs a command with an animated spinner and elapsed timer. Prints the last lines of output on failure.
run_step() {
  local label=$1; shift
  local log start elapsed mins secs pid rc=0 frame=0
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  log=$(mktemp)
  start=$(date +%s)
  "$@" >"$log" 2>&1 &
  pid=$!
  cursor_hide
  while kill -0 "$pid" 2>/dev/null; do
    elapsed=$(($(date +%s) - start))
    mins=$((elapsed / 60))
    secs=$((elapsed % 60))
    if [ "$elapsed" -ge 3 ]; then
      printf '\r\e[2K   %s%s%s %s %s(%d:%02d)%s' "$green" "${frames[$frame]}" "$reset" "$label" "$dim" "$mins" "$secs" "$reset"
    else
      printf '\r\e[2K   %s%s%s %s' "$green" "${frames[$frame]}" "$reset" "$label"
    fi
    frame=$(((frame + 1) % 10))
    sleep 0.15
  done
  wait "$pid" || rc=$?
  printf '\r\e[2K'
  cursor_show
  if [ "$rc" -eq 0 ]; then
    rm -f "$log"
    return 0
  fi
  fail_line "$label failed"
  while IFS= read -r l; do printf '     %s%s%s\n' "$dim" "$l" "$reset"; done < <(tail -n 10 "$log")
  rm -f "$log"
  return "$rc"
}

find_tailscale() {
  local t
  t=$(command -v tailscale || true)
  [ -z "$t" ] && [ -x /Applications/Tailscale.app/Contents/MacOS/Tailscale ] && t=/Applications/Tailscale.app/Contents/MacOS/Tailscale
  printf '%s' "$t"
}

scan_teams() {
  LABELS=() DETAILS=() teams=() orgs=()
  local ou org
  while IFS='|' read -r ou org; do
    [ -n "$ou" ] || continue
    contains "$(IFS=,; echo "${teams[*]:-}")" "$ou" && continue
    teams+=("$ou") orgs+=("$org") LABELS+=("$ou") DETAILS+=("$org")
  done < <(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
    | awk '/BEGIN CERT/{c=""} {c=c $0 "\n"} /END CERT/{printf "%s", c | "openssl x509 -noout -subject -nameopt multiline"; close("openssl x509 -noout -subject -nameopt multiline")}' \
    | awk -F' = ' '/organizationalUnitName/{ou=$2} /organizationName/{org=$2} /countryName/{print ou "|" org; ou=""; org=""}')
}

if [ "${SWARM_FROM_INSTALLER:-0}" != "1" ]; then
  printf '\n   %sSwarm%s\n' "$bold" "$reset"
  note "Set up Swarm on this Mac, your machines, and your iPhone or iPad. Ctrl-C quits."
  printf '   %s%s%s\n' "$dim" "$rule" "$reset"
fi

# 1. Check Mac prerequisites up front so nothing fails halfway through.
heading "Requirements" "Checking macOS, Xcode, and build tools."
[ "$(uname -s)" = Darwin ] || die "Swarm builds on macOS. Run this on your Mac."
done_line "macOS $(sw_vers -productVersion)"

xcode=$(xcodebuild -version 2>/dev/null | awk '/^Xcode/ {print $2; exit}' || true)
if [ -z "$xcode" ]; then
  found_xcode=""
  for app in /Applications/Xcode*.app; do
    [ -d "$app" ] && found_xcode="$app" && break
  done
  if [ -n "$found_xcode" ]; then
    die "Xcode is installed at $found_xcode, but Terminal isn't pointed at it. Run: sudo xcode-select -s \"$found_xcode/Contents/Developer\" and then run ./install.sh again."
  fi
  die "Xcode 27 or later isn't installed. Install Xcode from the Mac App Store, open it once, sign in under Xcode > Settings > Accounts, then run ./install.sh again."
fi
[ "${xcode%%.*}" -ge 27 ] 2>/dev/null || die "Xcode $xcode found; Swarm requires Xcode 27 or later."
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
  die "Xcode hasn't finished its first-launch setup. Open Xcode once, accept the license, then run ./install.sh again."
fi
done_line "Xcode $xcode"

if ! command -v brew >/dev/null 2>&1; then
  note "Homebrew isn't installed. Swarm uses Homebrew to install XcodeGen and tmux."
  ask "Install Homebrew now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" </dev/tty
      for p in /opt/homebrew/bin /usr/local/bin; do
        [ -d "$p" ] && case ":$PATH:" in *":$p:"*) ;; *) PATH="$p:$PATH" ;; esac
      done
      export PATH ;;
    *) die "Install Homebrew from https://brew.sh, then run ./install.sh again." ;;
  esac
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  run_step "Installing XcodeGen" brew install xcodegen || die "Failed to install xcodegen. Run: brew install xcodegen"
fi
done_line "XcodeGen $(xcodegen --version 2>/dev/null | awk '{print $NF}')"

if ! command -v tmux >/dev/null 2>&1; then
  note "tmux isn't installed on this Mac yet. Swarm runs sessions inside tmux."
  ask "Install tmux now? (y/n)" "y"
  case $ANSWER in
    [yY]*) run_step "Installing tmux" brew install tmux && done_line "tmux" || warn "Skipped tmux (run brew install tmux later)" ;;
    *) note "Skipped tmux on this Mac." ;;
  esac
else
  done_line "tmux"
fi

# 2. Apple signing team and automatic team-unique bundle prefix.
heading "Apple signing" "Your paid Apple Developer team signs the Mac and iOS apps."
current_team=$(env_value SWARM_TEAM_ID)
team=""
team_org=""
while [ -z "$team" ]; do
  scan_teams
  if [ ${#teams[@]} -eq 0 ]; then
    note "No Apple Development certificate found in your keychain."
    note "1. Open Xcode > Settings > Accounts and sign in with your paid Apple Developer account."
    note "2. Click Manage Certificates > + > Apple Development."
    ask "Press Enter to check again, or type your 10-character Team ID" "$current_team"
    if [ -n "$ANSWER" ]; then
      team=$ANSWER
    fi
  else
    LABELS+=("Another team") DETAILS+=("type its 10-character ID")
    start=0
    for ((i = 0; i < ${#teams[@]}; i++)); do [ "${teams[$i]}" = "$current_team" ] && start=$i; done
    choose_one "$start"
    if [ "$CHOSEN" -lt ${#teams[@]} ]; then
      team=${teams[$CHOSEN]}
      team_org=${orgs[$CHOSEN]}
    else
      ask "Team ID" "$current_team"
      team=$ANSWER
    fi
  fi
done
done_line "Team $team${team_org:+ ($team_org)}"

bundle=$(env_value SWARM_BUNDLE_PREFIX)
if [ -z "$bundle" ]; then
  case $(printf '%s' "$team_org" | tr '[:upper:]' '[:lower:]') in
    *"desert ant"*) bundle=com.desertant ;;
    *)
      team_lower=$(printf '%s' "$team" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9')
      bundle="com.swarm.${team_lower:-local}" ;;
  esac
fi
done_line "Bundle prefix $bundle"

# 3. Machines, SSH user, and start folder.
heading "Machines" "Computers Swarm connects to over Tailscale. This Mac is selected by default."
current_hosts=$(env_value SWARM_HOSTS)
suffix=$(env_value SWARM_HOST_SUFFIX)
self_short=""
names=() LABELS=() DETAILS=() PICKED=() sockets=()
status=""

while :; do
  ts=$(find_tailscale)
  status=""
  [ -n "$ts" ] && status=$("$ts" status --json 2>/dev/null || true)
  if [ -n "$status" ]; then
    break
  fi
  note "Tailscale isn't running on this Mac. Open Tailscale (https://tailscale.com/download) and sign in."
  ask "Press Enter to check again, or type s to enter machine names by hand" ""
  case $ANSWER in [sS]*) break ;; esac
done

if [ -n "$status" ]; then
  suffix=$(printf '%s' "$status" | perl -MJSON::PP -0777 -ne '
    my $d = decode_json($_);
    print $d->{CurrentTailnet}{MagicDNSEnabled} ? "" : "." . ($d->{MagicDNSSuffix} // "")')
  [ "$suffix" = "." ] && suffix=""
  self_short=$(printf '%s' "$status" | perl -MJSON::PP -0777 -ne '
    my $d = decode_json($_);
    my $n = $d->{Self}{DNSName} // "";
    $n =~ s/\..*//;
    print $n;')
  while IFS='|' read -r name os online is_self; do
    names+=("$name")
    LABELS+=("$(printf '%-22s' "$name")")
    detail="$os"
    [ "$is_self" = 1 ] && detail="$detail · this Mac"
    [ "$online" = 1 ] || detail="$detail · offline"
    DETAILS+=("$detail")
    entry=""
    for h in ${current_hosts//,/ }; do [ "${h%%:*}" = "$name" ] && entry=$h; done
    sockets+=("${entry#"$name"}")
    if [ -n "$entry" ]; then
      PICKED+=(1)
    elif [ -z "$current_hosts" ] && [ "$is_self" = 1 ]; then
      PICKED+=(1)
    else
      PICKED+=(0)
    fi
  done < <(printf '%s' "$status" | CURRENT=$current_hosts perl -CO -MJSON::PP -0777 -ne '
    my $d = decode_json($_);
    my $self_dns = $d->{Self}{DNSName} // "";
    for my $p ($d->{Self}, values %{ $d->{Peer} || {} }) {
      next unless $p && $p->{DNSName};
      next if ($p->{OS} // "") =~ /^(iOS|android)$/i;
      (my $short = $p->{DNSName}) =~ s/\..*//;
      my $is_self = ($p->{DNSName} eq $self_dns) ? 1 : 0;
      my $shared = @{ $p->{Tags} || [] } ? 1 : 0;
      my $mine = grep { $_ eq $short } map { (split /:/)[0] } split /,/, $ENV{CURRENT};
      printf "%d|%d|%d|%d|%s|%s|%d|%d\n", $mine ? 0 : ($is_self ? 1 : 2), $p->{Online} ? 0 : 1, $shared, 0, $short, $p->{OS} // "", $p->{Online} ? 1 : 0, $is_self;
    }' | sort -t'|' -k1,1n -k2,2n -k3,3n -k5,5 | cut -d'|' -f5-)
fi

if [ ${#names[@]} -eq 0 ]; then
  note "Type the short Tailscale names of your machines, separated by commas."
  ask "Machines" "${current_hosts:-$(scutil --get LocalHostName 2>/dev/null | tr '[:upper:]' '[:lower:]' || echo my-mac)}"
  chosen=$ANSWER
  ask "DNS suffix (press Enter if MagicDNS is on)" "${suffix#.}"
  suffix=${ANSWER:+.${ANSWER#.}}
else
  choose_many
  picked=()
  for h in ${current_hosts//,/ }; do
    for ((i = 0; i < ${#names[@]}; i++)); do
      [ "${PICKED[$i]}" = 1 ] && [ "${names[$i]}" = "${h%%:*}" ] && picked+=("${names[$i]}${sockets[$i]}")
    done
  done
  for ((i = 0; i < ${#names[@]}; i++)); do
    [ "${PICKED[$i]}" = 1 ] && ! contains "$current_hosts" "${names[$i]}${sockets[$i]}" && picked+=("${names[$i]}${sockets[$i]}")
  done
  [ ${#picked[@]} -gt 0 ] || die "Pick at least one machine."
  if [ ${#picked[@]} -gt 1 ]; then
    note "Which machine should open by default?"
    LABELS=("${picked[@]}") DETAILS=()
    start=0
    for ((i = 0; i < ${#picked[@]}; i++)); do [ "${picked[$i]%%:*}" = "${current_hosts%%[,:]*}" ] && start=$i; done
    choose_one "$start"
    first=${picked[$CHOSEN]}
    rest=()
    for ((i = 0; i < ${#picked[@]}; i++)); do [ $i = "$CHOSEN" ] || rest+=("${picked[$i]}"); done
    picked=("$first" ${rest[@]+"${rest[@]}"})
  fi
  chosen=$(IFS=,; echo "${picked[*]}")
fi
[ -n "$chosen" ] || die "Pick at least one machine."
if [ -n "$suffix" ]; then
  done_line "$chosen (dialed as name$suffix)"
else
  done_line "$chosen (MagicDNS)"
fi

ask "SSH username" "$(env_value SWARM_USER | grep . || id -un)"
user=$ANSWER
ask "Default folder for new sessions" "$(env_value SWARM_START_FOLDER | grep . || echo '~/Developer')"
start_folder=$ANSWER
if ! ls "$HOME"/.ssh/*.pub >/dev/null 2>&1; then
  note "This Mac has no SSH key yet. Setup uses it once to add Swarm's own key to your machines."
  ask "Create an SSH key now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      note "Press Enter twice if you don't want a passphrase."
      ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519" && done_line "Created ~/.ssh/id_ed25519" ;;
  esac
fi

# 4. iPhone or iPad for device installs.
heading "iPhone or iPad" "Plug in with a cable, unlock, and tap Trust. Turn on Developer Mode in Settings > Privacy & Security."
current_device=$(env_value SWARM_DEVICE)
device=""
while :; do
  LABELS=() DETAILS=() devices=()
  tmp=$(mktemp)
  if xcrun devicectl list devices --json-output "$tmp" >/dev/null 2>&1; then
    while IFS='|' read -r name model state; do
      devices+=("$name") LABELS+=("$name") DETAILS+=("$model${state:+ · $state}")
    done < <(perl -CO -MJSON::PP -0777 -ne '
      for my $d (@{ decode_json($_)->{result}{devices} || [] }) {
        next if ($d->{hardwareProperties}{reality} // "") ne "physical";
        next if ($d->{hardwareProperties}{platform} // "") ne "iOS";
        my $state = $d->{connectionProperties}{tunnelState} // "";
        my $avail = ($state eq "connected" || $state eq "available") ? "connected" : "";
        printf "%s|%s|%s\n", $d->{deviceProperties}{name} // "", $d->{hardwareProperties}{marketingName} // "", $avail;
      }' "$tmp")
  fi
  rm -f "$tmp"
  LABELS+=("Check again") DETAILS+=("after plugging in and unlocking")
  LABELS+=("None") DETAILS+=("Mac only for now")
  start=0
  for ((i = 0; i < ${#devices[@]}; i++)); do [ "${devices[$i]}" = "$current_device" ] && start=$i; done
  if [ ${#devices[@]} -eq 0 ]; then start=1; fi
  choose_one "$start"
  if [ "$CHOSEN" -lt ${#devices[@]} ]; then
    device=${devices[$CHOSEN]}
    break
  elif [ "$CHOSEN" -eq ${#devices[@]} ]; then
    continue
  else
    device=""
    break
  fi
done
done_line "${device:-Mac only}"

# Writes .env, keeping values this script doesn't ask about, then generates Swarm.xcodeproj.
simulator=$(env_value SWARM_SIMULATOR | grep . || echo "iPhone 18 Pro")
ipad_simulator=$(env_value SWARM_IPAD_SIMULATOR | grep . || echo "iPad Pro 13-inch (M5)")
font=$(env_value SWARM_FONT)
cat > .env <<EOF
# Your own Swarm setup, made by scripts/configure.sh. Edit it or run ./install.sh again.
# .env stays out of git. Run scripts/setup.sh after editing by hand.

# Your Apple developer team id, for signing.
SWARM_TEAM_ID=$team

# Starts the bundle ids, the iCloud container and the keychain group.
SWARM_BUNDLE_PREFIX=$bundle

# Machines listed on first run, comma-separated, the first is the default. Extra tmux sockets after a colon (server:work).
SWARM_HOSTS=$chosen

# Appended to each host name to dial it, such as your Tailscale MagicDNS suffix.
SWARM_HOST_SUFFIX=$suffix

# The SSH user on those machines.
SWARM_USER=$user

# Where new sessions start, on the host.
SWARM_START_FOLDER="$start_folder"

# Your iPhone or iPad, by name or UDID, for scripts/install.sh device.
SWARM_DEVICE="$device"

# Your own monospaced font, a folder or font files. Copied in at build time, never committed.
SWARM_FONT="$font"

# The simulators scripts/build.sh sim and scripts/build.sh ipad build for.
SWARM_SIMULATOR="$simulator"
SWARM_IPAD_SIMULATOR="$ipad_simulator"
EOF

# 5. Project generation, SSH reachability, and machine hooks.
heading "Connect machines" "Generating the Xcode project, checking SSH, and adding hooks."
run_step "Generating Swarm.xcodeproj" scripts/setup.sh --install || die "Project setup failed. Run scripts/setup.sh for details."
done_line "Swarm.xcodeproj ready"

reachable=()
try_ssh() { ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=accept-new "$1" true </dev/null 2>&1 >/dev/null; }
for h in ${chosen//,/ }; do
  name=${h%%:*}
  err=$(try_ssh "$user@$name$suffix") && { done_line "$name reachable"; reachable+=("$name$suffix"); continue; }

  if [ -n "$self_short" ] && [ "$name" = "$self_short" ] && [[ $err == *"refused"* ]]; then
    note "Remote Login (SSH) is off on this Mac."
    note "Turn on Remote Login in System Settings > General > Sharing."
    ask "Open Sharing settings now? (y/n)" "y"
    if [[ $ANSWER == [yY]* ]]; then
      open "x-apple.systempreferences:com.apple.Sharing-Settings.extension" 2>/dev/null || open /System/Applications/System\ Settings.app 2>/dev/null || true
      ask "Press Enter once Remote Login is turned on" ""
      err=$(try_ssh "$user@$name$suffix") && { done_line "$name reachable"; reachable+=("$name$suffix"); continue; }
    fi
  fi

  if [[ $err == *"Permission denied"* ]]; then
    note "$name doesn't accept your SSH key yet. Enter your password on $name once to add it."
    ask "Add your SSH key to $name now? (y/n)" "y"
    if [[ $ANSWER == [yY]* ]] && ssh-copy-id -o ConnectTimeout=5 "$user@$name$suffix" </dev/tty >/dev/null 2>&1 \
       && err=$(try_ssh "$user@$name$suffix"); then
      done_line "$name reachable"; reachable+=("$name$suffix"); continue
    fi
  fi

  case $err in
    *"Permission denied"*) why="SSH key not accepted: run ssh-copy-id $user@$name$suffix" ;;
    *"Host key verification failed"*|*"REMOTE HOST IDENTIFICATION"*) why="host key changed: check ~/.ssh/known_hosts" ;;
    *"Could not resolve"*) why="name doesn't resolve: check that Tailscale is running" ;;
    *"timed out"*|*"No route"*|*"refused"*) why="no SSH answer: machine is offline or Remote Login is off" ;;
    *) why=$(printf '%s' "$err" | tail -n 1) ;;
  esac
  fail_line "$name  ${dim}${why}${reset}"
done

if [ ${#reachable[@]} -gt 0 ]; then
  for target in "${reachable[@]}"; do
    short=${target%%.*}
    if run_step "Configuring $short" scripts/install-host.sh "$user@$target"; then
      done_line "$short hooks installed"
    else
      warn "Skipped hooks on $short (run scripts/install-host.sh $user@$target to see why)"
    fi
  done
fi

# 6. Build and install Mac app (and iPhone/iPad if chosen).
heading "Build and install" "The first build downloads Swift packages and takes 2-4 minutes."
if [ ${#reachable[@]} -gt 0 ]; then
  ask "Build and install Swarm on this Mac now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      host_list=$(for t in "${reachable[@]}"; do printf '%s ' "${t%%.*}"; done)
      HOSTS="$host_list" scripts/keys.sh pin >/dev/null
      if run_step "Building and installing Mac app" scripts/install.sh mac; then
        done_line "Installed and opened ~/Applications/Swarm.app"
        pub="$HOME/Library/Containers/$bundle.swarm.mac/Data/Library/Application Support/Swarm/device.pub"
        if [ ! -f "$pub" ]; then
          run_step "Waiting for Swarm to create its device key" bash -c 'for _ in $(seq 1 30); do [ -f "$1" ] && exit 0; sleep 1; done; exit 1' _ "$pub" || true
        fi
        if HOSTS="$host_list" run_step "Adding Mac key to machines" scripts/keys.sh add; then
          done_line "Mac key added to machines"
        else
          note "Open Swarm once, then run: scripts/keys.sh add"
        fi
      fi ;;
  esac
else
  warn "No reachable machines yet; fix SSH above and run ./install.sh again to build."
fi

if [ -n "$device" ]; then
  ask "Build and install Swarm on $device now? (y/n)" "y"
  case $ANSWER in
    [yY]*)
      if run_step "Building and installing on $device" scripts/install.sh device; then
        done_line "Installed on $device"
      else
        note "Check that $device is unlocked, trusted, and has Developer Mode on (Settings > Privacy & Security > Developer Mode)."
        note "If Xcode hasn't seen $device before, open Xcode > Window > Devices and Simulators once, then run: scripts/install.sh device"
      fi ;;
  esac
fi

printf '\n   %s%s%s\n' "$dim" "$rule" "$reset"
printf '   %s%s✓ Swarm is ready%s\n\n' "$green" "$bold" "$reset"
if [ -n "$device" ]; then
  note "Next steps:"
  note "1. Open Swarm on $device."
  note "2. Click Allow when Swarm on this Mac asks (within a minute)."
  note "3. Tap Check Again on $device."
  printf '\n'
else
  note "To add an iPhone or iPad later, plug it in and run ./install.sh again."
fi
note "Optional: set up push notifications in README.md#push-notifications."
note "Manage keys anytime: scripts/keys.sh list  |  scripts/keys.sh revoke NAME"
printf '\n'
