# HomeOps 1.3 – setup you do once

HomeOps 1.3 works without any of this: weather, messages and reminders,
the medicine log, the external-HDD meter and the new look work right after
installing. The parts below switch on Google Calendar and Tasks, the smart
home (sockets, bulb, Echos, Apple TV) and the backup checks.

They need your accounts and your servers, so only you can do them. HomeOps
never changes anything on your servers by itself.

Placeholders in angle brackets, like `<C1 home address>`, are things you
fill in yourself.

For the smart home (sections 2 to 5) there is a more detailed, click by
click version with checks and fixes: `CONNECT_HOME_DEVICES.md`.

---

## 1. Google Calendar and Tasks (5 minutes)

HomeOps only reads (never changes) your **primary calendar** for the next 3
days and your **open tasks**. What it reads stays on the device.

1. Open <https://console.cloud.google.com/> with the Google account that
   HomeOps syncs with, and pick the HomeOps project (the one with the three
   sign-in clients).
2. **APIs & Services → Library**: search **Google Calendar API** → **Enable**.
   Search **Google Tasks API** → **Enable**.
3. **Google Auth Platform → Data Access → Add or remove scopes**: tick
   `.../auth/calendar.events.readonly` and `.../auth/tasks.readonly` →
   **Update** → **Save**. The project stays in "Testing"; your account is
   already a test user.
4. In HomeOps: **Settings → Accounts → Google Calendar and Tasks →
   Connect**. The
   browser opens: choose the same account, tick **both** boxes, allow.
   HomeOps then shows "Calendar: … events · Tasks: … open".
5. Do step 4 on every device that should show them, at least on the phone
   (it rings for "Your next calendar event is approaching" and "You have
   unfinished tasks").

While the project is in testing mode Google ends the sign-in after 7 days
(as it does for sync today); HomeOps then asks you to sign in again.

---

## 2. Home Assistant on C1 (20 minutes)

HomeMate, Alexa and the Apple TV have no public interface HomeOps could use
directly. Home Assistant (free) talks to them; HomeOps talks to Home
Assistant.

**Who can reach it** (your choice "option A"): devices on your home network
and devices in your Tailscale tailnet, on port 8123 of C1. Anyone on the
home Wi-Fi can open the Home Assistant login page; they still need a
password or a token. The internet cannot reach it as long as you **never
forward a port on the router**. The more private alternative is still
possible later: listen on C1's Tailscale address only (then every device
needs Tailscale on, also at home).

1. On C1, make a folder and put the compose file in it:

   ```sh
   sudo mkdir -p /opt/homeassistant
   cd /opt/homeassistant
   sudo nano docker-compose.yml
   ```

   Paste this (the same file is in the release folder as
   `homeassistant-docker-compose.yml`), save with Ctrl+O, Enter, Ctrl+X:

   ```yaml
   services:
     homeassistant:
       container_name: homeassistant
       image: ghcr.io/home-assistant/home-assistant:stable
       network_mode: host
       restart: unless-stopped
       volumes:
         - ./config:/config
         - /etc/localtime:/etc/localtime:ro
   ```

   Host networking is needed so Home Assistant can find the Apple TV. The
   file contains no password.

2. Start it: `sudo docker compose up -d`. Wait 1–2 minutes.
3. At home, open `http://<C1 home address>:8123` in a browser and create
   **your** Home Assistant account (a strong password; this one is the
   administrator).
4. **Settings → System → Network → HTTP server**:
   - **Listen addresses**: `0.0.0.0` (IPv4 only, so a public IPv6 address of
     C1 is never used).
   - **Enable IP banning**: on, **Login attempts before ban**: 5.
   - Save, and confirm the new settings when Home Assistant asks.
5. In your profile (bottom left) turn on **Advanced mode**. Then
   **Settings → People → Users → Add user**:
   - Name **homeops**, username `homeops`, a strong password.
   - **Administrator**: off.
   - **Can only log in from the local network**: off (HomeOps also connects
     over Tailscale when you are away).
6. Open a private browser window, log in as **homeops**, open its profile →
   **Security → Long-lived access tokens → Create token**, name it
   "HomeOps", and copy it (Home Assistant shows it only once).
7. In HomeOps: **Home → ⚙ (Home settings)**:
   - Address on the home Wi-Fi: `<C1 home address>:8123`
   - Tailscale address: `<C1 Tailscale address>:8123`
   - Token: paste it → **Test** → **Save and connect**.

   HomeOps tries both addresses and prefers Tailscale when both answer
   (Tailscale is encrypted; the home Wi-Fi connection to port 8123 is not).
   The token is kept in the device's secure storage and reaches your other
   devices only inside the encrypted sync.

Tip: give C1 a fixed address in your router (DHCP reservation), so the home
address does not change.

---

## 3. Sockets and bulb: move them to Smart Life (15 minutes)

Home Assistant's Tuya integration accepts only the **Smart Life** and
**Tuya Smart** apps, not the HomeMate app.

1. Install **Smart Life – Smart Living** on your phone and create an
   account.
2. For each socket and the bulb: remove it in the HomeMate app, reset it
   (hold its button about 5 s until it blinks fast) and add it in Smart Life
   (**+ → Add device**), on the 2.4 GHz Wi-Fi.
3. Name them in Smart Life: Socket 1, Socket 2, Socket 3, Socket 4, Bulb.
4. Alexa app: **More → Skills & Games → Smart Life → Enable**, link the
   account, discover devices. Remove the old HomeMate devices from Alexa so
   they are not there twice.
5. Home Assistant: **Settings → Devices & services → Add integration →
   Tuya**. Type your Smart Life **User Code** (Smart Life: **Me → ⚙ (top
   right) → Account and Security → User Code**, at the bottom). Home
   Assistant then shows a QR code: in Smart Life tap **+ (top right) →
   Scan**, scan it and confirm the login. The five devices appear.
6. HomeOps: **Home settings → Devices → Add**, tick the five devices. For
   each one you can choose **Essential** (never switched off by scenes,
   groups or "All off") and **Ask before switching off**.

A device that Smart Life will not take stays in HomeMate; HomeOps cannot
read it and does not show a state for it.

---

## 4. Echo: Alexa Devices and Ping (10 minutes)

1. Your Amazon account needs 2-step verification with an **authenticator
   app** as the preferred method (the steps I sent you on 28 November).
2. Home Assistant: **Add integration → Alexa Devices**: your Amazon e-mail,
   password and the code from the authenticator app. Each Echo appears as a
   media player (now playing, play/pause, …).
3. Give both Echos a fixed address in the router and note them.
4. Home Assistant: **Add integration → Ping (ICMP)** with Echo 1's address;
   again for Echo 2. This gives each Echo an online/offline sensor that does
   not depend on Amazon.
5. HomeOps: **Home settings → Devices → Add**, tick Echo 1 and Echo 2, then
   open each one and choose its **Network check** (the Ping sensor).

Alexa Devices uses Amazon's non-public interface. Since Home Assistant
2026.11 Amazon's rate limit can make an Echo look unavailable for a moment
every few minutes; the online dot in HomeOps comes from the Ping sensor, so
it does not flicker with that.

---

## 5. Apple TV (5 minutes)

1. On the Apple TV: **Settings → AirPlay and HomeKit → Allow Access →
   Everyone on the Same Network**.
2. Home Assistant: **Add integration → Apple TV** (it is usually found by
   itself) and type the PIN codes the TV shows (one per protocol).
3. HomeOps: **Home settings → Devices → Add**, tick the Apple TV.

The quick buttons show **Neptune**, **YouTube** and **Netflix** when the
Apple TV reports them as installed; other installed apps are under "More
apps". HomeOps says "open" only after the Apple TV reported that app. Home
Assistant cannot tell whether a sleeping Apple TV is on, so HomeOps says
"available" or "not reachable".

---

## 6. Scenes

**Home → Scenes**: Good morning, Movie time, Good night, Away. Good night
and Away ask first. Change them in **Home settings → Scenes**; in Movie
time choose your **TV socket** once (until then that step is shown as "not
set up"). Every step shows waiting / ✓ confirmed / ✗ not confirmed while it
runs, and **Undo** is offered for 30 seconds.

---

## 7. Backups

**Servers → homeserver2 → Backups → Find backups**. HomeOps lists services
and timers with "backup" in their name and `backup-status.txt` files in
`/data`, `/mnt`, `/srv`, `/backup`, `/backups`, `/var/backups` and `/media`.
Tick the ones to watch. HomeOps only reads their state every 30 minutes
while the server is connected; it never starts or changes a backup, never
uses sudo for it, and never reads other files. Do the same on homeserver
and C1 if they have their own.

States: **OK**, **Running**, **Failed**, **Overdue** (did not start at its
planned time) and **Unknown**. An old status file alone is not reported as
a failure.

---

## 8. Phones and tablets

- **Phone** (OnePlus 8 Pro / Redmi Note 8): allow HomeOps notifications
  when asked. Redmi: **Settings → Apps → HomeOps → Autostart: on** and
  **Battery saver: No restrictions**. OnePlus: **Battery → Battery
  optimisation → HomeOps → Don't optimise**.
- Tablets and the PC show messages inside HomeOps but do not ring. Change
  it in **Messages → Rules → Notifications on this device** (Automatic /
  On / Off).
- On the phone, HomeOps also checks the weather and Calendar/Tasks about
  every 30 minutes while it is closed (when Android allows it), so rain,
  event and task messages come in time. Servers and backups are checked
  while HomeOps is open.
