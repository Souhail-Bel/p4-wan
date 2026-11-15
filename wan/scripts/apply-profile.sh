#!/usr/bin/env bash
# Apply a declarative WAN profile from wan/profiles.yaml.
#
# Usage: apply-profile.sh <nominal|high-latency|packet-loss|constrained-mtu-1400|constrained-mtu-1280>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
# shellcheck source-path=SCRIPTDIR source=lib.sh
. "$here/lib.sh"

usage() {
  echo "Usage: $0 <nominal|high-latency|packet-loss|constrained-mtu-1400|constrained-mtu-1280>" >&2
  exit 2
}

[[ $# -eq 1 ]] || usage
profile=$1

echo "Applying WAN Profile: $profile..."

# First clear previous link impairments to guarantee clean profile application
"$here/clear-impairments.sh" all >/dev/null

case "$profile" in
  nominal)
    echo "Nominal profile applied: all links 1500B MTU, no netem."
    ;;

  high-latency)
    "$here/set-netem.sh" core delay=50ms jitter=10ms
    echo "High-latency profile applied: core delay=50ms jitter=10ms."
    ;;

  packet-loss)
    "$here/set-netem.sh" core loss=2%
    echo "Packet-loss profile applied: core loss=2%."
    ;;

  constrained-mtu-1400)
    "$here/set-mtu.sh" core 1400
    echo "Constrained MTU 1400 profile applied: core MTU=1400."
    ;;

  constrained-mtu-1280)
    "$here/set-mtu.sh" core 1280
    echo "Constrained MTU 1280 profile applied: core MTU=1280."
    ;;

  *)
    # Python-based loader for any additional profiles in wan/profiles.yaml
    python3 - "$profile" "$repo/wan/profiles.yaml" <<'PY'
import sys, re, subprocess
from pathlib import Path

target_profile = sys.argv[1]
conf_file = Path(sys.argv[2])

if not conf_file.exists():
    sys.exit(f"Profiles file {conf_file} not found")

# Simple parser for the profiles structure in profiles.yaml
current_prof = None
links = {}
with open(conf_file) as f:
    for line in f:
        p_m = re.match(r"^  ([a-zA-Z0-9_-]+):", line)
        if p_m:
            current_prof = p_m.group(1)
            links[current_prof] = {}
            continue
        if current_prof:
            l_m = re.match(r"^      ([a-zA-Z0-9_-]+):", line)
            if l_m:
                cur_link = l_m.group(1)
                links[current_prof][cur_link] = {}
                continue
            mtu_m = re.match(r"^\s+mtu:\s*(\d+)", line)
            if mtu_m and cur_link:
                links[current_prof][cur_link]["mtu"] = int(mtu_m.group(1))
            netem_m = re.match(r"^\s+(delay|jitter|loss|rate):\s*[\"']?([^\"'\n]+)[\"']?", line)
            if netem_m and cur_link:
                links[current_prof][cur_link].setdefault("netem", {})[netem_m.group(1)] = netem_m.group(2)

if target_profile not in links:
    sys.exit(f"Unknown profile: {target_profile}. Available: {list(links.keys())}")

for link, cfg in links[target_profile].items():
    if "mtu" in cfg:
        subprocess.run(["wan/scripts/set-mtu.sh", link, str(cfg["mtu"])], check=True)
    if "netem" in cfg:
        args = [f"{k}={v}" for k, v in cfg["netem"].items()]
        subprocess.run(["wan/scripts/set-netem.sh", link] + args, check=True)
print(f"Applied profile: {target_profile}")
PY
    ;;
esac

# Flush route & PMTUD caches across nodes
for node in ce-a ce-b host-a1 host-b1; do
  if [[ "$(docker inspect -f '{{.State.Running}}' "$(ctr "$node")" 2>/dev/null)" == true ]]; then
    dexec "$node" ip route flush cache 2>/dev/null || true
  fi
done

echo "Profile $profile active."
