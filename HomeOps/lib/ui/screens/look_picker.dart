import 'package:material_ui/material_ui.dart';

import '../looks.dart';

/// Settings > Display > Look (1.7.0): a small picture of each look, in the
/// brightness the app shows now.
class LookPicker extends StatelessWidget {
  const LookPicker({super.key, required this.selected, required this.onPicked});
  final String selected;
  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final look in AppLook.all) _LookCard(look: look, palette: look.of(brightness), chosen: look.key == selected, onTap: () => onPicked(look.key)),
      ],
    );
  }
}

class _LookCard extends StatelessWidget {
  const _LookCard({required this.look, required this.palette, required this.chosen, required this.onTap});
  final AppLook look;
  final LookPalette palette;
  final bool chosen;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = palette;
    final ring = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: chosen,
      label: 'Look ${look.name}: ${look.blurb}${chosen ? ', chosen' : ''}',
      excludeSemantics: true,
      child: Tooltip(
        message: look.blurb,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 112,
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: chosen ? ring : Colors.transparent, width: 2.5),
            ),
            child: Container(
              height: 78,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: c.bg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.outlineVariant),
              ),
              child: Stack(children: [
                // The look's light behind the page.
                if (look.glow != null)
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(-0.9, -1),
                          radius: 1.2,
                          colors: [look.glow!.withValues(alpha: 0.35), look.glow!.withValues(alpha: 0)],
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: 8,
                  right: 8,
                  top: 8,
                  child: Container(
                    height: 30,
                    decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: c.cardBorder)),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(children: [
                      Container(width: 12, height: 12, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle)),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Container(height: 4, width: 40, decoration: BoxDecoration(color: c.text.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(2))),
                          const SizedBox(height: 3),
                          Container(height: 3, width: 28, decoration: BoxDecoration(color: c.textMuted.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(2))),
                        ]),
                      ),
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: c.secondary, shape: BoxShape.circle)),
                    ]),
                  ),
                ),
                Positioned(
                  left: 8,
                  bottom: 6,
                  right: 8,
                  child: Row(children: [
                    Expanded(child: Text(look.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.text, fontSize: 12, fontWeight: chosen ? FontWeight.w700 : FontWeight.w600))),
                    if (chosen) Icon(Icons.check_circle, size: 16, color: c.primary),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
