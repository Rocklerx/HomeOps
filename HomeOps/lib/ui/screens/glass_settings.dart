import 'package:material_ui/material_ui.dart';

import '../../data/app_settings.dart';
import '../neon/glass.dart';
import '../neon/neon.dart';
import '../theme.dart';

/// Settings → Display → Liquid Glass: transparency slider (like iOS 27's),
/// live preview, "Reduce transparency", and whether refraction runs here.
class GlassSettings extends StatefulWidget {
  const GlassSettings({super.key, required this.settings, required this.onChanged});
  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;

  @override
  State<GlassSettings> createState() => _GlassSettingsState();
}

class _GlassSettingsState extends State<GlassSettings> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.settings;
    final tint = _dragging ?? s.glassTint;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Liquid Glass', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text('How see-through the tab bar and the sidebar are, from clear glass to fully tinted.', style: muted),
        const SizedBox(height: 8),
        GlassStyle(tint: tint, reduce: s.reduceTransparency, child: const _GlassPreview()),
        Row(
          children: [
            Text('Clear', style: muted),
            Expanded(
              child: Semantics(
                label: 'Glass transparency',
                child: Slider(
                  value: tint,
                  divisions: 20,
                  label: tint < 0.15 ? 'Clear' : (tint > 0.85 ? 'Tinted' : '${(tint * 100).round()} %'),
                  onChanged: s.reduceTransparency ? null : (v) => setState(() => _dragging = v),
                  onChangeEnd: (v) {
                    setState(() => _dragging = null);
                    widget.onChanged(s.copyWith(glassTint: v));
                  },
                ),
              ),
            ),
            Text('Tinted', style: muted),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Reduce transparency'),
          subtitle: const Text('Solid bars instead of glass. Also used when the system asks for high contrast.'),
          value: s.reduceTransparency,
          onChanged: (v) => widget.onChanged(s.copyWith(reduceTransparency: v)),
        ),
        Row(
          children: [
            Icon(LiquidGlass.refraction ? Icons.lens_blur : Icons.blur_on, size: 16, color: LiquidGlass.refraction ? AppColors.success : AppColors.neutral),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                LiquidGlass.refraction
                    ? 'Refraction is on: the glass bends what is behind it at its edge.'
                    : 'This device cannot bend the picture (no Impeller renderer), so the glass blurs what is behind it.',
                style: muted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A small tab bar over a colourful picture, drawn with the chosen glass.
class _GlassPreview extends StatelessWidget {
  const _GlassPreview();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 132,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF0E2A47), Color(0xFF3B1E5C), Color(0xFF0B3B2E)],
                ),
              ),
            ),
            // Busy content behind the glass, so its effect is visible.
            Positioned(
              left: 12,
              right: 12,
              top: 10,
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final c in [Neon.cpu, Neon.memory, Neon.network, Neon.load, Neon.thermal, Neon.cyan, Neon.disk, Neon.swap, Neon.cpu, Neon.memory])
                    Container(
                      width: 46,
                      height: 30,
                      decoration: BoxDecoration(color: c.withValues(alpha: 0.75), borderRadius: BorderRadius.circular(6)),
                    ),
                ],
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: 12,
              height: 52,
              child: GlassSurface(
                borderRadius: BorderRadius.circular(26),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Icon(Icons.dashboard, color: Theme.of(context).colorScheme.primary),
                    const Icon(Icons.home_outlined),
                    const Icon(Icons.dns_outlined),
                    const Icon(Icons.apps_outlined),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
