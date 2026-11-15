#!/usr/bin/env bash
# Check that this machine can run the lab. Changes nothing.
#   FAIL  the lab cannot start until this is fixed
#   WARN  the lab starts, but a feature will not work
#   INFO  for your information
# The exit status is 1 when anything failed, otherwise 0.
#
# Usage: check-host.sh
set -uo pipefail

# Overridable so the script can be tested; the defaults are the real locations.
OS_RELEASE=${OS_RELEASE:-/etc/os-release}
SYS_MODULE=${SYS_MODULE:-/sys/module}
IPV6_FLAG=${IPV6_FLAG:-/proc/sys/net/ipv6/conf/all/disable_ipv6}
MGMT_SUBNET=172.20.20.0/24 # keep in sync with wan/topology.clab.yml
MGMT_NETWORK=p4-mgmt

fails=0
warns=0

pass() { printf 'PASS  %s\n' "$1"; }
info() { printf 'INFO  %s\n' "$1"; }
# report <FAIL|WARN> <message> [hint...]
report() {
  local level=$1 msg=$2 h
  shift 2
  printf '%-5s %s\n' "$level" "$msg"
  for h in "$@"; do printf '      %s\n' "$h"; done
}
fail() {
  report FAIL "$@"
  fails=$((fails + 1))
}
warn() {
  report WARN "$@"
  warns=$((warns + 1))
}

# --- system ---------------------------------------------------------------
distro=other
pretty=unknown
if [[ -r $OS_RELEASE ]]; then
  ids=$(sed -n -E 's/^(ID|ID_LIKE)=//p' "$OS_RELEASE" | tr -d '"' | tr '\n' ' ')
  pretty=$(sed -n 's/^PRETTY_NAME=//p' "$OS_RELEASE" | tr -d '"')
  case " $ids " in
    *" arch "*) distro=arch ;;
    *" fedora "*) distro=fedora ;;
  esac
fi
info "system: ${pretty:-unknown}"

# --- Docker ---------------------------------------------------------------
docker_ok=0
if ! command -v docker >/dev/null 2>&1; then
  case $distro in
    arch) hint='sudo pacman -S docker docker-buildx && sudo systemctl enable --now docker.service' ;;
    fedora) hint='see the Fedora section of the README (docker-ce repository)' ;;
    *) hint='see https://docs.docker.com/engine/install/' ;;
  esac
  fail "Docker is not installed" "$hint"
elif docker_out=$(docker info 2>&1); then
  pass "Docker is installed and running"
  docker_ok=1
elif grep -qi 'permission denied' <<<"$docker_out"; then
  # shellcheck disable=SC2016  # $USER is meant literally, the reader runs it
  fail "Docker is installed, but your user may not use it" 'sudo usermod -aG docker "$USER"   then log out and back in'
else
  fail "Docker is installed, but the daemon is not running" "sudo systemctl enable --now docker"
fi

# --- Containerlab ---------------------------------------------------------
if ! command -v containerlab >/dev/null 2>&1; then
  case $distro in
    arch) hint='yay -S containerlab-bin   (AUR; the README shows a manual build)' ;;
    fedora) hint='see the Fedora section of the README (Containerlab repository)' ;;
    *) hint='see https://containerlab.dev/install/' ;;
  esac
  fail "Containerlab is not installed" "$hint"
elif clab_out=$(containerlab version 2>&1); then
  ver=$(sed -n -E 's/^ *version: *//p' <<<"$clab_out" | head -n 1)
  pass "Containerlab ${ver:-} is installed and runs"
else
  fail "Containerlab is installed but fails to run" \
    "On Fedora, a segmentation fault means SELinux blocks the binary:" \
    "  sudo setsebool -P selinuxuser_execmod 1   (README, Troubleshooting, has a narrower fix)"
fi

if command -v sudo >/dev/null 2>&1; then
  pass "sudo is available (the Makefile runs 'sudo containerlab')"
else
  warn "sudo is not installed" \
    "The Makefile runs 'sudo containerlab'. As root, or in the clab_admins group, use: make up CLAB=containerlab"
fi

# --- kernel ---------------------------------------------------------------
# Containers share the host kernel, so these modules must exist on the host.
module_ok() { [[ -d $SYS_MODULE/$1 ]] || modinfo "$1" >/dev/null 2>&1; }
check_module() {
  local mod=$1 feature=$2 hint
  if module_ok "$mod"; then
    pass "kernel module $mod ($feature)"
    return
  fi
  hint="sudo modprobe $mod   (if that fails right after a kernel update, reboot)"
  if [[ $mod == sch_netem && $distro == fedora ]]; then
    hint="sudo dnf install kernel-modules-extra && sudo modprobe sch_netem"
  fi
  warn "kernel module $mod is missing ($feature)" "$hint"
}
check_module sch_netem "delay and loss: set-netem.sh"
check_module wireguard "WireGuard"
check_module esp4 "IPsec ESP"
check_module xfrm_user "IPsec policies"

if [[ -r $IPV6_FLAG ]]; then
  if [[ $(<"$IPV6_FLAG") == 1 ]]; then
    warn "IPv6 is disabled on this host" \
      "Containerlab expects it enabled: sudo sysctl -w net.ipv6.conf.all.disable_ipv6=0"
  else
    pass "IPv6 is enabled"
  fi
fi

# --- things that need a working Docker -------------------------------------
if ((docker_ok)); then
  if docker image inspect p4-router p4-host >/dev/null 2>&1; then
    pass "lab images p4-router and p4-host are built"
  else
    info "lab images are not built yet: run make build"
  fi

  # Docker refuses to create the management network when another one overlaps it.
  ip2int() {
    local a b c d
    IFS=. read -r a b c d <<<"$1"
    echo $(((a << 24) + (b << 16) + (c << 8) + d))
  }
  overlaps() { # overlaps <a.b.c.d/len> <a.b.c.d/len>
    local len=$((${1#*/} < ${2#*/} ? ${1#*/} : ${2#*/}))
    (($(ip2int "${1%/*}") >> (32 - len) == $(ip2int "${2%/*}") >> (32 - len)))
  }
  conflicts=""
  mapfile -t net_ids < <(docker network ls -q 2>/dev/null)
  if ((${#net_ids[@]})); then
    while read -r name subnets; do
      [[ $name == "$MGMT_NETWORK" ]] && continue
      for s in $subnets; do
        [[ $s == */* && $s != *:* ]] || continue
        if overlaps "$s" "$MGMT_SUBNET"; then conflicts+="$name ($s) "; fi
      done
    done < <(docker network inspect -f '{{.Name}} {{range .IPAM.Config}}{{.Subnet}} {{end}}' "${net_ids[@]}" 2>/dev/null)
  fi
  if [[ -z $conflicts ]]; then
    pass "no Docker network overlaps the management subnet $MGMT_SUBNET"
  else
    warn "Docker network(s) overlap the management subnet $MGMT_SUBNET: ${conflicts% }" \
      "make up fails with 'Pool overlaps' while they exist. Stop what uses them" \
      "(for example docker compose down), or pick another subnet in wan/topology.clab.yml."
  fi
fi

# --- optional -------------------------------------------------------------
if command -v wireshark >/dev/null 2>&1; then
  pass "Wireshark is installed (optional)"
else
  case $distro in
    arch) pkg='sudo pacman -S wireshark-qt' ;;
    fedora) pkg='sudo dnf install wireshark' ;;
    *) pkg='install the wireshark package' ;;
  esac
  info "Wireshark not found (optional, to open captures): $pkg"
fi

echo
if ((fails > 0)); then
  echo "$fails problem(s) must be fixed before the lab can start."
  exit 1
elif ((warns > 0)); then
  echo "The lab can start. $warns warning(s): some features will not work until they are fixed."
else
  echo "All checks passed."
fi
