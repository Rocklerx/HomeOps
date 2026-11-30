#!/bin/sh
# HomeOps test lab provisioning (runs as root inside the dedicated
# "HomeOpsTestLab" WSL distro). This lab is a disposable, isolated test
# environment: it is NOT one of the user's real servers.
set -eu
export DEBIAN_FRONTEND=noninteractive

log() { echo "[provision] $*"; }

log "apt update"
apt-get update -q

log "installing packages"
apt-get install -y -q --no-install-recommends \
  openssh-server systemd systemd-sysv dbus sudo procps iproute2 \
  ca-certificates coreutils util-linux findutils grep sed gawk \
  docker.io less nano vim-tiny \
  python3-minimal

log "configuring WSL boot (systemd)"
cat > /etc/wsl.conf <<'EOF'
[boot]
systemd=true

[user]
default=root

[network]
hostname=homeops-lab
generateHosts=true
EOF

log "creating test users"
id homeops >/dev/null 2>&1 || useradd -m -s /bin/bash homeops
echo 'homeops:homeops-lab-pass' | chpasswd
usermod -aG sudo,docker,systemd-journal homeops || true

id nopass >/dev/null 2>&1 || useradd -m -s /bin/bash nopass
echo 'nopass:nopass-lab-pass' | chpasswd
echo 'nopass ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/90-nopass
chmod 440 /etc/sudoers.d/90-nopass

id limited >/dev/null 2>&1 || useradd -m -s /bin/bash limited
echo 'limited:limited-lab-pass' | chpasswd

log "configuring sshd on port 2222"
mkdir -p /run/sshd
ssh-keygen -A
# The lab uses well-known test passwords, so sshd only listens on loopback.
# WSL forwards 127.0.0.1:2222 to Windows; nothing is reachable from the LAN.
cat > /etc/ssh/sshd_config.d/10-homeops-lab.conf <<'EOF'
Port 2222
ListenAddress 127.0.0.1
PasswordAuthentication yes
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitRootLogin no
UsePAM yes
Subsystem sftp internal-sftp
EOF
systemctl enable ssh.service 2>/dev/null || true
# Ubuntu 24.04 uses socket activation; make sure the socket listens on 2222 too.
mkdir -p /etc/systemd/system/ssh.socket.d
cat > /etc/systemd/system/ssh.socket.d/10-port.conf <<'EOF'
[Socket]
ListenStream=
ListenStream=127.0.0.1:2222
EOF

log "installing demo systemd unit"
cat > /etc/systemd/system/homeops-demo.service <<'EOF'
[Unit]
Description=HomeOps demo service (test lab)

[Service]
Type=simple
ExecStart=/bin/sh -c 'while true; do echo "homeops-demo heartbeat"; sleep 10; done'

[Install]
WantedBy=multi-user.target
EOF

log "enabling docker"
systemctl enable docker.service 2>/dev/null || true

log "done"
