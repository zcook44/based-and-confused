# EX200 timed-sit STARTING state: candidate workstation (server1).
# Destructive ONLY on /dev/vda. Attach a second unused VirtIO disk as /dev/vdb (>=10 GiB)
# and leave it unpartitioned. Do not use this Kickstart on STIG lab disks.
#
# After install: snapshot, then sit the exam. Operator SSH is labadmin (key only).
# Root is locked so task 1 is boot-interrupt recovery. Do not use labadmin during the sit.
text
lang en_US.UTF-8
keyboard --vckeymap=us --xlayouts='us'
timezone America/New_York
network --bootproto=dhcp --device=link --activate --onboot=on --hostname=station.example.com
cdrom
rootpw --lock
user --name=labadmin --groups=wheel --lock
sshkey --username=labadmin "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBD71kQeyI6i2QxwksVVrkfu8K2F3zMx6F4MqE741wb0SKphK5vpZXNEAuygBY3jhUKH5RGXihqxo0MD936w+T9Y= zrc@omarchy"
selinux --enforcing
firewall --enabled --service=ssh
services --enabled=sshd,chronyd,firewalld,qemu-guest-agent
skipx
firstboot --disable
bootloader --location=mbr
ignoredisk --only-use=vda
zerombr
clearpart --all --initlabel --drives=vda
reqpart --add-boot
part pv.01 --fstype=lvmpv --size=1 --grow --ondisk=vda
volgroup rhel pv.01
logvol / --vgname=rhel --name=root --fstype=xfs --size=20480 --grow
logvol swap --vgname=rhel --name=swap --fstype=swap --size=2048
%packages
@^minimal-environment
openssh-server
openssh-clients
sudo
shadow-utils
python3
python3-dnf
python3-libselinux
chrony
firewalld
tuned
nfs-utils
autofs
podman
policycoreutils-python-utils
setools-console
tar
gzip
bzip2
vim-minimal
qemu-guest-agent
%end
reboot --eject
