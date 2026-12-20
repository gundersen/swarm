import Foundation

/// One long-lived command on the host that follows a transcript from an offset and the pane's
/// screen, so a conversation costs one channel instead of a poll every second and a half.
enum TranscriptStream {
    /// Checks once a second. Prints `T offset count size` and the new whole lines, `P length`
    /// and the screen when it changed, `S size` when the file shrank, `G` when it's gone, and `H`
    /// every few quiet seconds. A write fails once the app is gone, and that ends it.
    private static let script = #"""
    $SIG{PIPE} = "IGNORE"; $| = 1;
    my ($f, $o, $cmd) = @ARGV; my $last = ""; my $quiet = 0;
    sub out { print @_ or exit 0; }
    while (1) {
      my $s = -s $f;
      if (!defined $s) { out("G\n"); exit 0; }
      if ($s < $o) { out("S $s\n"); exit 0; }
      if ($s > $o && open(my $h, "<:raw", $f)) {
        seek($h, $o, 0); my $n = $s - $o; $n = 4194304 if $n > 4194304; read($h, my $b, $n);
        my $i = rindex($b, "\n");
        while ($i < 0 && $o + length($b) < $s) { my $m = read($h, my $c, 1048576); last unless $m; $b .= $c; $i = rindex($b, "\n"); }
        close($h);
        if ($i >= 0) { $b = substr($b, 0, $i + 1); out("T $o " . length($b) . " $s\n", $b); $o += length($b); $quiet = 0; }
      }
      my $p = $last;
      eval { local $SIG{ALRM} = sub { die "slow\n" }; alarm 5; $p = qx{$cmd}; alarm 0; };
      if ($p ne $last) { $last = $p; out("P " . length($p) . "\n", $p); $quiet = 0; }
      if (++$quiet >= 5) { out("H\n"); $quiet = 0; }
      select(undef, undef, undef, 1);
    }
    """#

    /// The command that follows `path` from `offset`, running `screenCommand` for the screen.
    /// The script sends a heartbeat every 5s; 20s of silence triggers the dead-stream watchdog.
    static func command(following path: String, from offset: UInt64, screenCommand: String) -> RemoteStream {
        RemoteStream(script: "exec perl -e \(shellQuoted(script)) \(shellQuoted(path)) \(offset) \(shellQuoted(screenCommand))",
                     silence: 20)
    }

    enum Frame: Equatable {
        /// Whole lines read from `offset`.
        case transcript(offset: UInt64, data: Data)
        case screen(String)
        case shrank
        case gone
        case heartbeat
    }

    /// Cuts the stream's output into frames. Output comes in chunks of any size, so a frame's
    /// header or body can be split across chunks.
    struct Frames {
        private var buffer: [UInt8] = []

        mutating func append<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 {
            buffer += bytes
        }

        /// The next whole frame, taken off the front; nil until one has fully come.
        mutating func next() -> Frame? {
            guard let nl = buffer.firstIndex(of: 0x0A) else { return nil }
            let header = String(decoding: buffer[..<nl], as: UTF8.self).split(separator: " ")
            switch header.first {
            case "T":
                guard header.count >= 3, let at = UInt64(header[1]), let count = Int(header[2]) else { break }
                guard let data = body(after: nl, length: count) else { return nil }
                return .transcript(offset: at, data: data)
            case "P":
                guard header.count >= 2, let count = Int(header[1]) else { break }
                guard let data = body(after: nl, length: count) else { return nil }
                return .screen(String(decoding: data, as: UTF8.self))
            case "S":
                buffer.removeSubrange(...nl)
                return .shrank
            case "G":
                buffer.removeSubrange(...nl)
                return .gone
            default:
                break
            }
            // A heartbeat, or a line it doesn't know: skipped.
            buffer.removeSubrange(...nl)
            return .heartbeat
        }

        /// The `length` bytes after the header ending at `nl`, taken off with the header once
        /// they've all come.
        private mutating func body(after nl: Int, length: Int) -> Data? {
            let start = nl + 1
            guard buffer.count - start >= length else { return nil }
            let data = Data(buffer[start..<(start + length)])
            buffer.removeSubrange(..<(start + length))
            return data
        }
    }
}
