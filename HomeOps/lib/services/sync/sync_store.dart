import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A file in the sync storage.
class SyncFile {
  const SyncFile({required this.id, required this.name, this.modified, this.size});
  final String id;
  final String name;
  final DateTime? modified;
  final int? size;
}

class SyncStoreException implements Exception {
  const SyncStoreException(this.message, {this.status, this.authFailed = false});
  final String message;
  final int? status;
  final bool authFailed;
  @override
  String toString() => message;
}

/// Where the encrypted sync files live.
abstract class SyncStore {
  Future<List<SyncFile>> list();
  Future<Uint8List> download(String id);

  /// Creates [name] or replaces the content of [existingId]. Returns the id.
  Future<String> upload(String name, Uint8List bytes, {String? existingId});
  Future<void> delete(String id);
}

/// Google Drive's hidden app folder ("appDataFolder"): only HomeOps can see
/// these files; they do not appear in the user's Drive and do not count
/// towards anything except the user's storage quota.
class DriveAppDataStore implements SyncStore {
  DriveAppDataStore({
    required Future<String> Function({bool forceRefresh}) accessToken,
    http.Client? client,
    Uri? apiBase,
  })  : _token = accessToken,
        _client = client ?? http.Client(),
        _base = apiBase ?? Uri.parse('https://www.googleapis.com');

  final Future<String> Function({bool forceRefresh}) _token;
  final http.Client _client;
  final Uri _base;

  Uri _u(String path, [Map<String, String>? q]) => _base.replace(path: path, queryParameters: q);

  Future<http.Response> _send(Future<http.Response> Function(Map<String, String> headers) send) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final token = await _token(forceRefresh: attempt > 0);
      http.Response r;
      try {
        r = await send({'Authorization': 'Bearer $token'}).timeout(const Duration(seconds: 60));
      } on TimeoutException {
        throw const SyncStoreException('Google Drive did not answer in time. Check the internet connection.');
      } catch (e) {
        throw SyncStoreException('Google Drive could not be reached: $e');
      }
      if (r.statusCode == 401 && attempt == 0) continue;
      if (r.statusCode >= 200 && r.statusCode < 300) return r;
      throw SyncStoreException(_describe(r), status: r.statusCode, authFailed: r.statusCode == 401);
    }
    throw const SyncStoreException('Google rejected the sign-in. Sign in again.', status: 401, authFailed: true);
  }

  static String _describe(http.Response r) {
    String? msg;
    try {
      final j = jsonDecode(r.body);
      if (j is Map && j['error'] is Map) msg = '${(j['error'] as Map)['message']}';
    } catch (_) {}
    return switch (r.statusCode) {
      401 => 'Google rejected the sign-in. Sign in again.',
      403 => 'Google Drive refused the request${msg == null ? '' : ': $msg'}',
      404 => 'A sync file is missing on Google Drive.',
      429 => 'Google Drive asks to slow down. HomeOps will try again later.',
      _ => 'Google Drive error ${r.statusCode}${msg == null ? '' : ': $msg'}',
    };
  }

  @override
  Future<List<SyncFile>> list() async {
    final out = <SyncFile>[];
    String? page;
    do {
      final r = await _send((h) => _client.get(
            _u('/drive/v3/files', {
              'spaces': 'appDataFolder',
              'fields': 'nextPageToken,files(id,name,modifiedTime,size)',
              'pageSize': '1000',
              'pageToken': ?page,
            }),
            headers: h,
          ));
      final j = jsonDecode(r.body) as Map<String, Object?>;
      for (final f in (j['files'] as List? ?? const []).whereType<Map>()) {
        out.add(SyncFile(
          id: '${f['id']}',
          name: '${f['name']}',
          modified: DateTime.tryParse('${f['modifiedTime']}'),
          size: int.tryParse('${f['size']}'),
        ));
      }
      page = j['nextPageToken'] as String?;
    } while (page != null);
    return out;
  }

  @override
  Future<Uint8List> download(String id) async {
    final r = await _send((h) => _client.get(_u('/drive/v3/files/$id', {'alt': 'media'}), headers: h));
    return r.bodyBytes;
  }

  @override
  Future<String> upload(String name, Uint8List bytes, {String? existingId}) async {
    if (existingId != null) {
      final r = await _send((h) => _client.patch(
            _u('/upload/drive/v3/files/$existingId', {'uploadType': 'media', 'fields': 'id'}),
            headers: {...h, 'Content-Type': 'application/octet-stream'},
            body: bytes,
          ));
      return '${(jsonDecode(r.body) as Map)['id']}';
    }
    const boundary = 'homeops-sync-boundary-7c1f';
    final meta = jsonEncode({
      'name': name,
      'parents': ['appDataFolder'],
    });
    final body = BytesBuilder(copy: false)
      ..add(utf8.encode('--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'))
      ..add(utf8.encode('--$boundary\r\nContent-Type: application/octet-stream\r\n\r\n'))
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final payload = body.takeBytes();
    final r = await _send((h) => _client.post(
          _u('/upload/drive/v3/files', {'uploadType': 'multipart', 'fields': 'id'}),
          headers: {...h, 'Content-Type': 'multipart/related; boundary=$boundary'},
          body: payload,
        ));
    return '${(jsonDecode(r.body) as Map)['id']}';
  }

  @override
  Future<void> delete(String id) async {
    try {
      await _send((h) => _client.delete(_u('/drive/v3/files/$id'), headers: h));
    } on SyncStoreException catch (e) {
      if (e.status != 404) rethrow;
    }
  }
}

/// In-memory store for tests.
class MemorySyncStore implements SyncStore {
  final Map<String, (String, Uint8List, DateTime)> files = {};
  var _n = 0;

  @override
  Future<List<SyncFile>> list() async => [
        for (final e in files.entries) SyncFile(id: e.key, name: e.value.$1, modified: e.value.$3, size: e.value.$2.length),
      ];

  @override
  Future<Uint8List> download(String id) async {
    final f = files[id];
    if (f == null) throw const SyncStoreException('missing', status: 404);
    return Uint8List.fromList(f.$2);
  }

  @override
  Future<String> upload(String name, Uint8List bytes, {String? existingId}) async {
    final id = existingId ?? 'f${++_n}';
    files[id] = (name, Uint8List.fromList(bytes), DateTime.now());
    return id;
  }

  @override
  Future<void> delete(String id) async => files.remove(id);
}
