#!/bin/sh
# Prints the state of the HomeOps test lab services.
echo "PID1=$(ps -p 1 -o comm=)"
echo "SYSTEM=$(systemctl is-system-running 2>&1)"
echo "SSH_SOCKET=$(systemctl is-active ssh.socket 2>&1) SSH=$(systemctl is-active ssh.service 2>&1)"
echo "DOCKER=$(systemctl is-active docker.service 2>&1)"
echo "DEMO=$(systemctl is-active homeops-demo.service 2>&1) ENABLED=$(systemctl is-enabled homeops-demo.service 2>&1)"
ss -ltn 2>/dev/null | grep -E ':(2222|22) ' || echo "no ssh listener"
ip -4 -o addr show eth0 2>/dev/null | awk '{print "IP=" $4}'
docker version --format 'DOCKER_VERSION={{.Server.Version}}' 2>&1 | head -1
echo "HOSTKEYS:"
for k in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf "$k"; done
