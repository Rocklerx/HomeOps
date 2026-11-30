// "Play in VLC" against the local HomeOpsTestLab: a file on the server is
// streamed over SFTP through the loopback stream server, the way a player
// reads it (whole file, seeking with ranges, several connections).
@Tags(['lab'])
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/host_key.dart';
import 'package:homeops/models/server.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/media/media_service.dart';

final String labHost = Platform.environment['HOMEOPS_LAB_HOST'] ?? '127.0.0.1';
final int labPort = int.tryParse(Platform.environment['HOMEOPS_LAB_PORT'] ?? '') ?? 2222;

bool _probeLab() {
  try {
    RawSynchronousSocket.connectSync(labHost, labPort).closeSync();
    return true;
  } catch (_) {
    return false;
  }
}

final Object labSkip = _probeLab() ? false : 'HomeOpsTestLab is not reachable at $labHost:$labPort';

Future<(int, Map<String, String>, Uint8List)> _get(Uri url, {String? range}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(url);
    if (range != null) req.headers.set(HttpHeaders.rangeHeader, range);
    final res = await req.close();
    final b = BytesBuilder(copy: false);
    await for (final c in res) {
      b.add(c);
    }
    final h = <String, String>{};
    res.headers.forEach((k, v) => h[k] = v.join(','));
    return (res.statusCode, h, b.takeBytes());
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('Play in VLC with HomeOpsTestLab', skip: labSkip, () {
    late AppServices s;
    late ServerConfig lab;
    late Uint8List data;
    late String path;
    setUp(() async {
      s = AppServices.forTesting();
      s.connections.promptHandler = (_) async => HostKeyDecision.trust;
      lab = s.newServer(name: 'lab-media', host: labHost, port: labPort, username: 'homeops', authMethod: AuthMethod.password);
      s.saveServer(lab, isNew: true);
      await s.credentials.setServerPassword(lab.id, 'homeops-lab-pass');
      final r = Random(42);
      data = Uint8List.fromList(List<int>.generate(3 * 1024 * 1024 + 123, (_) => r.nextInt(256)));
      path = '/tmp/homeops-media-test-${DateTime.now().microsecondsSinceEpoch}.mkv';
      final sftp = await s.files.client(lab);
      final f = await sftp.open(path, mode: SftpFileOpenMode.create | SftpFileOpenMode.truncate | SftpFileOpenMode.write);
      await f.writeBytes(data);
      await f.close();
    });
    tearDown(() async {
      try {
        await (await s.files.client(lab)).remove(path);
      } catch (_) {}
      await s.media.stopAll();
      s.dispose();
    });

    test('the player gets the exact bytes: whole file, seeks and parallel reads', () async {
      final st = await s.files.stat(lab, path);
      final source = SftpMediaSource(files: s.files, server: lab, path: path, size: st.size!, mimeType: MediaTypes.mimeFor(path)!);
      final session = await s.media.server.open(source, label: 'test');
      expect(s.media.server.address!.isLoopback, isTrue);

      final (code, h, body) = await _get(session.url);
      expect(code, 200);
      expect(h['content-type'], 'video/x-matroska');
      expect(sha256.convert(body), sha256.convert(data));

      // A seek to the middle and to the end, as players do.
      final mid = data.length ~/ 2;
      final (c2, h2, b2) = await _get(session.url, range: 'bytes=$mid-${mid + 999999}');
      expect(c2, 206);
      expect(h2['content-range'], 'bytes $mid-${mid + 999999}/${data.length}');
      expect(b2, data.sublist(mid, mid + 1000000));
      final (_, _, tail) = await _get(session.url, range: 'bytes=-65536');
      expect(tail, data.sublist(data.length - 65536));

      final parallel = await Future.wait([
        _get(session.url, range: 'bytes=0-524287'),
        _get(session.url, range: 'bytes=1048576-1572863'),
        _get(session.url, range: 'bytes=2097152-'),
      ]);
      expect(parallel[0].$3, data.sublist(0, 524288));
      expect(parallel[1].$3, data.sublist(1048576, 1572864));
      expect(parallel[2].$3, data.sublist(2097152));
      expect(session.bytesSent, greaterThan(data.length));
    });
  });
}
