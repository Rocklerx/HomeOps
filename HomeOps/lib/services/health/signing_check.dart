import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// What the installed iPhone copy's signing says about Apple Health (1.6.0).
///
/// Owner, 1.5.1: "its showing 'the copy of homeops was installed without the
/// apple health permission ...' but infact i installed the -health-test ipa
/// only". The "-health-test" file asks for Apple Health, but the tool that
/// installs it (Sideloadly with the owner's free Apple ID) signs HomeOps
/// again and decides itself which permissions the new signature carries.
/// Two places tell what it decided:
///
/// - the provisioning profile it embedded (`embedded.mobileprovision`):
///   what Apple allows this copy;
/// - the entitlements in the app's own code signature (inside the
///   executable): what iOS actually grants when HomeOps runs. iOS refuses to
///   start an app whose signature asks for more than its profile allows, so
///   when HomeOps runs, the signature is the answer.
///
/// Both are read here, in Dart, so that the reading is tested on any
/// computer (1.5.1 read only the profile, in Swift, untested).
class SigningCheck {
  const SigningCheck({this.profileFound = false, this.profile, this.signature});

  /// A provisioning profile is embedded (Sideloadly and Xcode embed one).
  final bool profileFound;

  /// Apple Health in the profile: true / false; null = no readable profile.
  final bool? profile;

  /// Apple Health in the app's signature: true / false; null = its
  /// entitlements were not found.
  final bool? signature;

  /// `yes` / `no` / `unknown`; the signature decides when it was read.
  String get entitled {
    final v = signature ?? profile;
    return v == null ? 'unknown' : (v ? 'yes' : 'no');
  }

  /// What was found, in words, for the Apple Health panel.
  String describe() {
    String part(String what, bool? v) => '$what: ${v == null ? 'not readable' : (v ? 'Apple Health included' : 'no Apple Health')}';
    return [part('Signature on this iPhone', signature), profileFound ? part('profile', profile) : 'no profile'].join(' · ');
  }

  static final RegExp _healthKey = RegExp(r'<key>\s*com\.apple\.developer\.healthkit\s*</key>\s*<(true|false)\s*/>');

  /// The XML property lists inside [bytes]. A provisioning profile is a
  /// signed envelope (binary) around one; an executable's code signature
  /// carries its entitlements as one. Latin-1 keeps every byte, so binary
  /// parts around them never stop the search (decoding as UTF-8 would).
  static List<String> plists(List<int> bytes) {
    final text = latin1.decode(bytes, allowInvalid: true);
    final out = <String>[];
    var from = 0;
    while (true) {
      final s = text.indexOf('<?xml', from);
      if (s < 0) break;
      final e = text.indexOf('</plist>', s);
      if (e < 0) break;
      out.add(text.substring(s, e + '</plist>'.length));
      from = e + '</plist>'.length;
    }
    return out;
  }

  static bool _grants(String plist) => _healthKey.firstMatch(plist)?.group(1) == 'true';

  /// Apple Health in a profile's bytes; null when no profile property list
  /// (with its `Entitlements`) is in them.
  static bool? inProfile(List<int> bytes) {
    final lists = plists(bytes).where((x) => x.contains('<key>Entitlements</key>')).toList();
    if (lists.isEmpty) return null;
    return lists.any((x) => _grants(_entitlementsOf(x)));
  }

  /// The `Entitlements` dictionary of a profile (other keys could name the
  /// same capability in other words).
  static String _entitlementsOf(String profile) {
    final i = profile.indexOf('<key>Entitlements</key>');
    if (i < 0) return '';
    final s = profile.indexOf('<dict>', i);
    if (s < 0) return '';
    // Nested dictionaries: find the matching close.
    var depth = 0;
    for (final m in RegExp(r'<dict>|</dict>|<dict\s*/>').allMatches(profile, s)) {
      if (m.group(0) == '<dict>') {
        depth++;
      } else if (m.group(0) == '</dict>') {
        depth--;
        if (depth == 0) return profile.substring(s, m.end);
      }
    }
    return profile.substring(s);
  }

  /// Apple Health in an executable's code signature; null when its
  /// entitlements are not in it (an unsigned build has none).
  static bool? inSignature(List<int> bytes) {
    final lists = plists(bytes);
    if (lists.isEmpty) return null;
    return lists.any(_grants);
  }

  /// Reads this installed copy (iPhone only): its executable and the
  /// profile next to it. Off the UI thread; never throws.
  static Future<SigningCheck> read({String? executable}) async {
    final exe = executable ?? Platform.resolvedExecutable;
    try {
      return await Isolate.run(() {
        final profileFile = File(p.join(p.dirname(exe), 'embedded.mobileprovision'));
        final found = profileFile.existsSync();
        final profile = found ? inProfile(profileFile.readAsBytesSync()) : null;
        final exeFile = File(exe);
        final signature = exeFile.existsSync() ? inSignature(exeFile.readAsBytesSync()) : null;
        return SigningCheck(profileFound: found, profile: profile, signature: signature);
      });
    } catch (_) {
      return const SigningCheck();
    }
  }
}
