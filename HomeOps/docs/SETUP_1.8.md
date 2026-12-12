# HomeOps 1.8: one-time steps

Most of 1.8.0 works right after updating. These parts need a moment once.

## 1. Notifications with sound

**Android.** HomeOps 1.8 makes new notification channels with sound and
vibration. Android keeps the sound setting of a channel for good once it
exists, so the old channels (where the sound may have been off) are
deleted.

1. Open **Messages → Rules**. Under **Notifications on this device**
   HomeOps now says whether this phone rings for HomeOps, keeps HomeOps
   silent, or blocks its notifications.
2. **Send a test notification** sends one right away.
3. If it says the phone keeps HomeOps silent, **Phone settings** opens
   HomeOps' notification page in Android's settings: switch the sound on
   there. Only you can do that; apps are not allowed to.

Quiet hours stay quiet, as before.

**iPhone.** Notifications did not work on the iPhone at all: HomeOps never
asked iOS for them. Now:

- HomeOps asks once for permission to send notifications: tap **Allow**.
- Reminders at a set time (medicines, scenes, your own messages) come with
  a sound, also while HomeOps is closed.
- Checks such as rain and devices going offline run when iOS lets HomeOps
  work in the background. iOS decides when, at the earliest every 20
  minutes, and less often when the battery is low.
- Instant messages from a server (push) need a paid Apple Developer
  account, so HomeOps does not use them.

## 2. Updates from inside HomeOps

**Settings → About → Updates → Check for updates.** HomeOps also looks once
a day by itself (it only asks GitHub which version is the newest; nothing is
downloaded without you) and shows a bar when a new version is out.

- **Android:** **Download and install**. The first time, Android asks you to
  allow HomeOps to install apps: switch it on, come back and tap
  **Install**. Android's own installer then asks **Update**; HomeOps opens
  again as the new version.
- **Windows:** **Download and install**: HomeOps closes, the update installs
  by itself and HomeOps opens again.
- **iPhone:** **Open the release page**: download the `-unsigned.ipa` there
  and install it with Sideloadly, as before.
- **HomeOps Web:** on the device that connected the website, the same page
  shows **Update HomeOps Web to …**: HomeOps puts the new website on the
  server and checks that it still refuses everyone who is not signed in.

Safety: HomeOps installs a file only when its checksum is in the release's
list that is signed with the HomeOps release key. A file that does not match
is deleted and nothing is installed. Android also checks that the new app is
signed like the one you have.

This 1.8.0 itself is installed the usual way (the update button arrives
with it). The first update from inside HomeOps will be the next version.

## 3. Forgot the admin password

The admin sign-in (**Who is using HomeOps?** → the admin) now has
**Forgot password?**, and the password dialog on the Users page has
**Forgot it?** next to the current password.

1. Type your **sync passphrase** (the one of Settings → Accounts → Sync).
   It shows that it is you.
2. Choose a new password (the user name is shown and can be changed).

Your other devices with sync get the new password with the sync, and
HomeOps Web gets it from the device that connected it. Without the internet,
HomeOps checks the passphrase with the copy it keeps on the device.

A device without sync cannot check the passphrase. Reset the password on a
device that uses sync; a device that never uses sync keeps its own password,
and there only removing HomeOps' data starts it again.

## 4. Music downloads

- On an album or a playlist: **Download**. In a song's menu (⋮):
  **Download** or **Remove the download**.
- **Music → Downloaded** lists the songs on this device with the space they
  use, **Remove all**, and **Download as**: **Original** (the files as they
  are on the music server) or **Smaller** (MP3 copies at 192 kbit/s that the
  music server makes, about 7 MB for 5 minutes).
- Downloaded songs play without the music server, also offline.

Where they are: in HomeOps' own data on the device. The phone counts them
as HomeOps' **data**, not as the size of the app. They are not in your music
library, photos or backups, and removing HomeOps removes them. Each device
downloads for itself. Signing out of the music server removes the downloads
of that device. The browser (HomeOps Web) has no downloads.

## 5. Sleep timer

Full player → the **moon** button: 15, 30, 45, 60 or 90 minutes, or **End of
this song**. When the time is up, the song that is playing finishes and then
the music stops (as you asked, instead of fading out). Play starts the next
song.

## 6. Terminal

- **Select all**, **Copy** and **Paste** in the terminal's toolbar, in the
  right-click menu (computer) and after touch and hold (phone).
- Keys: Ctrl+Shift+A / C / V; Ctrl+C copies when text is selected, and
  otherwise stops the running program, as in Windows Terminal.
- A tap opens the keyboard again. On the command line a tap moves the
  cursor there.
- iPhone: holding the space bar (the keyboard's trackpad) moves the cursor.
- Pasting several lines asks first.

## 7. Home Assistant devices offline

**Messages → Rules → Home device offline** is on by itself: a device of the
Home page that Home Assistant reports as unavailable for 5 minutes gives a
message (and a notification on a phone that rings). In the rule you can
change the minutes, leave devices out, and switch on a message when it is
back online.

## 8. Settings search

The box at the top of **Settings**: type a word (for example "timeout",
"quiet", "font" or "password"); a result opens the setting.

## 9. Not in 1.8.0

CarPlay (left for a later version, as agreed).
