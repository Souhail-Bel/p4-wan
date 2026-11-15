#!/usr/bin/env bash
# Add delay, jitter, loss or a rate limit to a WAN link with tc netem.
# Applied on both ends, so every direction gets the values: delay=50ms adds
# about 100 ms to the round trip. Each call replaces the link's previous
# Netem settings; clear-impairments.sh removes them.
#
# Usage: set-netem.sh <access-a|core|access-b> [delay=50ms] [jitter=10ms] [loss=1%] [rate=100mbit]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

usage() {
  echo "Usage: $0 <access-a|core|access-b> [delay=50ms] [jitter=10ms] [loss=1%] [rate=100mbit]" >&2
  exit 2
}

[[ $# -ge 2 ]] || usage
link=$1
shift
delay="" jitter="" loss="" rate=""
for arg in "$@"; do
  case $arg in
    delay=*)  delay=${arg#*=} ;;
    jitter=*) jitter=${arg#*=} ;;
    loss=*)   loss=${arg#*=} ;;
    rate=*)   rate=${arg#*=} ;;
    *) usage ;;
  esac
done

time_re='^[0-9]+(\.[0-9]+)?(us|ms|s)$'
loss_re='^[0-9]+(\.[0-9]+)?%$'
rate_re='^[0-9]+(\.[0-9]+)?(bit|kbit|mbit|gbit)$'
[[ -z $delay  || $delay  =~ $time_re ]] || die "delay must look like 50ms (units: us, ms, s)"
[[ -z $jitter || $jitter =~ $time_re ]] || die "jitter must look like 10ms (units: us, ms, s)"
[[ -z $loss   || $loss   =~ $loss_re ]] || die "loss must look like 1% or 0.5%"
[[ -z $rate   || $rate   =~ $rate_re ]] || die "rate must look like 100mbit (units: bit, kbit, mbit, gbit)"
[[ -z $jitter || -n $delay ]] || die "jitter needs delay"
[[ -n "$delay$loss$rate" ]] || die "give at least one of delay, loss, rate"

opts=()
if [[ -n $delay ]]; then
  opts+=(delay "$delay")
  if [[ -n $jitter ]]; then opts+=("$jitter"); fi
fi
if [[ -n $loss ]]; then opts+=(loss "$loss"); fi
if [[ -n $rate ]]; then opts+=(rate "$rate"); fi

resolve_link "$link"
for end in "$A_NODE $A_IF" "$B_NODE $B_IF"; do
  read -r node ifc <<<"$end"
  if ! out=$(dexec "$node" tc qdisc replace dev "$ifc" root netem "${opts[@]}" 2>&1); then
    echo "$out" >&2
    if grep -qiE 'qdisc (kind is unknown|not found)' <<<"$out"; then
      echo "The host kernel has no sch_netem module." >&2
      echo "  Fedora: sudo dnf install kernel-modules-extra && sudo modprobe sch_netem" >&2
      echo "  Arch:   sudo modprobe sch_netem (reboot first if the kernel was just updated)" >&2
    fi
    exit 1
  fi
done
echo "$link: netem ${opts[*]} on $A_NODE:$A_IF and $B_NODE:$B_IF"
