import 'dart:async';
import 'dart:math' as math;

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/foundation.dart';

import '../core/app_info.dart';
import '../core/app_log.dart';
import '../core/shell.dart';
import '../data/repositories.dart';
import '../models/activity.dart';
import '../models/connection.dart';
import '../models/host_key.dart';
import '../models/server.dart';
import '../services/activity_log.dart';
import '../services/credential_service.dart';
import 'host_key_verifier.dart';
import 'ssh_errors.dart';
import 'ssh_session.dart';

/// Asks the user to approve an unknown or changed host key. Registered by
/// the UI layer; returns the user's decision.
typedef HostKeyPromptHandler = Future<HostKeyDecision> Function(HostKeyPrompt prompt);

/// Opens an SSH socket. Replaceable in tests.
typedef SocketFactory = Future<SSHSocket> Function(String host, int port, Duration timeout);

Future<SSHSocket> _defaultSocketFactory(String host, int port, Duration timeout) async =>
    _EndsQuietly(await SSHSocket.connect(host, port, timeout: timeout));

/// A socket whose late write error (the connection had already ended, e.g.
/// it was closed while a keep-alive was being written, or the network
/// changed) is logged instead of surfacing as an unhandled error. The SSH
/// client still sees the socket end.
class _EndsQuietly implements SSHSocket {
  _EndsQuietly(this._inner) : _done = _inner.done.catchError((Object e) => log.d('ssh', 'Socket ended: $e'));

  final SSHSocket _inner;
  final Future<void> _done;

  @override
  Stream<Uint8List> get stream => _inner.stream;

  @override
  StreamSink<List<int>> get sink => _inner.sink;

  @override
  Future<void> get done => _done;

  @override
  Future<void> close() => _inner.close().catchError((Object e) => log.d('ssh', 'Socket close: $e'));

  @override
  void destroy() => _inner.destroy();

  @override
  Future<void> flush() => _inner.flush();
}

/// SSH algorithm preferences. dartssh2 implements the ciphers in Dart; in an
/// AOT build against OpenSSH 9.6 (tool/sftp_bench.dart) SFTP reached about
/// 14-18 MB/s with chacha20-poly1305, 6 MB/s with aes128-ctr and under
/// 1 MB/s with AES-GCM, so GCM is only used when nothing else is offered.
/// All listed algorithms are current OpenSSH defaults.
const SSHAlgorithms sshAlgorithms = SSHAlgorithms(
  cipher: [
    SSHCipherType.chacha20poly1305,
    SSHCipherType.aes128ctr,
    SSHCipherType.aes256ctr,
    SSHCipherType.aes128gcm,
    SSHCipherType.aes256gcm,
  ],
);

/// Owns one [ServerConnection] per server and shared connection policy.
class ConnectionManager {
  ConnectionManager({
    required ServerRepository servers,
    required CredentialService credentials,
    required HostKeyVerifier verifier,
    required ActivityLog activity,
    required Duration Function() connectTimeout,
    SocketFactory? socketFactory,
  })  : _servers = servers,
        _credentials = credentials,
        _verifier = verifier,
        _activity = activity,
        _connectTimeout = connectTimeout,
        _socketFactory = socketFactory ?? _defaultSocketFactory;

  final ServerRepository _servers;
  final CredentialService _credentials;
  final HostKeyVerifier _verifier;
  final ActivityLog _activity;
  final Duration Function() _connectTimeout;
  final SocketFactory _socketFactory;

  final Map<String, ServerConnection> _connections = {};

  /// Set by the UI to show host key approval dialogs.
  HostKeyPromptHandler? promptHandler;

  /// Host key prompts raised by background connections (no dialog was shown).
  final ValueNotifier<List<HostKeyPrompt>> pendingHostKeys = ValueNotifier(const []);

  final StreamController<String> _changes = StreamController<String>.broadcast();

  /// Emits a server id whenever that server's [ConnectionInfo] changes.
  Stream<String> get changes => _changes.stream;

  HostKeyVerifier get verifier => _verifier;
  CredentialService get credentials => _credentials;

  ServerConnection of(ServerConfig server) {
    final existing = _connections[server.id];
    if (existing != null) {
      existing._updateConfig(server);
      return existing;
    }
    final c = ServerConnection._(this, server);
    _connections[server.id] = c;
    return c;
  }

  ServerConnection? existing(String serverId) => _connections[serverId];

  ConnectionInfo info(String serverId) => _connections[serverId]?.info.value ?? const ConnectionInfo.initial();

  Iterable<ServerConnection> get all => _connections.values;

  /// Called after the server configuration was edited: drops the current
  /// connection so that the new settings take effect.
  void serverUpdated(ServerConfig server) {
    final c = _connections[server.id];
    if (c == null) return;
    c._updateConfig(server);
    c.disconnect(reason: 'Configuration changed');
  }

  void remove(String serverId) {
    _connections.remove(serverId)?.disconnect(reason: 'Server removed');
    _dropPending(serverId);
  }

  void disconnectAll() {
    for (final c in _connections.values) {
      c.disconnect(reason: 'Disconnected');
    }
  }

  /// Clears background retry delays, e.g. when the app returns to the
  /// foreground or the network changed.
  void resetBackoff() {
    for (final c in _connections.values) {
      c._failures = 0;
      c._nextRetry = null;
    }
  }

  void _addPending(HostKeyPrompt p) {
    final list = pendingHostKeys.value.where((e) => e.server.id != p.server.id).toList()..add(p);
    pendingHostKeys.value = List.unmodifiable(list);
  }

  void _dropPending(String serverId) {
    if (pendingHostKeys.value.any((e) => e.server.id == serverId)) {
      pendingHostKeys.value = List.unmodifiable(pendingHostKeys.value.where((e) => e.server.id != serverId));
    }
  }

  void _emit(String serverId) {
    if (!_changes.isClosed) _changes.add(serverId);
  }

  void dispose() {
    disconnectAll();
    _changes.close();
  }
}

/// Lifecycle of the SSH connection to one server: lazy connect, address
/// fallback, host key verification, background backoff, reconnect.
class ServerConnection {
  ServerConnection._(this._manager, this._server);

  final ConnectionManager _manager;
  ServerConfig _server;
  SshSessionHandle? _handle;
  Future<SshSessionHandle>? _connecting;
  int _failures = 0;
  DateTime? _nextRetry;
  bool _everConnected = false;
  bool _wasOnline = false;

  /// Whether Docker on this host needs sudo (learned at runtime).
  bool dockerNeedsSudo = false;

  final ValueNotifier<ConnectionInfo> info = ValueNotifier(const ConnectionInfo.initial());

  ServerConfig get server => _server;
  SshSessionHandle? get handle => (_handle != null && !_handle!.isClosed) ? _handle : null;
  bool get isConnected => handle != null;

  void _updateConfig(ServerConfig s) => _server = s;

  void _set(ConnectionInfo next) {
    info.value = next;
    _manager._emit(_server.id);
  }

  /// Returns a live session, connecting if necessary.
  ///
  /// With [interactive] the user initiated the action: background backoff is
  /// ignored and unknown host keys are presented for approval.
  Future<SshSessionHandle> ensure({bool interactive = false}) {
    final h = handle;
    if (h != null) return Future.value(h);
    final pending = _connecting;
    if (pending != null) return pending;
    if (!interactive) {
      final status = info.value.status;
      // Security / credential problems are never retried in the background.
      if (status.needsAttention && info.value.failure != null) {
        return Future.error(info.value.failure!);
      }
      final next = _nextRetry;
      if (next != null && DateTime.now().isBefore(next) && info.value.failure != null) {
        return Future.error(info.value.failure!);
      }
    }
    final f = _connect(interactive: interactive);
    _connecting = f;
    f.whenComplete(() => _connecting = null).ignore();
    return f;
  }

  Future<SshSessionHandle> _connect({required bool interactive}) async {
    _set(info.value.copyWith(status: ConnectionStatus.connecting, since: DateTime.now(), clearNextRetry: true));
    try {
      final h = await _attempt(interactive: interactive);
      _onConnected(h);
      return h;
    } catch (e, st) {
      final failure = e is ConnectionFailure ? e : classifySshError(e);
      _onFailed(failure);
      Error.throwWithStackTrace(failure, st);
    }
  }

  Future<SshSessionHandle> _attempt({required bool interactive}) async {
    final server = _server;
    final creds = await _manager._credentials.resolve(server);
    final candidates = server.candidateAddresses;
    if (candidates.isEmpty) {
      throw const ConnectionFailure(FailureKind.unreachable, 'No address is configured for this server.');
    }
    ConnectionFailure? firstNetworkFailure;
    HostKeyPrompt? mismatchPrompt;

    for (final address in candidates) {
      var verdict = HostKeyVerdict.notChecked;
      HostKeyPrompt? prompt;
      SSHClient? client;
      try {
        final socket = await _manager._socketFactory(address, server.port, _manager._connectTimeout());
        client = SSHClient(
          socket,
          username: server.username,
          ident: AppInfo.sshIdent,
          algorithms: sshAlgorithms,
          onVerifyHostKey: (type, fingerprintBytes) {
            final fp = HostKeyVerifier.decodeFingerprint(fingerprintBytes);
            final r = _manager._verifier.check(server: server, address: address, keyType: type, fingerprint: fp);
            verdict = r.verdict;
            prompt = r.prompt;
            return r.verdict == HostKeyVerdict.trusted;
          },
          identities: creds.identities,
          onPasswordRequest: creds.password == null ? null : () => creds.password,
          keepAliveInterval: const Duration(seconds: 15),
          handshakeTimeout: _manager._connectTimeout() + const Duration(seconds: 10),
          authTimeout: const Duration(seconds: 30),
        );
        await client.authenticated;
        _manager._dropPending(server.id);
        return SshSessionHandle(client: client, address: address, connectedAt: DateTime.now());
      } catch (e) {
        try {
          client?.close();
        } catch (_) {}
        final failure = classifySshError(e, address: address, hostKey: verdict);
        log.w('ssh', 'Connect ${server.name} via $address failed: ${failure.message}', failure.detail);

        if (verdict == HostKeyVerdict.unknown && prompt != null) {
          final handler = _manager.promptHandler;
          if (interactive && handler != null) {
            final decision = await handler(prompt!);
            if (decision == HostKeyDecision.trust) {
              _manager._verifier.approve(prompt!);
              _manager._dropPending(server.id);
              return _attempt(interactive: interactive);
            }
            _manager._verifier.reject(prompt!);
            throw const ConnectionFailure(
              FailureKind.hostKeyUnknown,
              'Host key not approved. The connection was cancelled.',
            );
          }
          _manager._addPending(prompt!);
          throw failure;
        }
        if (verdict == HostKeyVerdict.mismatch) {
          // The address may now belong to another machine (stale LAN IP);
          // keep trying the other addresses but never accept this key.
          mismatchPrompt ??= prompt;
          continue;
        }
        if (failure.kind == FailureKind.authFailed ||
            failure.kind == FailureKind.keyInvalid ||
            failure.kind == FailureKind.credentialsMissing) {
          throw failure;
        }
        firstNetworkFailure ??= failure;
      }
    }

    if (mismatchPrompt != null) {
      _manager._addPending(mismatchPrompt);
      throw classifySshError(Exception('host key mismatch'),
          address: mismatchPrompt.address, hostKey: HostKeyVerdict.mismatch);
    }
    throw firstNetworkFailure ??
        const ConnectionFailure(FailureKind.unreachable, 'The server could not be reached.');
  }

  void _onConnected(SshSessionHandle h) {
    _handle = h;
    _failures = 0;
    _nextRetry = null;
    final now = DateTime.now();
    if (_server.lastGoodAddress != h.address) {
      _manager._servers.setLastGoodAddress(_server.id, h.address);
      _server = _server.copyWith(lastGoodAddress: h.address, updatedAt: _server.updatedAt);
    }
    _set(ConnectionInfo(
      status: ConnectionStatus.connected,
      address: h.address,
      since: now,
      lastSuccess: now,
      serverVersion: h.serverVersion,
    ));
    if (!_everConnected || !_wasOnline) {
      _manager._activity.record(
        category: ActivityCategory.connection,
        action: _everConnected ? 'Back online' : 'Connected',
        outcome: ActivityOutcome.success,
        server: _server,
        target: h.address,
        message: h.serverVersion,
      );
    }
    _everConnected = true;
    _wasOnline = true;
    h.done.then((_) => _onClosed(h), onError: (Object _) => _onClosed(h));
  }

  void _onClosed(SshSessionHandle h) {
    if (!identical(_handle, h)) return;
    _handle = null;
    log.i('ssh', 'Connection to ${_server.name} closed');
    if (info.value.status == ConnectionStatus.connected) {
      _set(info.value.copyWith(status: ConnectionStatus.disconnected, since: DateTime.now()));
    }
  }

  void _onFailed(ConnectionFailure f) {
    _failures++;
    final delaySec = math.min(300, 5 * math.pow(2, math.min(_failures - 1, 6)).toInt());
    _nextRetry = f.retryable ? DateTime.now().add(Duration(seconds: delaySec)) : null;
    _set(ConnectionInfo(
      status: f.status,
      failure: f,
      address: info.value.address,
      since: DateTime.now(),
      lastSuccess: info.value.lastSuccess,
      nextRetryAt: _nextRetry,
      serverVersion: info.value.serverVersion,
    ));
    if (_wasOnline || !_everConnected && _failures == 1) {
      _manager._activity.record(
        category: ActivityCategory.connection,
        action: _wasOnline ? 'Went offline' : 'Connection failed',
        outcome: f.status.needsAttention ? ActivityOutcome.failure : ActivityOutcome.warning,
        server: _server,
        message: f.message,
      );
    }
    _wasOnline = false;
  }

  /// Marks the connection as dead (e.g. a command timed out and ping failed).
  void markBroken(String reason) {
    final h = _handle;
    if (h == null) return;
    log.w('ssh', 'Dropping connection to ${_server.name}: $reason');
    _handle = null;
    h.close();
    _onFailed(ConnectionFailure(FailureKind.timeout, 'The server stopped responding.', detail: reason));
  }

  void disconnect({String reason = 'Disconnected'}) {
    final h = _handle;
    _handle = null;
    h?.close();
    _failures = 0;
    _nextRetry = null;
    _wasOnline = false;
    _set(ConnectionInfo(
      status: ConnectionStatus.disconnected,
      since: DateTime.now(),
      lastSuccess: info.value.lastSuccess,
      address: info.value.address,
    ));
    log.i('ssh', '${_server.name}: $reason');
  }

  /// Runs a command, reconnecting once if the connection dropped in between.
  ///
  /// With [privileged] the command is run through sudo according to the
  /// server's [SudoMode]. The sudo password is passed on stdin, never on the
  /// command line.
  Future<CommandResult> run(
    String command, {
    Duration timeout = const Duration(seconds: 30),
    bool privileged = false,
    bool interactive = false,
    int maxBytes = 16 * 1024 * 1024,
    String? input,
  }) async {
    var wrapped = command;
    // [input] goes to the command's stdin (never on the command line): the
    // HomeOps Web settings (1.7.0). Not with a sudo password.
    String? stdin = input;
    if (privileged && _server.username != 'root') {
      switch (_server.sudoMode) {
        case SudoMode.none:
          break;
        case SudoMode.passwordless:
          wrapped = 'sudo -n -- sh -c ${shQuote(command)}';
        case SudoMode.password:
          final pw = await _manager._credentials.sudoPassword(_server);
          if (pw == null) {
            throw const ConnectionFailure(
              FailureKind.credentialsMissing,
              'sudo is enabled for this server but no sudo password is stored. Edit the server to add it.',
            );
          }
          wrapped = 'sudo -k -S -p "" -- sh -c ${shQuote(command)}';
          stdin = '$pw\n';
      }
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final h = await ensure(interactive: interactive);
      try {
        final r = await h.run(wrapped, timeout: timeout, stdin: stdin, maxBytes: maxBytes);
        if (r.timedOut && !await h.ping()) markBroken('command timed out');
        return r;
      } on TimeoutException {
        if (!await h.ping()) markBroken('channel open timed out');
        throw ConnectionFailure(FailureKind.timeout, 'The server did not respond in time.', detail: command.split(' ').first);
      } catch (e) {
        if (h.isClosed && attempt == 0) continue;
        if (e is ConnectionFailure) rethrow;
        throw classifySshError(e, address: h.address);
      }
    }
    throw const ConnectionFailure(FailureKind.unreachable, 'The connection was lost.');
  }

  /// Whether privileged commands will use sudo on this server.
  bool get usesSudo => _server.username != 'root' && _server.sudoMode != SudoMode.none;
}
