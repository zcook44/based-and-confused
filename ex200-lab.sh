#!/usr/bin/env bash
# Launch the EX200 timed-sit lab (server1 + server2). Does not touch STIG menu VMs.
# Kickstarts erase NEW /dev/vda only. server1 also gets an empty vdb (>=10 GiB).
set +x
set -euo pipefail
umask 077

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly ISO="${EX200_ISO:-/scratch/iso/rhel-10.2-x86_64-dvd.iso}"
readonly VM_DIR="${EX200_VM_DIR:-/scratch/vms}"
readonly KERNEL_DIR="${EX200_KERNEL_DIR:-${VM_DIR}/.installer-kernels-ex200-rhel10}"
readonly NET_XML="${SCRIPT_DIR}/ex200-lab-network.xml"
readonly KS_DIR="${SCRIPT_DIR}/data/ex200-ks"
readonly URI="${EX200_VIRSH_URI:-qemu:///system}"
readonly -a VIRT_INSTALL=(/usr/bin/python3 /usr/sbin/virt-install)
readonly -a NODES=(ex200-server2 ex200-server1)

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
usage() {
  cat <<'HELP'
Usage: ex200-lab.sh [--dry-run] <check|up|start|stop|status|seed|snapshot>
  check     Read-only: DVD, network XML, tools, free space. No VMs.
  up        Define ex200-lab if needed; create missing VMs and start installers.
  start     Start already-defined VMs (never reinstall).
  stop      Graceful shutdown. Never deletes disks.
  status    libvirt state and disk paths.
  seed      After server2 is installed: copy lftp from the DVD into its HTTP repo.
  snapshot  Disk-only pre-sit snapshot (guests must shut off).
  --dry-run Print virt-install argv / virsh actions; do not write disks.

Disk warning: each Kickstart clears /dev/vda on a NEW qcow2. Refuses to reuse an existing disk.
Env: EX200_ISO EX200_VM_DIR EX200_KERNEL_DIR EX200_VIRSH_URI
HELP
}

virsh_c() { virsh -c "$URI" "$@"; }

iso_label() {
  local label=""
  if command -v blkid >/dev/null 2>&1; then
    label=$(blkid -o value -s LABEL -- "$ISO" 2>/dev/null || true)
  fi
  if [[ -z $label ]] && command -v xorriso >/dev/null 2>&1; then
    label=$(xorriso -indev "$ISO" -pvd_info 2>/dev/null | awk -F': ' '/^Volume id/{print $2; exit}' || true)
  fi
  [[ -n $label ]] || label='RHEL-10-2-BaseOS-x86_64'
  printf '%s\n' "$label"
}

verify_dvd() {
  [[ -f $ISO && ! -L $ISO && -r $ISO ]] || die "RHEL 10 full DVD not readable: $ISO"
  [[ -s $ISO ]] || die "ISO is empty: $ISO"
  command -v xorriso >/dev/null 2>&1 || die 'xorriso is required to inspect the DVD'
  local tmp
  tmp=$(mktemp)
  if ! xorriso -osirrox on -indev "$ISO" -extract /.treeinfo "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    die "No .treeinfo in $ISO (Boot ISO is not enough)"
  fi
  local ver
  if ! ver=$(python3 - "$tmp" "$SCRIPT_DIR" <<'PY'
import configparser, pathlib, sys
sys.path.insert(0, sys.argv[2])
from lab import inspect_treeinfo
text = pathlib.Path(sys.argv[1]).read_text()
inspect_treeinfo(text, "10")
cfg = configparser.ConfigParser(interpolation=None)
cfg.read_string(text)
print(cfg["general"]["version"].strip())
PY
  ); then
    rm -f -- "$tmp"
    die "Expected a RHEL 10 full DVD (BaseOS+AppStream); check $ISO"
  fi
  rm -f -- "$tmp"
  case "$ver" in
    10.*) ;;
    *) die "Expected RHEL 10 DVD, .treeinfo version=$ver" ;;
  esac
  xorriso -indev "$ISO" -ls /images/pxeboot 2>/dev/null | grep -q vmlinuz ||
    die "DVD missing /images/pxeboot/vmlinuz"
}

ensure_network() {
  virt-xml-validate "$NET_XML" network >/dev/null || die "Invalid $NET_XML"
  if virsh_c net-info ex200-lab >/dev/null 2>&1; then
    local active
    active=$(virsh_c net-info ex200-lab | awk '/^Active:/{print $2}')
    [[ $active == yes ]] || die 'ex200-lab network exists but is inactive (virsh net-start ex200-lab)'
    return
  fi
  ((dry_run)) && { printf 'Would define and start libvirt network ex200-lab\n'; return; }
  virsh_c net-define "$NET_XML" || die 'net-define ex200-lab failed'
  virsh_c net-start ex200-lab
  virsh_c net-autostart ex200-lab
}

ensure_kernels() {
  mkdir -p -- "$KERNEL_DIR"
  local leaf target
  for leaf in vmlinuz initrd.img; do
    target="$KERNEL_DIR/$leaf"
    if [[ ! -s $target ]]; then
      xorriso -osirrox on -indev "$ISO" -extract "/images/pxeboot/$leaf" "$target" >/dev/null 2>&1 ||
        die "Cannot extract $leaf from $ISO"
      chmod 644 -- "$target"
    fi
  done
}

disks_for() {
  local name=$1
  case "$name" in
    ex200-server1)
      disk_vda="$VM_DIR/ex200-server1.qcow2"
      disk_vdb="$VM_DIR/ex200-server1-vdb.qcow2"
      ks="$KS_DIR/server1.ks"
      memory=4096 cpus=2 vda_gb=30 ;;
    ex200-server2)
      disk_vda="$VM_DIR/ex200-server2.qcow2"
      disk_vdb=""
      ks="$KS_DIR/server2.ks"
      memory=2048 cpus=2 vda_gb=20 ;;
    *) die "Unknown node: $name" ;;
  esac
}

virt_command() {
  local name=$1 label=$2
  disks_for "$name"
  local ksname
  ksname=$(basename -- "$ks")
  local args="ip=dhcp inst.repo=cdrom inst.stage2=hd:LABEL=${label} inst.ks=file:/${ksname}"
  cmd=("${VIRT_INSTALL[@]}" --connect "$URI" --name "$name"
       --memory "$memory" --vcpus "$cpus"
       --disk "path=${disk_vda},size=${vda_gb},format=qcow2,bus=virtio")
  if [[ -n $disk_vdb ]]; then
    cmd+=(--disk "path=${disk_vdb},size=12,format=qcow2,bus=virtio")
  fi
  cmd+=(--disk "path=${ISO},device=cdrom,readonly=on"
       --network network=ex200-lab,model=virtio --graphics spice
       --osinfo rhel10.2 --boot uefi
       --install "kernel=${KERNEL_DIR}/vmlinuz,initrd=${KERNEL_DIR}/initrd.img,kernel_args=${args}"
       --initrd-inject "$ks" --noautoconsole --wait 0)
}

wait_ga() {
  local name=$1 n=0
  while ((n < 90)); do
    if virsh_c qemu-agent-command "$name" '{"execute":"guest-ping"}' >/dev/null 2>&1; then
      return 0
    fi
    sleep 2
    ((n+=1)) || true
  done
  die "qemu-guest-agent did not answer on $name"
}

main() {
  dry_run=0
  if [[ ${1:-} == --dry-run ]]; then dry_run=1; shift; fi
  [[ $# -eq 1 ]] || { usage >&2; exit 2; }
  local action=$1
  case "$action" in check|up|start|stop|status|seed|snapshot) ;; *) usage >&2; exit 2 ;; esac
  [[ -x ${VIRT_INSTALL[1]} ]] || die "virt-install not found: ${VIRT_INSTALL[1]}"
  [[ -f ${KS_DIR}/server1.ks && -f ${KS_DIR}/server2.ks ]] || die "Kickstarts missing under $KS_DIR"
  [[ -f $NET_XML ]] || die "Missing $NET_XML"

  if [[ $action == check || $action == seed ]]; then
    verify_dvd
  fi
  if [[ $action == up ]] && (( ! dry_run )); then
    verify_dvd
  fi
  if [[ $action == check ]]; then
    virt-xml-validate "$NET_XML" network
    command -v virsh >/dev/null || die 'virsh not found'
    printf 'DVD %s\nlabel %s\nnetwork XML ok\n' "$ISO" "$(iso_label)"
    return 0
  fi

  if [[ $action == up ]]; then
    ensure_network
    if (( ! dry_run )); then
      mkdir -p -- "$VM_DIR"
      exec 9>"$VM_DIR/.ex200-lab.lock"
      flock -n 9 || die 'Another EX200 bootstrap is running'
      ensure_kernels
    fi
    local name
    for name in "${NODES[@]}"; do
      disks_for "$name"
      if virsh_c dominfo "$name" >/dev/null 2>&1; then
        local state
        state=$(virsh_c domstate "$name")
        if [[ $state == 'shut off' ]]; then
          if ((dry_run)); then printf 'Would start %s\n' "$name"
          else virsh_c start "$name"; fi
        else printf '%s already %s\n' "$name" "$state"; fi
        continue
      fi
      [[ ! -e $disk_vda && ! -L $disk_vda ]] || die "Refusing to overwrite orphan disk: $disk_vda"
      if [[ -n $disk_vdb ]]; then
        [[ ! -e $disk_vdb && ! -L $disk_vdb ]] || die "Refusing to overwrite orphan disk: $disk_vdb"
      fi
      virt_command "$name" "$(iso_label)"
      if ((dry_run)); then
        printf '%q ' "${cmd[@]}"; printf '\n'
      else
        "${cmd[@]}"
        virsh_c dominfo "$name" >/dev/null || die "virt-install did not define $name"
        printf 'Started installer for %s. Kickstart erases NEW /dev/vda.\n' "$name"
      fi
    done
    return 0
  fi

  local name
  for name in "${NODES[@]}"; do
    case "$action" in
      status)
        disks_for "$name"
        local state
        state=$(virsh_c domstate "$name" 2>/dev/null || true)
        printf '%-16s %-12s %s %s\n' "$name" "${state:-absent}" "$disk_vda" "${disk_vdb:-}" ;;
      start|stop)
        virsh_c dominfo "$name" >/dev/null 2>&1 || die "VM not defined: $name (use up)"
        local state
        state=$(virsh_c domstate "$name")
        if [[ $action == start && $state == 'shut off' ]]; then
          if ((dry_run)); then printf 'Would start %s\n' "$name"; else virsh_c start "$name"; fi
        elif [[ $action == stop && $state == running ]]; then
          if ((dry_run)); then printf 'Would shut down %s\n' "$name"; else virsh_c shutdown "$name" --mode agent || virsh_c shutdown "$name"; fi
        else printf '%s already %s\n' "$name" "$state"; fi ;;
    esac
  done

  if [[ $action == seed ]]; then
    ((dry_run)) && { printf 'Would run: python3 scripts/ex200-grade.py seed\n'; return 0; }
    virsh_c domstate ex200-server2 | grep -qx running || die 'ex200-server2 is not running'
    wait_ga ex200-server2
    python3 "${SCRIPT_DIR}/scripts/ex200-grade.py" seed
    return 0
  fi

  if [[ $action == snapshot ]]; then
    for name in "${NODES[@]}"; do
      local state
      state=$(virsh_c domstate "$name" 2>/dev/null || die "VM not defined: $name")
      [[ $state == 'shut off' ]] || die "$name must be shut off for a disk-only snapshot (./ex200-lab.sh stop)"
    done
    local snap=pre-sit-$(date +%Y%m%d-%H%M%S)
    for name in "${NODES[@]}"; do
      if ((dry_run)); then
        printf 'Would snapshot %s as %s\n' "$name" "$snap"
        continue
      fi
      python3 "${SCRIPT_DIR}/scripts/ex200-grade.py" snapshot --vm "$name" --name "$snap"
    done
  fi
}

main "$@"
