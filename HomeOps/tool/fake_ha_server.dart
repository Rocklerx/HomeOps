// Stand-in Home Assistant for the emulator check (never the owner's real one).
//
//   dart run tool/fake_ha_server.dart --port 18123 --token emulator-test-token --deaf switch.socket_3
//
// Listens on 127.0.0.1 only; the Android emulator reaches it as 10.0.2.2.
// Devices answer 1.5 s (--delay-ms) after a command (so "Switching…" can be seen);
// --deaf entities never answer. Stops by itself after --minutes (30).
import 'dart:async';
import 'dart:io';

import '../test/support/fake_ha.dart';

Future<void> main(List<String> args) async {
  String arg(String name, String fallback) {
    final i = args.indexOf('--$name');
    return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
  }

  final ha = FakeHomeAssistant(token: arg('token', 'emulator-test-token'), delay: Duration(milliseconds: int.parse(arg('delay-ms', '1500'))))..addHome();
  for (var i = 0; i < args.length - 1; i++) {
    if (args[i] == '--deaf') ha.deaf.add(args[i + 1]);
    // 1.5.1: apps the stand-in Apple TV opens without reporting them, like
    // the owner's real one (e.g. --silent-apps YouTube,Settings).
    if (args[i] == '--silent-apps') ha.silentApps.addAll(args[i + 1].split(',').where((s) => s.isNotEmpty));
  }
  await ha.start(port: int.parse(arg('port', '18123')));
  stdout.writeln('FAKE_HA_READY 127.0.0.1:${ha.port} deaf=${ha.deaf.join(',')} silent=${ha.silentApps.join(',')}');
  // Every service call in one line (the emulator check reads them).
  var seen = 0;
  Timer.periodic(const Duration(milliseconds: 500), (_) {
    for (; seen < ha.calls.length; seen++) {
      final c = ha.calls[seen];
      // The time the call arrived (HH:mm:ss.mmm) at the end of the line.
      final at = seen < ha.callTimes.length ? ha.callTimes[seen].toIso8601String().substring(11, 23) : '';
      stdout.writeln('CALL ${c['domain']}.${c['service']} ${(c['target'] as Map?)?['entity_id'] ?? ''} ${c['service_data'] ?? ''} @$at');
    }
  });
  final minutes = int.parse(arg('minutes', '30'));
  final timer = Timer(Duration(minutes: minutes), () async {
    stdout.writeln('FAKE_HA_STOP after $minutes min, ${ha.calls.length} service calls');
    await ha.stop();
    exit(0);
  });
  ProcessSignal.sigint.watch().listen((_) async {
    timer.cancel();
    stdout.writeln('FAKE_HA_STOP ${ha.calls.length} service calls');
    await ha.stop();
    exit(0);
  });
}
