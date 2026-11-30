#!/bin/sh
# Creates demo containers in the HomeOps test lab (idempotent).
set -u
docker pull -q busybox:stable >/dev/null 2>&1 || docker pull busybox:stable
docker rm -f lab-web lab-worker lab-stopped >/dev/null 2>&1 || true
mkdir -p /srv/lab-web && echo '<h1>HomeOps lab</h1>' > /srv/lab-web/index.html
docker run -d --name lab-web --restart unless-stopped \
  --label com.docker.compose.project=homeops-lab \
  -v /srv/lab-web:/www:ro -p 127.0.0.1:8080:8080 \
  --health-cmd 'wget -q -O /dev/null http://127.0.0.1:8080/ || exit 1' --health-interval 5s \
  busybox:stable httpd -f -p 8080 -h /www
docker run -d --name lab-worker --restart unless-stopped \
  --label com.docker.compose.project=homeops-lab \
  -e SECRET_TOKEN=lab-secret-value \
  busybox:stable sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 2; done'
docker create --name lab-stopped busybox:stable true >/dev/null
docker ps -a --format '{{.Names}} {{.State}} {{.Status}}'
