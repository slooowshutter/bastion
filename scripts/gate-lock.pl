# Runs a command while this process holds the one lock of full gates on this
# Mac: perl scripts/gate-lock.pl <command...> (used by scripts/gate.sh).
#
# The lock is a kernel flock, so it goes away when this process dies, even by
# SIGKILL. Only this process holds it: the file is opened close-on-exec (the
# perl default), so the command and its children do not inherit it. Test
# helpers have outlived a gate by days; one of them must never keep the lock.
use strict; use warnings;
use Fcntl qw(:flock);
use Time::HiRes qw(time);
$| = 1;
my $lock = $ENV{BASTION_GATE_LOCK_FILE} || "/tmp/bastion-full-gate.lock";
open(my $fh, ">>", $lock) or die "cannot open $lock: $!\n";
if (!flock($fh, LOCK_EX | LOCK_NB)) {
    print "wait  another full gate runs on this Mac (lock $lock)\n";
    my $t = time;
    flock($fh, LOCK_EX) or die "cannot lock $lock: $!\n";
    printf "got   the lock after %ds\n", time - $t;
}
# Ctrl-C reaches the whole process group. The command stops by it; this
# process stays to pass on the exit status.
$SIG{INT} = $SIG{QUIT} = "IGNORE";
my $pid = fork() // die "fork: $!\n";
if (!$pid) {
    $SIG{INT} = $SIG{QUIT} = "DEFAULT";
    exec @ARGV or die "$ARGV[0]: $!\n";
}
waitpid($pid, 0);
exit(($? & 127) ? 128 + ($? & 127) : $? >> 8);
