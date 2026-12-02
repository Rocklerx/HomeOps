import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The owner's arrangement of HomeOps (1.6.0), the same on all his devices
/// (a shared, synced setting).
///
/// Owner: "provide a option to arrange the order of navbar contents to my
/// likings (overview, home, servers,...)" and "provide a option to arrange
/// the order of contents inside each page to my likings. for eg give me
/// option to reorder home page contents (scenes, group,echo,appletv)".
///
/// - [nav]: the order of the sections: the phone's tab bar shows the first
///   [tabCount], "More" the rest; the sidebar (tablets in landscape,
///   computers) shows all of them. Weather, Calendar and Messages stay
///   where they open from ("Today", the bell), as before.
/// - [pages]: the order of each page's parts; [hidden]: parts left out.
@immutable
class LayoutPrefs {
  const LayoutPrefs({this.nav = defaultNav, this.tabCount = defaultTabCount, this.pages = const {}, this.hidden = const {}});

  /// Shared setting key.
  static const key = 'layout';

  /// Section names (AppSection.name) in the default order: the 1.5.0 one.
  /// 1.6.0: with Music after Files.
  static const defaultNav = ['overview', 'home', 'servers', 'files', 'music', 'terminal', 'monitoring', 'docker', 'activity', 'services', 'settings'];
  static const defaultTabCount = 4;
  static const minTabs = 2;
  static const maxTabs = 5;

  final List<String> nav;
  final int tabCount;
  final Map<String, List<String>> pages;
  final Map<String, Set<String>> hidden;

  /// [known] section names (in their default order) in this arrangement's
  /// order: the ones he placed first (unknown names dropped), then the ones
  /// he has not placed (a section added in a later version), never twice.
  /// Nothing is ever left out.
  List<String> listed(Iterable<String> known) {
    final k = known.toList();
    final out = <String>[];
    for (final n in nav) {
      if (k.contains(n) && !out.contains(n)) out.add(n);
    }
    for (final n in k) {
      if (!out.contains(n)) out.add(n);
    }
    return out;
  }

  /// The phone's tab bar: the first [tabCount] listed sections.
  List<String> tabs(Iterable<String> known) => listed(known).take(tabCount.clamp(minTabs, maxTabs)).toList();

  /// The parts [defaults] of [page] in the owner's order: his order first,
  /// then the parts he has not placed yet (new ones), in their default
  /// order. Hidden parts are included (see [shows]).
  List<String> order(String page, List<String> defaults) {
    final saved = pages[page] ?? const <String>[];
    final out = [for (final id in saved) if (defaults.contains(id)) id];
    for (final id in defaults) {
      if (!out.contains(id)) out.add(id);
    }
    return out;
  }

  /// Whether the part [id] of [page] is shown.
  bool shows(String page, String id) => !(hidden[page]?.contains(id) ?? false);

  /// The parts of [page] to show, in order.
  List<String> visible(String page, List<String> defaults) => [for (final id in order(page, defaults)) if (shows(page, id)) id];

  LayoutPrefs copyWith({List<String>? nav, int? tabCount, Map<String, List<String>>? pages, Map<String, Set<String>>? hidden}) => LayoutPrefs(
        nav: nav ?? this.nav,
        tabCount: (tabCount ?? this.tabCount).clamp(minTabs, maxTabs),
        pages: pages ?? this.pages,
        hidden: hidden ?? this.hidden,
      );

  /// [page] with its parts in [order].
  LayoutPrefs withPageOrder(String page, List<String> order) => copyWith(pages: {...pages, page: List.unmodifiable(order)});

  /// [page] with [id] shown or hidden.
  LayoutPrefs withPart(String page, String id, {required bool shown}) {
    final set = {...?hidden[page]};
    shown ? set.remove(id) : set.add(id);
    return copyWith(hidden: {...hidden, page: set});
  }

  Map<String, Object?> toJson() => {
        'v': 1,
        'nav': nav,
        'tabs': tabCount,
        'pages': pages,
        'hidden': {for (final e in hidden.entries) if (e.value.isNotEmpty) e.key: e.value.toList()..sort()},
      };

  String encode() => jsonEncode(toJson());

  /// Reads a saved arrangement; anything missing or broken is the default.
  factory LayoutPrefs.decode(String? text) {
    if (text == null || text.isEmpty) return const LayoutPrefs();
    try {
      final j = jsonDecode(text);
      if (j is! Map) return const LayoutPrefs();
      List<String> strings(Object? o) => o is List ? [for (final x in o) if (x is String) x] : const [];
      final nav = strings(j['nav']);
      final tabs = j['tabs'];
      final pages = j['pages'];
      final hidden = j['hidden'];
      return LayoutPrefs(
        nav: nav.isEmpty ? defaultNav : nav,
        tabCount: tabs is int ? tabs.clamp(minTabs, maxTabs) : defaultTabCount,
        pages: pages is Map ? {for (final e in pages.entries) if (e.key is String) e.key as String: strings(e.value)} : const {},
        hidden: hidden is Map ? {for (final e in hidden.entries) if (e.key is String) e.key as String: strings(e.value).toSet()} : const {},
      );
    } catch (_) {
      return const LayoutPrefs();
    }
  }
}
