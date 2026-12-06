# HomeOps 1.7: one-time steps

Everything else in 1.7.0 works right after updating. These parts need a
few minutes once.

## 1. Apple TV: reset and record the Bluetooth way

Why the new way was not saved: HomeOps refused a way longer than 30 steps
without saying so, so the old one stayed. Now a way can have up to 80 steps,
and if one cannot be saved, the message says why.

1. Home → Apple TV → **Remote** → **Reset** (it asks first). This deletes
   the recorded way on all your devices.
2. **Record the way**: press the steps yourself, **Home** included, then
   **Save**.
3. When the **Bluetooth** button plays the way back, it waits 1 second after
   every OK, Home and Back, so the Apple TV has finished its animation
   before the next press.

## 2. Music

Nothing to set up. The phone's own player now holds the whole list, so the
next song starts by itself, also with the screen locked.

- **Lock screen, notification panel, Control Center, headphones**: play,
  pause, next, previous and the progress bar work there like in other music
  apps.
- **Speaker** button (full player): opens the phone's own speaker choice,
  the same one other music apps use: AirPlay and Bluetooth on the iPhone,
  the output switcher on Android. The Home Assistant speaker list and "Echo
  by Bluetooth" are gone for now; pair an Echo or any Bluetooth speaker in
  the phone's settings and choose it there.

## 3. App icon

**Settings → Display → App icon**: ten icons. Each device keeps its own.

- Android: some home screens take the icon off once while it changes; add
  HomeOps again from the app list.
- iPhone: iOS shows a short note that the icon changed.
- Windows and the browser keep the Classic icon (they cannot change it).

## 4. Looks

**Settings → Display → Look**: Neon (the look so far, unchanged), Midnight,
Graphite, Black (for OLED screens), Ocean, Sunset, Forest, Lavender, Rose.
Each has a dark and a light version, following the light/dark setting.
**Soft light behind the pages** adds a soft glow in the look's colour. The
colour modes work on top of every look.

## 5. HomeOps Web: the app in any browser

The website is HomeOps itself, built for browsers: the same pages, with the
phone layout on a phone, the tablet layout on a tablet and the desktop
layout on a computer. It needs a small helper program (the "core") on one
server that is always on. **The core is already installed on C1** and runs
in Docker (container `homeops-web`); it starts by itself after a reboot.
It stays closed until step 1.

Before you start: the sync must be on in HomeOps (Settings → Accounts →
Sync → **Sign in with Google**, with your sync passphrase), as it already is on
your devices. The website has no data of its own: it gets everything from
the encrypted sync, like a new phone (it does not ask for the passphrase).

1. In HomeOps (as the admin): **Settings → Accounts → HomeOps Web** →
   **Server**: C1 → **Connect**. (If the admin's sign-in is not set up yet,
   HomeOps asks for it first: **Settings → Users → Set up the admin's
   sign-in**; the website asks for that user name and password.) HomeOps sends C1 the settings over its own
   SSH connection: the admin's user name and password hash (never the
   password), the sync's key, your Google sign-in for the website, and the
   addresses of your servers, Home Assistant and Navidrome. Only those
   addresses can be reached through the website. After changes HomeOps
   sends them again by itself.
2. Once, in a terminal on C1:

   ```
   sudo tailscale serve --bg 47900
   ```

   Tailscale prints the address, `https://<C1's name>.<your tailnet>.ts.net`.
   It works only on your devices in your tailnet, with HTTPS.
3. Open that address in any browser on a phone, tablet or computer in your
   tailnet and sign in with the HomeOps **admin** user name and password.
   On a phone or iPad, **Share → Add to Home Screen** opens it like an app.

Never use **Tailscale Funnel** for it: Funnel would put it on the internet.

What the browser cannot do (the apps can): download whole folders (files
yes), play a file in VLC, wake a PC with Wake-on-LAN directly (through
another server yes), scan the network, change the app icon, notifications
while the page is closed, Apple Health.

Safety: the core listens only on C1 itself (127.0.0.1, port 47900);
Tailscale Serve brings it to your tailnet. Every page and file needs the
sign-in; five wrong passwords pause the sign-in (30 seconds, then longer).
**Sign out** is in Settings → Accounts → HomeOps Web in the browser.
To close the website: **Disconnect** there in the app (C1 then refuses
every sign-in), and on C1 `sudo tailscale serve reset` ends the share.

## 6. Apple Health

Confirmed: Apple gives the Apple Health permission only to apps signed with
a paid Apple Developer account. Sideloadly signs HomeOps with your free
Apple ID, which cannot include it; that is what your iPhone showed
("Signature on this iPhone: no Apple Health"). The paid account costs
money, so HomeOps 1.7 does not use it. You can install the normal
`-unsigned` iPhone file: the `-health-test` file cannot help with a free
Apple ID.

A free way is possible: an iPhone **Shortcuts** automation (Apple's own
app, which may read Apple Health) could send your sleep to HomeOps each
morning. It is not built yet; say if you want it.

## 7. Safety: C1

- Change C1's password: it was written in our chat (`passwd` on C1).
- The PC that built 1.7 reaches C1 with its own SSH key. To remove that
  access: on C1, delete the line ending with `homeops-kiro-devpc` from
  `~/.ssh/authorized_keys`.
