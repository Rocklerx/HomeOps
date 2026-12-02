# HomeOps 1.6: one-time steps

Everything else in 1.6.0 works right after updating. These parts need a
few minutes once.

## 1. iPhone: Apple Health

Install the `-health-test` iPhone file again (Sideloadly), then open
**Settings → Accounts → Apple Health**. HomeOps now reads the permissions
of the copy that is installed (its own code signature) and shows one line:

> Checked on this iPhone: …

- If it says Apple Health **is** in the signature: tap **Connect**.
- If it says Apple Health is **not** in the signature: the tool that
  installed the file signed it without the Apple Health permission. This
  is the usual reason for the 1.5.1 message you saw, even though you had
  installed the right file: with a free Apple ID, Sideloadly cannot keep
  the Apple Health permission. You can still tap **Try Connect anyway**;
  iOS then answers for itself (HomeOps does not close). If it refuses, an
  Apple Developer account would be needed for Apple Health, which costs
  money, so it stays as it is.
- Please send the "Checked on this iPhone: …" line back; it tells exactly
  what the installed copy may do.

## 2. Apple TV: record the Bluetooth way again

Home → Apple TV → **Remote** → **Record again**. HomeOps now does only two
things before you record: it opens Settings and moves to the top. Nothing
else (no Back presses, no second start, no screen saver). Then record every
step yourself with the arrows, Back included, and tap **Save**. The
**Bluetooth** button then does exactly that.

## 3. Medicines

- A morning dose shows on the start page from **06:00**, a night dose from
  **19:00**, until it is logged. A logged dose disappears after about 4
  seconds.
- The medicine day ends at **2:00 AM**, not at midnight: a dose you take
  after midnight still counts for the evening before.
- The history is in **More → Medicines**. The times can be changed there
  (on all your devices at once): the **Medicines** button at the top →
  **On the start page**.

## 4. Users (you and your wife)

1. Tap your round picture at the top right of the start page (where "Add
   server" was) → **Users** → **Set up the admin's sign-in**: your name, a
   user name and a password. Only a salted hash of the password is kept.
2. **User** → a name (for example your wife's) → choose what she may see:
   **Guest (as you described)** is exactly your list (scenes, devices,
   groups, Echo and Apple TV on Home; clock, date, scenes, Apple TV
   controls and server status on the start page; apps seen but not opened;
   servers seen but not opened). Or tick and untick each item.
3. On a device she uses: picture → **Switch user** → her name. Your Google
   data, medicines and messages are not shown to her, and notifications
   stop on that device while she uses it. To get back: **Switch user** →
   your name → your user name and password.
4. Pictures: picture → **Users** → **Picture** (or **My picture** for her).

The list of users is synced to your devices; who is using a device is kept
on that device only.

## 5. The order of the tab bar and of the pages

**Settings → Layout** (or picture → **Arrange pages**): drag or use the
arrows. How many sit in the phone's tab bar (2 to 5), the order of More and
the sidebar, and the order of the start page's and the Home page's parts;
the switches hide a part. Synced to your devices.

## 6. Music (Navidrome)

1. **More → Music** (or move Music into the tab bar in Settings → Layout).
2. Type your Navidrome's address with its port (as you open it in the
   browser), your Navidrome user name and password → **Connect**. HomeOps
   signs in with a token made from the password; the password is kept in
   secure storage and, with sync on, travels encrypted to your other
   devices (type it once).
3. Play an album, a playlist or **Shuffle all**. The player is the bar
   above the tab bar; tap it for the full player (volume, shuffle, repeat,
   Up Next, favourites).
4. **Speaker** (bottom left of the full player):
   - **Apple TV** and other speakers in Home Assistant (Google, Sonos, …):
     they play the song themselves. For the Apple TV, Home Assistant fetches
     the song and plays it over AirPlay, so **Home Assistant must be able to
     open your Navidrome address**.
   - **Echo**: an Echo cannot play a song link (Amazon does not allow it).
     HomeOps plays on your phone and asks the Echo to connect to the phone
     by Bluetooth. Once: pair the phone with the Echo in the Alexa app
     (Devices → the Echo → Bluetooth devices → Pair a new device); then in
     HomeOps choose the phone's name in the list the first time.
   - **This device**: back to the phone.

## 7. HomeOps Web (like WhatsApp Web)

The start page, Home, Music and the medicine log in a browser. A HomeOps on
a **Windows PC that stays on** serves the page and does the work. It is
reachable only from your own devices in your tailnet:

1. On that PC: install Tailscale and sign in (free).
2. HomeOps on that PC: **Settings → Accounts → HomeOps Web** → switch it
   **on** (it listens on this PC only, 127.0.0.1, port 47800).
3. Under **Who may use it**, add your Tailscale login (the account you sign
   in to Tailscale with) as you, and your wife's as her HomeOps user.
4. Once, in a terminal on that PC: `tailscale serve --bg 47800`. Tailscale
   shows the address, `https://<this PC>.<your tailnet>.ts.net`.
5. Open that address on any of your devices in the tailnet.

Do **not** use Tailscale Funnel for it (Funnel is public; HomeOps Web
refuses its visitors). A login that is not in the list gets "may not use
HomeOps Web". Phones and tablets cannot serve it (Tailscale Serve is not
available there), but they can open it.
