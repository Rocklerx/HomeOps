import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/home/ha_client.dart';
import '../../services/home/home_models.dart';
import '../../services/home/home_service.dart';
import '../../state/providers.dart';
import '../neon/neon.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Screen colour of a light colour ([LightColor] spec).
Color lightSpecColor(String spec) {
  final c = LightColor.display(spec) ?? const [255, 255, 255];
  return Color.fromARGB(255, c[0], c[1], c[2]);
}

/// The whites a light can show: the presets within its own range (or its
/// warmest and coolest white when no preset fits). Colour-only bulbs get
/// all presets (shown as colours).
List<LightColor> whitesFor(HaEntity e) {
  if (!e.canWhite) return e.canColour ? LightColor.whites : const [];
  final lo = e.minKelvin, hi = e.maxKelvin;
  if (lo == null || hi == null) return LightColor.whites;
  final inside = [for (final w in LightColor.whites) if (LightColor.kelvin(w.spec)! >= lo - 50 && LightColor.kelvin(w.spec)! <= hi + 50) w];
  if (inside.length >= 2) return inside;
  return [LightColor('k:$lo', 'Warmest white'), LightColor('k:$hi', 'Coolest white')];
}

/// Brightness slider, whites, colours and your own colours for a light.
Future<void> showLightSheet(BuildContext context, WidgetRef ref, HomeDevice device) {
  final home = ref.read(servicesProvider).home;
  var level = (home.entity(device.entityId)?.brightnessPct ?? 80).toDouble();
  String? chosen;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => ListenableBuilder(
        listenable: home.tick,
        builder: (ctx, _) {
          final e = home.entity(device.entityId);
          final op = home.op(device.entityId);
          void apply(String spec) {
            setState(() => chosen = spec);
            unawaited(home.setLight(device.entityId, level: level.round(), color: spec));
          }

          final whites = e == null ? const <LightColor>[] : whitesFor(e);
          final colours = e != null && e.canColour ? LightColor.colours : const <LightColor>[];
          final custom = [
            for (final c in home.customColors)
              if (e != null && (LightColor.rgb(c) == null ? (e.canWhite || e.canColour) : e.canColour)) c,
          ];
          final canPick = e != null && (e.canWhite || e.canColour);
          Widget group(String title, List<Widget> swatches) => Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: Neon.muted(ctx, size: 12.5)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 10, runSpacing: 10, children: swatches),
                ]),
              );
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(home.nameOf(device), style: Neon.heading(ctx, size: 17)),
                const SizedBox(height: 8),
                Row(children: [
                  const Icon(Icons.brightness_low, size: 18),
                  Expanded(
                    child: Slider(
                      value: level.clamp(1, 100),
                      min: 1,
                      max: 100,
                      divisions: 99,
                      label: '${level.round()} %',
                      onChanged: (v) => setState(() => level = v),
                      onChangeEnd: (v) => unawaited(home.setLight(device.entityId, level: v.round())),
                    ),
                  ),
                  Text('${level.round()} %'),
                ]),
                if (whites.isNotEmpty)
                  group('Whites', [for (final w in whites) ColorSwatchButton(spec: w.spec, name: w.name, selected: chosen == w.spec, onTap: () => apply(w.spec))]),
                if (colours.isNotEmpty)
                  group('Colours', [for (final c in colours) ColorSwatchButton(spec: c.spec, name: c.name, selected: chosen == c.spec, onTap: () => apply(c.spec))]),
                if (canPick)
                  group('My colours', [
                    for (final c in custom)
                      ColorSwatchButton(
                        spec: c,
                        name: LightColor.label(c),
                        selected: chosen == c,
                        onTap: () => apply(c),
                        onLongPress: () async {
                          final ok = await confirmAction(ctx, title: 'Remove this colour?', message: '${LightColor.label(c)} is removed from My colours on all your devices.', confirmLabel: 'Remove');
                          if (ok) home.removeCustomColor(c);
                        },
                      ),
                    _AddColorButton(onTap: () async {
                      final spec = await pickLightColor(ctx, colours: e.canColour, whites: e.canWhite || e.canColour, minKelvin: e.minKelvin, maxKelvin: e.maxKelvin);
                      if (spec == null) return;
                      home.saveCustomColor(spec);
                      apply(spec);
                    }),
                  ]),
                if (canPick && custom.isEmpty)
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text('Tap + to make a colour of your own; touch and hold one to remove it.', style: Neon.muted(ctx, size: 12))),
                const SizedBox(height: 12),
                if (op != null)
                  Text(op.pending ? op.label : '${op.result!.ok ? '✓' : '✗'} ${op.result!.message}',
                      style: TextStyle(color: op.pending ? AppColors.info : (op.result!.ok ? AppColors.success : AppColors.danger))),
              ]),
            ),
          );
        },
      ),
    ),
  );
}

/// A round colour button with its name for screen readers.
class ColorSwatchButton extends StatelessWidget {
  const ColorSwatchButton({super.key, required this.spec, required this.name, required this.onTap, this.onLongPress, this.selected = false, this.size = 40});
  final String spec;
  final String name;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selected;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = lightSpecColor(spec);
    final ring = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      child: Tooltip(
        message: name,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          onLongPress: onLongPress,
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: selected ? ring : Colors.white.withValues(alpha: 0.25), width: selected ? 3 : 1),
              boxShadow: [BoxShadow(color: c.withValues(alpha: 0.45), blurRadius: 8)],
            ),
          ),
        ),
      ),
    );
  }
}

class _AddColorButton extends StatelessWidget {
  const _AddColorButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Add a colour',
        excludeSemantics: true,
        child: Tooltip(
          message: 'Add a colour',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Theme.of(context).colorScheme.outline)),
              child: const Icon(Icons.add, size: 20),
            ),
          ),
        ),
      );
}

/// Lets the user make a colour (hue and saturation) or a white (colour
/// temperature). Returns its [LightColor] spec, or null when cancelled.
Future<String?> pickLightColor(BuildContext context, {String? initial, bool colours = true, bool whites = true, int? minKelvin, int? maxKelvin}) {
  final lo = (minKelvin ?? 2000).clamp(1000, 12000).toDouble();
  final hi = math.max((maxKelvin ?? 6500).clamp(1000, 12000).toDouble(), lo + 100);
  var white = !colours || LightColor.kelvin(initial) != null;
  var kelvin = (LightColor.kelvin(initial)?.toDouble() ?? 3500).clamp(lo, hi);
  var (hue, sat) = LightColor.rgb(initial) == null ? (30.0, 1.0) : LightColor.rgbToHs(LightColor.rgb(initial)!);
  String spec() {
    if (white) return 'k:${(kelvin / 50).round() * 50}';
    final c = LightColor.hsToRgb(hue, sat);
    return LightColor.fromRgb(c[0], c[1], c[2]);
  }

  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final s = spec();
        return AlertDialog(
          title: const Text('New colour'),
          content: SizedBox(
            width: 360,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (colours && whites)
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Colour'), icon: Icon(Icons.palette_outlined)),
                    ButtonSegment(value: true, label: Text('White'), icon: Icon(Icons.wb_incandescent_outlined)),
                  ],
                  selected: {white},
                  onSelectionChanged: (v) => setState(() => white = v.first),
                ),
              const SizedBox(height: 16),
              Center(
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: lightSpecColor(s),
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: lightSpecColor(s).withValues(alpha: 0.6), blurRadius: 18)],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Center(child: Text(LightColor.label(s), style: Neon.muted(ctx, size: 12.5))),
              const SizedBox(height: 12),
              if (white)
                _GradientSlider(
                  label: 'Warm to cool',
                  colors: [for (var k = lo; k <= hi; k += (hi - lo) / 6) lightSpecColor('k:${k.round()}')],
                  value: kelvin,
                  min: lo,
                  max: hi,
                  onChanged: (v) => setState(() => kelvin = v),
                )
              else ...[
                _GradientSlider(
                  label: 'Colour',
                  colors: [for (var h = 0; h <= 360; h += 30) lightSpecColor(LightColor.fromRgb(LightColor.hsToRgb(h.toDouble(), 1)[0], LightColor.hsToRgb(h.toDouble(), 1)[1], LightColor.hsToRgb(h.toDouble(), 1)[2]))],
                  value: hue,
                  min: 0,
                  max: 360,
                  onChanged: (v) => setState(() => hue = v),
                ),
                const SizedBox(height: 10),
                _GradientSlider(
                  label: 'Strength',
                  colors: [Colors.white, lightSpecColor(LightColor.fromRgb(LightColor.hsToRgb(hue, 1)[0], LightColor.hsToRgb(hue, 1)[1], LightColor.hsToRgb(hue, 1)[2]))],
                  value: sat,
                  min: 0,
                  max: 1,
                  onChanged: (v) => setState(() => sat = v),
                ),
              ],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(spec()), child: const Text('Use this colour')),
          ],
        );
      },
    ),
  );
}

/// A slider on a colour gradient.
class _GradientSlider extends StatelessWidget {
  const _GradientSlider({required this.label, required this.colors, required this.value, required this.min, required this.max, required this.onChanged});
  final String label;
  final List<Color> colors;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Neon.muted(context, size: 12)),
        SizedBox(
          height: 36,
          child: Stack(alignment: Alignment.center, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(height: 12, decoration: BoxDecoration(borderRadius: BorderRadius.circular(6), gradient: LinearGradient(colors: colors))),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(activeTrackColor: Colors.transparent, inactiveTrackColor: Colors.transparent, trackHeight: 12),
              child: Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
            ),
          ]),
        ),
      ]);
}
