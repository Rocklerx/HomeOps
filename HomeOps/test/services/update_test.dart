import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/repositories.dart';
import 'package:homeops/services/update/release_keys.dart';
import 'package:homeops/services/update/update_service.dart';
import 'package:homeops/services/web/web_link_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:pinenacl/ed25519.dart' as ed;

/// A key made for the test (never the release key).
ed.SigningKey _key() => ed.SigningKey.fromSeed(Uint8List.fromList(List<int>.generate(32, (_) => Random.secure().nextInt(256))));
String _pub(ed.SigningKey k) => base64.encode(k.verifyKey.asTypedList);
List<int> _sign(ed.SigningKey k, List<int> data) => utf8.encode('${base64.encode(k.sign(Uint8List.fromList(data)).signature.asTypedList)}\n');

/// GitHub's stand-in: the newest release of Rocklerx/HomeOps and its files.
class _GitHub {
  _GitHub(this.key);
  final ed.SigningKey key;
  String version = '1.8.1';
  int status = 200;
  final requests = <String>[];
  final files = <String, List<int>>{};

  /// What is in the signed list (by default the files' real checksums).
  final sumsOverride = <String, String>{};
  bool signed = true;
  ed.SigningKey? signer;
  String assetHost = 'github.com';

  String get apk => 'HomeOps-Android-$version.apk';
  String get setup => 'HomeOps-Windows-$version-Setup.exe';

  void addRelease() {
    files[apk] = List<int>.generate(300000, (i) => (i * 7) & 0xff);
    files[setup] = List<int>.generate(1000, (i) => i & 0xff);
    files[WebLinkService.coreAsset(version)] = utf8.encode('core');
    files[WebLinkService.siteAsset(version)] = utf8.encode('site');
  }

  List<int> get sums => utf8.encode([
        for (final e in files.entries)
          if (!e.key.startsWith('SHA256SUMS')) '${sumsOverride[e.key] ?? sha256.convert(e.value)}  ${e.key}',
      ].join('\n'));

  Uri _url(String name) => Uri.parse('https://$assetHost/Rocklerx/HomeOps/releases/download/v$version/$name');

  http.Client get client => MockClient((r) async {
        requests.add(r.url.toString());
        if (r.url == UpdateService.latestApi) {
          if (status != 200) return http.Response('{"message":"API rate limit exceeded"}', status);
          final names = [...files.keys, UpdateService.sumsName, if (signed) UpdateService.sigName];
          return http.Response(
            jsonEncode({
              'tag_name': 'v$version',
              'name': 'HomeOps $version',
              'body': 'What is new in $version.',
              'html_url': 'https://github.com/Rocklerx/HomeOps/releases/tag/v$version',
              'published_at': '2026-12-20T10:00:00Z',
              'assets': [
                for (final n in names)
                  {'name': n, 'browser_download_url': _url(n).toString(), 'size': n == UpdateService.sumsName ? sums.length : (files[n]?.length ?? 100)},
              ],
            }),
            200,
          );
        }
        final name = r.url.pathSegments.last;
        if (name == UpdateService.sumsName) return http.Response.bytes(sums, 200);
        if (name == UpdateService.sigName) return http.Response.bytes(_sign(signer ?? key, sums), 200);
        final f = files[name];
        return f == null ? http.Response('Not Found', 404) : http.Response.bytes(f, 200, headers: {'content-length': '${f.length}'});
      });
}

void main() {
  late Directory dir;
  late AppDatabase db;
  late SettingsRepository local;
  late ed.SigningKey key;
  late _GitHub gh;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('homeops-update-');
    db = AppDatabase.inMemory();
    local = SettingsRepository(db);
    key = _key();
    gh = _GitHub(key)..addRelease();
  });
  tearDown(() async {
    db.close();
    await dir.delete(recursive: true);
  });

  UpdateService make({String current = '1.8.0', UpdateTarget target = UpdateTarget.android, List<String>? keys}) =>
      UpdateService(local: local, downloadDir: p.join(dir.path, 'updates'), httpClient: gh.client, current: current, target: target, keys: keys ?? [_pub(key)]);

  group('versions, checksums, signatures', () {
    test('versions compare by their numbers', () {
      expect(UpdateService.parseVersion('1.8.0'), [1, 8, 0]);
      expect(UpdateService.parseVersion('v1.8.0'), isNull);
      expect(UpdateService.parseVersion('1.8'), isNull);
      expect(UpdateService.compareVersions('1.8.1', '1.8.0'), greaterThan(0));
      expect(UpdateService.compareVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(UpdateService.compareVersions('1.8.0', '1.8.0'), 0);
      expect(UpdateService.compareVersions('1.7.0', '1.8.0'), lessThan(0));
    });

    test('the list of checksums as sha256sum writes it', () {
      final h = 'ab' * 32;
      expect(UpdateService.parseSums('$h  a.apk\n${'CD' * 32} *b.exe\r\nnonsense\n'), {'a.apk': h, 'b.exe': 'cd' * 32});
    });

    test('a signature counts only for the very same bytes and the trusted key', () {
      final data = utf8.encode('${'ab' * 32}  HomeOps-Android-1.8.1.apk\n');
      final sig = _sign(key, data);
      expect(ReleaseKeys.verify(data, sig, trusted: [_pub(key)]), isTrue);
      expect(ReleaseKeys.verify([...data, 10], sig, trusted: [_pub(key)]), isFalse, reason: 'one byte more');
      expect(ReleaseKeys.verify(data, sig, trusted: [_pub(_key())]), isFalse, reason: 'another key');
      expect(ReleaseKeys.verify(data, utf8.encode('not base64!'), trusted: [_pub(key)]), isFalse);
      expect(ReleaseKeys.verify(data, utf8.encode(base64.encode(List.filled(64, 0))), trusted: [_pub(key)]), isFalse);
      expect(ReleaseKeys.verify(data, sig), isFalse, reason: 'the app\'s release key did not sign it');
      expect(ReleaseKeys.keys, hasLength(1));
      expect(base64.decode(ReleaseKeys.keys.single), hasLength(32));
    });
  });

  test('a newer release: found, downloaded with progress, checked against the signed list, kept for the installer', () async {
    final u = make();
    addTearDown(u.dispose);
    final r = await u.check();
    expect(r!.version, '1.8.1');
    expect(u.state.value.phase, UpdatePhase.available);
    expect(r.notes, 'What is new in 1.8.1.');
    expect(r.page.toString(), 'https://github.com/Rocklerx/HomeOps/releases/tag/v1.8.1');
    expect(u.assetFor(r), gh.apk);
    expect(local.all()[UpdateService.checkedKey], isNotNull);
    final seen = <UpdatePhase>[];
    u.state.addListener(() => seen.add(u.state.value.phase));
    await u.download();
    expect(u.state.value.phase, UpdatePhase.ready, reason: u.state.value.message);
    final f = File(u.state.value.file!);
    expect(p.dirname(f.path), p.join(dir.path, 'updates'));
    expect(f.readAsBytesSync(), gh.files[gh.apk]);
    expect(seen.first, UpdatePhase.downloading);
    expect(Directory(p.dirname(f.path)).listSync().map((e) => p.basename(e.path)), [gh.apk], reason: 'no half file left');
    // The list and its signature came first, then the file.
    final order = [for (final q in gh.requests) Uri.parse(q).pathSegments.last];
    expect(order.indexOf(UpdateService.sigName), lessThan(order.indexOf(gh.apk)));
  });

  test('up to date; GitHub asking to wait; no network: plain messages, nothing downloaded', () async {
    gh.version = '1.8.0';
    final u = make();
    addTearDown(u.dispose);
    await u.check();
    expect(u.state.value.phase, UpdatePhase.upToDate);
    gh.status = 403;
    await u.check();
    expect(u.state.value.phase, UpdatePhase.failed);
    expect(u.state.value.message, contains('wait'));
    final off = UpdateService(local: local, downloadDir: p.join(dir.path, 'updates'), httpClient: MockClient((_) async => throw const SocketException('no route')), current: '1.8.0');
    addTearDown(off.dispose);
    await off.check();
    expect(off.state.value.message, contains('cannot be reached'));
  });

  test('a file that is not the one of the signed list is removed, and nothing is installed', () async {
    gh.sumsOverride[gh.apk] = 'ab' * 32;
    final u = make();
    addTearDown(u.dispose);
    await u.check();
    await u.download();
    expect(u.state.value.phase, UpdatePhase.failed);
    expect(u.state.value.message, contains('checksum differs'));
    expect(u.state.value.file, isNull);
    expect(Directory(p.join(dir.path, 'updates')).listSync(), isEmpty);
    expect(await u.install(), 'Download the update first.');
  });

  test('a list not signed with the trusted key, or not signed at all: the file is not even downloaded', () async {
    gh.signer = _key();
    final u = make();
    addTearDown(u.dispose);
    await u.check();
    await u.download();
    expect(u.state.value.message, contains('not signed with the HomeOps release key'));
    expect(gh.requests.where((q) => q.endsWith(gh.apk)), isEmpty);

    gh
      ..signer = null
      ..signed = false;
    await u.check();
    await u.download();
    expect(u.state.value.message, contains('no signed list'));
    expect(gh.requests.where((q) => q.endsWith(gh.apk)), isEmpty);

    // The app's own release key did not sign the test's list either.
    gh.signed = true;
    final real = make(keys: ReleaseKeys.keys);
    addTearDown(real.dispose);
    await real.check();
    await real.download();
    expect(real.state.value.phase, UpdatePhase.failed);
    expect(gh.requests.where((q) => q.endsWith(gh.apk)), isEmpty);
  });

  test('release files from anywhere but https://github.com are not used', () async {
    gh.assetHost = 'files.example';
    final u = make();
    addTearDown(u.dispose);
    final r = await u.check();
    expect(r!.assets, isEmpty);
    await u.download();
    expect(u.state.value.phase, UpdatePhase.available, reason: 'nothing to download');
    expect(gh.requests.where((q) => q.contains('files.example')), isEmpty);
  });

  test('the check of the day: once in 20 hours, a newer release is told once', () async {
    final u = make();
    addTearDown(u.dispose);
    final told = <String>[];
    final sub = u.found.listen((r) => told.add(r.version));
    addTearDown(sub.cancel);
    await u.checkDaily();
    await u.checkDaily();
    await Future<void>.delayed(Duration.zero);
    expect(told, ['1.8.1']);
    expect(gh.requests.where((q) => q == UpdateService.latestApi.toString()), hasLength(1));
    u.auto = false;
    local.set(UpdateService.checkedKey, DateTime.now().subtract(const Duration(days: 2)).toIso8601String());
    await u.checkDaily();
    expect(gh.requests.where((q) => q == UpdateService.latestApi.toString()), hasLength(1), reason: 'switched off');
  });

  test('at the start, installed and half-done downloads are removed; a newer one waits', () async {
    final d = Directory(p.join(dir.path, 'updates'))..createSync();
    for (final n in ['HomeOps-Android-1.7.0.apk', 'HomeOps-Android-1.8.0.apk', 'HomeOps-Android-1.8.1.apk', 'HomeOps-Android-1.8.2.apk.part', 'other.txt']) {
      File(p.join(d.path, n)).writeAsStringSync('x');
    }
    final u = make();
    addTearDown(u.dispose);
    await u.start();
    expect(d.listSync().map((e) => p.basename(e.path)), ['HomeOps-Android-1.8.1.apk']);
  });

  test('Windows: the Setup runs silently after HomeOps has closed, and opens it again', () {
    final (exe, args) = UpdateService.windowsCommand(r"D:\Data\O'Brien\HomeOps\updates\HomeOps-Windows-1.8.1-Setup.exe", 4321);
    expect(exe, 'powershell.exe');
    final cmd = args.last;
    expect(cmd, startsWith('Wait-Process -Id 4321'));
    expect(cmd, contains(r"-FilePath 'D:\Data\O''Brien\HomeOps"), reason: 'a quote in the path is doubled');
    expect(cmd, contains("'/SILENT','/SUPPRESSMSGBOXES','/NORESTART','/update=1'"));
    final iss = File('installer/homeops.iss').readAsStringSync();
    expect(iss, contains("ExpandConstant('{param:update|0}') = '1'"), reason: 'the Setup opens HomeOps again after /update=1');
  });

  test('HomeOps Web: the update must show the gate refusing anonymous visitors, before and after the new site goes in', () {
    // What the core answers without a session (core_server.dart _denied).
    String phase(String p) => '$p / -> HTTP/1.1 303 See Other location: /login \n'
        '$p /main.dart.js -> HTTP/1.1 401 Unauthorized www-authenticate: Session realm="HomeOps Web" \n'
        '$p /api/web/session -> HTTP/1.1 401 Unauthorized www-authenticate: Session realm="HomeOps Web" \n'
        '$p /login -> HTTP/1.1 200 OK \n';
    final good = '${phase('empty')}${phase('site')}UPDATE_DONE\n';
    expect(WebLinkService.siteCheck(good), isNull);
    expect(WebLinkService.siteCheck(good.replaceFirst('UPDATE_DONE', '')), contains('did not finish'));
    // Open, or a refusal that is not the gate's (a bare 401 proves nothing).
    expect(WebLinkService.siteCheck(good.replaceFirst('site /main.dart.js -> HTTP/1.1 401 Unauthorized', 'site /main.dart.js -> HTTP/1.1 200 OK')), allOf(startsWith('STOP'), contains('/main.dart.js')));
    expect(WebLinkService.siteCheck(good.replaceFirst('empty /api/web/session -> HTTP/1.1 401 Unauthorized www-authenticate: Session realm="HomeOps Web"', 'empty /api/web/session -> HTTP/1.1 401 Unauthorized')),
        allOf(startsWith('STOP'), contains('/api/web/session')));
    expect(WebLinkService.siteCheck(good.replaceFirst('location: /login', '')), startsWith('STOP'));
    expect(WebLinkService.siteCheck(good.replaceFirst('empty /login -> HTTP/1.1 200 OK', 'empty /login -> ')), allOf(startsWith('STOP'), contains('/login')));
    // The script found it open and stopped the website itself.
    final open = '${phase('empty').replaceFirst('empty /main.dart.js -> HTTP/1.1 401 Unauthorized', 'empty /main.dart.js -> HTTP/1.1 200 OK')}GATE_OPEN empty: HomeOps Web was stopped\n';
    expect(WebLinkService.siteCheck(open), allOf(startsWith('STOP'), contains('/main.dart.js'), contains('stopped on the server before its pages went in')));
    const silent = 'empty / -> \nempty /main.dart.js -> \nempty /api/web/session -> \nempty /login -> \nGATE_OPEN empty: HomeOps Web was stopped\n';
    expect(WebLinkService.siteCheck(silent), contains('did not start'));

    final s = WebLinkService.updateScript;
    expect(s, contains('sha256sum -c SHA256SUMS.txt'), reason: 'the server checks the files again');
    expect(s, isNot(contains('0.0.0.0')));
    expect(s, isNot(contains('\r')));
    // The order: core with an empty site, the gate's refusal, then the site.
    final restart = s.indexOf('docker restart homeops-web');
    final empty = s.indexOf('gate empty || closed empty');
    final siteIn = s.indexOf(r'mv "$W/site.new" "$W/site"');
    expect(s.indexOf(r'mkdir -m 700 "$W/site"' '\n'), allOf(greaterThan(0), lessThan(restart)));
    expect(restart, lessThan(empty));
    expect(empty, lessThan(siteIn));
    expect(siteIn, lessThan(s.indexOf('gate site || closed site')));
    expect(s, contains('docker stop homeops-web'), reason: 'fail-closed when the gate does not refuse');
    expect(s, contains(WebLinkService.gateHeader.substring(WebLinkService.gateHeader.indexOf('Session'))));
  });
}
