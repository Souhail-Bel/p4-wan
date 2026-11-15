#!/usr/bin/env bash
# Show the MTU and Netem settings on every WAN link end.
#
# Usage: show-impairments.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

printf '%-9s %-11s %-5s %s\n' LINK END MTU NETEM
for link in $LINKS; do
  resolve_link "$link"
  for end in "$A_NODE $A_IF" "$B_NODE $B_IF"; do
    read -r node ifc <<<"$end"
    mtu=$(dexec "$node" ip -o link show dev "$ifc" | sed -n 's/.* mtu \([0-9]*\).*/\1/p')
    raw=$(dexec "$node" tc qdisc show dev "$ifc" root)
    netem=$(sed -n -E 's/^qdisc netem .* limit [0-9]+ *//p' <<<"$raw" | tr -s ' ')
    if [[ -z $netem && $raw == "qdisc netem"* ]]; then netem=$raw; fi
    printf '%-9s %-11s %-5s %s\n' "$link" "$node:$ifc" "${mtu:-?}" "${netem:--}"
  done
done
