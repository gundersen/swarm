#!/usr/bin/perl
# Pushes to the phones running Swarm when Claude Code needs you or finishes, or a plan window
# reaches the share a phone set, run as Claude Code's Notification, Stop and UserPromptSubmit hook. The app writes each phone's token to
# ~/.local/state/swarm/push. Sending takes the APNs key in ~/.config/swarm/apns: on this
# machine, or on the one its config names as RELAY. With neither, nothing is sent.
#
#   swarm-push            the hook: reads Claude Code's event on stdin
#   swarm-push --test     sends a test push to every phone, and says how it went
#   swarm-push --message <text>   sends text from this session, for `swarm notify`
#   swarm-push --deliver  for a relay: sends the pushes another machine hands it on stdin
#   swarm-push --usage    sends the plan usage pushes that are due, started by the hook
#
# The Swarm app installs this as ~/.cache/swarm/bin/swarm-push on hosts that can't run the Swift
# build (host/SwarmTools), such as Linux. Keep the two in step. Edits here are overwritten.
use strict;
use warnings;
use JSON::PP;
use MIME::Base64 qw(encode_base64 decode_base64);
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use IPC::Open2;
use POSIX qw(setsid strftime);
use Time::HiRes ();

my $home = $ENV{HOME};
my $tokens = "$home/.local/state/swarm/push";
my $apns = "$home/.config/swarm/apns";
my $log = "$home/.cache/swarm/push.log";
my $jwt_cache = "$home/.cache/swarm/apns.jwt";
my $state = "$home/.cache/swarm/push-state";
# A finished session waits this long before its push, which is dropped if the session moves on.
my $settle = $ENV{SWARM_PUSH_SETTLE} // 30;
# One push a minute makes a sound; the rest in that minute arrive silently.
my $sound_gap = 60;
# A phone with a Live Activity showing is woken to update it at most this often, whichever
# machine asks: the machine with the key keeps the count. iOS rations background wakes.
my $wake_gap = $ENV{SWARM_WAKE_GAP} // 300;
my %config = read_pairs("$apns/config");
my $json = JSON::PP->new->utf8->canonical;

my $mode = shift @ARGV // '';
if ($mode eq '--deliver') { relayed(); exit 0 }
if ($mode eq '--test') { exit test() }
if ($mode eq '--message') { exit message(join ' ', @ARGV) }
if ($mode eq '--usage') { usage_pushes(); exit 0 }
hook();
exit 0;

# The hook: a push for the event, sent in the background so Claude Code never waits on it.
# Every event marks the session as having moved on, which cancels a finished push still waiting.
sub hook {
    my $event = eval { decode_json(do { local $/; <STDIN> } // '') } or return;
    my @phones = phones() or return;
    # Any event can be the first after a plan window reached a phone's share.
    if (due_usage(@phones)) {
        if (defined(my $pid = fork)) {
            unless ($pid) {
                setsid();
                open STDIN, '<', '/dev/null';
                open STDOUT, '>>', $log;
                open STDERR, '>&', \*STDOUT;
                usage_pushes();
                exit 0;
            }
        }
    }
    my $tmux = tmux_session() or return;    # Swarm shows tmux sessions; others have no row to open
    my $name = $event->{hook_event_name} // '';
    my $mark = mark($tmux);
    return if $name eq 'UserPromptSubmit';    # only the mark: someone sent the session a prompt
    my ($kind, $title, $body);
    if ($name eq 'Notification') {
        $kind = 'needs';
        # Claude Code's reminder after a minute idle repeats the Stop push before it.
        return if ($event->{notification_type} // '') eq 'idle_prompt';
        return if ($event->{message} // '') =~ /waiting for your input/i;
        # Like a message from the session: its name, then what it asks.
        ($title, $body) = ($tmux->{name}, $event->{message} || 'Claude is waiting for your answer.');
    } elsif ($name eq 'Stop') {
        return if $event->{stop_hook_active};
        $kind = 'done';
        # Its name, then the start of Claude's reply.
        ($title, $body) = ($tmux->{name}, last_reply($event->{transcript_path}) || 'Claude replied.');
    } else {
        return;
    }
    # Each phone's own settings, and its rule for this session, say whether it wants this. A phone
    # that doesn't, but shows a Live Activity, gets a silent push that wakes Swarm to update it.
    my @all = grep { !looking($_, $tmux) } @phones;
    @phones = grep { wants($_, $kind, $tmux) } @all;
    my %alerted = map { $_->{token} => 1 } @phones;
    my @wake = grep { !$alerted{$_->{token}} && live($_) } @all;
    return unless @phones || @wake;
    # The message it's about: Claude's reply, or for a question its latest step, which asks it.
    my $message = last_entry($event->{transcript_path}, $kind eq 'done');

    defined(my $pid = fork) or return;
    return if $pid;
    setsid();
    open STDIN, '<', '/dev/null';
    open STDOUT, '>>', $log;
    open STDERR, '>&', \*STDOUT;
    if ($kind eq 'done') {
        sleep $settle;
        exit 0 unless current($tmux, $mark);
    }
    # Read again at send time: the user may have opened the session while it waited.
    my %asked = map { $_->{token} => 1 } @phones;
    my %waking = map { $_->{token} => 1 } @wake;
    my @now = grep { !looking($_, $tmux) } phones();
    @phones = grep { $asked{$_->{token}} } @now;
    @wake = grep { $waking{$_->{token}} && live($_) } @now;
    my $sound = @phones ? sound_turn() : 0;
    send_all([(map { push_for($_, $tmux, $kind, $title, $body, $sound, $message) } @phones),
              (map { wake_push($_) } @wake)]);
    exit 0;
}

# Whether the phone shows a Live Activity, which a push can wake Swarm to bring up to date.
sub live { ($_[0]->{LIVE} // '') eq '1' }

# A silent push that wakes Swarm in the background, which reads the sessions itself and updates
# its Live Activity: nothing about the session goes in it. `deliver` spaces them out.
sub wake_push {
    my $phone = shift;
    return { token => $phone->{token}, env => $phone->{ENV}, topic => $phone->{TOPIC}, collapse => '',
             type => 'background', payload => $json->encode({ aps => { 'content-available' => 1 } }) };
}

# Wakes a phone at most once per $wake_gap, counted on the machine with the key, which sends
# every machine's pushes. One asked for sooner goes when the gap is up, from a copy of this
# program detached from the caller (a relay's ssh would wait for it otherwise); asks while it
# waits fold into it, since any wake has Swarm read every session. Answers as `deliver` does.
sub wake_gate {
    my $p = shift;
    make_path($state, { mode => 0700 });
    my $stamp = "$state/wake-" . substr($p->{token}, 0, 16);
    my $wait = (stat $stamp)[9] // 0;
    $wait = $wait + $wake_gap - time;
    if ($wait <= 0) {
        # Only a wake that went counts, so one that failed doesn't hold the next back.
        my $status = send_now($p);
        write_file($stamp, '') if $status eq 'ok';
        return $status;
    }
    my $pending = "$stamp.pending";
    return 'ok' if -e $pending && time - (stat $pending)[9] < $wake_gap + 60;
    write_file($pending, '');
    defined(my $pid = fork) or do { unlink $pending; return 'fail:fork' };
    return 'ok' if $pid;
    setsid();
    open STDIN, '<', '/dev/null';
    open STDOUT, '>>', $log;
    open STDERR, '>&', \*STDOUT;
    sleep $wait;
    unlink $pending;
    my $status = send_now($p);
    write_file($stamp, '') if $status eq 'ok';
    unlink "$tokens/$p->{token}" if $status eq 'gone' && $p->{token} =~ /^[0-9a-f]{64,200}$/;
    note(substr($p->{token}, 0, 8) . "… wake $status") unless $status eq 'ok';
    exit 0;
}

# The session's latest event, in a file of its own: a finished push still waiting checks it
# is still the latest before it goes.
sub mark {
    my $tmux = shift;
    mkdir $state, 0700;
    my $mark = sprintf '%.6f %d', Time::HiRes::time(), $$;
    write_file(mark_path($tmux), $mark);
    return $mark;
}

sub current {
    my ($tmux, $mark) = @_;
    open(my $in, '<', mark_path($tmux)) or return 0;
    my $now = <$in> // '';
    close $in;
    return $now eq $mark;
}

# Named by the session's key in hex, since a session name can hold anything.
sub mark_path { "$state/" . unpack('H*', $_[0]->{key}) }

# Whether this push may make a sound: the first in a minute does.
sub sound_turn {
    mkdir $state, 0700;
    my $path = "$state/sound";
    my $last = (stat $path)[9] // 0;
    return 0 if time - $last < $sound_gap;
    write_file($path, '');
    return 1;
}

sub wants {
    my ($phone, $kind, $tmux) = @_;
    my $rule = $phone->{rules}{$tmux->{key}} // '';
    return 0 if $rule eq 'off';
    return 0 if $tmux->{typing} && ($phone->{QUIET} // '1') eq '1';    # someone is at that session
    return 1 if $rule eq 'everything';
    return $kind eq 'needs' if $rule eq 'needsYou';
    return ($phone->{NEEDS} // '1') eq '1' if $kind eq 'needs';
    return finished_style($phone) ne 'off';
}

# Whether the phone shows this session right now: the app writes FOCUS=<time> <socket/name> while
# the session is on screen, every 10 seconds, so one older than 20 seconds went stale.
sub looking {
    my ($phone, $tmux) = @_;
    my ($at, $key) = ($phone->{FOCUS} // '') =~ /^(\d+(?:\.\d+)?) (.+)$/ or return 0;
    return $key eq $tmux->{key} && time - $at < 20 && $at <= time + 5;
}

# How a phone takes finished sessions: off, quiet (into Notification Center, no banner or
# sound) or banner.
sub finished_style {
    my $done = shift->{DONE} // '';
    return $done =~ /^(quiet|banner)$/ ? $done : 'off';
}

# Plan usage: a phone's USAGE=<percent> asks for a push when a window reaches it, once until the
# window resets. The windows told about are `token agent key reset` lines in usage-alerts.
sub usage_marks_path { "$state/usage-alerts" }

sub usage_marks {
    open(my $in, '<', usage_marks_path()) or return ();
    my @marks = grep { split(/ /) == 4 } map { chomp; $_ } <$in>;
    close $in;
    return @marks;
}

sub usage_threshold {
    my $share = shift->{USAGE} // '';
    return $share =~ /^\d+$/ && $share >= 1 && $share <= 100 ? $share : undef;
}

# The names the app shows. A sub, since the script exits before code down here runs.
sub usage_label {
    my $key = shift;
    my %labels = (five_hour => '5-hour', seven_day => 'Weekly', seven_day_opus => "Weekly \x{b7} Opus",
                  seven_day_sonnet => "Weekly \x{b7} Sonnet");
    return $labels{$key} // join ' ', map { ucfirst } split /_/, $key;
}

# Claude's windows, from the limits.json its status line hook writes.
sub claude_windows {
    open(my $in, '<', "$home/.cache/swarm/usage/limits.json") or return ();
    my $d = eval { decode_json(do { local $/; <$in> }) };
    close $in;
    my $rates = ref $d eq 'HASH' && ref $d->{rate_limits} eq 'HASH' ? $d->{rate_limits} : return ();
    my @windows;
    for my $key (sort keys %$rates) {
        my $w = $rates->{$key};
        next unless ref $w eq 'HASH' && defined $w->{used_percentage};
        push @windows, { key => $key, label => usage_label($key), percent => int($w->{used_percentage} + 0.5), resets => $w->{resets_at} };
    }
    return @windows;
}

sub due_usage {
    my @phones = grep { defined usage_threshold($_) } @_ or return ();
    my @windows = claude_windows() or return ();
    my %sent = map { $_ => 1 } usage_marks();
    my @due;
    for my $phone (@phones) {
        for my $w (@windows) {
            next if $w->{percent} < usage_threshold($phone);
            next if defined $w->{resets} && $w->{resets} <= time;
            my $period = defined $w->{resets} ? int $w->{resets} : -int(time / 86400);
            my $mark = "$phone->{token} Claude $w->{key} $period";
            push @due, { phone => $phone, window => $w, mark => $mark } unless $sent{$mark};
        }
    }
    return @due;
}

# One at a time, so two events close together push once. The marks are written before sending:
# a push lost on the way is better than one each event.
sub usage_pushes {
    mkdir $state, 0700;
    my $lock = "$state/usage-lock";
    rmdir $lock if -d $lock && time - (stat $lock)[9] > 120;
    mkdir $lock, 0700 or return;
    my @due = due_usage(phones());
    if (@due) {
        my @kept = grep {
            my $period = (split / /)[-1];
            $period >= 0 ? $period > time : -$period > time / 86400 - 7
        } usage_marks();
        write_file(usage_marks_path(), join('', map { "$_\n" } @kept, map { $_->{mark} } @due));
        my $sound = sound_turn();
        my $host = short_host();
        # One push a phone: its windows due, fullest first.
        my (@order, %by);
        for (@due) { push @order, $_->{phone}{token} unless $by{$_->{phone}{token}}; push @{$by{$_->{phone}{token}}}, $_ }
        send_all([map {
            my @mine = sort { $b->{window}{percent} <=> $a->{window}{percent} } @{$by{$_}};
            usage_push($mine[0]{phone}, [map { $_->{window} } @mine], $host, $sound)
        } @order]);
    }
    rmdir $lock;
}

# "Claude at 95%", then the window, the host and when it resets, and any other window due. Its id
# replaces the push about the same window from another host signed in to the same account.
sub usage_push {
    my ($phone, $windows, $host, $sound) = @_;
    my ($w, @more) = @$windows;
    my $body = "$w->{label} window on $host";
    $body .= ', resets ' . usage_when($w->{resets}) if defined $w->{resets};
    $body .= '.' . join '', map { " $_->{label} is at $_->{percent}%." } @more;
    my %payload = (aps => { alert => { title => "Claude at $w->{percent}%", body => $body },
                            'interruption-level' => 'active', 'relevance-score' => 0.8 });
    $payload{aps}{sound} = 'default' if $sound && ($phone->{SOUND} // '1') ne '0';
    return { token => $phone->{token}, env => $phone->{ENV}, topic => $phone->{TOPIC},
             collapse => collapse_id("usage-Claude-$w->{key}"), payload => $json->encode(\%payload) };
}

# "14:00" today, "Sat 14:00" this week, "Dec 20 14:00" later.
sub usage_when {
    my $t = shift;
    my $same_day = strftime('%Y%m%d', localtime $t) eq strftime('%Y%m%d', localtime);
    my $format = $same_day ? '%H:%M' : abs($t - time) / 86400 < 6 ? '%a %H:%M' : '%b %e %H:%M';
    (my $when = strftime($format, localtime $t)) =~ s/  +/ /g;
    return $when;
}

# A push an agent sends because you asked for one: it goes whatever the settings say about
# needing you or finishing, but not to a phone with notifications off, nor for a session set
# to Off.
sub message {
    my $text = shift // '';
    $text =~ s/\s+/ /g;
    $text =~ s/^ | $//g;
    unless (length $text) { print "Usage: swarm notify <text>\n"; return 2 }
    $text = substr($text, 0, 499) . '…' if length $text > 500;
    my @phones = phones();
    unless (@phones) { print "No phones: open Swarm on your phone while it can reach this machine.\n"; return 1 }
    my $tmux = tmux_session() // { name => short_host(), key => '', session => sub { '' } };
    @phones = grep { ($_->{rules}{$tmux->{key}} // '') ne 'off' } @phones;
    unless (@phones) { print "Not sent: notifications are off for this session.\n"; return 1 }
    my %result = send_all([map { push_for($_, $tmux, 'needs', $tmux->{name}, $text, 1) } @phones]);
    my $sent = grep { $_ eq 'ok' } values %result;
    print $sent ? "Sent to $sent phone" . ($sent == 1 ? '' : 's') . ".\n" : "Not sent: " . join(', ', sort values %result) . "\n";
    return $sent ? 0 : 1;
}

sub test {
    my @phones = phones();
    unless (@phones) { print "No phones yet: open Swarm on your phone while it can reach this machine.\n"; return 1 }
    my $tmux = { name => 'Swarm', key => '', session => sub { '' } };
    my %result = send_all([map { push_for($_, $tmux, 'needs', 'Swarm', 'Pushes from ' . short_host() . ' reach this phone.', 1) } @phones]);
    my $failed = 0;
    for my $phone (@phones) {
        my $status = $result{$phone->{token}} // 'not sent';
        $failed++ unless $status eq 'ok';
        printf "  %-6s %s (%s, %s)\n", $status eq 'ok' ? 'ok' : 'FAIL', substr($phone->{token}, 0, 8) . '…', $phone->{HOST}, $status;
    }
    return $failed ? 1 : 0;
}

# The phones the app registered here: one file per token, of KEY=value lines, then a line
# for each session with its own rule: S, the rule and socket/name, apart by tabs.
sub phones {
    opendir(my $dir, $tokens) or return ();
    my @phones;
    for my $token (sort readdir $dir) {
        next unless $token =~ /^[0-9a-f]{64,200}$/;
        my %phone = read_pairs("$tokens/$token");
        $phone{rules} = {};
        if (open(my $in, '<', "$tokens/$token")) {
            while (<$in>) { chomp; $phone{rules}{$2} = $1 if /^S\t(\w+)\t(.+)$/ }
            close $in;
        }
        next unless $phone{TOPIC} && $phone{HOST} && ($phone{ENV} // '') =~ /^(sandbox|production)$/;
        push @phones, { %phone, token => $token };
    }
    return @phones;
}

# The tmux session the hook runs in, as Swarm names it: host/socket/name.
sub tmux_session {
    my $tmux = $ENV{TMUX} or return;
    my ($socket) = split /,/, $tmux;
    $socket =~ s{.*/}{};
    $socket = '' if $socket eq 'default';
    my @pane = $ENV{TMUX_PANE} ? ('-t', $ENV{TMUX_PANE}) : ();
    open(my $out, '-|', 'tmux', 'display-message', '-p', @pane, '#{session_name}') or return;
    chomp(my $name = <$out> // '');
    close $out;
    return unless length $name;
    # Typing in the last 45 seconds, from any client of the session: someone is there.
    my $typing = 0;
    if (open(my $clients, '-|', 'tmux', 'list-clients', '-t', $name, '-F', '#{client_activity}')) {
        while (<$clients>) { $typing = 1 if /^(\d+)/ && time - $1 < 45 }
        close $clients;
    }
    return { name => $name, key => "$socket/$name", typing => $typing, session => sub { "$_[0]/$socket/$name" } };
}

# The id of Claude's last entry in the transcript, or of its last with words in it.
sub last_entry {
    my ($path, $with_text) = @_;
    $path or return;
    open(my $in, '<', $path) or return;
    my $size = -s $in;
    seek $in, $size > 262144 ? $size - 262144 : 0, 0;
    my $id;
    while (my $line = <$in>) {
        next unless $line =~ /"type":"assistant"/;
        my $entry = eval { decode_json($line) } or next;
        next unless ($entry->{type} // '') eq 'assistant' && defined $entry->{uuid};
        my $content = $entry->{message}{content};
        next unless ref $content eq 'ARRAY';
        my $words = grep { ($_->{type} // '') eq 'text' && ($_->{text} // '') =~ /\S/ } @$content;
        $id = $entry->{uuid} if $words || !$with_text;
    }
    close $in;
    return $id;
}

# The first lines of Claude's last reply, from the end of the transcript.
sub last_reply {
    my $path = shift or return;
    open(my $in, '<', $path) or return;
    my $size = -s $in;
    seek $in, $size > 262144 ? $size - 262144 : 0, 0;
    my $reply;
    while (my $line = <$in>) {
        next unless $line =~ /"type":"assistant"/;
        my $entry = eval { decode_json($line) } or next;
        my $content = $entry->{message}{content};
        next unless ref $content eq 'ARRAY';
        my $text = join ' ', map { $_->{text} } grep { ($_->{type} // '') eq 'text' } @$content;
        $reply = $text if $text =~ /\S/;
    }
    close $in;
    return unless defined $reply;
    $reply =~ s/[*_`#>]+//g;
    $reply =~ s/\s+/ /g;
    $reply =~ s/^ | $//g;
    return length $reply > 180 ? substr($reply, 0, 179) . '…' : $reply;
}

# One push: the alert, and the session it opens. Its id is the one the app gives its own
# notification for the session, so one replaces the other.
#
# A session needing you comes as a banner, with sound unless another push just made one. A
# finished one comes quietly unless the phone asks for a banner (a session's own Everything
# rule with finished off also comes quietly). Needing you sorts above finished in the stack.
sub push_for {
    my ($phone, $tmux, $kind, $title, $body, $sound, $message) = @_;
    my $session = $tmux->{session}->($phone->{HOST});
    my $quiet = $kind eq 'done' && finished_style($phone) ne 'banner';
    my %payload = (aps => { alert => { title => $title, body => $body },
                            'interruption-level' => $quiet ? 'passive' : 'active',
                            'relevance-score' => $kind eq 'needs' ? 1 : 0.4 });
    $payload{aps}{sound} = 'default' if $sound && !$quiet && ($phone->{SOUND} // '1') ne '0';
    # Wakes Swarm too, to bring its Live Activity up to date.
    $payload{aps}{'content-available'} = 1 if live($phone);
    if (length $session) {
        $payload{aps}{'thread-id'} = $session;
        $payload{session} = $session;
        $payload{message} = $message if defined $message && length $message;
    }
    my $collapse = collapse_id("needs-$session");
    return { token => $phone->{token}, env => $phone->{ENV}, topic => $phone->{TOPIC},
             collapse => $collapse, payload => $json->encode(\%payload) };
}

# Sends the pushes with the key here, or hands them to the relay. Returns token => status,
# and forgets the phones Apple says are gone.
sub send_all {
    my $pushes = shift;
    return () unless @$pushes;
    my %result;
    if (-r key_path()) {
        %result = map { $_->{token} => deliver($_) } @$pushes;
    } elsif (my $relay = $config{RELAY}) {
        %result = via_relay($relay, $pushes);
    } else {
        return map { $_->{token} => 'no key here and no RELAY in ~/.config/swarm/apns/config' } @$pushes;
    }
    for my $token (keys %result) {
        next unless $result{$token} eq 'gone';
        unlink "$tokens/$token";
        note("forgot $token: Apple says the app is gone from that phone");
    }
    note("$_ $result{$_}") for grep { $result{$_} ne 'ok' } sort keys %result;
    return %result;
}

sub via_relay {
    my ($relay, $pushes) = @_;
    my @ssh = ('ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8', $relay, '~/.cache/swarm/bin/swarm-push --deliver');
    my $pid = open2(my $out, my $in, @ssh) or return map { $_->{token} => 'relay unreachable' } @$pushes;
    for my $p (@$pushes) {
        print $in join("\t", @$p{qw(token env topic)}, $p->{collapse} || '-', encode_base64($p->{payload}, ''), $p->{type} // 'alert'), "\n";
    }
    close $in;
    my %result;
    # A login shell may print its own setup around the answers, so they're picked out, not parsed.
    while (<$out>) { $result{$1} = $2 while /\b([0-9a-f]{64,200}) (ok|gone|fail\S*)/g }
    close $out;
    waitpid $pid, 0;
    $result{$_->{token}} //= 'relay failed' for @$pushes;
    return %result;
}

# --deliver: pushes another machine hands over, one a line, each answered with its status.
sub relayed {
    while (my $line = <STDIN>) {
        chomp $line;
        my ($token, $env, $topic, $collapse, $payload, $type) = split /\t/, $line;
        next unless defined $payload && $token =~ /^[0-9a-f]{64,200}$/ && $env =~ /^(sandbox|production)$/;
        my $status = -r key_path()
            ? deliver({ token => $token, env => $env, topic => $topic, collapse => $collapse eq '-' ? '' : $collapse,
                        payload => decode_base64($payload), type => $type // 'alert' })
            : 'fail:no-key-on-relay';
        print "$token $status\n";
    }
}

# One push to Apple, over HTTP/2: ok, gone (the token is dead), or fail:<reason>. A wake goes
# through the gate; an alert that also wakes the app counts as the phone's wake.
sub deliver {
    my $p = shift;
    return wake_gate($p) if ($p->{type} // '') eq 'background';
    my $status = send_now($p);
    if ($status eq 'ok' && $p->{payload} =~ /"content-available"/) {
        make_path($state, { mode => 0700 });
        write_file("$state/wake-" . substr($p->{token}, 0, 16), '');
    }
    return $status;
}

sub send_now {
    my $p = shift;
    my $jwt = provider_token() or return 'fail:cannot-sign';
    my $host = $p->{env} eq 'production' ? 'api.push.apple.com' : 'api.sandbox.push.apple.com';
    return 'fail:bad-topic' unless $p->{topic} =~ /^[A-Za-z0-9.\-]+$/;
    my $dir = tempdir(CLEANUP => 1);
    write_file("$dir/payload", $p->{payload});
    # The token and headers go in a config file, not on the command line, where ps shows them.
    # A silent push goes at low priority, as Apple requires for one that only wakes the app.
    my $background = ($p->{type} // '') eq 'background';
    my @headers = ("authorization: bearer $jwt", "apns-topic: $p->{topic}",
                   'apns-push-type: ' . ($background ? 'background' : 'alert'), 'apns-priority: ' . ($background ? 5 : 10));
    # Checked here too, since a relay takes it from another machine.
    my $collapse = collapse_id($p->{collapse});
    push @headers, "apns-collapse-id: $collapse" if $collapse;
    write_file("$dir/curl", join('', map { 'header = "' . config_quoted($_) . "\"\n" } @headers)
        . "url = \"https://$host/3/device/$p->{token}\"\n");
    open(my $out, '-|', 'curl', '-sS', '--http2', '--max-time', '15', '--config', "$dir/curl",
         '--data-binary', "\@$dir/payload", '-w', "\n%{http_code}") or return 'fail:no-curl';
    my @lines = <$out>;
    close $out;
    my $code = pop(@lines) // '';
    my $reason = (eval { decode_json(join '', @lines) } // {})->{reason} // '';
    return 'ok' if $code eq '200';
    return 'gone' if $code eq '410' || $reason =~ /^(BadDeviceToken|Unregistered|DeviceTokenNotForTopic)$/;
    unlink $jwt_cache if $reason =~ /ProviderToken/;
    return 'fail:' . ($reason || "http-$code");
}

# The JSON Web Token Apple takes in place of a certificate: signed with the key, kept for 40
# minutes, since Apple refuses a new one more often than every 20.
sub provider_token {
    if (open(my $in, '<', $jwt_cache)) {
        my ($made, $jwt) = split ' ', <$in> // '';
        close $in;
        return $jwt if $made && $jwt && time - $made < 2400;
    }
    my ($kid, $team) = @config{qw(KEY_ID TEAM_ID)};
    return unless $kid && $team && -r key_path();
    my $now = time;
    my $unsigned = b64url($json->encode({ alg => 'ES256', kid => $kid })) . '.' . b64url($json->encode({ iss => $team, iat => $now }));
    my $pid = open2(my $out, my $in, 'openssl', 'dgst', '-sha256', '-sign', key_path()) or return;
    binmode $out;
    print $in $unsigned;
    close $in;
    my $der = do { local $/; <$out> } // '';
    close $out;
    waitpid $pid, 0;
    my $signature = raw_signature($der) or return;
    my $jwt = "$unsigned." . b64url($signature);
    my $old = umask 077;
    write_file($jwt_cache, "$now $jwt\n");
    umask $old;
    return $jwt;
}

# openssl signs in DER, a sequence of two integers; a JWT wants them as 32 bytes each.
sub raw_signature {
    my $der = shift;
    return unless length $der > 8 && ord(substr $der, 0, 1) == 0x30;
    my $at = ord(substr $der, 1, 1) & 0x80 ? 3 : 2;
    my $raw = '';
    for (1, 2) {
        return unless ord(substr $der, $at, 1) == 0x02;
        my $len = ord(substr $der, $at + 1, 1);
        my $int = substr $der, $at + 2, $len;
        $at += 2 + $len;
        $int =~ s/^\x00+//;
        return if length $int > 32;
        $raw .= ("\x00" x (32 - length $int)) . $int;
    }
    return $raw;
}

# The id that lets a push replace an earlier one, when it's plain enough to put in
# a header as is: a session name can hold anything, and Apple takes at most 64 bytes.
sub collapse_id {
    my $id = shift // '';
    return $id =~ m{^(?:needs|usage)-[A-Za-z0-9._/\-]+$} && length $id <= 64 ? $id : '';
}

# A value for curl's config file, inside double quotes, where \ and " are special.
sub config_quoted { (my $s = shift) =~ s/([\\"])/\\$1/g; $s =~ tr/\r\n//d; $s }

sub key_path { "$apns/" . ($config{KEY} // 'AuthKey.p8') }
sub b64url { (my $s = encode_base64(shift, '')) =~ tr{+/}{-_}; $s =~ s/=+$//; $s }
sub short_host { (my $h = `hostname` // 'this machine') =~ s/\..*//s; chomp $h; $h }

sub read_pairs {
    my %pairs;
    open(my $in, '<', shift) or return %pairs;
    while (<$in>) { $pairs{$1} = $2 if /^\s*([A-Z_]+)\s*=\s*"?(.*?)"?\s*$/ }
    close $in;
    return %pairs;
}

sub write_file {
    my ($path, $text) = @_;
    open(my $out, '>', $path) or return;
    print $out $text;
    close $out;
}

# A line in the log, which keeps only its last 200.
sub note {
    my @lines = -e $log ? do { open(my $in, '<', $log); <$in> } : ();
    push @lines, localtime() . " $_[0]\n";
    splice @lines, 0, @lines - 200 if @lines > 200;
    write_file($log, join '', @lines);
}
