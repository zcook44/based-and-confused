#!/usr/bin/env python3
"""Grade the Foundry EX200 timed sit (or seed/snapshot helpers for ex200-lab.sh).

Default: qemu-guest-agent on ex200-server1 (no exam password on the host).
Reboot the guest yourself before grading.
"""
from __future__ import annotations

import argparse
import base64
import json
import os
import subprocess
import sys
import time

URI = os.environ.get("EX200_VIRSH_URI", "qemu:///system")
ISO = os.environ.get("EX200_ISO", "/scratch/iso/rhel-10.2-x86_64-dvd.iso")
PASS = 193
TOTAL = 275


def virsh(*args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(
        ["virsh", "-c", URI, *args],
        check=check,
        capture_output=True,
        text=True,
    )


def ga(vm: str, payload: dict) -> dict:
    raw = virsh("qemu-agent-command", vm, json.dumps(payload)).stdout
    return json.loads(raw)


def guest_exec(vm: str, script: str, timeout: int = 60) -> tuple[int, str, str]:
    started = ga(
        vm,
        {
            "execute": "guest-exec",
            "arguments": {
                "path": "/bin/bash",
                "arg": ["-lc", script],
                "capture-output": True,
            },
        },
    )
    pid = started["return"]["pid"]
    deadline = time.time() + timeout
    while time.time() < deadline:
        st = ga(vm, {"execute": "guest-exec-status", "arguments": {"pid": pid}})
        ret = st["return"]
        if ret.get("exited"):
            def dec(key: str) -> str:
                data = ret.get(key) or ""
                return base64.b64decode(data).decode("utf-8", "replace") if data else ""

            return int(ret.get("exitcode", 1)), dec("out-data"), dec("err-data")
        time.sleep(0.2)
    raise SystemExit(f"guest-exec timed out on {vm}")


CHECKS: list[tuple[int, str, str]] = [
    (
        15,
        "1. Root recovery",
        r"""set -e
passwd -S root | awk '{exit !($2=="P")}'
""",
    ),
    (
        10,
        "2. Identity",
        r"""set -e
[[ $(hostname) == server1.example.com ]]
getent hosts server1 | grep -q 192.168.50.11
getent hosts server2 | grep -q 192.168.50.12
""",
    ),
    (
        15,
        "3. Network",
        r"""set -e
ip -4 addr show | grep -q '192.168.50.11/24'
ip -6 addr show | grep -q '2001:db8:50::11/64'
ip -4 route | grep -q 'default via 192.168.50.1'
""",
    ),
    (
        20,
        "4. Users and groups",
        r"""set -e
getent group consultants >/dev/null
id -nG natasha | grep -qw consultants
id -nG natasha | grep -qw wheel
id -nG harry | grep -qw consultants
id -nG harry | grep -qw wheel
! id -nG sarah | grep -qw consultants
getent passwd sarah | grep -Eq 'nologin|false'
chage -l natasha | grep -q 'Maximum number of days between password change.*30'
passwd -S natasha | grep -Eq '^natasha P'
passwd -S harry | grep -Eq '^harry P'
""",
    ),
    (
        10,
        "5. Privileged access",
        r"""set -e
sudo -lU natasha 2>/dev/null | grep -q NOPASSWD
""",
    ),
    (
        10,
        "6. Default permissions",
        r"""set -e
grep -E '^UMASK[[:space:]]+027' /etc/login.defs
""",
    ),
    (
        10,
        "7. SSH keys",
        r"""set -e
sudo -u natasha -H ssh -o BatchMode=yes -o StrictHostKeyChecking=no -o ConnectTimeout=8 \
  student@192.168.50.12 true
""",
    ),
    (
        10,
        "8. Find + archive",
        r"""set -e
test -s /root/usr-root-022.txt
file /root/usr-root-022.tar.bz2 | grep -qi bzip
""",
    ),
    (
        15,
        "9. Script",
        r"""set -e
test -x /usr/local/bin/userchk.sh
out=$(/usr/local/bin/userchk.sh natasha consultants); test "$out" = OK
/usr/local/bin/userchk.sh natasha consultants >/dev/null; test $? -eq 0
set +e
/usr/local/bin/userchk.sh sarah consultants >/dev/null
rc=$?
set -e
test "$rc" -eq 2
""",
    ),
    (
        15,
        "10. Software",
        r"""set -e
dnf repolist --enabled 2>/dev/null | grep -qi foundry-base
rpm -q lftp >/dev/null
""",
    ),
    (
        10,
        "11. Tuning + journal",
        r"""set -e
tuned-adm active | grep -q throughput-performance
test -d /var/log/journal
find /var/log/journal -type f | grep -q .
""",
    ),
    (
        10,
        "12. Chrony",
        r"""set -e
grep -RqsE '^[[:space:]]*(server|pool)[[:space:]]+server2\.example\.com' /etc/chrony.conf /etc/chrony.d || \
  chronyc sources | grep -q server2
""",
    ),
    (
        15,
        "13. Cron + systemd timer",
        r"""set -e
crontab -u natasha -l | grep -qE '23[[:space:]]+5[[:space:]]+\*[[:space:]]+\*[[:space:]]+[1-5].*echo backup'
systemctl is-enabled foundry-cleanup.timer | grep -qx enabled
test -x /usr/local/sbin/foundry-cleanup.sh
""",
    ),
    (
        25,
        "14. GPT + LVM + XFS",
        r"""set -e
findmnt -n -o FSTYPE /data | grep -qx xfs
findmnt -n -o SOURCE /data | grep -q lvdata
grep -E '[^#].*/data' /etc/fstab | grep -q UUID=
vgs vgdata >/dev/null
""",
    ),
    (
        10,
        "15. Swap",
        r"""set -e
swapon --show | grep -q lvswap
grep -E '[^#].*swap' /etc/fstab | grep -q .
""",
    ),
    (
        10,
        "16. Extend",
        r"""set -e
# 3 GiB ± 200 MiB after +1 GiB grow
bytes=$(lvs --noheadings --units b -o lv_size vgdata/lvdata | tr -dc '0-9')
test "$bytes" -ge 2800000000
test "$bytes" -le 3400000000
""",
    ),
    (
        15,
        "17. autofs + NFS",
        r"""set -e
systemctl is-enabled autofs | grep -qx enabled
timeout 8 ls /mnt/remote/public >/dev/null
""",
    ),
    (
        15,
        "18. firewalld",
        r"""set -e
firewall-cmd --get-default-zone | grep -qx public
firewall-cmd --list-services | grep -qw ssh
firewall-cmd --list-services | grep -qw nfs
firewall-cmd --list-ports | grep -qw 82/tcp
""",
    ),
    (
        20,
        "19. SELinux",
        r"""set -e
getenforce | grep -qx Enforcing
grep -qx enforcing /etc/selinux/config || grep -Eq '^SELINUX=enforcing' /etc/selinux/config
ls -Zd /data/web | grep -q httpd_sys_content_t
semanage port -l | grep http_port_t | grep -qw 82
getsebool httpd_can_network_connect | grep -q ' on$'
""",
    ),
    (
        15,
        "20. Container",
        r"""set -e
loginctl show-user natasha | grep -qx Linger=yes
sudo -u natasha -H podman ps -a --format '{{.Names}}' | grep -qx foundry-ubi
""",
    ),
]


def grade(vm: str) -> int:
    ga(vm, {"execute": "guest-ping"})
    scored = 0
    rows = []
    for pts, name, script in CHECKS:
        try:
            rc, out, err = guest_exec(vm, script)
            ok = rc == 0
        except Exception as exc:  # noqa: BLE001 — report and continue
            ok = False
            err = str(exc)
            out = ""
        scored += pts if ok else 0
        mark = "PASS" if ok else "FAIL"
        rows.append((name, pts, mark, (err or out).strip().splitlines()[:2]))
        print(f"{name:<28} {pts:>3}  {mark}")
        if not ok and (err or out):
            detail = " | ".join((err or out).strip().splitlines()[:2])
            print(f"    {detail[:200]}")
    print(f"{'TOTAL':<28} {scored:>3} / {TOTAL}  {'PASS' if scored >= PASS else 'FAIL'}")
    return 0 if scored >= PASS else 2


def seed(vm: str = "ex200-server2") -> None:
    ga(vm, {"execute": "guest-ping"})
    iso = ISO
    if not os.path.isfile(iso):
        raise SystemExit(f"DVD not readable: {iso}")
    # Prefer attaching as a CD-ROM; ignore if already present.
    subprocess.run(
        ["virsh", "-c", URI, "attach-disk", vm, iso, "sda", "--type", "cdrom", "--mode", "readonly", "--live"],
        check=False,
        capture_output=True,
        text=True,
    )
    script = r"""
set -euo pipefail
mkdir -p /mnt/dvd /var/www/html/repo
if ! findmnt /mnt/dvd >/dev/null 2>&1; then
  mount -o ro /dev/sr0 /mnt/dvd 2>/dev/null || mount -o ro /dev/sda /mnt/dvd
fi
test -f /mnt/dvd/.treeinfo
shopt -s nullglob
rpms=(/mnt/dvd/AppStream/Packages/lftp-*.rpm /mnt/dvd/BaseOS/Packages/lftp-*.rpm)
((${#rpms[@]} > 0))
cp -n -- "${rpms[@]}" /var/www/html/repo/
createrepo_c /var/www/html/repo
restorecon -Rv /var/www/html/repo >/dev/null || true
ls /var/www/html/repo/lftp-*.rpm
"""
    rc, out, err = guest_exec(vm, script, timeout=120)
    sys.stdout.write(out)
    if rc != 0:
        sys.stderr.write(err)
        raise SystemExit(f"seed failed (exit {rc})")
    print("seeded HTTP repo on", vm)


def snapshot(vm: str, name: str) -> None:
    state = virsh("domstate", vm).stdout.strip()
    if state != "shut off":
        raise SystemExit(f"{vm} must be shut off (state={state})")
    blk = virsh("domblklist", vm, "--details").stdout.splitlines()
    specs: list[str] = []
    for line in blk[2:]:
        parts = line.split()
        if len(parts) < 4:
            continue
        _kind, device, target, _source = parts[0], parts[1], parts[2], parts[3]
        if device == "disk":
            specs += [f"{target},snapshot=internal"]
        elif device == "cdrom":
            specs += [f"{target},snapshot=no"]
    if not specs:
        raise SystemExit(f"no disks on {vm}")
    args = ["snapshot-create-as", vm, "--name", name, "--disk-only", "--atomic"]
    for spec in specs:
        args += ["--diskspec", spec]
    virsh(*args)
    print(f"snapshot {name} on {vm}")


def main() -> int:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("action", nargs="?", default="grade", choices=("grade", "seed", "snapshot", "ping"))
    p.add_argument("--vm", default="")
    p.add_argument("--name", default="")
    args = p.parse_args()
    if args.action == "grade":
        return grade(args.vm or "ex200-server1")
    if args.action == "ping":
        ga(args.vm or "ex200-server1", {"execute": "guest-ping"})
        print("guest-agent ok")
        return 0
    if args.action == "seed":
        seed(args.vm or "ex200-server2")
        return 0
    if args.action == "snapshot":
        if not args.vm or not args.name:
            raise SystemExit("snapshot requires --vm and --name")
        snapshot(args.vm, args.name)
        return 0
    raise SystemExit(2)


if __name__ == "__main__":
    raise SystemExit(main())
