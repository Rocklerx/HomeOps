import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/companion_repository.dart';
import 'package:homeops/data/database.dart';
import 'package:homeops/data/home_repository.dart';
import 'package:homeops/data/secret_store.dart';
import 'package:homeops/services/app_services.dart';
import 'package:homeops/services/home/ha_client.dart';
import 'package:homeops/services/home/home_models.dart';
import 'package:homeops/services/home/home_service.dart';
import 'package:homeops/services/home/scene_runner.dart';
import 'package:homeops/services/sync/sync_crypto.dart';
import 'package:homeops/services/sync/sync_store.dart';

import '../support/fake_ha.dart';

class _Host implements SceneHost {
  bool night = false;
  final pages = <String>[];
  @override
  bool get nightMode => night;
  @override
  Future<void> setNightMode(bool on) async => night = on;
  @override
  void showPage(String page) => pages.add(page);
}

Future<void> _until(bool Function() ok, {Duration max = const Duration(seconds: 5)}) async {
  final end = DateTime.now().add(max);
  while (!ok()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('condition not met');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late FakeHomeAssistant ha;
  late AppDatabase db;
  late MemorySecretStore secrets;
  late SharedSettings shared;
  late HomeRepository repo;
  late HomeService home;

  setUp(() async {
    ha = FakeHomeAssistant()..addHome();
    await ha.start();
    db = AppDatabase.inMemory();
    secrets = MemorySecretStore();
    shared = SharedSettings(db);
    repo = HomeRepository(db, shared);
    home = HomeService(
      db: db,
      secrets: secrets,
      shared: shared,
      repo: repo,
      confirmTimeout: const Duration(milliseconds: 800),
      appTimeout: const Duration(milliseconds: 800),
      tvStepTimeout: const Duration(milliseconds: 400),
      tvSettle: const Duration(milliseconds: 20),
      tvLaunchWait: const Duration(milliseconds: 30),
      tvAfterKeyWait: const Duration(milliseconds: 120),
    );
  });

  tearDown(() async {
    home.dispose();
    await ha.stop();
    db.close();
  });

  Future<void> connect() async {
    // Home Wi-Fi address is dead (nothing listens on port 9), Tailscale works.
    await home.configure(home: '127.0.0.1:9', tailscale: ha.base.toString(), token: 'test-token');
    await _until(() => home.status.value.connected);
  }

  void pick() {
    var i = 0;
    for (final e in ['switch.socket_1', 'switch.socket_2', 'switch.socket_3', 'switch.socket_4', 'light.bulb', 'media_player.echo_1', 'media_player.apple_tv']) {
      repo.saveDevice(HomeDevice(entityId: e, kind: HomeDevice.guessKind(e, home.entity(e)?.attributes ?? const {}), sortOrder: i++));
    }
  }

  group('Home Assistant connection', () {
    test('addresses are normalised; port 8123 is the default', () {
      expect(HomeService.parseAddress('192.168.1.20').toString(), 'http://192.168.1.20:8123');
      expect(HomeService.parseAddress('http://c1:8123/').toString(), 'http://c1:8123');
      expect(HomeService.parseAddress('https://c1.tail.ts.net').toString(), 'https://c1.tail.ts.net');
      expect(HomeService.parseAddress('ftp://x'), isNull);
      expect(HomeService.parseAddress(''), isNull);
      expect(HaConnection.websocketUrl(Uri.parse('https://c1.tail.ts.net')).toString(), 'wss://c1.tail.ts.net/api/websocket');
    });

    test('connects through the address that answers, reads states and the user', () async {
      await connect();
      final st = home.status.value;
      expect(st.via, 'Tailscale');
      expect(st.haVersion, '2026.11.2');
      expect(st.user, 'homeops');
      expect(st.admin, isFalse);
      expect(home.entity('switch.socket_1')!.isOn, isTrue);
      expect(await secrets.read(SecretKeys.homeAssistantToken), 'test-token');
      expect(shared.get(HomeService.tailscaleUrlKey), ha.base.toString());
    });

    test('when both addresses answer, the encrypted Tailscale one is used', () async {
      await home.configure(home: '127.0.0.1:${ha.port}', tailscale: 'localhost:${ha.port}', token: 'test-token');
      await _until(() => home.status.value.connected);
      expect(home.status.value.via, 'Tailscale');
    });

    test('home Wi-Fi is used when Tailscale does not answer', () async {
      await home.configure(home: '127.0.0.1:${ha.port}', tailscale: '127.0.0.1:9', token: 'test-token');
      await _until(() => home.status.value.connected);
      expect(home.status.value.via, 'home Wi-Fi');
    });

    test('a wrong token is refused and not retried', () async {
      await home.configure(home: '', tailscale: ha.base.toString(), token: 'wrong');
      await _until(() => home.status.value.phase == HomePhase.authFailed);
      expect(home.status.value.error, contains('refused the token'));
    });

    test('test() reports every address without saving anything', () async {
      final r = await home.test(home: '127.0.0.1:9', tailscale: ha.base.toString(), token: 'test-token');
      expect(r, hasLength(2));
      expect(r[0].ok, isFalse);
      expect(r[1].ok, isTrue);
      expect(r[1].entities, greaterThan(8));
      expect(shared.get(HomeService.homeUrlKey), isNull);
      expect(await secrets.read(SecretKeys.homeAssistantToken), isNull);
    });

    test('live states: a change in Home Assistant shows at once', () async {
      await connect();
      ha.put('switch.socket_3', 'on');
      await _until(() => home.entity('switch.socket_3')!.isOn);
    });

    test('reconnects after Home Assistant restarted', () async {
      await connect();
      await ha.dropConnections();
      await _until(() => home.status.value.phase == HomePhase.offline);
      await _until(() => home.status.value.connected, max: const Duration(seconds: 12));
    });
  });

  group('confirmed actions', () {
    test('switching shows success only after the device reported it', () async {
      await connect();
      final f = home.setPower('switch.socket_2', true);
      await _until(() => home.op('switch.socket_2')?.pending ?? false);
      expect(home.entity('switch.socket_2')!.isOff, isTrue, reason: 'nothing optimistic');
      final r = await f;
      expect(r.outcome, OpOutcome.confirmed);
      expect(home.entity('switch.socket_2')!.isOn, isTrue);
      expect(ha.calls.last['service'], 'turn_on');
      expect(ha.calls.last['domain'], 'switch');
    });

    test('a device that does not answer is "not confirmed"', () async {
      await connect();
      ha.deaf.add('switch.socket_4');
      final r = await home.setPower('switch.socket_4', true);
      expect(r.outcome, OpOutcome.notConfirmed);
      expect(r.message, contains('check the device'));
      expect(home.entity('switch.socket_4')!.isOff, isTrue);
    });

    test('already in that state: no command, confirmed by the current state', () async {
      await connect();
      final before = ha.calls.length;
      final r = await home.setPower('switch.socket_1', true);
      expect(r.ok, isTrue);
      expect(ha.calls.length, before);
    });

    test('an unavailable device is never shown as switched', () async {
      await connect();
      ha.put('switch.socket_3', 'unavailable');
      await _until(() => home.entity('switch.socket_3')!.unavailable);
      ha.deaf.add('switch.socket_3');
      final r = await home.setPower('switch.socket_3', true);
      expect(r.ok, isFalse);
    });

    test('light brightness and warm colour', () async {
      await connect();
      final r = await home.setLight('light.bulb', level: 20, color: 'warm');
      expect(r.ok, isTrue);
      expect(home.entity('light.bulb')!.brightnessPct, 20);
      final data = (ha.calls.last['service_data']! as Map).cast<String, Object?>();
      expect(data['brightness_pct'], 20);
      expect(data['color_temp_kelvin'], 2700);
    });

    test('Apple TV: wakes it, opens the app, confirmed only by the reported app', () async {
      await connect();
      final r = await home.launchApp('media_player.apple_tv', 'Neptune');
      expect(r.ok, isTrue, reason: r.message);
      expect(r.message, contains('Neptune is open'));
      expect(home.entity('media_player.apple_tv')!.appName, 'Neptune');
      expect(ha.calls.map((c) => c['service']), containsAllInOrder(['turn_on', 'select_source']));
    });

    // 1.5.1, the owner: "if i click YT in app the app opens in TV but app
    // says error, app could not be opened". A real Apple TV names only the
    // app that last played something.
    test('Apple TV that does not report the app: "sent", never "could not be opened"', () async {
      await connect();
      ha.put('media_player.apple_tv', 'idle');
      await _until(() => home.entity('media_player.apple_tv')!.state == 'idle');
      ha.silentApps.add('YouTube');
      final r = await home.launchApp('media_player.apple_tv', 'YouTube');
      expect(r.outcome, OpOutcome.sent, reason: r.message);
      expect(r.accepted, isTrue);
      expect(r.message, contains('sent'));
      expect(r.line, startsWith('→'));
      expect(ha.tvFront, 'YouTube', reason: 'it did open on the TV');
    });

    // 1.5.1, the owner: "I click on neptune in my app, [the TV] stays in
    // Home screen and app says neptune opened" (the old name looked like
    // "already open", so nothing was sent).
    test('an old app name does not stop the request', () async {
      await connect();
      ha.silentApps.add('Neptune');
      ha.put('media_player.apple_tv', 'idle', {'app_name': 'Neptune', 'source': 'Neptune'});
      await _until(() => home.entity('media_player.apple_tv')!.appName == 'Neptune');
      ha.tvFront = null; // the Home screen
      final r = await home.launchApp('media_player.apple_tv', 'Neptune');
      expect(ha.calls.where((c) => c['service'] == 'select_source').map((c) => (c['service_data']! as Map)['source']), ['Neptune']);
      await _until(() => ha.tvFront == 'Neptune'); // the stand-in answers a moment later
      expect(ha.tvFront, 'Neptune');
      expect(r.outcome, OpOutcome.sent, reason: 'its name was there before, so it proves nothing');
      expect(r.message, isNot(contains('already')));
    });

    test('an app the Apple TV does not have is not sent', () async {
      await connect();
      final r = await home.launchApp('media_player.apple_tv', 'Some other app');
      expect(r.outcome, OpOutcome.failed);
      expect(r.message, contains("not in the Apple TV's list"));
      expect(ha.calls.where((c) => c['service'] == 'select_source'), isEmpty);
    });

    test('Echo pause confirmed by its state', () async {
      await connect();
      final r = await home.media('media_player.echo_1', 'pause');
      expect(r.ok, isTrue);
      expect(home.entity('media_player.echo_1')!.paused, isTrue);
    });

    test('switching several: essential devices stay on', () async {
      await connect();
      pick();
      repo.saveDevice(repo.device('switch.socket_1')!.copyWith(essential: true));
      final r = await home.setMany(['switch.socket_1', 'light.bulb'], false);
      expect(r['switch.socket_1']!.outcome, OpOutcome.skipped);
      expect(r['light.bulb']!.ok, isTrue);
      expect(home.entity('switch.socket_1')!.isOn, isTrue);
    });
  });

  group('devices', () {
    test('kinds are guessed from Home Assistant', () {
      expect(HomeDevice.guessKind('switch.x', const {}), DeviceKind.socket);
      expect(HomeDevice.guessKind('light.x', const {}), DeviceKind.light);
      expect(HomeDevice.guessKind('media_player.living_room', const {'friendly_name': 'Living room Apple TV'}), DeviceKind.appletv);
      expect(HomeDevice.guessKind('media_player.kitchen', const {'friendly_name': 'Kitchen Echo'}), DeviceKind.echo);
      expect(HomeDevice.guessKind('media_player.tv', const {'friendly_name': 'TV'}), DeviceKind.media);
    });

    test('device settings and groups are stored', () {
      repo.saveDevice(const HomeDevice(entityId: 'media_player.echo_1', name: 'Kitchen', kind: DeviceKind.echo, extra: {'ping': 'binary_sensor.echo_1_ping'}));
      final d = repo.device('media_player.echo_1')!;
      expect(d.name, 'Kitchen');
      expect(d.ping, 'binary_sensor.echo_1_ping');
      final g = repo.saveGroup(name: 'Sockets', entities: ['switch.socket_1', 'switch.socket_2']);
      expect(repo.groups().single.entities, ['switch.socket_1', 'switch.socket_2']);
      repo.removeGroup(g.id);
      expect(repo.groups(), isEmpty);
    });

    test('default scenes are added once; a deleted one stays deleted', () {
      repo.ensureDefaultScenes();
      expect(repo.scenes().map((s) => s.id), ['good-morning', 'movie-time', 'good-night', 'away']);
      expect(repo.scene('good-night')!.confirm, isTrue);
      expect(repo.scene('away')!.confirm, isTrue);
      expect(repo.scene('good-morning')!.confirm, isFalse);
      repo.removeScene('away');
      repo.ensureDefaultScenes();
      expect(repo.scene('away'), isNull);
    });

    test('scene steps survive a round trip', () {
      final s = Scene.defaults()[1];
      repo.saveScene(s);
      final back = repo.scene(s.id)!;
      expect(back.stepsJson, s.stepsJson);
      expect(back.steps[1].label, 'TV socket');
      expect(back.steps[2].app, 'Neptune');
    });
  });

  group('scenes', () {
    test('plan: essential devices are skipped, asking devices make it ask', () async {
      await connect();
      pick();
      repo.saveDevice(repo.device('switch.socket_1')!.copyWith(essential: true));
      repo.saveDevice(repo.device('switch.socket_2')!.copyWith(confirmOff: true));
      final plan = SceneRunner(home).plan(Scene.defaults()[2]); // Good night
      final s1 = plan.items.firstWhere((i) => i.entityId == 'switch.socket_1');
      expect(s1.state, ItemState.skipped);
      expect(s1.message, contains('Essential'));
      expect(plan.asks, ['Socket 2']);
      expect(plan.needsConfirmation, isTrue);
      expect(plan.items.where((i) => i.entityId == 'light.bulb').single.label, 'Switch off Bulb');
    });

    test('plan: a step without its device is shown as not set up', () async {
      await connect();
      pick();
      final plan = SceneRunner(home).plan(Scene.defaults()[1]); // Movie time
      final tv = plan.items.firstWhere((i) => i.step.label == 'TV socket');
      expect(tv.state, ItemState.skipped);
      expect(tv.message, contains('Choose the TV socket'));
    });

    test('Good night runs, every step confirmed, red night mode, night clock; Undo restores', () async {
      await connect();
      pick();
      final runner = SceneRunner(home);
      final host = _Host();
      final run = SceneRun(runner.plan(Scene.defaults()[2]));
      await runner.run(run, host);
      expect(run.done, isTrue);
      expect(run.items.where((i) => i.device).every((i) => i.state == ItemState.confirmed), isTrue, reason: run.summary);
      expect(home.entity('light.bulb')!.isOff, isTrue);
      expect(home.entity('switch.socket_1')!.isOff, isTrue);
      expect(host.night, isTrue);
      expect(host.pages, ['night_clock']);
      expect(run.summary, startsWith('All'));
      expect(run.canUndo, isTrue);
      await runner.undo(run, host);
      expect(run.undone, isTrue);
      expect(home.entity('light.bulb')!.isOn, isTrue);
      expect(home.entity('light.bulb')!.brightnessPct, 80);
      expect(home.entity('switch.socket_1')!.isOn, isTrue);
      expect(host.night, isFalse);
    });

    test('the end result names the steps that did not complete', () async {
      await connect();
      pick();
      ha.deaf.add('switch.socket_1');
      final runner = SceneRunner(home);
      final run = SceneRun(runner.plan(Scene.defaults()[3])); // Away
      await runner.run(run, _Host());
      expect(run.items.firstWhere((i) => i.entityId == 'switch.socket_1').state, ItemState.notConfirmed);
      expect(run.summary, contains('did not complete'));
      expect(run.summary, contains('Socket 1'));
    });

    test('Undo is offered for 30 seconds only', () async {
      await connect();
      pick();
      var now = DateTime(2026, 11, 28, 22, 30);
      final runner = SceneRunner(home);
      final run = SceneRun(runner.plan(Scene.defaults()[3]), clock: () => now);
      await runner.run(run, _Host());
      expect(run.canUndo, isTrue);
      now = now.add(const Duration(seconds: 31));
      expect(run.canUndo, isFalse);
    });

    test('devices, scenes, addresses and the token reach the other device (sync)', () async {
      // No Home Assistant reachable in this test.
      Future<HaConnection> offline(Uri u, String t, {Duration timeout = const Duration(seconds: 1)}) async => throw const HaException('offline');
      final a = AppServices.forTesting(secrets: MemorySecretStore(), haConnector: offline);
      final b = AppServices.forTesting(secrets: MemorySecretStore(), haConnector: offline);
      addTearDown(() {
        a.dispose();
        b.dispose();
      });
      final store = MemorySyncStore();
      final key = Uint8List.fromList(SyncCrypto.randomBytes(32));
      a.homeRepo.saveDevice(const HomeDevice(entityId: 'switch.socket_1', name: 'TV socket', kind: DeviceKind.socket, essential: true, extra: {'note': 'x'}));
      a.homeRepo.ensureDefaultScenes();
      await a.home.configure(home: '192.0.2.10:8123', tailscale: '', token: 'secret-token');
      await a.syncEngine.run(store, key: key, deviceId: 'aaaaaaaa-0000-4000-8000-000000000001', deviceName: 'Phone', platform: 'test');
      await b.syncEngine.run(store, key: key, deviceId: 'bbbbbbbb-0000-4000-8000-000000000002', deviceName: 'PC', platform: 'test');
      final d = b.homeRepo.device('switch.socket_1')!;
      expect(d.name, 'TV socket');
      expect(d.essential, isTrue);
      expect(d.extra['note'], 'x');
      expect(b.homeRepo.scenes().map((s) => s.id), contains('good-night'));
      expect(b.home.homeUrl, '192.0.2.10:8123');
      expect(await b.secrets.read(SecretKeys.homeAssistantToken), 'secret-token');
    });

    test('without Home Assistant, HomeOps steps still run and device steps fail clearly', () async {
      repo.saveDevice(const HomeDevice(entityId: 'light.bulb', kind: DeviceKind.light));
      final runner = SceneRunner(home);
      final host = _Host();
      final run = SceneRun(runner.plan(Scene.defaults()[0])); // Good morning
      await runner.run(run, host);
      expect(run.items.firstWhere((i) => i.entityId == 'light.bulb').state, ItemState.failed);
      expect(host.pages, ['morning']);
      expect(run.summary, contains('did not complete'));
    });

    test('a scene step can put the Apple TV to sleep', () async {
      await connect();
      pick();
      ha.put('media_player.apple_tv', 'idle');
      await _until(() => home.entity('media_player.apple_tv')!.state == 'idle');
      const scene = Scene(id: 'x', name: 'TV off', steps: [SceneStep(action: StepAction.power, target: 'kind:appletv', on: false)]);
      final runner = SceneRunner(home);
      final run = SceneRun(runner.plan(scene));
      await runner.run(run, _Host());
      expect(run.items.single.state, ItemState.confirmed, reason: run.summary);
      expect(home.entity('media_player.apple_tv')!.state, 'off');
    });
  });

  // 1.4.0: the owner asked for an on/off button for the Apple TV.
  group('Apple TV power', () {
    test('off: Home Assistant sends it to sleep; confirmed by its reported state', () async {
      await connect();
      ha.put('media_player.apple_tv', 'playing', {'app_name': 'Neptune'});
      await _until(() => home.entity('media_player.apple_tv')!.playing);
      final r = await home.setTvPower('media_player.apple_tv', false);
      expect(r.ok, isTrue, reason: r.message);
      expect(r.message, contains('Asleep'));
      expect(ha.calls.last['domain'], 'media_player');
      expect(ha.calls.last['service'], 'turn_off');
    });

    test('on: wakes it; confirmed only when it reports it is awake', () async {
      await connect();
      expect(home.entity('media_player.apple_tv')!.state, 'standby');
      final r = await home.setTvPower('media_player.apple_tv', true);
      expect(r.ok, isTrue, reason: r.message);
      expect(home.entity('media_player.apple_tv')!.state, 'idle');
      expect(ha.calls.last['service'], 'turn_on');
    });

    test('when turn_off does not reach it, the remote\'s suspend command is tried', () async {
      await connect();
      ha.put('media_player.apple_tv', 'idle');
      await _until(() => home.entity('media_player.apple_tv')!.state == 'idle');
      ha.deaf.add('media_player.apple_tv');
      expect(home.remoteFor('media_player.apple_tv'), 'remote.apple_tv');
      final r = await home.setTvPower('media_player.apple_tv', false);
      expect(r.ok, isTrue, reason: r.message);
      final last = ha.calls.last;
      expect(last['domain'], 'remote');
      expect(last['service'], 'send_command');
      expect((last['service_data']! as Map)['command'], 'suspend');
      expect((last['target']! as Map)['entity_id'], 'remote.apple_tv');
    });

    test('no confirmation: says so honestly, never "off"', () async {
      await connect();
      ha.put('media_player.apple_tv', 'idle');
      await _until(() => home.entity('media_player.apple_tv')!.state == 'idle');
      ha.deaf.addAll(['media_player.apple_tv', 'remote.apple_tv']);
      final r = await home.setTvPower('media_player.apple_tv', false);
      expect(r.outcome, OpOutcome.notConfirmed);
      expect(r.message, 'Sent; the Apple TV did not report that it is asleep');
      expect(home.entity('media_player.apple_tv')!.state, 'idle');
    });

    test('already asleep: nothing is sent', () async {
      await connect();
      final before = ha.calls.length;
      final r = await home.setTvPower('media_player.apple_tv', false);
      expect(r.ok, isTrue);
      expect(r.message, 'Already asleep');
      expect(ha.calls.length, before);
    });

    test('an unreachable Apple TV is reported, not switched', () async {
      await connect();
      ha.put('media_player.apple_tv', 'unavailable');
      await _until(() => home.entity('media_player.apple_tv')!.unavailable);
      final r = await home.setTvPower('media_player.apple_tv', true);
      expect(r.outcome, OpOutcome.failed);
      expect(r.message, contains('not reachable'));
    });
  });

  // 1.5.0: a remote, volume and a one-tap way to the Bluetooth settings.
  group('Apple TV remote', () {
    test('only known keys are sent; a key press says "Sent"', () async {
      await connect();
      final r = await home.tvKeys('media_player.apple_tv', ['up']);
      expect(r.message, 'Sent');
      expect(r.outcome, OpOutcome.sent);
      final last = ha.calls.last;
      expect(last['service'], 'send_command');
      expect((last['target']! as Map)['entity_id'], 'remote.apple_tv');
      expect((last['service_data']! as Map)['command'], 'up');
      final n = ha.calls.length;
      final bad = await home.tvKeys('media_player.apple_tv', ['up; reboot']);
      expect(bad.outcome, OpOutcome.failed);
      final held = await home.tvKeys('media_player.apple_tv', ['play'], holdSecs: 1);
      expect(held.outcome, OpOutcome.failed);
      expect(ha.calls.length, n, reason: 'nothing was sent');
      // Holding OK and repeating an arrow.
      await home.tvKeys('media_player.apple_tv', ['select'], holdSecs: 1);
      expect((ha.calls.last['service_data']! as Map)['hold_secs'], 1);
      await home.tvKeys('media_player.apple_tv', ['down'], repeats: 5);
      expect((ha.calls.last['service_data']! as Map)['num_repeats'], 5);
    });

    test('volume: the player\'s own step when it has one, else the remote\'s keys', () async {
      await connect();
      await home.volumeStep('media_player.apple_tv', true);
      expect(ha.calls.last['service'], 'send_command');
      await _until(() => ha.remoteKeys.isNotEmpty);
      expect(ha.remoteKeys.last, 'volume_up');
      ha.put('media_player.apple_tv', 'idle', {'supported_features': 2048 | 128 | 256 | 1024, 'volume_level': 0.5});
      await _until(() => home.entity('media_player.apple_tv')!.supports(MediaFeature.volumeStep));
      await home.volumeStep('media_player.apple_tv', false);
      expect(ha.calls.last['service'], 'volume_down');
      await _until(() => (home.entity('media_player.apple_tv')!.volume ?? 1) < 0.5);
    });

    // 1.5.1, the owner: "when i click record the way ... the setting opens
    // up in my tv but app says error settings is not opened". A real Apple
    // TV never reports Settings, so this goes by count.
    test('Bluetooth shortcut: wakes it, opens Settings, moves to the top, then exactly the recorded way', () async {
      await connect();
      ha.silentApps.add('Settings');
      expect(home.entity('media_player.apple_tv')!.state, 'standby');
      expect((await home.openTvBluetooth('media_player.apple_tv')).outcome, OpOutcome.failed, reason: 'no way recorded yet');
      // Settings reopens one page deep; the owner recorded a Back of his
      // own for that.
      ha.tvSettingsDepth = 1;
      const way = ['menu', 'down', 'down', 'select', 'down', 'select'];
      home.saveTvBluetoothPath('media_player.apple_tv', way);
      expect(home.tvBluetoothPath('media_player.apple_tv'), way);
      ha.remoteKeys.clear();
      final r = await home.openTvBluetooth('media_player.apple_tv');
      expect(r.outcome, OpOutcome.sent, reason: r.message);
      expect(r.message, contains('steps to Bluetooth sent'));
      // 1.6.0: Settings once, the top row, then his way; no Back presses of
      // HomeOps' own (1.5.1 pressed Back and opened Settings twice).
      await _until(() => ha.remoteKeys.length >= HomeService.tvSettingsUpPresses + way.length);
      expect(ha.remoteKeys, [...List.filled(HomeService.tvSettingsUpPresses, 'up'), ...way]);
      final launches = [for (final c in ha.calls) if (c['service'] == 'play_media') (c['service_data']! as Map)['media_content_id']];
      expect(launches, ['com.apple.TVSettings']);
      expect(ha.calls.any((c) => c['service'] == 'turn_on' && (c['target']! as Map)['entity_id'] == 'media_player.apple_tv'), isTrue);
      expect(ha.tvFront, 'com.apple.TVSettings');
      expect(ha.tvScreensaver, isFalse);
    });

    // 1.6.0: "i want only 2 navigations to happen before i record my moves,
    // one is open settings app and second is move to top".
    test('before recording: open Settings and move to the top, nothing else', () async {
      await connect();
      ha.silentApps.add('Settings');
      ha.put('media_player.apple_tv', 'idle');
      await _until(() => home.entity('media_player.apple_tv')!.state == 'idle');
      ha.tvSettingsDepth = 3;
      ha.remoteKeys.clear();
      final calls = ha.calls.length;
      final r = await home.openTvSettingsTop('media_player.apple_tv');
      expect(r.accepted, isTrue, reason: r.message);
      await _until(() => ha.remoteKeys.length >= HomeService.tvSettingsUpPresses);
      expect(ha.remoteKeys, List.filled(HomeService.tvSettingsUpPresses, 'up'), reason: 'no Back presses');
      final made = ha.calls.skip(calls).map((c) => c['service']).toList();
      expect(made, ['play_media', 'send_command'], reason: 'Settings opened once, then one Up command; the Apple TV was awake');
      expect(ha.tvFront, 'com.apple.TVSettings');
      expect(ha.tvSettingsDepth, 3, reason: 'Settings stays on the page it reopened on; the owner records from there');
      expect(ha.tvScreensaver, isFalse);
    });

    test('a recorded way with other keys is not used', () {
      shared.set('appletv.bluetooth.media_player.apple_tv', '["down", "suspend"]');
      expect(home.tvBluetoothPath('media_player.apple_tv'), isEmpty);
      expect(home.saveTvBluetoothPath('media_player.apple_tv', const ['down', 'suspend']), contains('suspend'));
      expect(shared.get('appletv.bluetooth.media_player.apple_tv'), '["down", "suspend"]', reason: 'refused, unchanged');
    });

    // 1.7.0 (owner): "home button is not getting recorded, and after few
    // record again now when i save a new record its not getting saved and
    // old record remains, there is no way to delete the recorded way".
    test('the way keeps Home, long ways are saved or refused with a reason, Reset deletes it', () {
      const id = 'media_player.apple_tv';
      expect(home.saveTvBluetoothPath(id, const ['down', 'home', 'top_menu', 'select']), isNull);
      expect(home.tvBluetoothPath(id), ['down', 'home', 'top_menu', 'select']);
      // 1.6.0 dropped ways of more than 30 steps without a word.
      final long = [for (var i = 0; i < 45; i++) i.isEven ? 'down' : 'up'];
      expect(home.saveTvBluetoothPath(id, long), isNull);
      expect(home.tvBluetoothPath(id), long);
      final tooLong = List.filled(HomeService.maxPathSteps + 1, 'down');
      expect(home.saveTvBluetoothPath(id, tooLong), contains('at most'));
      expect(home.tvBluetoothPath(id), long, reason: 'the saved way stays, and the owner is told why');
      expect(home.saveTvBluetoothPath(id, const []), isNotNull);
      home.resetTvBluetoothPath(id);
      expect(home.tvBluetoothPath(id), isEmpty);
      expect(shared.get('appletv.bluetooth.$id'), '[]', reason: 'synced to the other devices as "no way"');
    });

    // 1.7.0 (owner): "add a 1sec wait after each 1.ok, 2.home and 3.back
    // button since the UI is still getting loaded".
    test('playback pauses after every OK, Home and Back', () async {
      await connect();
      ha.silentApps.add('Settings');
      ha.put('media_player.apple_tv', 'idle');
      await _until(() => home.entity('media_player.apple_tv')!.state == 'idle');
      const way = ['down', 'select', 'down', 'home', 'menu', 'down', 'down'];
      expect(HomeService.tvPathPieces(way), [
        ['down', 'select'],
        ['down', 'home'],
        ['menu'],
        ['down', 'down'],
      ]);
      expect(home.saveTvBluetoothPath('media_player.apple_tv', way), isNull);
      final calls = ha.calls.length;
      final watch = Stopwatch()..start();
      final r = await home.openTvBluetooth('media_player.apple_tv');
      watch.stop();
      expect(r.outcome, OpOutcome.sent, reason: r.message);
      final cmds = [
        for (final c in ha.calls.skip(calls))
          if (c['service'] == 'send_command') (c['service_data']! as Map)['command'],
      ];
      expect(cmds, [
        'up', // the 12 Ups to the top of Settings (one command)
        ['down', 'select'],
        ['down', 'home'],
        'menu',
        ['down', 'down'],
      ]);
      // Three pauses (after OK, Home, Back; none after the last piece).
      expect(watch.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 3 * 120)));
    });
  });

  // 1.4.0: the owner asked for more colours for the bulb, or a way to add
  // his own.
  group('light colours', () {
    HaEntity bulb(List<String> modes, {int? lo, int? hi}) => HaEntity(
          entityId: 'light.x',
          state: 'on',
          attributes: {'supported_color_modes': modes, 'min_color_temp_kelvin': ?lo, 'max_color_temp_kelvin': ?hi},
        );

    test('whites go to the bulb within its own range', () {
      final b = bulb(['color_temp', 'hs'], lo: 2700, hi: 6500);
      expect(HomeService.lightColor(b, 'k:2200'), {'color_temp_kelvin': 2700});
      expect(HomeService.lightColor(b, 'k:4000'), {'color_temp_kelvin': 4000});
      expect(HomeService.lightColor(b, 'warm'), {'color_temp_kelvin': 2700});
    });

    test('colours go to colour bulbs; a white-only bulb gets nothing it cannot do', () {
      expect(HomeService.lightColor(bulb(['hs']), 'rgb:00ff40'), {'rgb_color': [0, 255, 64]});
      expect(HomeService.lightColor(bulb(['color_temp']), 'rgb:00ff40'), isEmpty);
      expect(HomeService.lightColor(bulb(['brightness']), 'k:3000'), isEmpty);
      // A white on a colour-only bulb: the colour of that white.
      final c = HomeService.lightColor(bulb(['rgb']), 'k:2700')['rgb_color']! as List<int>;
      expect(c[0], 255);
      expect(c[2], lessThan(c[1]));
    });

    test('colour names and values', () {
      expect(LightColor.label('k:2700'), 'Warm white');
      expect(LightColor.label('k:3500'), '3500 K white');
      expect(LightColor.label('rgb:ff0000'), 'Red');
      expect(LightColor.label('rgb:123abc'), '#123ABC');
      expect(LightColor.label(null), 'Keep the colour');
      expect(LightColor.rgb('rgb:123abc'), [0x12, 0x3a, 0xbc]);
      expect(LightColor.isValid('rgb:12345'), isFalse);
      expect(LightColor.isValid('k:99999'), isFalse);
      expect(LightColor.fromRgb(255, 136, 0), 'rgb:ff8800');
      final (h, s) = LightColor.rgbToHs(LightColor.hsToRgb(200, 0.6));
      expect(h, closeTo(200, 2));
      expect(s, closeTo(0.6, 0.02));
    });

    test('your own colours are saved once, newest first, and can be removed (synced setting)', () async {
      home.saveCustomColor('rgb:123abc');
      home.saveCustomColor('k:3500');
      home.saveCustomColor('rgb:123abc');
      home.saveCustomColor('not a colour');
      expect(home.customColors, ['rgb:123abc', 'k:3500']);
      expect(shared.get(HomeService.customColorsKey), contains('k:3500'));
      home.removeCustomColor('rgb:123abc');
      expect(home.customColors, ['k:3500']);
    });

    test('a custom colour reaches the bulb', () async {
      await connect();
      final r = await home.setLight('light.bulb', level: 60, color: 'rgb:ff00aa');
      expect(r.ok, isTrue, reason: r.message);
      final data = (ha.calls.last['service_data']! as Map).cast<String, Object?>();
      expect(data['rgb_color'], [255, 0, 170]);
      expect(data['brightness_pct'], 60);
    });
  });
}
