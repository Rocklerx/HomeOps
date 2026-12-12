import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../../data/users.dart';

/// The tabs of the Settings page. Until 1.3.0 Settings was one long list;
/// the owner asked for groups.
enum SettingsTab {
  display('Display', Icons.palette_outlined),
  // 1.6.0: the order of the tab bar and of the pages' parts.
  layout('Layout', Icons.dashboard_customize_outlined),
  accounts('Accounts', Icons.manage_accounts_outlined),
  servers('Servers', Icons.dns_outlined),
  security('Security', Icons.shield_outlined),
  about('About', Icons.info_outline);

  const SettingsTab(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// A page outside Settings that holds settings too (1.8.0 search).
enum SettingsPlace {
  messageRules(Icons.notifications_none),
  homeSettings(Icons.home_outlined),
  users(Icons.people_outline),
  musicServer(Icons.library_music_outlined),
  musicDownloads(Icons.download_done_outlined),
  weatherPlaces(Icons.wb_sunny_outlined);

  const SettingsPlace(this.icon);
  final IconData icon;
}

/// One thing the Settings search finds (1.8.0, owner: "there should be a
/// search in settings to easy access"). Either a part of the Settings page
/// ([tab] and the [anchor] that is scrolled into view there) or another
/// page that holds settings ([place]).
class SettingsEntry {
  const SettingsEntry(this.title, this.where, this.words, {this.tab, this.anchor, this.place, this.perm, this.adminOnly = false, this.appsOnly = false})
      : assert((tab != null && anchor != null) != (place != null));

  final String title;

  /// Where it is, shown under the title: "Display · Start page".
  final String where;

  /// More words it is found by (other names for the same thing).
  final String words;
  final SettingsTab? tab;
  final String? anchor;
  final SettingsPlace? place;

  /// The permission needed to open [place].
  final Perm? perm;
  final bool adminOnly;

  /// Not in HomeOps Web (the browser).
  final bool appsOnly;

  IconData get icon => place?.icon ?? tab!.icon;
}

/// Everything the search knows, in the order of the pages. Anchors are the
/// sections of the Settings page (settings_screen.dart and
/// layout_settings.dart put the same names on them).
const settingsIndex = <SettingsEntry>[
  // Display
  SettingsEntry('Dark, light or system', 'Display · Appearance', 'theme mode night day appearance brightness',
      tab: SettingsTab.display, anchor: 'appearance'),
  SettingsEntry('Look', 'Display · Appearance', 'colours colors accent theme style neon appearance', tab: SettingsTab.display, anchor: 'look'),
  SettingsEntry('Soft light behind the pages', 'Display · Appearance · Look', 'glow background light', tab: SettingsTab.display, anchor: 'look'),
  SettingsEntry('Colour mode', 'Display · Appearance', 'color one colour monochrome mono green amber blue red old monitor night phosphor',
      tab: SettingsTab.display, anchor: 'colour'),
  SettingsEntry('Liquid Glass', 'Display · Appearance', 'glass blur bars tab bar reduce transparency contrast', tab: SettingsTab.display, anchor: 'glass'),
  SettingsEntry('App icon', 'Display', 'icon home screen launcher logo', tab: SettingsTab.display, anchor: 'icon'),
  SettingsEntry('Medicine log on the start page', 'Display · Start page', 'medicines doses morning night today', tab: SettingsTab.display, anchor: 'start'),
  SettingsEntry('"Today" on the start page', 'Display · Start page', 'today greeting weather coming up card', tab: SettingsTab.display, anchor: 'start'),
  SettingsEntry('24-hour clock', 'Display · Start page', 'time format 12 hour am pm clock', tab: SettingsTab.display, anchor: 'start'),
  SettingsEntry('Clock and calendar in "Today"', 'Display · Start page', 'clock calendar date widgets month', tab: SettingsTab.display, anchor: 'start'),
  // Layout
  SettingsEntry('Tab bar and menu', 'Layout', 'tabs order arrange pages more sidebar navigation menu', tab: SettingsTab.layout, anchor: 'layout.tabs'),
  SettingsEntry('Start page parts', 'Layout', 'order arrange start page overview parts hide', tab: SettingsTab.layout, anchor: 'layout.overview'),
  SettingsEntry('Home page parts', 'Layout', 'order arrange home page parts hide', tab: SettingsTab.layout, anchor: 'layout.home'),
  // Accounts
  SettingsEntry('Sync (Google Drive)', 'Accounts', 'sync passphrase google drive devices encrypted backup', tab: SettingsTab.accounts, anchor: 'sync'),
  SettingsEntry('Google Calendar and Tasks', 'Accounts', 'google calendar events tasks', tab: SettingsTab.accounts, anchor: 'google'),
  SettingsEntry('Apple Health', 'Accounts', 'health sleep iphone medicines', tab: SettingsTab.accounts, anchor: 'health'),
  SettingsEntry('HomeOps Web', 'Accounts', 'web browser website c1 tailscale', tab: SettingsTab.accounts, anchor: 'web', adminOnly: true),
  SettingsEntry('Home Assistant', 'Accounts', 'ha home assistant smart home connection', tab: SettingsTab.accounts, anchor: 'ha'),
  // Servers
  SettingsEntry('Background refresh', 'Servers · Monitoring', 'poll interval refresh monitoring', tab: SettingsTab.servers, anchor: 'monitoring'),
  SettingsEntry('Live refresh (server detail)', 'Servers · Monitoring', 'live interval refresh', tab: SettingsTab.servers, anchor: 'monitoring'),
  SettingsEntry('History sample interval', 'Servers · Monitoring', 'history samples interval', tab: SettingsTab.servers, anchor: 'monitoring'),
  SettingsEntry('Keep history', 'Servers · Monitoring', 'history retention days', tab: SettingsTab.servers, anchor: 'monitoring'),
  SettingsEntry('Docker live stats by default', 'Servers · Monitoring', 'docker stats containers', tab: SettingsTab.servers, anchor: 'monitoring'),
  SettingsEntry('Keep monitoring while minimized (desktop)', 'Servers · Monitoring', 'background minimised minimized windows computer',
      tab: SettingsTab.servers, anchor: 'monitoring'),
  SettingsEntry('Alert thresholds', 'Servers', 'alerts warnings cpu memory ram disk temperature percent', tab: SettingsTab.servers, anchor: 'alerts'),
  SettingsEntry('Connect timeout', 'Servers · Connections', 'timeout ssh connection', tab: SettingsTab.servers, anchor: 'connections'),
  SettingsEntry('Command timeout', 'Servers · Connections', 'timeout ssh command', tab: SettingsTab.servers, anchor: 'connections'),
  SettingsEntry('Terminal font size', 'Servers · Terminal & files', 'terminal font text size bigger smaller', tab: SettingsTab.servers, anchor: 'terminal'),
  SettingsEntry('Scrollback', 'Servers · Terminal & files', 'terminal lines history scroll back', tab: SettingsTab.servers, anchor: 'terminal'),
  SettingsEntry('Show hidden files by default', 'Servers · Terminal & files', 'files hidden dot files', tab: SettingsTab.servers, anchor: 'terminal'),
  SettingsEntry('Discovery', 'Servers', 'discover find servers tailscale api oauth token tailnet lan scan ports', tab: SettingsTab.servers, anchor: 'discovery'),
  // Security
  SettingsEntry('SSH keys', 'Security', 'ssh keys ed25519 generate import private public key', tab: SettingsTab.security, anchor: 'keys'),
  SettingsEntry('Approved host keys', 'Security', 'host keys fingerprints known hosts approve', tab: SettingsTab.security, anchor: 'hosts'),
  // About
  SettingsEntry('Check for updates', 'About · Updates', 'update updates upgrade new version download install github release website web',
      tab: SettingsTab.about, anchor: 'updates'),
  SettingsEntry('Data & diagnostics', 'About', 'data folder database size diagnostics log copy clear history', tab: SettingsTab.about, anchor: 'data'),
  SettingsEntry('Version and open-source licenses', 'About', 'version about licenses build platform', tab: SettingsTab.about, anchor: 'about'),
  // Pages outside Settings
  SettingsEntry('Notifications on this device', 'Messages · Rules', 'notifications sound ring silent alerts test notification phone settings automatic',
      place: SettingsPlace.messageRules, perm: Perm.messages),
  SettingsEntry('Quiet hours', 'Messages · Rules', 'quiet hours night do not disturb silent', place: SettingsPlace.messageRules, perm: Perm.messages),
  SettingsEntry('Snooze for', 'Messages · Rules', 'snooze minutes later remind', place: SettingsPlace.messageRules, perm: Perm.messages),
  SettingsEntry('Message rules', 'Messages', 'messages reminders rules medicines rain server offline device offline break',
      place: SettingsPlace.messageRules, perm: Perm.messages),
  SettingsEntry('Home settings: devices, groups and scenes', 'Home', 'home assistant devices groups scenes essential hide token address',
      place: SettingsPlace.homeSettings, perm: Perm.homeSettings),
  SettingsEntry('Users and permissions', 'Account menu', 'users guest permissions people accounts', place: SettingsPlace.users, adminOnly: true),
  SettingsEntry('Admin sign-in and password', 'Account menu · Users', 'admin password sign in change password log in forgot reset recover',
      place: SettingsPlace.users, adminOnly: true),
  SettingsEntry('Music server (Navidrome)', 'Music', 'navidrome subsonic music server address sign in', place: SettingsPlace.musicServer, perm: Perm.music),
  SettingsEntry('Downloaded music', 'Music · Downloaded', 'downloads download offline saved songs space storage quality original smaller mp3',
      place: SettingsPlace.musicDownloads, perm: Perm.music, appsOnly: true),
  SettingsEntry('Weather places', 'Weather', 'weather places cities locations forecast rain', place: SettingsPlace.weatherPlaces, perm: Perm.weather),
];

String _norm(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), ' ').trim();

/// The entries every word of [query] is found in (as the start of a word),
/// best first: words in the title count more than the other words. Entries
/// the user cannot open are left out.
List<SettingsEntry> searchSettings(
  String query, {
  required bool admin,
  required bool Function(Perm p) can,
  bool inBrowser = kIsWeb,
  List<SettingsEntry> index = settingsIndex,
}) {
  final words = [for (final w in _norm(query).split(' ')) if (w.isNotEmpty) w];
  if (words.isEmpty) return const [];
  final found = <(int, int, SettingsEntry)>[];
  for (final (i, e) in index.indexed) {
    if (e.adminOnly && !admin) continue;
    if (e.appsOnly && inBrowser) continue;
    if (e.perm != null && !can(e.perm!)) continue;
    final title = _norm(e.title).split(' ');
    final rest = _norm('${e.where} ${e.words}').split(' ');
    var score = 0;
    var all = true;
    for (final w in words) {
      if (title.first.startsWith(w)) {
        score += 3;
      } else if (title.any((t) => t.startsWith(w))) {
        score += 2;
      } else if (rest.any((t) => t.startsWith(w))) {
        score += 1;
      } else {
        all = false;
        break;
      }
    }
    if (all) found.add((score, i, e));
  }
  found.sort((a, b) => a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2));
  return [for (final f in found) f.$3];
}
