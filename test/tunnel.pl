#!/usr/bin/perl
# A stand-in for the way from this machine to its own public names, for the
# test suite (see px_tunnel_start in test/scenarios.sh): an HTTPS proxy on
# 127.0.0.1 that takes every CONNECT, whatever host it names, to one address
# (the stand-in reverse proxy's HTTPS port) and relays the bytes both ways.
# eigenmatrix reaches it through the usual proxy settings (https_proxy), so
# 'doctor' requests https://<public name>/ unchanged and its requests arrive
# at the stand-in proxy as a visitor's would. It ends by itself after
# <lifetime> seconds, so nothing of it outlives a run.
#
#   perl tunnel.pl <listen port> <target address> <target port> <lifetime>
use strict;
use warnings;
use IO::Socket::INET;
use IO::Select;
use POSIX ();

my ($port, $host, $tport, $life) = @ARGV;
die "usage: tunnel.pl <listen port> <target address> <target port> <lifetime>\n" unless $life;
# Only the standard descriptors stay open: one it inherited from the suite
# (the pipe to a scenario's log) would keep its group waiting for it until
# its lifetime ends, when a scenario stops before it ends the tunnel.
POSIX::close($_) for 3 .. 1023;
$SIG{CHLD} = 'IGNORE';
alarm $life;
my $l = IO::Socket::INET->new(LocalAddr => '127.0.0.1', LocalPort => $port, Listen => 16, ReuseAddr => 1)
  or die "tunnel: cannot listen on 127.0.0.1:$port: $!\n";
while (1) {
  my $c = $l->accept or next;
  my $pid = fork;
  if (!defined $pid || $pid) { close $c; next; }
  close $l;
  # (An alarm of its own: one is not inherited across fork.)
  alarm 120;
  # The client sends its request line and headers, then waits for the answer.
  my $head = '';
  while (1) {
    my $n = sysread($c, my $b, 1) or exit 0;
    $head .= $b;
    last if $head =~ /\r?\n\r?\n\z/;
    exit 0 if length($head) > 8192;
  }
  exit 0 unless $head =~ /^CONNECT /;
  my $t = IO::Socket::INET->new(PeerAddr => $host, PeerPort => $tport, Timeout => 5);
  unless ($t) { syswrite($c, "HTTP/1.1 502 Bad Gateway\r\n\r\n"); exit 0; }
  syswrite($c, "HTTP/1.1 200 Connection established\r\n\r\n");
  my $sel = IO::Select->new($c, $t);
  RELAY: while (my @ready = $sel->can_read(60)) {
    for my $s (@ready) {
      my $n = sysread($s, my $buf, 65536);
      last RELAY unless $n;
      my $o = $s == $c ? $t : $c;
      my $off = 0;
      while ($off < $n) {
        my $w = syswrite($o, $buf, $n - $off, $off);
        last RELAY unless defined $w;
        $off += $w;
      }
    }
  }
  exit 0;
}
