# HomeOps 1.5 (1.5.0 and 1.5.1): what to do once

Most of 1.5 works right after updating. These steps are for the parts that
need your accounts or one recording. Each takes a few minutes.

---

## 1. Google Calendar: allow adding and changing events (5 minutes)

HomeOps 1.3 and 1.4 could only **read** your calendar. To add, change and
delete events on the new Calendar page, Google must allow one more
permission.

1. Open <https://console.cloud.google.com/> with the Google account that
   HomeOps syncs with, and pick the HomeOps project.
2. **Google Auth Platform → Data Access → Add or remove scopes**: tick
   `.../auth/calendar.events` ("See and edit events on all your
   calendars") → **Update** → **Save**. Leave the two read-only ones ticked.
   The project stays in "Testing"; your account is already a test user.
3. In HomeOps, on **each device**: open the Calendar (tap the calendar in
   "Today") → **Allow changes**. The browser opens: choose the same account
   and tick the Calendar box. (Or Settings → Accounts → Google Calendar and
   Tasks → **Allow changes**.)

Until you do this the Calendar page still shows all your events; only the
**+ Event** and **Edit** buttons are missing.

---

## 2. iPhone: Google sign-in and sync (5 minutes)

The iPhone app has the Google sign-in since 1.5.0 (1.4.0 had none).

1. Install the new iPhone file with Sideloadly as before (see `INSTALL.md`,
   "iPhone"). Use **`HomeOps-iOS-1.5.1-health-test.ipa`** if you want to
   try Apple Health (step 4); if it does not install, use
   **`HomeOps-iOS-1.5.1-unsigned.ipa`**.
2. In HomeOps on the iPhone: **Settings → Accounts → Sync → Sign in with
   Google**. The Google page opens inside HomeOps; sign in with the same
   account as on your other devices and allow "its own configuration data in
   your Google Drive". Enter your **sync passphrase** (the same one as on
   the other devices).
3. Your servers (with their passwords and keys), medicines, rules, scenes
   and Home Assistant settings come over, end-to-end encrypted with your
   passphrase.
4. Then connect the calendar on the iPhone too (Settings → Accounts →
   Google Calendar and Tasks → **Connect**).

While the HomeOps Google project is in "testing" mode Google ends sign-ins
after 7 days; HomeOps then asks you to sign in again.

---

## 3. Apple TV: record the way to Bluetooth (2 minutes, once)

1. Home → Apple TV → **Remote** → **Record the way**.
2. HomeOps opens Settings on the Apple TV and goes to the top of its list
   (this takes about 10 seconds; the Apple TV does not tell HomeOps what
   it shows, so look at the TV). If the TV is not on the first row of the
   Settings list, get there with **Back** and the arrows of the HomeOps
   remote, then tap **Start here**.
3. With the arrows and **OK** of the HomeOps remote, go to **Remotes and
   Devices → Bluetooth**, as you would with the Apple remote. (Undo removes
   the last step from the recording.)
4. Press **Save**. From now on **Bluetooth** on the Apple TV card (and in
   "Today") goes there in one tap. The line under the card then says
   "→ Settings opened and the steps to Bluetooth sent" in blue: sent, because
   the Apple TV cannot confirm what it shows.

Record it again if a tvOS update moves things in Settings, or if the
shortcut ends up somewhere else.

---

## 4. Apple Health on the iPhone (experimental, 3 minutes)

HomeOps reads (never writes) your **sleep** and the doses you log in the
Health app's **Medications** (iOS 26).

0. Apple Health needs the **`HomeOps-iOS-1.5.1-health-test.ipa`** file
   (installed with Sideloadly like the other one). With the `-unsigned`
   file, the Apple Health card says that this copy has no Health permission,
   and **Connect** stays off.
1. In HomeOps on the iPhone: **Settings → Accounts → Apple Health →
   Connect**. Allow sleep; then a second sheet asks which medications
   HomeOps may read.
2. A list "Health medicines → HomeOps medicines" appears after the first
   read: pick the matching HomeOps medicine for each one (or **Add as a new
   medicine**). Only linked medicines are logged.
3. From then on the doses you mark as **Taken** in Health appear in
   HomeOps' medicine log (on all your devices through the sync), and last
   night's sleep shows in "Today".

If HomeOps says it "may not use Apple Health", the installing tool did not
keep the Health permission: use the `-health-test.ipa` file, or the
HomeOps medicine log itself.

In 1.5.0, **Connect** closed HomeOps. 1.5.1 asks in two separate steps and
remembers the step it is in: if HomeOps closes again, the next start shows
"HomeOps closed last time while …" with the step, and does not try it again
by itself (for the medications step: medications are left out and sleep
still works; **Try medications again** is there). If you see that line,
send it with your feedback. This part could still not be tried on a real
iPhone before release.

---

## 5. Mount button

Nothing to set up. It uses your server's own `/etc/fstab` (the line that
was already right on homeserver2) and HomeOps' sudo for that server: in
HomeOps, **Servers → homeserver2 → Edit**, check that **sudo** is on.

---

## 6. "Today": greetings instead of notifications (1.5.1, nothing to do)

Good morning, Have a nice day, Remember to eat dinner and Good night now
appear as the greeting in "Today" at their times (no notification), and
Take a break is gone. To change their times or texts: bell → **Rules**.
