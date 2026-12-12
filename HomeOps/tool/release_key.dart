// HomeOps release signing (1.8.0): the app installs an update only when the
// release's SHA256SUMS.txt carries a signature of the release key.
//
//   dart run tool/release_key.dart new <private key file>
//       makes a new key; the file gets the private seed (base64); prints the
//       public key for lib/services/update/release_keys.dart. Never inside
//       the repository; refuses to overwrite.
//   dart run tool/release_key.dart sign <private key file> <file>
//       writes <file>.sig (base64 of the Ed25519 signature of the file).
//   dart run tool/release_key.dart verify <file>
//       checks <file>.sig with the keys the app has; prints VERIFY_OK.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:homeops/services/update/release_keys.dart';
import 'package:pinenacl/ed25519.dart' as ed;

Never _fail(String m) {
  stderr.writeln(m);
  exit(1);
}

ed.SigningKey _key(String path) {
  final f = File(path);
  if (!f.existsSync()) _fail('No key file at $path');
  final seed = base64.decode(f.readAsStringSync().trim());
  if (seed.length != 32) _fail('The key file does not hold a 32-byte seed');
  return ed.SigningKey.fromSeed(Uint8List.fromList(seed));
}

void main(List<String> args) {
  if (args.isEmpty) _fail('new <key file> | sign <key file> <file> | verify <file>');
  switch (args[0]) {
    case 'new':
      if (args.length != 2) _fail('new <key file>');
      final f = File(args[1]);
      if (f.existsSync()) _fail('${args[1]} exists: not overwritten');
      if (f.absolute.path.toLowerCase().contains('${Platform.pathSeparator}code${Platform.pathSeparator}')) _fail('Not inside a code folder');
      final r = Random.secure();
      final seed = Uint8List.fromList(List<int>.generate(32, (_) => r.nextInt(256)));
      f.parent.createSync(recursive: true);
      f.writeAsStringSync('${base64.encode(seed)}\n', flush: true);
      final pub = ed.SigningKey.fromSeed(seed).verifyKey;
      stdout.writeln('PUBLIC_KEY=${base64.encode(pub.asTypedList)}');
    case 'sign':
      if (args.length != 3) _fail('sign <key file> <file>');
      final key = _key(args[1]);
      final data = File(args[2]).readAsBytesSync();
      final sig = key.sign(data).signature.asTypedList;
      File('${args[2]}.sig').writeAsStringSync('${base64.encode(sig)}\n', flush: true);
      final ok = ReleaseKeys.verify(data, utf8.encode(base64.encode(sig)));
      stdout.writeln(ok ? 'SIGN_OK (the app\'s key verifies it)' : 'SIGNED, but with a key the app does not have');
      if (!ok) exit(2);
    case 'verify':
      if (args.length != 2) _fail('verify <file>');
      final data = File(args[1]).readAsBytesSync();
      final sig = File('${args[1]}.sig').readAsBytesSync();
      if (!ReleaseKeys.verify(data, sig)) _fail('VERIFY_FAILED');
      stdout.writeln('VERIFY_OK');
    default:
      _fail('Unknown command ${args[0]}');
  }
}
