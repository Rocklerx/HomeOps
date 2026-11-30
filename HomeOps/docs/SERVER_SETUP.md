# Preparing a server for HomeOps

HomeOps needs nothing on a server except an SSH server and a user account.
This page lists what each feature needs and how to set it up. Commands are
for Debian/Ubuntu; other distributions use their own package manager.

## 1. SSH access

```
sudo apt install openssh-server
sudo systemctl enable --now ssh
```

Use a normal user account (HomeOps works with any user name). Key
authentication is recommended:

1. In HomeOps open **Settings → SSH keys → Generate Ed25519 key**, or import
   an existing private key (OpenSSH, PEM RSA or EC; passphrases are
   supported).
2. Add the server in HomeOps with **Password** authentication first, connect,
   then edit the server, choose the key and use **Install key on server**. HomeOps
   appends the public key to `~/.ssh/authorized_keys` (like `ssh-copy-id`) and
   sets the permissions to 700/600.
3. Switch the server to **SSH key** authentication. Once key login works you
   may disable password login on the server (`PasswordAuthentication no` in
   `/etc/ssh/sshd_config`).

On the first connection HomeOps shows the server's host key fingerprint.
Compare it with the output of this command on the server before you trust it:

```
ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
```

## 2. Addresses (LAN and Tailscale)

Give each server its LAN address and its Tailscale address or MagicDNS name
(for example `homeserver.tailnet-name.ts.net`) as primary and alternate
addresses. HomeOps tries them in order, starting with the one that worked
last, so the same entry works at home and away. Because identity is checked
with the host key, a server that gets a new LAN IP is still recognised.

Keep SSH reachable only from your LAN and tailnet. Do not forward port 22 from
your router to the internet.

## 3. Monitoring

Works for any user without extra rights. HomeOps reads `/proc`, `/sys` and
`df` once per poll (every 15 s by default, every 3 s while a server's detail
page is open). Temperatures appear when the kernel exposes sensors under
`/sys/class/hwmon` or `/sys/class/thermal` (for example the `coretemp`,
`k10temp`, `nvme` or `drivetemp` drivers). No package such as lm-sensors is
required.

## 4. Docker

Either:

- add the user to the `docker` group: `sudo usermod -aG docker <user>`, then
  log out and in again. Note that membership of the `docker` group is
  equivalent to root access on that server; or
- leave the group alone and enable sudo for the server in HomeOps (step 5).
  HomeOps then runs the docker commands through sudo.

The Docker socket is never exposed or forwarded; HomeOps runs the `docker`
command over SSH.

## 5. Services (systemd) and other privileged actions

Starting, stopping, enabling and disabling services needs root. In the
server's settings choose one of:

- **sudo with stored password**: the password is kept in the device's secure
  storage and passed to sudo on stdin. If you leave the sudo password empty
  and log in with a password, the login password is used.
- **sudo without password (NOPASSWD)**: for servers where the user has a
  `NOPASSWD` sudo rule.

HomeOps runs privileged commands as `sudo -- sh -c '<command>'`, so the sudo
rule has to allow running a shell (normal full sudo, as members of the `sudo`
group have). Rules that only allow `systemctl` are not supported in this
version.

To see all journal entries without sudo, add the user to the
`systemd-journal` (or `adm`) group.

## 6. Tailscale discovery

- **Windows:** HomeOps asks the local Tailscale client (`tailscale status
  --json`). No credentials are needed.
- **Android and iOS:** apps cannot query the Tailscale app, so HomeOps uses the
  Tailscale API. In the Tailscale admin console create an OAuth client with
  only the `devices:core:read` scope (read-only) and enter its client ID and
  secret in **Settings → Discovery**. An API access token also works but grants
  more than HomeOps needs.

Discovered machines are only suggestions. Nothing is added or trusted until
you choose to add it and approve its host key.

## Your servers

| Server | Role | Notes for HomeOps |
|---|---|---|
| homeserver | Main server, Immich | Docker access (step 4) shows the Immich containers. |
| homeserver2 | Storage, Nextcloud, backups, Immich library, external HDD | The external drive is listed under Storage and marked *External* when the kernel reports it as removable/USB. Network mounts (NFS/SMB) are listed separately. |
| C1 | Jellyfin and media stack, often off at weekends | When C1 is off, HomeOps shows it as *Offline* with its last known data and retries in the background with growing intervals (up to every 5 minutes), so a sleeping server causes no extra load. Monitoring can also be paused per server (**Pause monitoring** in the server's menu). |

HomeOps was not connected to these servers during development; the steps
above have to be done on them by you.
