#!/usr/bin/env bash
# Remove Netem and restore MTU 1500 on one WAN link, or on all of them.
#
# Usage: clear-impairments.sh [access-a|core|access-b|all]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

target=${1:-all}
if [[ $target == all ]]; then
  targets=$LINKS
else
  targets=$target
fi

for link in $targets; do
  resolve_link "$link"
  for end in "$A_NODE $A_IF" "$B_NODE $B_IF"; do
    read -r node ifc <<<"$end"
    # tc complains when there is no Netem to delete; that is already the goal.
    dexec "$node" tc qdisc del dev "$ifc" root >/dev/null 2>&1 || true
    dexec "$node" ip link set dev "$ifc" mtu 1500
  done
  echo "$link: cleared (MTU 1500, no netem)"
done
