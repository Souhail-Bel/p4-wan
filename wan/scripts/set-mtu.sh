#!/usr/bin/env bash
# Set the MTU on both ends of a WAN link, e.g. to test path MTU discovery.
# clear-impairments.sh restores 1500.
#
# Usage: set-mtu.sh <access-a|core|access-b> <mtu>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <access-a|core|access-b> <mtu>" >&2
  exit 2
fi
link=$1
if ! [[ $2 =~ ^[0-9]+$ ]] || ! ((10#$2 >= 576 && 10#$2 <= 9000)); then
  die "MTU must be a number between 576 and 9000"
fi
mtu=$((10#$2))

resolve_link "$link"
dexec "$A_NODE" ip link set dev "$A_IF" mtu "$mtu"
dexec "$B_NODE" ip link set dev "$B_IF" mtu "$mtu"
echo "$link: MTU $mtu on $A_NODE:$A_IF and $B_NODE:$B_IF"
