import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../core/app_info.dart';
import '../../core/app_log.dart';
import '../../data/repositories.dart';
import 'release_keys.dart';

/// Where this copy of HomeOps runs, for its update.
enum UpdateTarget { android, windows, ios, other }

/// A file of a GitHub release.
@immutable
class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.url, required this.size});
  final String name;
  final Uri url;
  final int size;
}

/// The newest HomeOps release on GitHub.
@immutable
class ReleaseInfo {
  const ReleaseInfo({required this.version, required this.tag, required this.notes, required this.page, required this.assets, this.published});

  /// "1.8.0" (the tag without its "v").
  final String version;
  final String tag;
  final String notes;
  final Uri page;
  final Map<String, ReleaseAsset> assets;
  final DateTime? published;

  static final _name = RegExp(r'^[A-Za-z0-9._-]{1,120}$');

  static ReleaseInfo? fromJson(Object? j) {
    if (j is! Map) return null;
    final tag = j['tag_name'];
    if (tag is! String) return null;
    final version = tag.startsWith('v') ? tag.substring(1) : tag;
    if (UpdateService.parseVersion(version) == null) return null;
    final page = Uri.tryParse('${j['html_url']}');
    final assets = <String, ReleaseAsset>{};
    final list = j['assets'];
    for (final a in list is List ? list : const []) {
      if (a is! Map) continue;
      final name = a['name'], url = a['browser_download_url'], size = a['size'];
      if (name is! String || !_name.hasMatch(name) || url is! String || size is! int) continue;
      final u = Uri.tryParse(url);
      // Release files come from GitHub over https only.
      if (u == null || u.scheme != 'https' || u.host != 'github.com') continue;
      assets[name] = ReleaseAsset(name: name, url: u, size: size);
    }
    return ReleaseInfo(
      version: version,
      tag: tag,
      notes: j['body'] is String ? j['body'] as String : '',
      page: page != null && page.scheme == 'https' && page.host == 'github.com' ? page : UpdateService.releasesPage,
      assets: Map.unmodifiable(assets),
      published: DateTime.tryParse('${j['published_at']}'),
    );
  }
}

enum UpdatePhase { idle, checking, upToDate, available, downloading, ready, installing, failed }

@immutable
class UpdateState {
  const UpdateState({this.phase = UpdatePhase.idle, this.release, this.received = 0, this.total, this.message, this.file, this.checkedAt});

  final UpdatePhase phase;

  /// The newest release (when one was found).
  final ReleaseInfo? release;
  final int received;
  final int? total;

  /// What went wrong, or what to do next.
  final String? message;

  /// The downloaded and checked file.
  final String? file;
  final DateTime? checkedAt;

  double? get progress => total == null || total! <= 0 ? null : (received / total!).clamp(0.0, 1.0);
  bool get busy => phase == UpdatePhase.checking || phase == UpdatePhase.downloading || phase == UpdatePhase.installing;
}

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Stopped implements Exception {
  const _Stopped();
}

/// Updates from GitHub (1.8.0, owner: "check for updates and auto update
/// within app using git hub, if git has another higher version then a check
/// for updates button must autodownload within the app and install the new
/// app").
///
/// HomeOps asks GitHub for the newest release of Rocklerx/HomeOps (once a
/// day by itself, and with "Check for updates"). A file is used only when
/// the release's SHA256SUMS.txt carries a signature of the release key
/// ([ReleaseKeys]) and the file's SHA-256 is the one in that list; anything
/// else is refused and removed (fail-closed). Android then opens its own
/// installer (which also checks that the APK is signed like this app);
/// Windows runs the Setup silently once HomeOps has closed and opens HomeOps
/// again; on the iPhone the release page opens (Sideloadly installs it).
class UpdateService {
  UpdateService({
    required SettingsRepository local,
    required this.downloadDir,
    http.Client? httpClient,
    this.current = _reportedVersion,
    UpdateTarget? target,
    Uri? api,
    List<String>? keys,
  })  : _local = local,
        _http = httpClient ?? http.Client(),
        _ownHttp = httpClient == null,
        target = target ?? _platform(),
        api = api ?? latestApi,
        _keys = keys;

  /// The version the check compares with. Only the emulator's update test
  /// build sets HOMEOPS_UPDATE_AS (an older number, so the real release
  /// counts as new and is installed over it); releases never do.
  static const _reportedVersion = String.fromEnvironment('HOMEOPS_UPDATE_AS', defaultValue: AppInfo.version);

  static final latestApi = Uri.parse('https://api.github.com/repos/Rocklerx/HomeOps/releases/latest');
  static final releasesPage = Uri.parse('https://github.com/Rocklerx/HomeOps/releases');
  static const sumsName = 'SHA256SUMS.txt';
  static const sigName = 'SHA256SUMS.txt.sig';

  /// Local settings: the last check, and whether to check once a day.
  static const checkedKey = 'update.checkedAt';
  static const autoKey = 'update.auto';
  static const daily = Duration(hours: 20);

  final SettingsRepository _local;
  final http.Client _http;
  final bool _ownHttp;
  final String downloadDir;
  final String current;
  final UpdateTarget target;
  final Uri api;
  final List<String>? _keys;

  final ValueNotifier<UpdateState> state = ValueNotifier(const UpdateState());
  final _found = StreamController<ReleaseInfo>.broadcast();
  bool _stop = false;
  bool _disposed = false;

  /// A newer release found by the check of the day (the app shows a bar).
  Stream<ReleaseInfo> get found => _found.stream;

  static UpdateTarget _platform() {
    if (kIsWeb) return UpdateTarget.other;
    if (Platform.isAndroid) return UpdateTarget.android;
    if (Platform.isWindows) return UpdateTarget.windows;
    if (Platform.isIOS) return UpdateTarget.ios;
    return UpdateTarget.other;
  }

  bool get auto => _local.all()[autoKey] != '0';
  set auto(bool on) => _local.set(autoKey, on ? '1' : '0');

  DateTime? get checkedAt => DateTime.tryParse(_local.all()[checkedKey] ?? '');

  /// The file this device installs; null where only the page opens.
  String? assetFor(ReleaseInfo r) => switch (target) {
        UpdateTarget.android => 'HomeOps-Android-${r.version}.apk',
        UpdateTarget.windows => 'HomeOps-Windows-${r.version}-Setup.exe',
        _ => null,
      };

  /// [1, 8, 0] for "1.8.0"; null when it is not a version.
  static List<int>? parseVersion(String v) {
    final m = RegExp(r'^(\d{1,4})\.(\d{1,4})\.(\d{1,4})$').firstMatch(v.trim());
    return m == null ? null : [for (var i = 1; i <= 3; i++) int.parse(m.group(i)!)];
  }

  /// Below zero when [a] is older than [b].
  static int compareVersions(String a, String b) {
    final x = parseVersion(a) ?? const [0, 0, 0], y = parseVersion(b) ?? const [0, 0, 0];
    for (var i = 0; i < 3; i++) {
      if (x[i] != y[i]) return x[i].compareTo(y[i]);
    }
    return 0;
  }

  /// `<sha256>  <file>` lines (sha256sum's format) as file -> hash.
  static Map<String, String> parseSums(String text) {
    final out = <String, String>{};
    for (final line in const LineSplitter().convert(text)) {
      final m = RegExp(r'^([0-9a-fA-F]{64}) [ *]([A-Za-z0-9._-]{1,120})\s*$').firstMatch(line);
      if (m != null) out[m.group(2)!] = m.group(1)!.toLowerCase();
    }
    return out;
  }

  void _set(UpdateState s) {
    if (!_disposed) state.value = s;
  }

  Map<String, String> get _headers => {'Accept': 'application/vnd.github+json', 'X-GitHub-Api-Version': '2022-11-28', 'User-Agent': 'HomeOps/$current'};

  /// Removes downloads that are installed now, older ones and unfinished
  /// ones (a newer update waiting to be installed stays).
  Future<void> start() async {
    if (downloadDir.isEmpty) return;
    try {
      final d = Directory(downloadDir);
      if (!await d.exists()) return;
      await for (final e in d.list()) {
        if (e is! File) continue;
        final name = p.basename(e.path);
        final v = RegExp(r'-(\d{1,4}\.\d{1,4}\.\d{1,4})[-.]').firstMatch(name)?.group(1);
        if (name.endsWith('.part') || v == null || compareVersions(v, current) <= 0) await _delete(e);
      }
    } catch (e) {
      log.d('update', 'Old downloads not removed: $e');
    }
  }

  /// Asks GitHub for the newest release. With [quiet], a failure leaves the
  /// state as it was (the check of the day).
  Future<ReleaseInfo?> check({bool quiet = false}) async {
    if (state.value.busy) return state.value.release;
    final before = state.value;
    _set(UpdateState(phase: UpdatePhase.checking, release: before.release, checkedAt: before.checkedAt));
    try {
      final r = await _http.get(api, headers: _headers).timeout(const Duration(seconds: 20));
      if (r.statusCode == 404) throw const UpdateException('There is no HomeOps release on GitHub yet.');
      if (r.statusCode == 403 || r.statusCode == 429) throw const UpdateException('GitHub asks to wait a while (too many checks from this network). Try again later.');
      if (r.statusCode != 200) throw UpdateException('GitHub answered ${r.statusCode}.');
      final release = ReleaseInfo.fromJson(jsonDecode(utf8.decode(r.bodyBytes)));
      if (release == null) throw const UpdateException('GitHub\'s answer does not look like a HomeOps release.');
      final now = DateTime.now();
      _local.set(checkedKey, now.toIso8601String());
      final newer = compareVersions(release.version, current) > 0;
      _set(UpdateState(phase: newer ? UpdatePhase.available : UpdatePhase.upToDate, release: release, checkedAt: now));
      log.i('update', newer ? 'HomeOps ${release.version} is available' : 'HomeOps is up to date');
      return release;
    } catch (e) {
      final msg = e is UpdateException
          ? e.message
          : e is TimeoutException
              ? 'GitHub did not answer in time. Check the internet connection and try again.'
              : 'GitHub cannot be reached ($e).';
      log.w('update', 'Check: $msg');
      _set(quiet ? before : UpdateState(phase: UpdatePhase.failed, release: before.release, message: msg, checkedAt: before.checkedAt));
      return null;
    }
  }

  /// The check of the day (at the start and back in front): at most once
  /// in [daily]; a newer release is told through [found].
  Future<void> checkDaily() async {
    if (!auto || _disposed || state.value.busy) return;
    final last = checkedAt;
    if (last != null && DateTime.now().difference(last) < daily) return;
    final r = await check(quiet: true);
    if (r != null && compareVersions(r.version, current) > 0 && !_disposed) _found.add(r);
  }

  /// Downloads this device's file of the release found and checks it.
  Future<void> download() async {
    final r = state.value.release;
    final asset = r == null ? null : assetFor(r);
    if (r == null || asset == null || !r.assets.containsKey(asset) || state.value.busy) return;
    _stop = false;
    _set(UpdateState(phase: UpdatePhase.downloading, release: r, total: r.assets[asset]?.size, checkedAt: state.value.checkedAt));
    try {
      final f = await fetchVerified(r, asset, progress: (got, total) => _set(UpdateState(phase: UpdatePhase.downloading, release: r, received: got, total: total, checkedAt: state.value.checkedAt)));
      _set(UpdateState(phase: UpdatePhase.ready, release: r, file: f.path, checkedAt: state.value.checkedAt));
    } on _Stopped {
      _set(UpdateState(phase: UpdatePhase.available, release: r, checkedAt: state.value.checkedAt));
    } catch (e) {
      log.w('update', 'Download: $e');
      _set(UpdateState(phase: UpdatePhase.failed, release: r, message: e is UpdateException ? e.message : 'The download did not work ($e).', checkedAt: state.value.checkedAt));
    }
  }

  /// Stops a download.
  void stop() => _stop = true;

  /// [asset] of [r], saved in [downloadDir] only after its checksum matched
  /// the signed list of the release. Throws [UpdateException] otherwise.
  Future<File> fetchVerified(ReleaseInfo r, String asset, {void Function(int received, int? total)? progress}) async {
    final a = r.assets[asset], sums = r.assets[sumsName], sig = r.assets[sigName];
    if (a == null) throw UpdateException('The release has no $asset.');
    if (sums == null || sig == null) throw const UpdateException('The release has no signed list of checksums: nothing is installed.');
    final sumsBytes = await _small(sums.url, 64 * 1024);
    final sigBytes = await _small(sig.url, 4 * 1024);
    final keys = _keys;
    if (!(keys == null ? ReleaseKeys.verify(sumsBytes, sigBytes) : ReleaseKeys.verify(sumsBytes, sigBytes, trusted: keys))) {
      throw const UpdateException('The release\'s list of checksums is not signed with the HomeOps release key: nothing is installed.');
    }
    final want = parseSums(utf8.decode(sumsBytes, allowMalformed: true))[asset];
    if (want == null) throw UpdateException('$asset is not in the release\'s signed list: nothing is installed.');
    if (downloadDir.isEmpty) throw const UpdateException('This copy of HomeOps has no folder for downloads.');
    final dir = Directory(downloadDir);
    await dir.create(recursive: true);
    final target = File(p.join(dir.path, asset));
    if (await target.exists() && await _sha256(target) == want) return target;
    final part = File('${target.path}.part');
    final resp = await _http.send(http.Request('GET', a.url)..headers['User-Agent'] = 'HomeOps/$current').timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      await resp.stream.drain<void>().catchError((Object _) {});
      throw UpdateException('GitHub answered ${resp.statusCode} for $asset.');
    }
    final total = resp.contentLength ?? a.size;
    final out = part.openWrite();
    final digest = _DigestSink();
    final hasher = sha256.startChunkedConversion(digest);
    var got = 0;
    var shown = DateTime.now();
    try {
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        if (_stop || _disposed) throw const _Stopped();
        out.add(chunk);
        hasher.add(chunk);
        got += chunk.length;
        if (got > a.size + 1024) throw UpdateException('$asset is bigger than GitHub said.');
        final now = DateTime.now();
        if (progress != null && now.difference(shown) >= const Duration(milliseconds: 200)) {
          shown = now;
          progress(got, total);
        }
      }
      await out.close();
    } catch (e) {
      try {
        await out.close();
      } catch (_) {}
      await _delete(part);
      if (e is _Stopped || e is UpdateException) rethrow;
      if (e is TimeoutException) throw const UpdateException('GitHub stopped sending. Try again.');
      throw UpdateException('The download did not work ($e).');
    }
    hasher.close();
    if (digest.value?.toString() != want) {
      await _delete(part);
      throw UpdateException('$asset is not the file of the signed list (its checksum differs): it was removed, nothing is installed.');
    }
    await _delete(target);
    await _rename(part, target.path);
    progress?.call(got, total);
    log.i('update', '$asset downloaded and checked');
    return target;
  }

  Future<List<int>> _small(Uri url, int max) async {
    final r = await _http.get(url, headers: {'User-Agent': 'HomeOps/$current'}).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw UpdateException('GitHub answered ${r.statusCode} for ${url.pathSegments.last}.');
    if (r.bodyBytes.length > max) throw UpdateException('${url.pathSegments.last} is too big.');
    return r.bodyBytes;
  }

  static Future<String> _sha256(File f) async => (await sha256.bind(f.openRead()).first).toString();

  // Windows: a virus scanner may hold a new download (a Setup.exe above all)
  // for a moment; removing or renaming it tries again for up to 3 seconds.
  static Future<void> _delete(File f) async {
    for (var i = 0;; i++) {
      try {
        if (await f.exists()) await f.delete();
        return;
      } on FileSystemException {
        if (i >= 6) return;
        await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
      }
    }
  }

  static Future<File> _rename(File from, String to) async {
    for (var i = 0;; i++) {
      try {
        return await from.rename(to);
      } on FileSystemException {
        if (i >= 6) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 150 * (i + 1)));
      }
    }
  }

  static const _channel = MethodChannel('homeops/update');

  /// Hands the checked file to the system. Android: its installer opens
  /// (the first time it asks to allow HomeOps to install apps). Windows:
  /// see [windowsCommand]; the caller then closes HomeOps. Null when it
  /// started, else what to tell.
  Future<String?> install() async {
    final s = state.value;
    final file = s.file;
    if (s.phase != UpdatePhase.ready || file == null) return 'Download the update first.';
    switch (target) {
      case UpdateTarget.android:
        try {
          if (!(await _channel.invokeMethod<bool>('canInstall') ?? false)) {
            await _channel.invokeMethod<bool>('allowInstalls');
            return 'Android asks you once to allow HomeOps to install apps: switch it on, come back and tap Install again.';
          }
          final r = await _channel.invokeMethod<String>('install', {'path': file});
          if (r != 'started') return 'Android\'s installer did not open ($r).';
          _set(UpdateState(phase: UpdatePhase.ready, release: s.release, file: file, checkedAt: s.checkedAt, message: 'Android\'s installer is open: tap Update there.'));
          return null;
        } on PlatformException catch (e) {
          return 'Android\'s installer did not open (${e.message}).';
        }
      case UpdateTarget.windows:
        try {
          final (exe, args) = windowsCommand(file, pid);
          await Process.start(exe, args, mode: ProcessStartMode.detached);
          _set(UpdateState(phase: UpdatePhase.installing, release: s.release, file: file, checkedAt: s.checkedAt));
          return null;
        } catch (e) {
          return 'The Setup did not start ($e).';
        }
      default:
        return 'Here the update is installed from the release page.';
    }
  }

  /// Windows: a hidden PowerShell waits until HomeOps (process [appPid]) has
  /// closed, then runs the Setup without questions; the Setup's /update=1
  /// opens HomeOps again when it is done (installer\homeops.iss).
  static (String, List<String>) windowsCommand(String setup, int appPid) {
    final quoted = setup.replaceAll("'", "''");
    return (
      'powershell.exe',
      [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-WindowStyle',
        'Hidden',
        '-Command',
        "Wait-Process -Id $appPid -Timeout 60 -ErrorAction SilentlyContinue; "
            "Start-Process -FilePath '$quoted' -ArgumentList '/SILENT','/SUPPRESSMSGBOXES','/NORESTART','/update=1'",
      ],
    );
  }

  void dispose() {
    _disposed = true;
    _stop = true;
    if (_ownHttp) _http.close();
    unawaited(_found.close());
    state.dispose();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
