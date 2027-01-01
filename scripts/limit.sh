#!/usr/bin/env bash
# limit.sh TIME COMMAND...   Runs a command, and ends it when the time is over, with everything that it has started.
#
# TIME is like 90s or 45m. A command that was stopped counts as "not run", and the exit code is 124. The time limit of a step
# on GitHub only ends the script. What that has started goes on, and takes the processors and the build folder from the next step.
#
# It also ends a process whose parent has ended before. Only a process that has begun a session of its own (`setsid`), and has also
# lost its parent, goes on. So does what a service of the system has started, such as a simulator.
#
# One limit can stand inside of another. It then ends a little earlier, so that the script around it can still say what is missing.
set -euo pipefail

if [[ "${1:-}" =~ ^([0-9]+)m$ ]]; then
  seconds=$((10#${BASH_REMATCH[1]} * 60))
elif [[ "${1:-}" =~ ^([0-9]+)s$ ]]; then
  seconds=$((10#${BASH_REMATCH[1]}))
else
  echo "error: '${1:-}' is no time. Use 90s or 45m." >&2
  exit 1
fi
shift
if (($# == 0)); then
  echo "error: no command given." >&2
  exit 1
fi
started_at="$(date +%s)"
# When a limit around this one says so, it has to end earlier.
if ((started_at + seconds > ${FYRE_STOPS_AT:-started_at + seconds})); then seconds=$((FYRE_STOPS_AT - started_at)); fi
# A limit inside of this one leaves a tenth of the time, but at most three minutes.
reserve=$((seconds / 10 < 180 ? seconds / 10 : 180))
# The whole command can be longer than a screen.
name="$*"
name="${name:0:80}"
if ((seconds <= 0)); then
  echo "NOT RUN: there was no time left for $name" >&2
  exit 124
fi
export FYRE_STOPS_AT="$((started_at + seconds - reserve))"

# Bash job control (`set -m`) and background timer subshells race on macOS, writing `child setpgid` or `Killed: 9`
# to stderr and leaking orphaned `sleep` processes. Running the supervisor in Perl avoids both while keeping
# SIGINT intact for the child and leaving stdin untouched.
IFS='' read -r -d '' supervisor <<'PERL' || true
use strict;
use warnings;
use Fcntl qw(F_GETFL F_SETFL O_NONBLOCK);
use POSIX qw(:sys_wait_h :signal_h setsid ENOENT EPERM);
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC);

my ($seconds, $started_at, $name, @cmd) = @ARGV;

sub is_alive {
    my ($p) = @_;
    $! = 0;
    return kill(0, $p) || $! == EPERM;
}

# Uses pgrep rather than setuid /bin/ps so this also works inside sandbox-exec.
sub pgrep {
    my $pgrep_bin = -x '/usr/bin/pgrep' ? '/usr/bin/pgrep' : 'pgrep';
    open(my $pg, '-|', $pgrep_bin, @_) or return;
    my @pids = map { /^\s*(\d+)\s*$/ ? $1 : () } <$pg>;
    close $pg;
    return @pids;
}

# Lists a process and everything it has started. A process group is not enough, because SwiftPM makes new ones.
sub list_processes {
    my @queue = @_;
    my (%seen, @result);
    while (@queue) {
        my $p = shift @queue;
        next if $seen{$p}++;
        push @result, $p;
        push @queue, pgrep('-P', $p);
    }
    return @result;
}

# Lists what is in the session of the command. A process stays in it when its parent ends, and in a new process group, too.
# Perl has no name for getsid, whose number on macOS is 310. Linux pgrep has `-s` for the same thing.
sub list_session {
    my ($root) = @_;
    return pgrep('-s', $root) if $^O eq 'linux';
    return grep { syscall(310, $_ + 0) == $root } pgrep('.') if $^O eq 'darwin';
    return ();
}

sub stop_command {
    my ($root) = @_;
    $SIG{CHLD} = 'DEFAULT';
    my @targets = list_processes($root, list_session($root));
    my %tracked = map { $_ => 1 } @targets;
    my %signaled = %tracked;

    # xcodebuild still writes its results after this signal, which takes a while.
    kill 'INT', @targets;

    my $grace_end = clock_gettime(CLOCK_MONOTONIC) + 90;
    while (1) {
        waitpid($root, WNOHANG);
        my ($any_alive, @newly_found) = (0);
        for my $p (list_session($root)) {
            $tracked{$p} = 1;
            if (!$signaled{$p}++) {
                push @newly_found, $p;
            }
        }
        for my $p (keys %tracked) {
            if (is_alive($p)) {
                for my $desc (list_processes($p)) {
                    $tracked{$desc} = 1;
                    if (!$signaled{$desc}++) {
                        push @newly_found, $desc;
                    }
                }
                $any_alive = 1;
            } else {
                delete $tracked{$p};
            }
        }
        kill 'INT', @newly_found if @newly_found;
        return if !$any_alive;
        last if clock_gettime(CLOCK_MONOTONIC) >= $grace_end;
        select(undef, undef, undef, 0.1);
    }

    my $kill_end = clock_gettime(CLOCK_MONOTONIC) + 5;
    while (1) {
        waitpid($root, WNOHANG);
        my %alive;
        $tracked{$_} = 1 for list_session($root);
        for my $p (keys %tracked) {
            if (is_alive($p)) {
                for my $desc (list_processes($p)) {
                    $tracked{$desc} = 1;
                    $alive{$desc} = 1 if is_alive($desc);
                }
            } else {
                delete $tracked{$p};
            }
        }
        my @remaining = keys %alive;
        return if !@remaining;
        kill 'KILL', @remaining;
        last if clock_gettime(CLOCK_MONOTONIC) >= $kill_end;
        select(undef, undef, undef, 0.02);
    }
    waitpid($root, WNOHANG);
}

pipe(my $wake_r, my $wake_w) or die "limit.sh: pipe: $!\n";
for my $fh ($wake_r, $wake_w) {
    my $flags = fcntl($fh, F_GETFL, 0);
    fcntl($fh, F_SETFL, $flags | O_NONBLOCK);
}

my $stopped = 0;
my $on_chld = POSIX::SigAction->new(sub { syswrite($wake_w, 'c', 1); }, undef, 0);
$on_chld->safe(1);
my $on_stop = POSIX::SigAction->new(sub { $stopped = 1; syswrite($wake_w, 's', 1); }, undef, 0);
$on_stop->safe(1);

my $block = POSIX::SigSet->new(SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGCHLD);
POSIX::sigprocmask(SIG_BLOCK, $block);
POSIX::sigaction(SIGCHLD, $on_chld);
POSIX::sigaction(SIGINT,  $on_stop);
POSIX::sigaction(SIGTERM, $on_stop);
# The terminal only tells this script when somebody closes it, because the command has a session of its own.
POSIX::sigaction(SIGQUIT, $on_stop);
POSIX::sigaction(SIGHUP,  $on_stop) if ($SIG{HUP} // '') ne 'IGNORE';

my $pid = fork();
if (!defined $pid) {
    print STDERR "limit.sh: fork: $!\n";
    exit 1;
}
if ($pid == 0) {
    close $wake_r;
    close $wake_w;
    $SIG{INT}  = 'DEFAULT';
    $SIG{QUIT} = 'DEFAULT';
    $SIG{TERM} = 'DEFAULT';
    $SIG{CHLD} = 'DEFAULT';
    $SIG{HUP}  = 'DEFAULT' if ($SIG{HUP} // '') ne 'IGNORE';
    setsid();
    POSIX::sigprocmask(SIG_UNBLOCK, $block);
    { exec { $cmd[0] } @cmd; }
    my $err = $!;
    print STDERR "limit.sh: $cmd[0]: $err\n";
    POSIX::_exit($err == ENOENT ? 127 : 126);
}
POSIX::sigprocmask(SIG_UNBLOCK, $block);

my $deadline = clock_gettime(CLOCK_MONOTONIC) + $seconds;
my $timed_out = 0;
my $child_status;
my $cap = 0.01;

while (1) {
    my $reaped = waitpid($pid, WNOHANG);
    if ($reaped == $pid) {
        $child_status = $?;
        last;
    }
    last if $stopped;
    my $remaining = $deadline - clock_gettime(CLOCK_MONOTONIC);
    if ($remaining <= 0) {
        $timed_out = 1;
        last;
    }
    my $wait = $remaining < $cap ? $remaining : $cap;
    $cap = $cap < 0.5 ? $cap * 2 : 0.5;
    my $rin = '';
    vec($rin, fileno($wake_r), 1) = 1;
    select($rin, undef, undef, $wait);
    my $buf;
    while (sysread($wake_r, $buf, 256)) {}
}

if ($stopped) {
    stop_command($pid);
    exit 130;
}
if ($timed_out) {
    stop_command($pid);
    my $elapsed = time() - $started_at;
    $elapsed = 0 if $elapsed < 0;
    print STDERR "NOT RUN: stopped after $elapsed s: $name\n";
    exit 124;
}
if (WIFEXITED($child_status)) {
    exit WEXITSTATUS($child_status);
}
if (WIFSIGNALED($child_status)) {
    exit 128 + WTERMSIG($child_status);
}
exit 1;
PERL

perl_bin="perl"
if [[ -x /usr/bin/perl ]]; then
  perl_bin="/usr/bin/perl"
fi
exec "$perl_bin" -e "$supervisor" -- "$seconds" "$started_at" "$name" "$@"
