#!/bin/sh
# Captures real command output from the HomeOps test lab for parser tests.
OUT="${HOMEOPS_FIXTURES:-$(cd "$(dirname "$0")/../test/fixtures" && pwd)}"
mkdir -p "$OUT"
export LC_ALL=C

metrics() {
echo '@@homeops 1'
echo '@@uptime'; cat /proc/uptime 2>/dev/null
echo '@@loadavg'; cat /proc/loadavg 2>/dev/null
echo '@@stat'; grep '^cpu' /proc/stat 2>/dev/null
echo '@@meminfo'; grep -E '^(MemTotal|MemFree|MemAvailable|Buffers|Cached|SReclaimable|SwapTotal|SwapFree):' /proc/meminfo 2>/dev/null
echo '@@netdev'; tail -n +3 /proc/net/dev 2>/dev/null
echo '@@diskstats'; cat /proc/diskstats 2>/dev/null
echo '@@df'; df -P -B1 -T -l -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs -x ramfs 2>/dev/null
echo '@@netmounts'; grep -E ' (nfs|nfs4|cifs|smb3|smbfs|fuse\.sshfs|fuse\.rclone|glusterfs|ceph) ' /proc/mounts 2>/dev/null
echo '@@removable'; for d in /sys/block/*; do [ -r "$d/removable" ] && printf '%s %s\n' "${d##*/}" "$(cat "$d/removable" 2>/dev/null)"; done 2>/dev/null
echo '@@usb'; for l in /dev/disk/by-id/usb-*; do [ -e "$l" ] && readlink -f "$l"; done 2>/dev/null
echo '@@thermal'; for z in /sys/class/thermal/thermal_zone*; do [ -r "$z/temp" ] && printf '%s %s\n' "$(tr ' ' '_' < "$z/type" 2>/dev/null)" "$(cat "$z/temp" 2>/dev/null)"; done 2>/dev/null
echo '@@hwmon'; for h in /sys/class/hwmon/hwmon*; do n=$(tr ' ' '_' < "$h/name" 2>/dev/null); for t in "$h"/temp*_input; do [ -r "$t" ] || continue; l=$(tr ' ' '_' < "${t%_input}_label" 2>/dev/null); printf '%s %s %s\n' "${n:-hwmon}" "${l:-$(basename "$t" _input)}" "$(cat "$t" 2>/dev/null)"; done; done 2>/dev/null
echo '@@ipaddr'; ip -o addr show 2>/dev/null
echo '@@procs'; ls -d /proc/[0-9]* 2>/dev/null | wc -l
echo '@@end'
}

metrics > "$OUT/lab_metrics_1.txt"
sleep 2
metrics > "$OUT/lab_metrics_2.txt"

{
echo '@@hostname'; hostname 2>/dev/null || cat /proc/sys/kernel/hostname 2>/dev/null
echo '@@os'; ( . /etc/os-release 2>/dev/null && echo "$PRETTY_NAME" )
echo '@@kernel'; uname -r 2>/dev/null
echo '@@arch'; uname -m 2>/dev/null
echo '@@lscpu'; lscpu 2>/dev/null | grep -E '^(Model name|Socket\(s\)|Core\(s\) per socket|Thread\(s\) per core|CPU\(s\)):'
echo '@@cpuinfo'; grep -m1 -E '^(model name|Hardware|Model)[[:space:]]*:' /proc/cpuinfo 2>/dev/null
echo '@@nproc'; nproc 2>/dev/null
echo '@@dmi'; for f in sys_vendor product_name board_vendor board_name bios_version; do printf '%s=%s\n' "$f" "$(cat /sys/class/dmi/id/$f 2>/dev/null)"; done
echo '@@dtmodel'; [ -r /proc/device-tree/model ] && tr -d '\000' < /proc/device-tree/model; echo
echo '@@virt'; systemd-detect-virt 2>/dev/null
echo '@@docker'; command -v docker >/dev/null 2>&1 && echo yes || echo no
echo '@@systemd'; [ -d /run/systemd/system ] && echo yes || echo no
echo '@@tailscale'; ip -o addr show dev tailscale0 2>/dev/null
echo '@@btime'; grep '^btime' /proc/stat 2>/dev/null
echo '@@end'
} > "$OUT/lab_static.txt"

# Reference values for accuracy checks
{ free -b; echo; df -P -B1 /; echo; nproc; } > "$OUT/lab_reference.txt"

docker ps -a --no-trunc --format '{{json .}}' > "$OUT/lab_docker_ps.txt"
ids=$(docker ps -aq --no-trunc)
docker inspect --format '{{.Id}}|{{.RestartCount}}|{{with index .State "Health"}}{{.Status}}{{end}}|{{.State.StartedAt}}|{{.State.Status}}' $ids > "$OUT/lab_docker_inspect.txt"
docker stats --no-stream --no-trunc --format '{{json .}}' > "$OUT/lab_docker_stats.txt"
docker inspect "$(docker ps -aq --no-trunc --filter name=lab-worker)" > "$OUT/lab_docker_inspect_full.json"

SYSTEMD_COLORS=0 systemctl list-units --type=service --all --no-legend --no-pager --plain > "$OUT/lab_systemctl.txt" 2>/dev/null
echo '@@files' >> "$OUT/lab_systemctl.txt"
SYSTEMD_COLORS=0 systemctl list-unit-files --type=service --no-legend --no-pager >> "$OUT/lab_systemctl.txt" 2>/dev/null

# Test keys for credential tests (never used outside the lab)
KEYS="$OUT/keys"
mkdir -p "$KEYS"
rm -f "$KEYS"/*
ssh-keygen -q -t ed25519 -N '' -C 'lab-ed25519' -f "$KEYS/id_ed25519"
ssh-keygen -q -t ed25519 -N 'lab-passphrase' -C 'lab-ed25519-enc' -f "$KEYS/id_ed25519_enc"
ssh-keygen -q -t rsa -b 3072 -m PEM -N '' -C 'lab-rsa-pem' -f "$KEYS/id_rsa_pem"
ssh-keygen -q -t ecdsa -b 256 -N '' -C 'lab-ecdsa' -f "$KEYS/id_ecdsa"
for k in "$KEYS"/*.pub; do ssh-keygen -lf "$k"; done > "$KEYS/fingerprints.txt"
chmod 644 "$KEYS"/*
echo CAPTURE_DONE
