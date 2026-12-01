import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ha_client.dart';
import 'home_models.dart';
import 'home_service.dart';

/// [sent] (1.5.1): accepted by a device that cannot report the result (an
/// Apple TV opening an app); counts as done.
enum ItemState { waiting, running, confirmed, sent, notConfirmed, failed, skipped }

/// One line of a scene run: a step for one device, or a HomeOps step.
class RunItem {
  RunItem({required this.step, required this.label, this.entityId, this.skip});
  final SceneStep step;
  final String label;
  final String? entityId;

  /// Why this item will not run (essential device, not set up, ...).
  final String? skip;
  ItemState state = ItemState.waiting;
  String message = '';

  bool get device => entityId != null;
}

/// What a scene will do, worked out before it runs (shown when it asks
/// first).
class ScenePlan {
  ScenePlan(this.scene, this.items, this.asks);
  final Scene scene;
  final List<RunItem> items;

  /// Devices that ask before they are switched off.
  final List<String> asks;

  bool get needsConfirmation => scene.confirm || asks.isNotEmpty;
}

/// Lets a scene change HomeOps itself (colour mode, pages).
abstract class SceneHost {
  bool get nightMode;
  Future<void> setNightMode(bool on);

  /// morning / night_clock / appletv / status.
  void showPage(String page);
}

/// A scene that is running or ran (watched by the run sheet).
class SceneRun extends ChangeNotifier {
  SceneRun(this.plan, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final ScenePlan plan;
  final DateTime Function() _clock;

  static const undoWindow = Duration(seconds: 30);

  bool running = false;
  bool done = false;
  bool undoing = false;
  bool undone = false;
  DateTime? finishedAt;

  /// States before the scene changed them (for Undo).
  final Map<String, HaEntity> before = {};
  bool? nightBefore;
  String summary = '';

  List<RunItem> get items => plan.items;

  bool get canUndo =>
      done && !undone && !undoing && finishedAt != null && _clock().difference(finishedAt!) < undoWindow && (items.any((i) => i.device && i.state == ItemState.confirmed && before.containsKey(i.entityId)) || nightBefore != null);

  Duration get undoLeft => finishedAt == null ? Duration.zero : undoWindow - _clock().difference(finishedAt!);

  void changed() => notifyListeners();
}

/// Plans and runs scenes. Respects the device settings: essential devices
/// are never switched off by a scene; devices that ask before switching off
/// make the scene ask first; a step counts as done only when Home Assistant
/// reported the device's new state.
class SceneRunner {
  SceneRunner(this.home, {this.wait = _delay});
  final HomeService home;

  /// Waiting (replaced in tests).
  final Future<void> Function(Duration d) wait;
  static Future<void> _delay(Duration d) => Future<void>.delayed(d);

  static const _pageNames = {
    'morning': 'Show the morning view',
    'night_clock': 'Show the night clock',
    'appletv': 'Show the Apple TV',
    'status': 'Show the status of servers and devices',
  };

  ScenePlan plan(Scene scene) {
    final devices = home.repo.devices();
    final items = <RunItem>[];
    final asks = <String>[];
    String name(HomeDevice d) => home.nameOf(d);
    for (final step in scene.steps) {
      switch (step.action) {
        case StepAction.mode:
          items.add(RunItem(step: step, label: step.night == true ? 'Red night mode' : 'Full colour'));
          continue;
        case StepAction.page:
          items.add(RunItem(step: step, label: _pageNames[step.page] ?? 'Show ${step.page}'));
          continue;
        case StepAction.wait:
          items.add(RunItem(step: step, label: 'Wait ${step.seconds ?? 2} s'));
          continue;
        case StepAction.power:
        case StepAction.light:
        case StepAction.app:
        case StepAction.media:
          break;
      }
      final targets = _targets(step, devices);
      if (step.target.isEmpty) {
        items.add(RunItem(step: step, label: _verb(step, step.label ?? 'device'), skip: 'Choose the ${step.label ?? 'device'} in the scene settings'));
        continue;
      }
      if (targets.isEmpty) {
        final what = step.target.startsWith('kind:') ? DeviceKind.parse(step.target.substring(5)).label.toLowerCase() : (step.target == 'all' ? 'device' : step.target);
        items.add(RunItem(step: step, label: _verb(step, what), skip: 'No $what set up in HomeOps'));
        continue;
      }
      for (final d in targets) {
        final off = step.action == StepAction.power && step.on == false;
        if (off && d.essential) {
          items.add(RunItem(step: step, label: _verb(step, name(d)), entityId: d.entityId, skip: 'Essential – never switched off by scenes'));
          continue;
        }
        if (off && d.confirmOff) asks.add(name(d));
        items.add(RunItem(step: step, label: _verb(step, name(d)), entityId: d.entityId));
      }
    }
    for (final i in items) {
      if (i.skip != null) {
        i.state = ItemState.skipped;
        i.message = i.skip!;
      }
    }
    return ScenePlan(scene, items, asks);
  }

  static String _verb(SceneStep s, String what) => switch (s.action) {
        StepAction.power => s.on == false ? 'Switch off $what' : 'Switch on $what',
        StepAction.light => s.on == false
            ? 'Switch off $what'
            : '$what ${[if (s.level != null) '${s.level} %', if (s.color != null) LightColor.label(s.color).toLowerCase()].join(' ')}'.trim(),
        StepAction.app => 'Open ${s.app ?? 'an app'} on $what',
        StepAction.media => '${s.cmd == 'play' ? 'Play' : 'Pause'} $what',
        _ => what,
      };

  List<HomeDevice> _targets(SceneStep step, List<HomeDevice> devices) {
    final t = step.target;
    final visible = devices.where((d) => !d.hidden).toList();
    if (t.isEmpty) return const [];
    if (t == 'all') return [for (final d in visible) if (d.kind.switchable) d];
    if (t.startsWith('kind:')) {
      final k = DeviceKind.parse(t.substring(5));
      return [for (final d in visible) if (d.kind == k) d];
    }
    final d = devices.where((x) => x.entityId == t).firstOrNull;
    return [d ?? HomeDevice(entityId: t)];
  }

  /// Runs [r]. Device steps that follow each other run together; HomeOps
  /// steps (colour mode, pages, waits) run in order after them.
  Future<void> run(SceneRun r, SceneHost host) async {
    r.running = true;
    r.changed();
    final batch = <Future<void>>[];
    Future<void> flush() async {
      await Future.wait(batch);
      batch.clear();
    }

    for (final i in r.items) {
      if (i.state == ItemState.skipped) continue;
      if (i.device) {
        final e = home.entity(i.entityId!);
        if (e != null) r.before.putIfAbsent(i.entityId!, () => e);
        i.state = ItemState.running;
        r.changed();
        batch.add(_device(i).then((res) {
          i.state = switch (res.outcome) {
            OpOutcome.confirmed => ItemState.confirmed,
            OpOutcome.sent => ItemState.sent,
            OpOutcome.notConfirmed => ItemState.notConfirmed,
            OpOutcome.failed => ItemState.failed,
            OpOutcome.skipped => ItemState.skipped,
          };
          i.message = res.message;
          r.changed();
        }));
        continue;
      }
      await flush();
      i.state = ItemState.running;
      r.changed();
      try {
        switch (i.step.action) {
          case StepAction.mode:
            r.nightBefore ??= host.nightMode;
            await host.setNightMode(i.step.night ?? false);
            i.message = 'Done';
          case StepAction.page:
            host.showPage(i.step.page ?? 'status');
            i.message = 'Shown';
          case StepAction.wait:
            await wait(Duration(seconds: (i.step.seconds ?? 2).clamp(1, 60)));
            i.message = 'Done';
          default:
            break;
        }
        i.state = ItemState.confirmed;
      } catch (e) {
        i.state = ItemState.failed;
        i.message = '$e';
      }
      r.changed();
    }
    await flush();
    r
      ..running = false
      ..done = true
      ..finishedAt = r._clock()
      ..summary = summarize(r.items);
    r.changed();
  }

  Future<OpResult> _device(RunItem i) {
    final id = i.entityId!;
    final s = i.step;
    switch (s.action) {
      case StepAction.power:
        if (home.repo.device(id)?.kind == DeviceKind.appletv) return home.setTvPower(id, s.on ?? true);
        return home.setPower(id, s.on ?? true);
      case StepAction.light:
        if (s.on == false) return home.setPower(id, false);
        return home.setLight(id, level: s.level, color: s.color);
      case StepAction.app:
        return home.launchApp(id, s.app ?? '');
      case StepAction.media:
        return home.media(id, s.cmd ?? 'pause');
      default:
        return Future.value(const OpResult.skipped('Nothing to do'));
    }
  }

  /// "All 4 steps done" or which ones did not complete.
  static String summarize(List<RunItem> items) {
    final bad = [for (final i in items) if (i.state == ItemState.notConfirmed || i.state == ItemState.failed) i];
    final skipped = items.where((i) => i.state == ItemState.skipped).length;
    final done = items.where((i) => i.state == ItemState.confirmed || i.state == ItemState.sent).length;
    final tail = skipped == 0 ? '' : ' · $skipped skipped';
    if (bad.isEmpty) return done == 0 && skipped > 0 ? 'Nothing was changed$tail' : 'All $done steps done$tail';
    return '${bad.length} of ${bad.length + done} steps did not complete: ${bad.map((i) => '${i.label} (${i.state == ItemState.failed ? i.message : 'not confirmed'})').join('; ')}$tail';
  }

  /// Puts back what the scene changed: devices it switched (and that
  /// confirmed) and the colour mode. Essential devices are not switched off.
  Future<void> undo(SceneRun r, SceneHost host) async {
    if (!r.canUndo) return;
    r.undoing = true;
    r.changed();
    final devices = {for (final d in home.repo.devices()) d.entityId: d};
    final restored = <Future<OpResult>>[];
    final seen = <String>{};
    for (final i in r.items) {
      final id = i.entityId;
      if (id == null || i.state != ItemState.confirmed || !seen.add(id)) continue;
      final b = r.before[id];
      if (b == null) continue;
      if (i.step.action == StepAction.power && devices[id]?.kind == DeviceKind.appletv) {
        if (HomeService.tvAwake(b)) {
          restored.add(home.setTvPower(id, true));
        } else if (HomeService.tvAsleep(b)) {
          restored.add(home.setTvPower(id, false));
        }
      } else if (i.step.action == StepAction.power || i.step.action == StepAction.light) {
        if (b.isOn) {
          final level = b.brightnessPct;
          restored.add(level != null && b.domain == 'light' ? home.setLight(id, level: level) : home.setPower(id, true));
        } else if (b.isOff && !(devices[id]?.essential ?? false)) {
          restored.add(home.setPower(id, false));
        }
      } else if (i.step.action == StepAction.media && b.playing) {
        restored.add(home.media(id, 'play'));
      }
    }
    final results = await Future.wait(restored);
    if (r.nightBefore != null) await host.setNightMode(r.nightBefore!);
    final bad = results.where((x) => !x.ok).length;
    r
      ..undoing = false
      ..undone = true
      ..summary = bad == 0 ? 'Undone: everything is back as before' : 'Undone, but $bad device${bad == 1 ? '' : 's'} did not confirm';
    r.changed();
  }
}
