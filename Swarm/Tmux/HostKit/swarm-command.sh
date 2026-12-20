#!/bin/sh
# swarm: tmux sessions as the Swarm app shows them. Installed by Swarm; it replaces this file.
# macOS hosts get the Swift build of this command (host/SwarmTools); this script is for hosts that
# can't run it, such as Linux, and does the same. Keep the two in step.
PATH=/opt/homebrew/bin:/usr/local/bin:$PATH
log="$HOME/.local/state/swarm/state.log"
S='~|~'
# Always -u: run from the app over SSH there's no UTF-8 locale, and tmux then prints a tab or
# any non-ASCII character as _, which breaks list's columns.
tmux() { command tmux -u "$@"; }

usage() {
  cat <<'EOF'
swarm new <name> [-d dir] [-g group] [command...]
                         start a session next to this one, in its group unless -g
swarm close <name>       end a session started with swarm new
swarm group <name> [group]   put a session in a group, or out of it without one
swarm list [--all]       sessions with their command, folder and group; --all on every host
swarm read <name> [lines]    the session's screen, the last 60 lines by default
swarm send <name> <text>     type text into the session and press Enter
swarm open <path>        show a file or folder in this session's Files panel
swarm notify <text>      push text to the user's phone, from this session
swarm hosts              the machines Swarm reaches, and whether each answers
swarm usage [--all] [--json] Claude's and Codex's plan usage, and when each window resets

A name can carry its host, host/name, or take --host <host>, to act on another machine
through the Swarm app: new, close, group, read, send, list and usage.
EOF
}

# The tmux server this shell runs in, as Swarm names it: empty for the default one.
socket() {
  [ -n "$TMUX" ] || return 0
  s=$(basename "${TMUX%%,*}")
  [ "$s" = default ] || printf '%s' "$s"
}

note() {
  umask 077
  mkdir -p "${log%/*}" && chmod 700 "${log%/*}"
  printf '%s\n' "$1" >> "$log"
}

# Tells the app to do something for a session, the moment the app's watch on this file reads it.
# The file starts over past 500 lines; the app follows it by name, so it finds the new one.
tell_app() {
  umask 077
  c="$HOME/.cache/swarm/commands"
  mkdir -p "$HOME/.cache/swarm" && chmod 700 "$HOME/.cache/swarm"
  [ -f "$c" ] && [ "$(wc -l < "$c" | tr -d ' ')" -gt 500 ] && mv -f "$c" "$c.old"
  printf '%s\n' "$(date +%s)$S$1$S$2$S$3" >> "$c"
}

exists() { tmux has-session -t "=$1" 2>/dev/null; }

group_of() {
  [ -f "$log" ] || return 0
  awk -F '~\\|~' -v k="$(socket)/$1" '$1 == "group" && $2 == k { g = $3 } END { print g }' "$log"
}

my_session() {
  [ -n "$TMUX_PANE" ] && tmux display-message -p -t "$TMUX_PANE" '#{session_name}' 2>/dev/null
}

# Asks the Swarm app to run a command on another host, or on every host, and prints its answer:
# the app holds the keys to every host, and this one can't reach them itself. The request is a
# line in the commands file with an id; the app writes the reply to replies/<id>. JSON goes
# through perl, which swarm-push needs on every host too. Usage: through_app <host or ""> <verb> [args...]
through_app() {
  target=$1; shift
  id=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || uuidgen 2>/dev/null || od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
  id=$(printf '%s' "$id" | tr 'A-Z' 'a-z')
  me=$(my_session); [ -n "$me" ] && me="$(socket)/$me"
  req=$(SWARM_ID=$id SWARM_HOST=$target perl -MJSON::PP -MMIME::Base64 -e '
    my %r = (id => $ENV{SWARM_ID}, verb => shift, args => [map { utf8::decode($_); $_ } @ARGV]);
    $r{host} = $ENV{SWARM_HOST} if length $ENV{SWARM_HOST};
    print encode_base64(JSON::PP->new->utf8->canonical->encode(\%r), "")' "$@") || exit 1
  r="$HOME/.cache/swarm/replies"
  umask 077; mkdir -p "$r"; chmod 700 "$r"
  tell_app "$me" request "$req"
  i=0
  while [ $i -lt 150 ]; do
    if [ -s "$r/$id" ]; then
      perl -MJSON::PP -e '
        open my $f, "<", shift or exit 1; local $/; my $x = eval { decode_json(<$f>) } or exit 1;
        binmode STDOUT, ":encoding(UTF-8)"; binmode STDERR, ":encoding(UTF-8)";
        print $x->{out}, ($x->{out} =~ /\n\z/ ? "" : "\n") if length $x->{out};
        print STDERR $x->{err}, "\n" if length $x->{err};
        exit $x->{code}' "$r/$id"
      code=$?
      rm -f "$r/$id"; rmdir "$r/$id.claim" 2>/dev/null
      exit $code
    fi
    sleep 0.1; i=$((i + 1))
  done
  if [ -d "$r/$id.claim" ]; then
    echo "swarm: Swarm took the request, but ${target:-a host} didn't answer in time" >&2
  else
    echo "swarm: Swarm isn't open on any device" >&2
  fi
  rmdir "$r/$id.claim" 2>/dev/null
  exit 1
}

# This host's plan usage as JSON, the form the Swift tool prints (UsageReport in host/SwarmTools):
# Claude's from the limits.json its status line hook writes, Codex's from its newest rollout.
usage_json() {
  perl -MJSON::PP -MPOSIX=floor -e '
    my %labels = (five_hour => "5-hour", seven_day => "Weekly", seven_day_opus => "Weekly · Opus", seven_day_sonnet => "Weekly · Sonnet");
    my %order = (five_hour => 0, seven_day => 1, seven_day_opus => 2, seven_day_sonnet => 3);
    sub label { my $k = shift; $labels{$k} // join " ", map { ucfirst } split /_/, $k }
    sub sorted { sort { ($order{$a->{key}} // 99) <=> ($order{$b->{key}} // 99) || $a->{key} cmp $b->{key} } @_ }
    my @agents; my $home = $ENV{HOME};
    my $f = "$home/.cache/swarm/usage/limits.json";
    if (open my $h, "<", $f) {
      local $/; my $d = eval { decode_json(<$h>) } || {};
      my $r = $d->{rate_limits} || {};
      my @w = map { { key => $_, label => label($_), percent => floor($r->{$_}{used_percentage} + 0.5),
                      ($r->{$_}{resets_at} ? (resetsAt => $r->{$_}{resets_at} + 0) : ()) } }
              grep { ref $r->{$_} eq "HASH" && defined $r->{$_}{used_percentage} } keys %$r;
      push @agents, { agent => "Claude", reportedAt => (stat $f)[9], windows => [sorted @w] } if @w;
    }
    my ($newest, $t) = ("", 0);
    for (glob "$home/.codex/sessions/*/*/*/rollout-*.jsonl") { my $m = (stat)[9]; ($newest, $t) = ($_, $m) if $m > $t && $m > time - 8 * 86400 }
    if ($newest && open my $h, "<", $newest) {
      seek $h, -400000, 2 or seek $h, 0, 0;
      my $line; while (<$h>) { $line = $_ if /"type":"token_count"/ && /rate_limits/ }
      my $p = $line ? eval { decode_json($line)->{payload}{rate_limits} } : undef;
      my @w;
      for my $n ("primary", "secondary") {
        my $r = $p && $p->{$n}; next unless ref $r eq "HASH" && defined $r->{used_percent};
        my $min = $r->{window_minutes} // 0;
        my $k = $min == 300 ? "five_hour" : $min == 10080 ? "seven_day" : int($min / 60) . "_hours";
        push @w, { key => $k, label => label($k), percent => floor($r->{used_percent} + 0.5), ($r->{resets_at} ? (resetsAt => $r->{resets_at} + 0) : ()) };
      }
      push @agents, { agent => "Codex", reportedAt => $t, windows => [sorted @w] } if @w;
    }
    print JSON::PP->new->canonical->encode({ agents => \@agents }), "\n"'
}

# Prints usage JSON, one host's or every host's ({"hosts": [...]}), as the Swift tool does: in
# columns, orange from 80% and red from 95% at a terminal.
usage_print() {
  perl -Mutf8 -MJSON::PP -MPOSIX=strftime -e '
    binmode STDOUT, ":encoding(UTF-8)";
    my $color = -t STDOUT && !exists $ENV{NO_COLOR};
    local $/; my $d = eval { JSON::PP->new->utf8->decode(<STDIN>) } or do { print STDERR "swarm: that wasn'"'"'t usage\n"; exit 1 };
    my @hosts = $d->{hosts} ? @{$d->{hosts}} : ({ report => $d });
    my (@rows, @notes);
    for my $h (@hosts) {
      push @notes, "$h->{host}: didn'"'"'t answer" and next unless $h->{report};
      push @notes, "$h->{host}: no usage reported" unless @{$h->{report}{agents}};
      for my $a (@{$h->{report}{agents}}) { push @rows, [$h->{host}, $a, $_] for @{$a->{windows}} }
    }
    sub width { my $m = 0; for (@_) { $m = length if defined && length > $m } $m }
    my ($hw, $aw, $lw) = (width(map { $_->[0] } @rows), width(map { $_->[1]{agent} } @rows), width(map { $_->[2]{label} } @rows));
    my $now = time;
    sub when { my $t = shift; my @a = localtime $t; my @n = localtime;
      return strftime("%H:%M", @a) if $a[5] == $n[5] && $a[7] == $n[7];
      return strftime(abs($t - time) < 6 * 86400 ? "%a %H:%M" : "%b %-d %H:%M", @a) }
    sub ago { my $m = int(shift() / 60); $m < 60 ? "$m min ago" : $m < 2880 ? int($m / 60) . " h ago" : int($m / 1440) . " days ago" }
    for (@rows) {
      my ($host, $a, $w) = @$_;
      my $pct = sprintf "%4s", "$w->{percent}%"; my $tail = $w->{resetsAt} ? "resets " . when($w->{resetsAt}) : "";
      if ($w->{resetsAt} && $w->{resetsAt} < $now) { $pct = sprintf "%4s", "  –"; $tail = "reset " . when($w->{resetsAt}) . ", nothing reported since" }
      elsif ($color && $w->{percent} >= 95) { $pct = "\e[1;38;5;196m$pct\e[0m" }
      elsif ($color && $w->{percent} >= 80) { $pct = "\e[1;38;5;214m$pct\e[0m" }
      $tail .= ($tail ? ", " : "") . "as of " . ago($now - $a->{reportedAt}) if $a->{reportedAt} && $now - $a->{reportedAt} > 900;
      print +(defined $host ? sprintf("%-${hw}s  ", $host) : ""), sprintf("%-${aw}s  %-${lw}s  ", $a->{agent}, $w->{label}), $pct, ($tail ? "  $tail" : ""), "\n";
    }
    print "$_\n" for @notes;
    print "no usage reported on this machine yet: Claude Code reports it once a session replies\n" if !@rows && !@notes'
}

cmd=$1; [ $# -gt 0 ] && shift

# Another host: --host <host> right after the command, or host/name.
host=""
if [ "$1" = --host ]; then
  [ -n "$2" ] || { usage; exit 2; }
  host=$2; shift 2
fi
case $cmd in
  new|close|group|read|send)
    if [ -z "$host" ]; then
      case $1 in
        ?*/*) host=${1%%/*}; n=${1#*/}; n=${n#/}; shift; set -- "$n" "$@" ;;
      esac
    fi
    ;;
esac
[ -n "$host" ] && [ "$host" = "$(cat "$HOME/.local/state/swarm/host" 2>/dev/null)" ] && host=""

case $cmd in
  new)
    name=$1; [ -n "$name" ] || { usage; exit 2; }; shift
    dir=""; group=""
    while [ $# -gt 0 ]; do
      case $1 in
        -d) dir=$2; shift 2 ;;
        -g) group=$2; shift 2 ;;
        --) shift; break ;;
        *) break ;;
      esac
    done
    if [ -n "$host" ]; then
      # In this session's group, as a session started here would be.
      [ -z "$group" ] && me=$(my_session) && [ -n "$me" ] && group=$(group_of "$me")
      set -- "$name" ${dir:+-d "$dir"} ${group:+-g "$group"} ${1+--} "$@"
      through_app "$host" new "$@"
    fi
    [ -n "$dir" ] || dir=$PWD
    exists "$name" && { echo "swarm: a session named $name already exists" >&2; exit 1; }
    from=$(my_session)
    tmux new-session -d -s "$name" -c "$dir" "$@" || exit 1
    now=$(date +%s); k="$(socket)/$name"
    [ -n "$from" ] && note "from$S$k$S$(socket)/$from$S$now"
    [ -n "$group" ] && note "group$S$k$S$group$S$now"
    note "made$S$k${S}1${S}$now"
    echo "$name"
    ;;
  close)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    [ -n "$host" ] && through_app "$host" close "$name"
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    k="$(socket)/$name"
    made=$(awk -F '~\\|~' -v k="$k" '$1 == "made" && $2 == k { m = $3 } END { print m }' "$log" 2>/dev/null)
    [ "$made" = 1 ] || { echo "swarm: $name wasn't started with swarm new; ask before closing it" >&2; exit 1; }
    tmux kill-session -t "=$name" && note "made$S$k${S}0${S}$(date +%s)"
    ;;
  group)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    [ -n "$host" ] && through_app "$host" group "$name" ${2:+"$2"}
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    note "group$S$(socket)/$name$S$2$S$(date +%s)"
    ;;
  list)
    case $1 in --all|-a) through_app "" list ;; esac
    [ -n "$host" ] && through_app "$host" list
    tmux list-sessions -F '#{session_name}	#{pane_current_command}	#{pane_current_path}' 2>/dev/null |
      while IFS='	' read -r name command path; do
        printf '%s\t%s\t%s\t%s\n' "$name" "$command" "$path" "$(group_of "$name")"
      done
    ;;
  read)
    name=$1; [ -n "$name" ] || { usage; exit 2; }
    [ -n "$host" ] && through_app "$host" read "$name" "${2:-60}"
    tmux capture-pane -p -J -t "=$name:" 2>/dev/null | LC_ALL=C sed 's/[[:space:]]*$//' | awk '$0 != "" || !b { print } { b = $0 == "" }' | tail -n "${2:-60}"
    ;;
  send)
    name=$1; [ -n "$name" ] && [ $# -ge 2 ] || { usage; exit 2; }; shift
    [ -n "$host" ] && through_app "$host" send "$name" "$*"
    exists "$name" || { echo "swarm: no session named $name" >&2; exit 1; }
    tmux send-keys -t "=$name:" -l "$*" && sleep 0.3 && tmux send-keys -t "=$name:" Enter
    ;;
  hosts)
    through_app "" hosts
    ;;
  usage)
    json=0; all=0
    for a in "$@"; do case $a in --json) json=1 ;; --all|-a) all=1 ;; esac; done
    if [ $all = 1 ] || [ -n "$host" ]; then
      [ $all = 1 ] && host=""
      out=$(through_app "$host" usage --json) || exit $?
    else
      out=$(usage_json) || exit 1
    fi
    if [ $json = 1 ]; then printf '%s\n' "$out"; else printf '%s\n' "$out" | usage_print; fi
    ;;
  open)
    path=$1; [ -n "$path" ] || { usage; exit 2; }
    [ -n "$TMUX_PANE" ] || { echo "swarm: open shows a file in this tmux session's Files panel; run it inside one" >&2; exit 1; }
    case $path in /*) ;; *) path="$PWD/$path" ;; esac
    # Written plainly, as the Swift tool does: $TMPDIR ends in a slash, so $TMPDIR/x gives a //.
    path=$(printf '%s\n' "$path" | awk -F/ '{ n = 0; for (i = 1; i <= NF; i++) { if ($i == "" || $i == ".") continue; if ($i == "..") { if (n) n--; continue } p[++n] = $i } s = ""; for (i = 1; i <= n; i++) s = s "/" p[i]; print (s == "" ? "/" : s) }')
    [ -e "$path" ] || { echo "swarm: no file or folder at $path" >&2; exit 1; }
    [ -r "$path" ] || { echo "swarm: can't read $path" >&2; exit 1; }
    name=$(tmux display-message -p -t "$TMUX_PANE" '#{session_name}') || exit 1
    tell_app "$(socket)/$name" open "$path"
    ;;
  notify)
    [ $# -gt 0 ] || { usage; exit 2; }
    [ -x "$HOME/.cache/swarm/bin/swarm-push" ] || { echo "swarm: push isn't set up on this machine" >&2; exit 1; }
    exec "$HOME/.cache/swarm/bin/swarm-push" --message "$*"
    ;;
  --version) echo "swarm 2.0 (sh)" ;;
  *) usage; [ -z "$cmd" ] || [ "$cmd" = help ] || exit 2 ;;
esac
