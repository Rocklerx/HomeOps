import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/core/app_info.dart';
import 'package:homeops/core/formatters.dart';
import 'package:homeops/core/redactor.dart';
import 'package:homeops/core/shell.dart';
import 'package:homeops/core/validators.dart';
import 'package:homeops/models/remote_file.dart';
import 'package:homeops/services/files/path_safety.dart';

void main() {
  group('AppInfo', () {
    test('version matches pubspec.yaml', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final m = RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(pubspec);
      expect(m?.group(1), AppInfo.fullVersion);
    });

    test('SSH ident has no spaces or dashes', () {
      expect(AppInfo.sshIdent.contains(' '), isFalse);
      expect(AppInfo.sshIdent.contains('-'), isFalse);
    });
  });

  group('shQuote', () {
    test('leaves safe words alone', () {
      expect(shQuote('nginx.service'), 'nginx.service');
      expect(shQuote('/var/log/syslog'), '/var/log/syslog');
    });

    test('quotes spaces and metacharacters', () {
      expect(shQuote('a b'), "'a b'");
      expect(shQuote(r'$(rm -rf /)'), r"'$(rm -rf /)'");
      expect(shQuote('x;reboot'), "'x;reboot'");
      expect(shQuote('`id`'), "'`id`'");
    });

    test('escapes single quotes', () {
      expect(shQuote("it's"), r"'it'\''s'");
    });

    test('quotes leading dash so it cannot become an option', () {
      expect(shQuote('-rf'), "'-rf'");
    });

    test('rejects NUL bytes', () {
      expect(() => shQuote('a\u0000b'), throwsArgumentError);
    });

    test('empty string', () => expect(shQuote(''), "''"));
  });

  group('Validators', () {
    test('hosts', () {
      for (final ok in ['homeserver', 'homeserver.tail1234.ts.net', '192.168.1.10', '100.64.0.1', 'fe80::1', '::1', 'c1']) {
        expect(Validators.isHost(ok), isTrue, reason: ok);
      }
      for (final bad in ['', 'a b', 'host;rm', '-host', 'x' * 300, '999.1.1.1.1.']) {
        expect(Validators.isHost(bad), isFalse, reason: bad);
      }
    });

    test('ports', () {
      expect(Validators.isPort(22), isTrue);
      expect(Validators.isPort(0), isFalse);
      expect(Validators.isPort(65536), isFalse);
      expect(Validators.portField('abc'), isNotNull);
      expect(Validators.portField('2222'), isNull);
    });

    test('service units', () {
      expect(Validators.isServiceUnit('nginx.service'), isTrue);
      expect(Validators.isServiceUnit('getty@tty1.service'), isTrue);
      expect(Validators.isServiceUnit('systemd-fsck@dev-disk-by\\x2duuid-1.service'), isTrue);
      expect(Validators.isServiceUnit('nginx'), isFalse);
      expect(Validators.isServiceUnit('a;b.service'), isFalse);
      expect(Validators.isServiceUnit('-x.service'), isFalse);
      expect(Validators.isServiceUnit('../../etc.service'), isFalse);
    });

    test('container ids', () {
      expect(Validators.isContainerId('f40b397fa3d5'), isTrue);
      expect(Validators.isContainerId('f40b397fa3d570f543c2ea2e98466cfd653e033ab1998a3404fab0cbf90ca475'), isTrue);
      expect(Validators.isContainerId('lab-web'), isFalse);
      expect(Validators.isContainerId('f40b; reboot'), isFalse);
    });

    test('file names', () {
      expect(Validators.fileNameField('notes.txt'), isNull);
      expect(Validators.fileNameField('a/b'), isNotNull);
      expect(Validators.fileNameField('..'), isNotNull);
      expect(Validators.fileNameField(''), isNotNull);
    });
  });

  group('Fmt', () {
    test('bytes', () {
      expect(Fmt.bytes(0), '0 B');
      expect(Fmt.bytes(1023), '1023 B');
      expect(Fmt.bytes(1536), '1.5 KB');
      expect(Fmt.bytes(16469647360), '15.3 GB');
      expect(Fmt.bytes(null), Fmt.unknown);
      expect(Fmt.bytes(-1), Fmt.unknown);
    });

    test('rates and percent', () {
      expect(Fmt.rate(2048), '2.0 KB/s');
      expect(Fmt.percent(42.4), '42%');
      expect(Fmt.percent(double.nan), Fmt.unknown);
    });

    test('durations', () {
      expect(Fmt.duration(const Duration(days: 3, hours: 4)), '3d 4h');
      expect(Fmt.duration(const Duration(hours: 5, minutes: 12)), '5h 12m');
      expect(Fmt.duration(const Duration(seconds: 42)), '42s');
      expect(Fmt.uptime(2412.01), '40m 12s');
    });

    test('relative time', () {
      final now = DateTime(2026, 1, 1, 12);
      expect(Fmt.relative(now.subtract(const Duration(seconds: 3)), now: now), 'just now');
      expect(Fmt.relative(now.subtract(const Duration(minutes: 5)), now: now), '5 min ago');
      expect(Fmt.relative(now.subtract(const Duration(hours: 3)), now: now), '3 h ago');
    });

    test('permissions', () {
      expect(Fmt.permissions(0x1ED), 'rwxr-xr-x'); // 0755
      expect(Fmt.permissions(0x1A4), 'rw-r--r--'); // 0644
      expect(Fmt.octal(0x1ED), '755');
    });
  });

  group('Redactor', () {
    test('masks PEM private keys', () {
      const pem = '-----BEGIN OPENSSH PRIVATE KEY-----\nabc\ndef\n-----END OPENSSH PRIVATE KEY-----';
      expect(Redactor.redact('key: $pem done'), 'key: [REDACTED PRIVATE KEY] done');
    });

    test('masks tokens and assignments', () {
      expect(Redactor.redact('tskey-api-k123-ABC'), 'tskey-[REDACTED]');
      expect(Redactor.redact('Authorization: Bearer abc.def'), 'Authorization: Bearer [REDACTED]');
      expect(Redactor.redact('password=hunter2 user=x'), 'password=[REDACTED] user=x');
    });

    test('masks registered secrets anywhere', () {
      Redactor.register('S3cret-Value!');
      expect(Redactor.redact('failed with S3cret-Value! in it'), 'failed with [REDACTED] in it');
      Redactor.forget('S3cret-Value!');
    });
  });

  group('RemotePath', () {
    test('join, parent, basename', () {
      expect(RemotePath.join('/home/user', 'a.txt'), '/home/user/a.txt');
      expect(RemotePath.join('/', 'etc'), '/etc');
      expect(RemotePath.parent('/home/user/a.txt'), '/home/user');
      expect(RemotePath.parent('/etc'), '/');
      expect(RemotePath.parent('/'), '/');
      expect(RemotePath.basename('/home/user/'), 'user');
    });

    test('normalize and crumbs', () {
      expect(RemotePath.normalize('/a/./b/../c//d'), '/a/c/d');
      expect(RemotePath.normalize('/../..'), '/');
      expect(RemotePath.crumbs('/srv/data'), ['/', '/srv', '/srv/data']);
    });
  });

  group('PathSafety', () {
    test('warns for system locations', () {
      expect(PathSafety.warningFor('/etc/fstab'), isNotNull);
      expect(PathSafety.warningFor('/usr/bin'), isNotNull);
      expect(PathSafety.warningFor('/home/me/.ssh/authorized_keys'), isNotNull);
      expect(PathSafety.warningFor('/home/me/docs/a.txt'), isNull);
      expect(PathSafety.warningFor('/srv/media'), isNull);
    });

    test('protects top-level system directories from deletion', () {
      expect(PathSafety.isProtectedFromDeletion('/'), isTrue);
      expect(PathSafety.isProtectedFromDeletion('/etc'), isTrue);
      expect(PathSafety.isProtectedFromDeletion('/home'), isTrue);
      expect(PathSafety.isProtectedFromDeletion('/home/me/tmp'), isFalse);
    });

    test('text detection', () {
      expect(TextDetect.looksLikeText('hello\nworld\t1'.codeUnits), isTrue);
      expect(TextDetect.looksLikeText([0x89, 0x50, 0x4E, 0x47, 0x00, 0x1A]), isFalse);
      expect(TextDetect.hasBinaryExtension('photo.JPG'), isTrue);
      expect(TextDetect.hasBinaryExtension('docker-compose.yml'), isFalse);
    });
  });
}
