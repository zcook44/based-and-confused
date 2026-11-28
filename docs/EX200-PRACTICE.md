# EX200 timed-sit lab (RHEL 10)

Separate from the eight-node STIG menu. These Kickstarts build the **starting**
state of the Foundry EX200 practice sit in Windshift (`EX200 timed sit (Foundry)`).

> **Disk warning:** each Kickstart clears **only `/dev/vda`**. Attach a new
> disposable VirtIO disk. `server1` also needs a second unused disk (`vdb`, ≥10 GiB)
> that the installer must not touch.

## Nodes

| Guest | KS | vda | extra disk | Address |
|---|---|---|---|---|
| server1 (you work here) | `data/ex200-ks/server1.ks` | 30 GiB | **vdb ≥ 10 GiB, empty** | DHCP on `192.168.50.0/24`, hostname `station.example.com` |
| server2 (helper) | `data/ex200-ks/server2.ks` | 20 GiB | none | `192.168.50.12` `server2.example.com` |

Starting state matches the exam paper:

- server1: root locked (task 1 is boot recovery), no exam users, no `/data`, `vdb` unused
- server2: NFS `/exports/public` (ro to `192.168.50.0/24`), HTTP repo skeleton at
  `http://server2.example.com/repo`, chrony serving the subnet, user `student`
  password `FoundryEX200!`

Operator login on both: **labadmin**, key-only (same ECDSA key as the STIG menu
nodes). Do not use labadmin during the timed sit.

## Network (once)

Does not replace `stig-lab`. Validate, then define:

```sh
virt-xml-validate ex200-lab-network.xml network
sudo virsh -c qemu:///system net-define ex200-lab-network.xml
sudo virsh -c qemu:///system net-start ex200-lab
sudo virsh -c qemu:///system net-autostart ex200-lab
```

Subnet `192.168.50.0/24`, bridge `virbr-ex200`, DHCP `.100`–`.149`, gateway `.1`.

## Install

RHEL **10 full DVD** (not Boot ISO), e.g. `/scratch/iso/rhel-10.2-x86_64-dvd.iso`.
Serve the Kickstart over HTTP or `--initrd-inject`. Example:

```sh
# server2 first
sudo virt-install --name ex200-server2 --memory 2048 --vcpus 2 \
  --disk path=/scratch/vms/ex200-server2.qcow2,size=20,bus=virtio \
  --network network=ex200-lab,model=virtio \
  --location /scratch/iso/rhel-10.2-x86_64-dvd.iso \
  --initrd-inject data/ex200-ks/server2.ks \
  --extra-args 'inst.ks=file:/server2.ks inst.stage2=hd:LABEL=RHEL-10-2-0-BaseOS-x86_64' \
  --osinfo rhel10.2 --noautoconsole

# server1 — two disks; installer uses only vda
sudo qemu-img create -f qcow2 /scratch/vms/ex200-server1.qcow2 30G
sudo qemu-img create -f qcow2 /scratch/vms/ex200-server1-vdb.qcow2 12G
sudo virt-install --name ex200-server1 --memory 4096 --vcpus 2 \
  --disk path=/scratch/vms/ex200-server1.qcow2,bus=virtio \
  --disk path=/scratch/vms/ex200-server1-vdb.qcow2,bus=virtio \
  --network network=ex200-lab,model=virtio \
  --location /scratch/iso/rhel-10.2-x86_64-dvd.iso \
  --initrd-inject data/ex200-ks/server1.ks \
  --extra-args 'inst.ks=file:/server1.ks inst.stage2=hd:LABEL=RHEL-10-2-0-BaseOS-x86_64' \
  --osinfo rhel10.2 --noautoconsole
```

Confirm `inst.stage2` LABEL against **this** DVD (`file -s` / `.treeinfo`). A dry-run
is XML only; it is not an installed guest.

## Seed the RPM repo (server2)

Kickstart creates an empty `createrepo_c` tree. Copy `lftp` from the DVD:

```sh
# on server2, DVD mounted at /mnt/dvd
sudo DVD=/mnt/dvd REPO_DIR=/var/www/html/repo ./scripts/ex200-seed-repo.sh
```

Flatpak remote `http://server2.example.com/flatpak` may stay empty; the sit says
not to fail the rest of the exam if it is.

## Bootstrap

```sh
cd /home/zrc/git/based-and-confused
./ex200-lab.sh check
./ex200-lab.sh --dry-run up    # argv only; no disks
./ex200-lab.sh up              # defines ex200-lab, installs both guests
# wait until qemu-guest-agent answers (first boot after Anaconda)
./ex200-lab.sh seed            # copies lftp from the DVD into server2's HTTP repo
./ex200-lab.sh stop
./ex200-lab.sh snapshot        # disk-only pre-sit checkpoint; guests must be off
./ex200-lab.sh start
```

Default DVD: `EX200_ISO=/scratch/iso/rhel-10.2-x86_64-dvd.iso`. Disks: `/scratch/vms/ex200-server*.qcow2`. Existing disks are **not** overwritten.

## Grade (after you reboot server1)

Uses qemu-guest-agent as root. No exam password on the host.

```sh
python3 scripts/ex200-grade.py ping
python3 scripts/ex200-grade.py          # 20 checks, 275 pts, pass 193 (70%)
```

This lab is **not** STIG-compliant and must not share disks with `rhel10-node*`.
