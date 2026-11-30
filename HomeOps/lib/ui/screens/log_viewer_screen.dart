import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../models/connection.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/page.dart';

/// Read-only viewer for logs, status output and JSON.
///
/// [load] fetches a snapshot; [follow], if provided, streams new output
/// (e.g. `docker logs -f`).
class LogViewerScreen extends StatefulWidget {
  const LogViewerScreen({
    super.key,
    required this.title,
    this.subtitle,
    required this.load,
    this.follow,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final Future<String> Function() load;
  final Stream<String> Function()? follow;
  final List<Widget> actions;

  @override
  State<LogViewerScreen> createState() => _LogViewerScreenState();
}

class _LogViewerScreenState extends State<LogViewerScreen> {
  static const int _maxChars = 4 * 1024 * 1024;
  final _scroll = ScrollController();
  final _search = TextEditingController();
  String _text = '';
  String? _error;
  bool _loading = true;
  bool _wrap = true;
  StreamSubscription<String>? _follow;
  bool _autoScroll = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _follow?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final t = await widget.load();
      if (!mounted) return;
      setState(() => _text = _trim(t));
      _scrollToEnd();
    } on ConnectionFailure catch (f) {
      if (mounted) setState(() => _error = f.message);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _trim(String t) => t.length > _maxChars ? t.substring(t.length - _maxChars) : t;

  void _toggleFollow() {
    if (_follow != null) {
      _follow!.cancel();
      setState(() => _follow = null);
      return;
    }
    final stream = widget.follow!();
    setState(() {
      _text = '';
      _follow = stream.listen(
        (chunk) {
          if (!mounted) return;
          setState(() => _text = _trim(_text + chunk));
          if (_autoScroll) _scrollToEnd();
        },
        onError: (Object e) {
          if (mounted) setState(() => _error = e is ConnectionFailure ? e.message : '$e');
        },
        onDone: () {
          if (mounted) setState(() => _follow = null);
        },
      );
    });
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _search.text.trim().toLowerCase();
    final lines = _text.split('\n');
    final shown = q.isEmpty ? lines : lines.where((l) => l.toLowerCase().contains(q)).toList();
    return PageScaffold(
      title: widget.title,
      subtitle: widget.subtitle,
      actions: [
        ...widget.actions,
        if (widget.follow != null)
          IconButton(
            tooltip: _follow == null ? 'Follow live output' : 'Stop following',
            icon: Icon(_follow == null ? Icons.play_circle_outline : Icons.stop_circle_outlined,
                color: _follow == null ? null : AppColors.success),
            onPressed: _toggleFollow,
          ),
        IconButton(tooltip: 'Wrap lines', icon: Icon(_wrap ? Icons.wrap_text : Icons.notes), onPressed: () => setState(() => _wrap = !_wrap)),
        IconButton(
          tooltip: 'Copy all',
          icon: const Icon(Icons.copy_all),
          onPressed: _text.isEmpty ? null : () => copyToClipboard(context, shown.join('\n')),
        ),
        IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh), onPressed: _follow == null ? _reload : null),
      ],
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.filter_list, size: 18),
                hintText: 'Filter lines',
                suffixText: q.isEmpty ? '${lines.length} lines' : '${shown.length} of ${lines.length}',
              ),
            ),
          ),
          if (_follow != null)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: StaleBanner(message: 'Following live output…', icon: Icons.fiber_manual_record, color: AppColors.success),
            ),
          Expanded(
            child: _loading && _text.isEmpty
                ? const LoadingState()
                : _error != null && _text.isEmpty
                    ? ErrorState(message: _error!, onRetry: _reload)
                    : Container(
                        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: theme.colorScheme.outlineVariant),
                        ),
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.axis == Axis.vertical) {
                              _autoScroll = n.metrics.pixels >= n.metrics.maxScrollExtent - 40;
                            }
                            return false;
                          },
                          child: Scrollbar(
                            controller: _scroll,
                            child: SingleChildScrollView(
                              controller: _scroll,
                              padding: const EdgeInsets.all(12),
                              child: _wrap
                                  ? SelectableText(shown.join('\n'), style: monoStyle(context, size: 12))
                                  : SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: SelectableText(shown.join('\n'), style: monoStyle(context, size: 12)),
                                    ),
                            ),
                          ),
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}
