#!/usr/bin/env bash
# Capture packets on a node interface and save them as a pcap in captures/.
# Open the file with Wireshark, or see the README for a live capture.
#
# Usage: capture.sh <node> <interface> [seconds=30] [tcpdump filter...]
# Example: capture.sh isp1 eth2 20 icmp
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

if [[ $# -lt 2 ]]; then
  echo "Usage: $0 <node> <interface> [seconds=30] [tcpdump filter...]" >&2
  exit 2
fi
node=$1
iface=$2
secs=${3:-30}
filter=("${@:4}")

case $node in
  host-a1|ce-a|isp1|isp2|ce-b|host-b1) ;;
  *) die "unknown node '$node' (host-a1, ce-a, isp1, isp2, ce-b, host-b1)" ;;
esac
[[ $iface =~ ^[A-Za-z0-9_.-]+$ ]] || die "invalid interface name '$iface'"
if ! [[ $secs =~ ^[0-9]+$ ]] || ! ((10#$secs >= 1 && 10#$secs <= 3600)); then
  die "seconds must be a number between 1 and 3600"
fi
secs=$((10#$secs))
require_running "$node"

repo=$(cd "$here/../.." && pwd)
outdir=${CAPTURE_DIR:-$repo/captures}
mkdir -p "$outdir"
file="$outdir/$node-$iface-$(date +%Y%m%d-%H%M%S).pcap"

echo "Capturing on $node:$iface for ${secs}s..." >&2
rc=0
# -w - streams the pcap to stdout (no TTY, so the bytes stay intact); -Z root
# skips tcpdump's privilege drop, which fails in minimal images.
docker exec "$(ctr "$node")" timeout "$secs" \
  tcpdump -n -U -Z root -i "$iface" -w - ${filter[@]+"${filter[@]}"} >"$file" || rc=$?

# timeout ends the capture on purpose, so 124 and 143 are normal.
case $rc in
  0|124|143) ;;
  *) rm -f "$file"; die "tcpdump failed (exit $rc): check the interface name and filter" ;;
esac
[[ -s $file ]] || { rm -f "$file"; die "nothing was captured"; }
echo "Saved $file"
