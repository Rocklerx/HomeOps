# Connect your home devices to HomeOps, step by step

This guide connects your 4 sockets, the bulb, the 2 Echos and the Apple TV
to HomeOps. It takes about an hour once. Do the parts in order: each part
needs the one before it.

Things in angle brackets, like `<C1 home address>`, are values you fill in.
Commands in grey boxes are typed into a terminal on C1.

## How it fits together

HomeMate, Alexa and the Apple TV have no public connection that HomeOps
could use directly. **Home Assistant** (free) can talk to all of them, so it
runs on C1, and HomeOps talks to Home Assistant:

| Device | Path to HomeOps |
|---|---|
| 4 sockets and the bulb | Smart Life app → Home Assistant (Tuya integration) → HomeOps |
| 2 Echos | Amazon account (Alexa Devices integration) + a network check (Ping) → Home Assistant → HomeOps |
| Apple TV | Home network (Apple TV integration) → Home Assistant → HomeOps |

## What you need

- Your phone with these free apps: **Smart Life – Smart Living**,
  **Amazon Alexa**, and an authenticator app (**Google Authenticator** or
  **Microsoft Authenticator**).
- The PC or phone with HomeOps, at home on the home Wi-Fi.
- About 10 minutes in your router's admin page (to give C1, the Echos and
  the Apple TV fixed addresses).

---

## Part 1 – Start Home Assistant on C1 (20 minutes)

**1.1 Open a terminal on C1.** In HomeOps on the PC: **Servers → C1 →
Terminal**. (Any other SSH terminal works too.)

**1.2 Check that Docker is there.** Type:

```sh
docker --version
docker compose version
```

Both should print a version number. If they do, go to step 1.4.

**1.3 Only if Docker is missing:** install it with Docker's official
installer, then check again:

```sh
curl -fsSL https://get.docker.com | sudo sh
docker --version
```

(This works on Ubuntu, Debian and Raspberry Pi OS. If C1 runs something
else, tell me which system it is first.)

**1.4 Put the Home Assistant file on C1.** Type:

```sh
sudo mkdir -p /opt/homeassistant
sudo nano /opt/homeassistant/docker-compose.yml
```

The editor opens. Paste the contents of `homeassistant-docker-compose.yml`
from the HomeOps release folder (the same text is in `SETUP_1.3.md`). Save
with **Ctrl+O**, **Enter**, and close with **Ctrl+X**.

**1.5 Start Home Assistant:**

```sh
cd /opt/homeassistant
sudo docker compose up -d
sudo docker ps
```

The list should show a container named `homeassistant` with status "Up".
The first start downloads about 1–2 GB and takes a few minutes.

**1.6 Write down C1's two addresses:**

```sh
hostname -I
tailscale ip -4
```

The first line's first number (like `192.168.x.y`) is `<C1 home
address>`. The `100.x.y.z` number is `<C1 Tailscale address>`.

**1.7 Give C1 a fixed address** in your router (often called "DHCP
reservation" or "static lease", in the list of connected devices). Then the
address never changes.

**1.8 Create your Home Assistant account.** On the PC, at home, open
`http://<C1 home address>:8123` in the browser. If it does not open yet,
wait two minutes and reload. Choose **Create my smart home** and create
**your** account with a strong password (this is the administrator). Answer
the questions about your home location and units; you can turn analytics
off.

**1.9 Lock it down.** In Home Assistant: **Settings → System → Network**,
section **HTTP server**:

- **Listen addresses**: `0.0.0.0` (this keeps it to IPv4 addresses).
- **Enable IP banning**: on, **Login attempts before ban**: `5`.

Save. Home Assistant restarts and then asks you to confirm the new
settings: confirm them within 5 minutes, or it goes back to the old ones.

**1.10 Make a separate user for HomeOps.** Click your name (bottom left) and
turn on **Advanced mode**. Then **Settings → People → Users → Add user**:

- Display name and username: `homeops`, a strong password.
- **Administrator**: off.
- **Can only log in from the local network**: off (HomeOps also connects
  through Tailscale when you are away).

**1.11 Make the token.** Open a private browser window, go to
`http://<C1 home address>:8123` and log in as **homeops**. Click the user
name (bottom left) → **Security** → **Long-lived access tokens** → **Create
token**, name it `HomeOps`, and copy it. Home Assistant shows it only once.

**1.12 Connect HomeOps.** In HomeOps: **Home → ⚙ (Home settings)**:

- Address on the home Wi-Fi: `<C1 home address>:8123`
- Tailscale address: `<C1 Tailscale address>:8123`
- Token: paste it → **Test** → **Save and connect**.

The Home page then says "Home Assistant · via home Wi-Fi" (or "via
Tailscale"). Do this on one device only: the token reaches your other
devices inside the encrypted sync. Delete the copied token from wherever
you pasted it.

**Never forward port 8123 (or any port) on your router.** Then Home
Assistant stays reachable only from your home Wi-Fi and your Tailscale
devices.

---

## Part 2 – Sockets and bulb (20 minutes)

Home Assistant reads Tuya devices through the **Smart Life** app, not the
HomeMate app, so the five devices move to Smart Life first.

**2.1 Smart Life account.** Install **Smart Life – Smart Living** on your
phone, create an account, and allow location and Bluetooth when it asks
(it needs them to find new devices).

**2.2 Move each device (do one at a time):**

1. In the HomeMate app, open the device → settings → **Remove device**.
2. Reset the device so it waits for a new app, usually like this:
   - **Socket**: press and hold its button about 5 seconds, until the light
     blinks fast.
   - **Bulb**: switch it off and on three times with the wall switch
     (on-off-on-off-on), until it blinks fast.
   If it does not blink fast, use the reset steps in HomeMate's manual.
3. In Smart Life tap **+** (top right) → **Add Device**. It usually finds
   the blinking device by itself; otherwise pick **Electrical → Socket
   (Wi-Fi)** or **Lighting → Light Source (Wi-Fi)**.
4. Choose your **2.4 GHz** Wi-Fi and type its password. Wait for "Added
   successfully".
5. Rename it: **Socket 1**, **Socket 2**, **Socket 3**, **Socket 4**,
   **Bulb**. Switch it on and off once in Smart Life to check it works.

**2.3 Alexa.** In the Alexa app: **More → Skills & Games**, search **Smart
Life** → **Enable to use**, sign in with the Smart Life account, then let it
discover devices. Remove the old HomeMate copies from Alexa (open each →
⚙ → delete), so each device appears only once. Your voice commands keep
working.

**2.4 Your Smart Life user code.** In Smart Life: **Me → ⚙ (top right) →
Account and Security → User Code** (at the bottom). Write it down.

**2.5 Add Smart Life to Home Assistant.** In Home Assistant: **Settings →
Devices & services → + Add integration → Tuya**. Type the user code. Home
Assistant shows a QR code. In Smart Life tap **+** (top right) → **Scan**,
scan the QR code on the PC screen and confirm the login. Back in Home
Assistant, finish. The five devices appear.

If you add another device to Smart Life later: **Settings → Devices &
services → Tuya → ⋮ → Reload**.

**2.6 Add them to HomeOps.** **Home → ⚙ → Devices → Add**, tick Socket 1–4
and Bulb → **Add**. For each one you can turn on **Essential** (scenes,
groups and "All off" never switch it off) and **Ask before switching off**.
The Home page now shows them: green = on, red = off.

---

## Part 3 – The two Echos (15 minutes)

**3.1 Authenticator app for Amazon.** Home Assistant can sign in to Amazon
only with a code from an authenticator app, and the app must be the
**preferred** method. On amazon.in: **Your Account → Login & security →
2-step verification → Backup methods → Add new app**. Scan the QR code with
the authenticator app, type the code it shows, then make the app your
**preferred method**.

**3.2 Add Alexa Devices to Home Assistant.** **Settings → Devices & services
→ + Add integration → Alexa Devices**: your Amazon e-mail, password, and the
6-digit code from the authenticator app. Both Echos appear, each with a
media player (what is playing, play/pause, volume).

**3.3 Fixed addresses for the Echos.** In the router's list of connected
devices, give both Echos a fixed address and note them as `<Echo 1
address>` and `<Echo 2 address>`. (To tell them apart: the Alexa app shows
each Echo's MAC address under the device → ⚙ → **About**.)

**3.4 A network check for each Echo.** **Add integration → Ping (ICMP)**,
host `<Echo 1 address>` → submit. Do it again for `<Echo 2 address>`. This
gives each Echo an online/offline sensor that does not depend on Amazon.

**3.5 Add them to HomeOps.** **Home → ⚙ → Devices → Add**, tick Echo 1 and
Echo 2. Then open each Echo and choose its **Network check** (its Ping
sensor).

---

## Part 4 – Apple TV (5 minutes)

**4.1 On the Apple TV:** **Settings → AirPlay and HomeKit → Allow Access →
Everyone on the Same Network**.

**4.2 In Home Assistant:** **Settings → Devices & services**. The Apple TV
usually shows under **Discovered**: click **Add** (otherwise **+ Add
integration → Apple TV**). The TV shows a PIN code; type it in Home
Assistant. It may ask for a second PIN (one per connection type): type that
one too.

If no PIN appears on the TV: on your iPhone open the **Home** app → **Home
Settings → Speakers & TV** → allow **Everyone**, then try again.

**4.3 Give the Apple TV a fixed address** in the router as well.

**4.4 Add it to HomeOps.** **Home → ⚙ → Devices → Add**, tick the Apple TV.
The **Neptune**, **YouTube** and **Netflix** buttons appear when the Apple
TV reports those apps as installed.

---

## Part 5 – Check that everything works (5 minutes)

1. **Home page:** every socket and the bulb shows its real state. Tap one:
   it says "Switching…" and then "On (confirmed)".
2. **Away test:** turn Wi-Fi off on the phone (mobile data on, Tailscale
   on). The Home page should say "via Tailscale".
3. **Echo:** play something on an Echo; its card shows the title.
4. **Apple TV:** tap **Neptune**; HomeOps says "Neptune is open" once the TV
   has opened it.
5. **Scenes:** **Home → ⚙ → Scenes → Movie time**: choose your TV socket
   once.

## If something does not work

| What you see | What to check |
|---|---|
| HomeOps cannot connect to Home Assistant | On C1, `sudo docker ps` must list `homeassistant` as "Up". At home use the home address, away the Tailscale address, both with `:8123`. Make a new token (step 1.11) if you deleted the user or the token. |
| A socket says "Not confirmed – check the device" | Smart Life must show it online. Unplug the socket for 10 seconds and plug it in again. |
| A new Smart Life device is missing in Home Assistant | Home Assistant: **Tuya → ⋮ → Reload**. |
| Alexa Devices does not accept the code | The authenticator app must be Amazon's **preferred** 2-step method (step 3.1); use a fresh code. |
| An Echo shows offline although it works | Its fixed address and the address in its Ping check must be the same. |
| The Apple TV does not show a PIN | Step 4.2 (Home app → Speakers & TV → Everyone). |
| HomeOps shows the Apple TV as "available · asleep" | Normal: Home Assistant cannot see whether a sleeping Apple TV is on. A button press wakes it. |
