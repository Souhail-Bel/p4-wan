# Shared helpers for the lab scripts. Source this file; do not run it.

LAB=${LAB:-p4wan}
LINKS="access-a core access-b"

# ctr <node>: container name of a lab node
ctr() { echo "clab-${LAB}-$1"; }

die() { echo "$(basename "$0"): $*" >&2; exit 1; }

# dexec <node> <command...>: run a command inside a node
dexec() {
  local node=$1
  shift
  docker exec "$(ctr "$node")" "$@"
}

require_running() {
  [[ "$(docker inspect -f '{{.State.Running}}' "$(ctr "$1")" 2>/dev/null)" == true ]] \
    || die "$1 is not running (start the lab with: make up)"
}

# resolve_link <name>: sets A_NODE, A_IF, B_NODE, B_IF in the caller's shell
# and checks that both nodes are running. Keep in sync with wan/topology.clab.yml.
# shellcheck disable=SC2034  # the scripts that source this file read the variables
resolve_link() {
  case "$1" in
    access-a) A_NODE=ce-a   A_IF=eth2 B_NODE=isp1 B_IF=eth1 ;;
    core)     A_NODE=isp1   A_IF=eth2 B_NODE=isp2 B_IF=eth1 ;;
    access-b) A_NODE=isp2   A_IF=eth2 B_NODE=ce-b B_IF=eth2 ;;
    *) die "unknown link '$1' (use: $LINKS)" ;;
  esac
  require_running "$A_NODE"
  require_running "$B_NODE"
}
