# HomeOps test lab

The integration tests (`test/integration/lab_test.dart`) run against a
disposable Linux system instead of real servers. On Windows the lab is a
separate WSL 2 distribution called `HomeOpsTestLab`. Your own WSL
distributions and your real servers are never touched.

## What the lab contains

| Item | Details |
|---|---|
| OS | Ubuntu 24.04.5 (official Ubuntu Base rootfs, SHA-256 checked) |
| SSH | OpenSSH 9.6p1 on `127.0.0.1:2222` only (loopback; WSL forwards it to Windows) |
| Users | `homeops` / `homeops-lab-pass` (sudo with password, `docker` and `systemd-journal` groups) |
| | `nopass` / `nopass-lab-pass` (passwordless sudo, not in the `docker` group) |
| | `limited` / `limited-lab-pass` (no extra rights) |
| systemd | `homeops-demo.service` (disabled, prints a heartbeat when started) |
| Docker | `lab-web` (busybox httpd with a health check, `127.0.0.1:8080`), `lab-worker` (prints ticks, has a `SECRET_TOKEN` env var), `lab-stopped` (created, never started) |

The passwords are deliberately weak test values, which is why every listener
is bound to loopback.

## Create it

Run from Windows (Python 3, WSL 2):

```
python testlab\create_lab.py
wsl -d HomeOpsTestLab -u root -- sh /mnt/c/<path-to>/HomeOps/testlab/provision.sh
wsl -d HomeOpsTestLab -u root -- sh /mnt/c/<path-to>/HomeOps/testlab/lab_docker.sh
```

`provision.sh` installs OpenSSH, Docker and the test users; `lab_docker.sh`
(re)creates the demo containers. `apply_loopback.sh` re-binds an older lab to
loopback.

WSL stops a distribution when nothing runs in it. Keep it running while
testing, for example with:

```
wsl -d HomeOpsTestLab -u root -- sh -c "exec sleep infinity"
```

## Run the tests

```
flutter test test/integration        # lab tests only
flutter test --exclude-tags lab      # everything else
```

When `127.0.0.1:2222` does not answer, the lab tests are reported as skipped.
`HOMEOPS_LAB_HOST` and `HOMEOPS_LAB_PORT` point the tests at a different lab
(the offline test that stops sshd needs `wsl.exe` and is skipped otherwise).

## Remove it

```
wsl --unregister HomeOpsTestLab
```

This deletes the lab's virtual disk.
