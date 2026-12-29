/// The mode kindaVim is in, as one letter. kindaVim writes it to a file for this (https://docs.kindavim.app/integrations/json-file).
/// Perl, because it reaches kqueue with nothing to install: the script sleeps until the file changes, so no polling.
let kindaVim = CatalogPlugin(
    name: "kindavim",
    summary: "The mode kindaVim is in, as one letter on the bar.",
    manifest: """
    name = "kindaVim"
    description = "The mode kindaVim is in, as one letter. No pill while kindaVim is not running."
    command = "./plugin.sh"
    icon = "keyboard.fill"

    """,
    script: #"""
    #!/usr/bin/perl
    # Gzyms kindaVim mode. Sleeps in kqueue until the mode file changes, kindaVim quits or Gzyms closes stdin.
    use strict;
    use warnings;
    use Fcntl;
    use Time::HiRes 'time';
    $| = 1;

    my $parent = "$ENV{HOME}/Library/Application Support";
    my $dir = "$parent/kindaVim";
    my $file = "$dir/environment.json";
    my %color = (insert => 'overlay', normal => 'mauve', visual => 'pink', command => 'red');  # theme colours, by name

    # <sys/event.h>: struct kevent is ident, filter, flags, fflags, data, udata.
    my ($READ, $VNODE, $PROC) = (-1, -4, -5);
    my ($ADD, $CLEAR) = (0x1, 0x20);
    my $CHANGED = 0x1 | 0x2 | 0x4 | 0x20;  # NOTE_DELETE, NOTE_WRITE, NOTE_EXTEND, NOTE_RENAME
    my $EXIT = 0x80000000;                 # NOTE_EXIT
    my $EVENT = 'QsSLqQ';
    my $kq = syscall(362);                 # kqueue()
    die "kqueue: $!" if $kq < 0;

    sub watch {
      my $e = pack($EVENT, @_, 0, 0);
      return syscall(363, $kq, $e, 1, 0, 0, 0) == 0;  # kevent()
    }

    # The folder too: a swapped or first file shows up there. The parent until kindaVim makes its folder.
    my ($dh, $watched, $fh);
    sub arm {
      my $d = -d $dir ? $dir : $parent;
      if (($watched // '') ne $d and sysopen($dh, $d, O_RDONLY)) {
        $watched = $d;
        watch(fileno($dh), $VNODE, $ADD | $CLEAR, $CHANGED);
      }
      watch(fileno($fh), $VNODE, $ADD | $CLEAR, $CHANGED) if sysopen($fh, $file, O_RDONLY);
    }

    my $pid = 0;
    sub running {
      return 1 if $pid;
      ($pid) = `pgrep -x -U $< kindaVim` =~ /^(\d+)/;
      $pid = 0 unless $pid and watch($pid, $PROC, $ADD, $EXIT);  # gone before we could watch it
      return $pid;
    }

    sub mode {
      open(my $h, '<', $file) or return;
      local $/;
      my ($m) = (<$h> // '') =~ /^\s*\{.*"mode"\s*:\s*"([A-Za-z][\w-]*)".*\}\s*$/s;
      return $m;
    }

    my ($last, $broken) = ('', undef);
    sub say_once { my $l = shift; print "$last\n" if $l ne $last and $last = $l }

    sub show {
      if (!running()) {
        $broken = undef;
        say_once('{"item":{"id":"mode","remove":true}}') if $last;
        return;
      }
      if (my $m = mode()) {
        $broken = undef;
        my ($letter, $c, $name) = (lc substr($m, 0, 1), $color{$m} // 'sky', ucfirst $m);
        say_once(qq({"item":{"id":"mode","text":":$letter.square.fill:","color":"$c","tooltip":"kindaVim: $name mode"}}));
        return;
      }
      # kindaVim empties the file before it writes: only a file that stays unreadable is an error.
      $broken //= time + 0.5;
      say_once('{"item":{"id":"mode","text":":questionmark.square.fill:","color":"overlay","error":"Cannot read the kindaVim mode. Restart kindaVim."}}')
        if time >= $broken;
    }

    watch(0, $READ, $ADD, 0);
    while (1) {
      arm();
      show();
      my $left = defined $broken ? $broken - time : 0;
      my $wait = $left > 0 ? pack('qq', 0, $left * 1e9) : 0;  # 0 = until something happens
      my $out = "\0" x (32 * 8);
      my $n = syscall(363, $kq, 0, 0, $out, 8, $wait);
      for my $i (0 .. $n - 1) {
        my ($id, $filter) = unpack($EVENT, substr($out, $i * 32, 32));
        if ($filter == $READ) { exit 0 unless sysread(STDIN, my $clicks, 4096) }
        if ($filter == $PROC) { $pid = 0 }
      }
    }

    """#
)
