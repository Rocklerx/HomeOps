#!/bin/sh
# Re-binds the lab's network listeners to loopback on an existing lab
# (provision.sh and lab_docker.sh already do this for new labs).
set -u
echo "== before"; ss -ltn
grep -q '^ListenAddress 127.0.0.1' /etc/ssh/sshd_config.d/10-homeops-lab.conf ||
  sed -i 's/^Port 2222$/Port 2222\nListenAddress 127.0.0.1/' /etc/ssh/sshd_config.d/10-homeops-lab.conf
printf '[Socket]\nListenStream=\nListenStream=127.0.0.1:2222\n' > /etc/systemd/system/ssh.socket.d/10-port.conf
systemctl daemon-reload
systemctl stop ssh.service ssh.socket
systemctl start ssh.socket
sh "$(dirname "$0")/lab_docker.sh"
sleep 2
echo "== after"; ss -ltn
echo "APPLY_DONE"
