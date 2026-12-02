import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/data/layout_prefs.dart';

/// 1.6.0: the owner's order of the tab bar and of each page's parts.
void main() {
  const known = LayoutPrefs.defaultNav;

  test('the standard order is the 1.5.0 one: Overview, Home, Servers, Files in the tab bar', () {
    const l = LayoutPrefs();
    expect(l.listed(known), known);
    expect(l.tabs(known), ['overview', 'home', 'servers', 'files']);
  });

  test('his order, with sections he never placed (a later version) added at the end, none twice', () {
    const l = LayoutPrefs(nav: ['home', 'overview', 'home', 'gone', 'files'], tabCount: 3);
    final listed = l.listed(known);
    expect(listed.take(3), ['home', 'overview', 'files']);
    expect(listed.toSet().length, listed.length);
    expect(listed.toSet(), known.toSet(), reason: 'nothing is ever left out; unknown names are dropped');
    expect(l.tabs(known), ['home', 'overview', 'files']);
  });

  test('the tab bar holds 2 to 5', () {
    expect(const LayoutPrefs().copyWith(tabCount: 9).tabCount, LayoutPrefs.maxTabs);
    expect(const LayoutPrefs().copyWith(tabCount: 0).tabCount, LayoutPrefs.minTabs);
  });

  test('a page: his order first, new parts after, hidden parts left out', () {
    const home = ['scenes', 'devices', 'groups', 'echo', 'appletv'];
    var l = const LayoutPrefs().withPageOrder('home', ['appletv', 'scenes', 'old']);
    expect(l.order('home', home), ['appletv', 'scenes', 'devices', 'groups', 'echo']);
    l = l.withPart('home', 'groups', shown: false);
    expect(l.visible('home', home), ['appletv', 'scenes', 'devices', 'echo']);
    l = l.withPart('home', 'groups', shown: true);
    expect(l.visible('home', home), contains('groups'));
    expect(l.visible('overview', const ['today', 'servers']), ['today', 'servers'], reason: 'other pages keep the standard order');
  });

  test('saved and read back (synced as text); broken text is the standard order', () {
    final l = const LayoutPrefs(nav: ['home', 'overview'], tabCount: 5).withPageOrder('home', ['echo']).withPart('overview', 'apps', shown: false);
    final back = LayoutPrefs.decode(l.encode());
    expect(back.nav, ['home', 'overview']);
    expect(back.tabCount, 5);
    expect(back.pages['home'], ['echo']);
    expect(back.shows('overview', 'apps'), isFalse);
    expect(LayoutPrefs.decode('{broken').listed(known), known);
    expect(LayoutPrefs.decode(null).tabCount, LayoutPrefs.defaultTabCount);
  });
}
