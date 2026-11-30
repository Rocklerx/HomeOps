import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatters.dart';
import '../../models/connection.dart';
import '../neon/neon.dart';
import '../theme.dart';

/// Card with the app's border style.
class AppCard extends StatelessWidget {
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap, this.color});

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final content = Padding(padding: padding, child: child);
    return Card(
      color: color,
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(onTap: onTap, child: content),
    );
  }
}

/// Connection status with icon + text + color.
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.status, this.compact = false, this.labelOverride});

  final ConnectionStatus status;
  final bool compact;
  final String? labelOverride;

  @override
  Widget build(BuildContext context) {
    final style = StatusStyle.connection(status);
    return Pill(
      icon: style.icon,
      label: labelOverride ?? style.label,
      color: style.color,
      compact: compact,
      spinning: status == ConnectionStatus.connecting,
    );
  }
}

/// Small rounded label with an icon.
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.compact = false,
    this.spinning = false,
    this.tooltip,
  });

  final String label;
  final Color color;
  final IconData? icon;
  final bool compact;
  final bool spinning;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme.labelSmall?.copyWith(color: color, fontWeight: FontWeight.w600);
    Widget iconWidget = const SizedBox.shrink();
    if (icon != null) {
      iconWidget = spinning
          ? SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: color))
          : Icon(icon, size: compact ? 12 : 13, color: color);
    }
    final pill = Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[iconWidget, const SizedBox(width: 4)],
          Flexible(child: Text(label, style: text, overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
    return tooltip == null ? pill : Tooltip(message: tooltip!, child: pill);
  }
}

/// Usage as a glowing LED strip with label and value. Without [color] the
/// segments run green -> yellow -> red, so a full strip also shows the
/// severity by position (never by colour alone: the value is printed).
class UsageBar extends StatelessWidget {
  const UsageBar({super.key, required this.percent, this.label, this.trailing, this.height = 6, this.color});

  final double? percent;
  final String? label;
  final String? trailing;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null || trailing != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                if (label != null)
                  Expanded(
                    child: Text(label!, style: theme.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                  ),
                if (trailing != null)
                  Text(
                    trailing!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontFeatures: tabularFigures,
                    ),
                  ),
              ],
            ),
          ),
        LayoutBuilder(
          builder: (context, c) {
            final w = c.maxWidth.isFinite ? c.maxWidth : 200.0;
            return LedMeter(
              value: percent == null ? null : (percent! / 100).clamp(0.0, 1.0),
              color: color ?? Neon.cpu,
              colors: color == null ? Neon.heat : null,
              segments: (w / 11).round().clamp(8, 48),
              thickness: math.max(11, height * 2),
              semanticLabel: label,
            );
          },
        ),
      ],
    );
  }
}

/// Compact neon trend graph without axes.
class Sparkline extends StatelessWidget {
  const Sparkline({super.key, required this.values, this.color = Neon.cpu, this.height = 36, this.maxValue, this.capacity});

  final List<double> values;
  final Color color;
  final double height;
  final double? maxValue;

  /// Samples the width stands for (newest at the right edge).
  final int? capacity;

  @override
  Widget build(BuildContext context) {
    return ScopeGraph(
      height: height,
      color: color,
      maxY: maxValue,
      capacity: capacity,
      gridDivisions: 2,
      series: [ScopeSeries(color: color, values: values, fill: true, strokeWidth: 1.4)],
    );
  }
}

/// Title row used above sections.
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.icon});

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant), const SizedBox(width: 8)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: theme.textTheme.titleMedium),
                if (subtitle != null)
                  Text(subtitle!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Label/value pairs in two columns.
class InfoTable extends StatelessWidget {
  const InfoTable({super.key, required this.rows, this.labelWidth = 150, this.selectable = true});

  final List<(String, String?)> rows;
  final double labelWidth;
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: labelWidth,
                  child: Text(r.$1, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ),
                Expanded(
                  child: selectable
                      ? SelectableText(r.$2 ?? Fmt.unknown, style: theme.textTheme.bodyMedium)
                      : Text(r.$2 ?? Fmt.unknown, style: theme.textTheme.bodyMedium),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Empty state with icon, explanation and optional action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHigh, shape: BoxShape.circle),
                child: Icon(icon, size: 32, color: theme.colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
              if (message != null) ...[
                const SizedBox(height: 6),
                Text(
                  message!,
                  style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  textAlign: TextAlign.center,
                ),
              ],
              if (action != null) ...[const SizedBox(height: 16), action!],
            ],
          ),
        ),
      ),
    );
  }
}

class LoadingState extends StatelessWidget {
  const LoadingState({super.key, this.message = 'Loading…'});
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(height: 14),
            Text(message, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.message, this.onRetry, this.title = 'Something went wrong', this.icon = Icons.error_outline});

  final String title;
  final String message;
  final VoidCallback? onRetry;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: icon,
      title: title,
      message: message,
      action: onRetry == null
          ? null
          : FilledButton.tonalIcon(onPressed: onRetry, icon: const Icon(Icons.refresh), label: const Text('Try again')),
    );
  }
}

/// Banner shown above content when data is cached or stale.
class StaleBanner extends StatelessWidget {
  const StaleBanner({super.key, required this.message, this.icon = Icons.cloud_off, this.color = AppColors.warning, this.action});

  final String message;
  final IconData icon;
  final Color color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: theme.textTheme.bodySmall)),
          ?action,
        ],
      ),
    );
  }
}

/// A large number with label, used on dashboards.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    this.icon,
    this.color,
    this.subtitle,
    this.onTap,
    this.child,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Color? color;
  final String? subtitle;
  final VoidCallback? onTap;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = color ?? Neon.cyan;
    return NeonCard(
      onTap: onTap,
      color: c,
      tint: 0.06,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              if (icon != null) Icon(icon, size: 18, color: c),
              if (icon != null) const SizedBox(width: 9),
              Expanded(
                child: Text(label, style: Neon.title(context, size: 12.5), overflow: TextOverflow.ellipsis, maxLines: 1),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, fontFeatures: tabularFigures, color: c),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (child != null) ...[const SizedBox(height: 10), child!],
        ],
      ),
    );
  }
}

/// Copies [text] to the clipboard and shows a confirmation.
Future<void> copyToClipboard(BuildContext context, String text, {String what = 'Copied to clipboard'}) async {
  await Clipboard.setData(ClipboardData(text: text));
  if (context.mounted) showSnack(context, what);
}

void showSnack(BuildContext context, String message, {bool error = false, Duration? duration}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: duration ?? Duration(seconds: error ? 6 : 3),
      content: Row(
        children: [
          Icon(error ? Icons.error_outline : Icons.check_circle_outline,
              color: error ? AppColors.danger : AppColors.success, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(message)),
        ],
      ),
    ),
  );
}

/// Asks for confirmation. With [requireTyping], the user must type that
/// exact text (used for destructive operations on critical targets).
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool destructive = false,
  String? warning,
  String? requireTyping,
}) async {
  final controller = TextEditingController();
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(builder: (ctx, setState) {
        final theme = Theme.of(ctx);
        final canConfirm = requireTyping == null || controller.text.trim() == requireTyping;
        return AlertDialog(
          title: Row(
            children: [
              Icon(destructive ? Icons.warning_amber_rounded : Icons.help_outline,
                  color: destructive ? AppColors.danger : theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(title)),
            ],
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(message),
                if (warning != null) ...[
                  const SizedBox(height: 12),
                  StaleBanner(message: warning, icon: Icons.report_gmailerrorred, color: AppColors.danger),
                ],
                if (requireTyping != null) ...[
                  const SizedBox(height: 12),
                  Text('Type "$requireTyping" to confirm:', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 6),
                  TextField(controller: controller, autofocus: true, onChanged: (_) => setState(() {})),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            FilledButton(
              style: destructive ? FilledButton.styleFrom(backgroundColor: AppColors.danger) : null,
              onPressed: canConfirm ? () => Navigator.of(ctx).pop(true) : null,
              child: Text(confirmLabel),
            ),
          ],
        );
      });
    },
  );
  controller.dispose();
  return result ?? false;
}

/// Prompts for a single line of text.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String? label,
  String initial = '',
  String confirmLabel = 'OK',
  String? Function(String?)? validator,
  bool obscure = false,
}) async {
  final controller = TextEditingController(text: initial);
  final formKey = GlobalKey<FormState>();
  final result = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 320, maxWidth: 460),
        child: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            obscureText: obscure,
            decoration: InputDecoration(labelText: label),
            validator: validator,
            onFieldSubmitted: (_) {
              if (formKey.currentState?.validate() ?? true) Navigator.of(ctx).pop(controller.text);
            },
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (formKey.currentState?.validate() ?? true) Navigator.of(ctx).pop(controller.text);
          },
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}

/// Responsive grid that picks a column count from the available width.
class ResponsiveGrid extends StatelessWidget {
  const ResponsiveGrid({super.key, required this.children, this.minItemWidth = 260, this.spacing = 12});

  final List<Widget> children;
  final double minItemWidth;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = math.max(1, ((c.maxWidth + spacing) / (minItemWidth + spacing)).floor());
      final itemWidth = (c.maxWidth - spacing * (cols - 1)) / cols;
      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: [for (final w in children) SizedBox(width: itemWidth, child: w)],
      );
    });
  }
}
