import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/app_icon.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

/// Settings > Display > App icon (1.7.0): the ten icons of the home screen.
class AppIconPicker extends ConsumerStatefulWidget {
  const AppIconPicker({super.key});

  @override
  ConsumerState<AppIconPicker> createState() => _AppIconPickerState();
}

class _AppIconPickerState extends ConsumerState<AppIconPicker> {
  String? _busy;

  AppIconService get _icons => ref.read(servicesProvider).appIcon;

  @override
  void initState() {
    super.initState();
    unawaited(_icons.load());
  }

  Future<void> _pick(AppIconChoice c) async {
    if (_busy != null || c.key == _icons.current.value) return;
    setState(() => _busy = c.key);
    final err = await _icons.set(c.key);
    if (!mounted) return;
    setState(() => _busy = null);
    if (err != null) {
      showSnack(context, err, error: true);
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      showSnack(context, 'The home screen shows "${c.name}" in a few seconds.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icons = _icons;
    final note = !icons.supported
        ? (kIsWeb ? 'In a browser the site keeps its own icon.' : 'On Windows the icon is part of HomeOps.exe and stays Classic.')
        : defaultTargetPlatform == TargetPlatform.android
            ? 'Some home screens take the icon off once while it changes: add HomeOps again from the app list.'
            : 'iOS confirms the new icon with a short message.';
    return ValueListenableBuilder(
      valueListenable: icons.current,
      builder: (context, current, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(
          spacing: 10,
          runSpacing: 12,
          children: [
            for (final c in AppIconService.choices)
              _IconTile(
                choice: c,
                chosen: c.key == current,
                busy: _busy == c.key,
                onTap: icons.supported ? () => unawaited(_pick(c)) : null,
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(note, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ]),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.choice, required this.chosen, required this.busy, required this.onTap});
  final AppIconChoice choice;
  final bool chosen;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: onTap != null,
      selected: chosen,
      label: 'App icon ${choice.name}: ${choice.blurb}${chosen ? ', chosen' : ''}',
      excludeSemantics: true,
      child: Tooltip(
        message: choice.blurb,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null && !chosen ? 0.5 : 1,
            child: SizedBox(
              width: 76,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(17),
                        border: Border.all(color: chosen ? scheme.primary : Colors.transparent, width: 2.5),
                      ),
                      child: Image.asset(choice.asset, width: 56, height: 56, filterQuality: FilterQuality.medium),
                    ),
                    if (busy) const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5)),
                    if (chosen)
                      Positioned(
                        right: -2,
                        bottom: -2,
                        child: Container(
                          decoration: BoxDecoration(color: scheme.surface, shape: BoxShape.circle),
                          child: Icon(Icons.check_circle, size: 20, color: scheme.primary),
                        ),
                      ),
                  ]),
                  const SizedBox(height: 4),
                  Text(choice.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: chosen ? FontWeight.w700 : FontWeight.w500)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
