import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/services/health/signing_check.dart';

/// 1.6.0: what an installed iPhone copy's signing says about Apple Health,
/// read from bytes laid out like the real files (made-up values): a
/// provisioning profile is a binary signed envelope around an XML property
/// list; an executable's code signature carries its entitlements as one.
void main() {
  // Bytes that are not valid UTF-8 (as in a signed envelope or a Mach-O).
  final binary = List<int>.generate(600, (i) => (i * 37 + 11) % 256);

  List<int> wrap(String xml) => [...binary, ...latin1.encode(xml), ...binary.reversed];

  String profile({required bool health}) => '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>AppIDName</key>
  <string>HomeOps</string>
  <key>Entitlements</key>
  <dict>
    <key>application-identifier</key>
    <string>ABCDE12345.com.example.homeops</string>
    ${health ? '<key>com.apple.developer.healthkit</key>\n    <true/>\n    <key>com.apple.developer.healthkit.access</key>\n    <array/>' : ''}
    <key>get-task-allow</key>
    <true/>
    <key>keychain-access-groups</key>
    <array><string>ABCDE12345.*</string></array>
  </dict>
  <key>Name</key>
  <string>Test profile</string>
</dict>
</plist>''';

  String entitlements({required bool health}) => '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>application-identifier</key><string>ABCDE12345.com.example.homeops</string>${health ? '<key>com.apple.developer.healthkit</key><true/>' : ''}<key>get-task-allow</key><true/></dict></plist>''';

  test('a profile with Apple Health, inside binary bytes that are not UTF-8', () {
    expect(() => utf8.decode(wrap(profile(health: true))), throwsFormatException, reason: 'as in a real profile');
    expect(SigningCheck.inProfile(wrap(profile(health: true))), isTrue);
  });

  test('a profile without Apple Health (as Sideloadly may make it with a free Apple ID)', () {
    expect(SigningCheck.inProfile(wrap(profile(health: false))), isFalse);
  });

  test('Apple Health set to false, or only named outside the entitlements, is not a permission', () {
    final off = profile(health: true).replaceFirst('<key>com.apple.developer.healthkit</key>\n    <true/>', '<key>com.apple.developer.healthkit</key>\n    <false/>');
    expect(SigningCheck.inProfile(wrap(off)), isFalse);
    final elsewhere = profile(health: false).replaceFirst('<key>Name</key>', '<key>com.apple.developer.healthkit</key><true/><key>Name</key>');
    expect(SigningCheck.inProfile(wrap(elsewhere)), isFalse, reason: 'only the Entitlements dictionary counts');
  });

  test('no profile property list: not readable', () {
    expect(SigningCheck.inProfile(binary), isNull);
  });

  test('the executable\'s signature: with and without Apple Health; an unsigned build has none', () {
    // The app's own text that names the key (an error message) is not a
    // permission: only a property list counts.
    final text = latin1.encode('entitlement: (com.apple.developer.healthkit) missing');
    expect(SigningCheck.inSignature([...binary, ...text, ...wrap(entitlements(health: true))]), isTrue);
    expect(SigningCheck.inSignature([...binary, ...text, ...wrap(entitlements(health: false))]), isFalse);
    expect(SigningCheck.inSignature([...binary, ...text]), isNull);
  });

  test('the signature decides; the profile is the fallback; the words for the panel', () {
    expect(const SigningCheck(profileFound: true, profile: true, signature: false).entitled, 'no');
    expect(const SigningCheck(profileFound: true, profile: false).entitled, 'no');
    expect(const SigningCheck(profileFound: true, profile: true).entitled, 'yes');
    expect(const SigningCheck().entitled, 'unknown');
    expect(const SigningCheck(profileFound: true, profile: false, signature: false).describe(), 'Signature on this iPhone: no Apple Health · profile: no Apple Health');
    expect(const SigningCheck(signature: true).describe(), 'Signature on this iPhone: Apple Health included · no profile');
  });

  test('reads an installed copy: the executable and the profile next to it', () async {
    final dir = await Directory.systemTemp.createTemp('homeops-signing');
    addTearDown(() => dir.delete(recursive: true));
    final exe = File('${dir.path}${Platform.pathSeparator}Runner');
    await exe.writeAsBytes(wrap(entitlements(health: false)));
    await File('${dir.path}${Platform.pathSeparator}embedded.mobileprovision').writeAsBytes(wrap(profile(health: false)));
    final c = await SigningCheck.read(executable: exe.path);
    expect(c.profileFound, isTrue);
    expect(c.profile, isFalse);
    expect(c.signature, isFalse);
    expect(c.entitled, 'no');
    // An unsigned build without a profile (a folder with nothing in it).
    final empty = await Directory('${dir.path}${Platform.pathSeparator}empty').create();
    final none = await SigningCheck.read(executable: '${empty.path}${Platform.pathSeparator}Runner');
    expect(none.profileFound, isFalse);
    expect(none.entitled, 'unknown');
  });
}
