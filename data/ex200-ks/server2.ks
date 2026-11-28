# EX200 timed-sit STARTING state: helper node (server2).
# Destructive ONLY on /dev/vda. Provides NFS, HTTP repo skeleton, chrony, and student SSH.
# Do not use this Kickstart on STIG lab disks.
#
# student password is the published practice-exam password FoundryEX200!
# (sha-512 hash below). Operator SSH is labadmin (key only).
text
lang en_US.UTF-8
keyboard --vckeymap=us --xlayouts='us'
timezone America/New_York
network --bootproto=static --ip=192.168.50.12 --netmask=255.255.255.0 --gateway=192.168.50.1 --nameserver=192.168.50.1 --hostname=server2.example.com --device=link --activate --onboot=on
cdrom
rootpw --lock
user --name=labadmin --groups=wheel --lock
sshkey --username=labadmin "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBD71kQeyI6i2QxwksVVrkfu8K2F3zMx6F4MqE741wb0SKphK5vpZXNEAuygBY3jhUKH5RGXihqxo0MD936w+T9Y= zrc@omarchy"
user --name=student --groups=users --iscrypted --password="$6$53tS2qL0QB1GJQMY$M/vPYmOlZgl0W1I0uYtYveEi.lPLAHd6mMWBfFpP8JcFziJy5Zu/9HX3fCYXNUQTltdB3nrZvlYiQpAApvBpS/"
selinux --enforcing
firewall --enabled --service=ssh
services --enabled=sshd,chronyd,firewalld,nfs-server,httpd,qemu-guest-agent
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
nfs-utils
httpd
createrepo_c
tar
gzip
bzip2
vim-minimal
qemu-guest-agent
%end
%post --log=/root/ks-ex200-server2.log --erroronfail
set -eu
install -d -m 0755 /exports/public /var/www/html/repo /var/www/html/flatpak
printf 'EX200 helper NFS share\n' > /exports/public/README
restorecon -Rv /exports /var/www/html || true
cat >/etc/exports <<'EOF'
/exports/public 192.168.50.0/24(ro,sync,no_subtree_check)
EOF
exportfs -r || true
cat >/etc/chrony.conf <<'EOF'
local stratum 10
allow 192.168.50.0/24
driftfile /var/lib/chrony/drift
makestep 1.0 3
rtcsync
EOF
if command -v createrepo_c >/dev/null 2>&1; then
  createrepo_c /var/www/html/repo
fi
firewall-cmd --permanent --add-service=ssh
firewall-cmd --permanent --add-service=nfs
firewall-cmd --permanent --add-service=http
firewall-cmd --permanent --add-service=ntp || true
firewall-cmd --reload || true
systemctl enable --now nfs-server httpd chronyd sshd firewalld
%end
reboot --eject
