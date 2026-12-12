import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/formatters.dart';
import '../../../services/music/music_downloads.dart';
import '../../../services/music/music_service.dart';
import '../../../services/music/subsonic.dart';
import '../../../state/providers.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/page.dart';
import 'now_playing.dart';

/// 1.6.0 music (owner: "Build a music player inside this app which uses
/// navidrome ... Apple music style"): the library of the owner's Navidrome
/// server. Songs play here or on a speaker (see [NowPlayingScreen]).
class MusicScreen extends ConsumerWidget {
  const MusicScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final music = ref.watch(servicesProvider).music;
    return ValueListenableBuilder(
      valueListenable: music.status,
      builder: (context, status, _) {
        if (!status.signedIn) {
          return PageScaffold(
            scrollUnderBar: true,
            title: 'Music',
            subtitle: 'Your Navidrome music server',
            body: ListView(padding: pagePadding(context), children: [MusicSetupCard(configured: status.configured)]),
          );
        }
        return const _Library();
      },
    );
  }
}

enum _Tab {
  listenNow('Listen Now', Icons.play_circle_outline),
  albums('Albums', Icons.album_outlined),
  artists('Artists', Icons.mic_none),
  playlists('Playlists', Icons.queue_music),
  favourites('Favourites', Icons.favorite_border),
  // 1.8.0: the songs saved on this device (not in the browser).
  downloaded('Downloaded', Icons.download_done_outlined);

  const _Tab(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _Library extends ConsumerStatefulWidget {
  const _Library();

  @override
  ConsumerState<_Library> createState() => _LibraryState();
}

class _LibraryState extends ConsumerState<_Library> {
  _Tab _tab = _Tab.listenNow;

  @override
  Widget build(BuildContext context) {
    final music = ref.watch(servicesProvider).music;
    return PageScaffold(
      scrollUnderBar: true,
      title: 'Music',
      subtitle: _tab.label,
      actions: [
        IconButton(
          tooltip: 'Search the music',
          icon: const Icon(Icons.search),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MusicSearchScreen())),
        ),
        IconButton(
          tooltip: 'Music server',
          icon: const Icon(Icons.tune),
          onPressed: () => Navigator.of(context).push(musicServerRoute(configured: true, change: true)),
        ),
      ],
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              children: [
                for (final t in _Tab.values)
                  if (t != _Tab.downloaded || music.downloads != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      avatar: Icon(t.icon, size: 18),
                      label: Text(t.label),
                      selected: _tab == t,
                      onSelected: (_) => setState(() => _tab = t),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: switch (_tab) {
              _Tab.listenNow => _ListenNow(music: music),
              _Tab.albums => _AlbumGrid(music: music),
              _Tab.artists => _ArtistList(music: music),
              _Tab.playlists => _PlaylistList(music: music),
              _Tab.favourites => _Favourites(music: music),
              _Tab.downloaded => DownloadedMusic(music: music),
            },
          ),
        ],
      ),
    );
  }
}

/// The music server's sign-in on a page of its own: the library's tune
/// button, and the Settings search (1.8.0).
Route<void> musicServerRoute({required bool configured, required bool change}) => MaterialPageRoute<void>(
      builder: (_) => PageScaffold(
        title: 'Music server',
        body: Builder(builder: (c) => ListView(padding: pagePadding(c), children: [MusicSetupCard(configured: configured, change: change)])),
      ),
    );

/// Sign-in to the music server (address, user name, password).
class MusicSetupCard extends ConsumerStatefulWidget {
  const MusicSetupCard({super.key, required this.configured, this.change = false});

  /// An address is saved (perhaps from another device).
  final bool configured;

  /// Opened to change the server (shows "Sign out").
  final bool change;

  @override
  ConsumerState<MusicSetupCard> createState() => _MusicSetupCardState();
}

class _MusicSetupCardState extends ConsumerState<MusicSetupCard> {
  late final MusicService _music = ref.read(servicesProvider).music;
  late final _address = TextEditingController(text: _music.address);
  late final _user = TextEditingController(text: _music.user);
  final _password = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await _music.connect(_address.text, _user.text, _password.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
    if (err == null) {
      _password.clear();
      if (widget.change && Navigator.of(context).canPop()) Navigator.of(context).pop();
    }
  }

  Future<void> _forget() async {
    final ok = await confirmAction(
      context,
      title: 'Sign out of the music server?',
      message: _music.downloads == null
          ? 'The address, user name and password are removed from all your devices. Your music stays on the server.'
          : 'The address, user name and password are removed from all your devices, and the songs downloaded on this device. '
              'Your music stays on the server.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!ok) return;
    await _music.forget();
    if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppCard(
      child: AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader(title: 'Navidrome', icon: Icons.library_music_outlined, subtitle: 'Any server that speaks the Subsonic API works.'),
          if (widget.configured && !widget.change)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('The server is set up on another device. Type the password once on this device too.', style: theme.textTheme.bodySmall),
            ),
          TextField(
            controller: _address,
            decoration: const InputDecoration(labelText: 'Server address', hintText: 'e.g. 192.168.1.20:4533', prefixIcon: Icon(Icons.dns_outlined)),
            keyboardType: TextInputType.url,
            autocorrect: false,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _user,
            decoration: const InputDecoration(labelText: 'User name', prefixIcon: Icon(Icons.person_outline)),
            autocorrect: false,
            autofillHints: const [AutofillHints.username],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: _hide,
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                tooltip: _hide ? 'Show the password' : 'Hide the password',
                icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                onPressed: () => setState(() => _hide = !_hide),
              ),
            ),
            autofillHints: const [AutofillHints.password],
            onSubmitted: (_) => _busy ? null : unawaited(_connect()),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
          const SizedBox(height: 14),
          Row(children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => unawaited(_connect()),
              icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.login, size: 18),
              label: Text(_busy ? 'Checking…' : 'Connect'),
            ),
            const Spacer(),
            if (widget.change) TextButton(onPressed: _busy ? null : () => unawaited(_forget()), child: const Text('Sign out')),
          ]),
          const SizedBox(height: 10),
          Text(
            'HomeOps signs in with a token made from the password, so the password itself is never sent. It is kept in this device\'s secure storage and, with sync on, travels encrypted to your other devices.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ]),
      ),
    );
  }
}

// ---- library parts ----------------------------------------------------------

/// Loads [load] and shows [builder]; errors with "Try again".
class _Loader<T extends Object> extends StatefulWidget {
  const _Loader({super.key, required this.load, required this.builder});
  final Future<T> Function({bool refresh}) load;
  final Widget Function(BuildContext context, T data, Future<void> Function() refresh) builder;

  @override
  State<_Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T extends Object> extends State<_Loader<T>> {
  late Future<T> _future = widget.load();

  Future<void> _refresh() async {
    final f = widget.load(refresh: true);
    setState(() => _future = f);
    try {
      await f;
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
        future: _future,
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('${snap.error}', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(onPressed: () => unawaited(_refresh()), icon: const Icon(Icons.refresh), label: const Text('Try again')),
                ]),
              ),
            );
          }
          if (!snap.hasData) return const LoadingState();
          return widget.builder(context, snap.data!, _refresh);
        },
      );
}

class _ListenNow extends StatelessWidget {
  const _ListenNow({required this.music});
  final MusicService music;

  @override
  Widget build(BuildContext context) {
    Future<List<MusicAlbum>> row(String type, bool refresh) => music.cached('albums:$type', (c) => c.albums(type: type, size: 20), refresh: refresh);
    return _Loader<List<List<MusicAlbum>>>(
      load: ({refresh = false}) => Future.wait([row('newest', refresh), row('recent', refresh), row('frequent', refresh), row('random', refresh)]),
      builder: (context, rows, refresh) {
        final names = ['Recently added', 'Recently played', 'Most played', 'Discover'];
        final empty = rows.every((r) => r.isEmpty);
        return RefreshIndicator(
          onRefresh: refresh,
          child: ListView(
            padding: pagePadding(context),
            children: [
              Wrap(spacing: 10, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () => unawaited(_shuffleAll(context, music)),
                  icon: const Icon(Icons.shuffle, size: 18),
                  label: const Text('Shuffle all'),
                ),
              ]),
              const SizedBox(height: 12),
              if (empty) const EmptyState(icon: Icons.library_music_outlined, title: 'No music yet', message: 'The server has no albums (or is still scanning).'),
              for (var i = 0; i < rows.length; i++)
                if (rows[i].isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: Text(names[i], style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  SizedBox(
                    height: 214,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: rows[i].length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (_, j) => SizedBox(width: 156, child: AlbumTile(album: rows[i][j], music: music)),
                    ),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }
}

Future<void> _shuffleAll(BuildContext context, MusicService music) async {
  try {
    final songs = await music.client!.randomSongs(size: 100);
    if (songs.isEmpty) return;
    await music.playSongs(songs);
  } on SubsonicException catch (e) {
    if (context.mounted) showSnack(context, e.message);
  }
}

class _AlbumGrid extends StatefulWidget {
  const _AlbumGrid({required this.music});
  final MusicService music;

  @override
  State<_AlbumGrid> createState() => _AlbumGridState();
}

class _AlbumGridState extends State<_AlbumGrid> {
  static const _page = 120;
  final _albums = <MusicAlbum>[];
  bool _loading = false;
  bool _end = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_more());
  }

  Future<void> _more() async {
    if (_loading || _end) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final offset = _albums.length;
      final got = await widget.music.cached('albums:az:$offset', (c) => c.albums(type: 'alphabeticalByName', size: _page, offset: offset));
      if (!mounted) return;
      setState(() {
        _albums.addAll(got);
        _end = got.length < _page;
      });
    } on SubsonicException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_albums.isEmpty && _loading) return const LoadingState();
    if (_albums.isEmpty && _error != null) return ErrorState(message: _error!);
    if (_albums.isEmpty) return const EmptyState(icon: Icons.album_outlined, title: 'No albums');
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.pixels > n.metrics.maxScrollExtent - 600) unawaited(_more());
        return false;
      },
      child: GridView.builder(
        padding: pagePadding(context),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, mainAxisSpacing: 14, crossAxisSpacing: 12, childAspectRatio: 0.74),
        itemCount: _albums.length,
        itemBuilder: (_, i) => AlbumTile(album: _albums[i], music: widget.music),
      ),
    );
  }
}

class _ArtistList extends StatelessWidget {
  const _ArtistList({required this.music});
  final MusicService music;

  @override
  Widget build(BuildContext context) => _Loader<List<MusicArtist>>(
        load: ({refresh = false}) => music.cached('artists', (c) => c.artists(), refresh: refresh),
        builder: (context, artists, refresh) => artists.isEmpty
            ? const EmptyState(icon: Icons.mic_none, title: 'No artists')
            : RefreshIndicator(
                onRefresh: refresh,
                child: ListView.builder(
                  padding: pagePadding(context),
                  itemCount: artists.length,
                  itemBuilder: (_, i) {
                    final a = artists[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: CoverArt(url: music.coverUrl(a.coverArt, size: 120), size: 48, round: true),
                      title: Text(a.name),
                      subtitle: Text('${a.albumCount} album${a.albumCount == 1 ? '' : 's'}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(artistId: a.id, name: a.name))),
                    );
                  },
                ),
              ),
      );
}

class _PlaylistList extends StatelessWidget {
  const _PlaylistList({required this.music});
  final MusicService music;

  @override
  Widget build(BuildContext context) => _Loader<List<MusicPlaylist>>(
        load: ({refresh = false}) => music.cached('playlists', (c) => c.playlists(), refresh: refresh),
        builder: (context, lists, refresh) => lists.isEmpty
            ? const EmptyState(icon: Icons.queue_music, title: 'No playlists', message: 'Playlists made in Navidrome show here.')
            : RefreshIndicator(
                onRefresh: refresh,
                child: ListView.builder(
                  padding: pagePadding(context),
                  itemCount: lists.length,
                  itemBuilder: (_, i) {
                    final p = lists[i];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: CoverArt(url: music.coverUrl(p.coverArt, size: 120), size: 52),
                      title: Text(p.name),
                      subtitle: Text('${p.songCount} song${p.songCount == 1 ? '' : 's'}${p.duration == null ? '' : ' · ${fmtLength(p.duration!)}'}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PlaylistScreen(playlistId: p.id, name: p.name))),
                    );
                  },
                ),
              ),
      );
}

class _Favourites extends StatelessWidget {
  const _Favourites({required this.music});
  final MusicService music;

  @override
  Widget build(BuildContext context) => _Loader<MusicSearch>(
        load: ({refresh = false}) => music.cached('starred', (c) => c.starred(), maxAge: const Duration(minutes: 2), refresh: refresh),
        builder: (context, s, refresh) {
          if (s.songs.isEmpty && s.albums.isEmpty) {
            return const EmptyState(icon: Icons.favorite_border, title: 'No favourites yet', message: 'Tap the heart of a song in the player.');
          }
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: pagePadding(context),
              children: [
                if (s.albums.isNotEmpty) ...[
                  Text('Albums', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 214,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: s.albums.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 12),
                      itemBuilder: (_, j) => SizedBox(width: 156, child: AlbumTile(album: s.albums[j], music: music)),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (s.songs.isNotEmpty) ...[
                  Row(children: [
                    Expanded(child: Text('Songs', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
                    TextButton.icon(onPressed: () => unawaited(music.playSongs(s.songs, shuffle: true)), icon: const Icon(Icons.shuffle, size: 18), label: const Text('Shuffle')),
                  ]),
                  for (var i = 0; i < s.songs.length; i++) SongTile(songs: s.songs, index: i, music: music, showCover: true),
                ],
              ],
            ),
          );
        },
      );
}

// ---- pages ------------------------------------------------------------------

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.albumId, this.name});
  final String albumId;
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final music = ref.watch(servicesProvider).music;
    return PageScaffold(
      title: name ?? 'Album',
      body: _Loader<MusicAlbum>(
        load: ({refresh = false}) => music.cached('album:$albumId', (c) => c.album(albumId), refresh: refresh),
        builder: (context, a, _) {
          final wide = MediaQuery.sizeOf(context).width >= 700;
          final header = [
            Center(child: CoverArt(url: music.coverUrl(a.coverArt, size: 600), size: wide ? 260 : 230, radius: 12, shadow: true)),
            const SizedBox(height: 14),
            Text(a.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (a.artist.isNotEmpty)
              TextButton(
                onPressed: a.artistId == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(artistId: a.artistId!, name: a.artist))),
                child: Text(a.artist, style: TextStyle(fontSize: 17, color: Theme.of(context).colorScheme.primary)),
              ),
            Text(
              [if (a.genre != null) a.genre!, if (a.year != null) '${a.year}', '${a.songs.length} song${a.songs.length == 1 ? '' : 's'}', if (a.duration != null) fmtLength(a.duration!)].join(' · '),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            _PlayShuffle(songs: a.songs, music: music),
            _DownloadAll(songs: a.songs, music: music),
            const SizedBox(height: 8),
          ];
          final multiDisc = a.songs.map((s) => s.disc ?? 1).toSet().length > 1;
          return ListView(
            padding: pagePadding(context),
            children: [
              ...header,
              for (var i = 0; i < a.songs.length; i++) ...[
                if (multiDisc && (i == 0 || a.songs[i].disc != a.songs[i - 1].disc))
                  Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: Text('Disc ${a.songs[i].disc ?? 1}', style: Theme.of(context).textTheme.titleSmall)),
                SongTile(songs: a.songs, index: i, music: music),
              ],
            ],
          );
        },
      ),
    );
  }
}

class ArtistScreen extends ConsumerWidget {
  const ArtistScreen({super.key, required this.artistId, this.name});
  final String artistId;
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final music = ref.watch(servicesProvider).music;
    return PageScaffold(
      title: name ?? 'Artist',
      body: _Loader<(MusicArtist, List<MusicAlbum>)>(
        load: ({refresh = false}) => music.cached('artist:$artistId', (c) => c.artist(artistId), refresh: refresh),
        builder: (context, r, _) {
          final albums = r.$2;
          return GridView.builder(
            padding: pagePadding(context),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 190, mainAxisSpacing: 14, crossAxisSpacing: 12, childAspectRatio: 0.74),
            itemCount: albums.length,
            itemBuilder: (_, i) => AlbumTile(album: albums[i], music: music, showArtist: false),
          );
        },
      ),
    );
  }
}

class PlaylistScreen extends ConsumerWidget {
  const PlaylistScreen({super.key, required this.playlistId, this.name});
  final String playlistId;
  final String? name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final music = ref.watch(servicesProvider).music;
    return PageScaffold(
      title: name ?? 'Playlist',
      body: _Loader<MusicPlaylist>(
        load: ({refresh = false}) => music.cached('playlist:$playlistId', (c) => c.playlist(playlistId), refresh: refresh),
        builder: (context, p, _) => ListView(
          padding: pagePadding(context),
          children: [
            Center(child: CoverArt(url: music.coverUrl(p.coverArt, size: 600), size: 200, radius: 12, shadow: true)),
            const SizedBox(height: 12),
            Text(p.name, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
            Text('${p.songs.length} songs${p.duration == null ? '' : ' · ${fmtLength(p.duration!)}'}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 14),
            _PlayShuffle(songs: p.songs, music: music),
            _DownloadAll(songs: p.songs, music: music),
            const SizedBox(height: 8),
            for (var i = 0; i < p.songs.length; i++) SongTile(songs: p.songs, index: i, music: music, showCover: true),
          ],
        ),
      ),
    );
  }
}

class MusicSearchScreen extends ConsumerStatefulWidget {
  const MusicSearchScreen({super.key});

  @override
  ConsumerState<MusicSearchScreen> createState() => _MusicSearchScreenState();
}

class _MusicSearchScreenState extends ConsumerState<MusicSearchScreen> {
  final _query = TextEditingController();
  Timer? _debounce;
  MusicSearch? _result;
  String? _error;
  bool _busy = false;
  int _seq = 0;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => unawaited(_search(q)));
  }

  Future<void> _search(String q) async {
    final music = ref.read(servicesProvider).music;
    final text = q.trim();
    final seq = ++_seq;
    if (text.isEmpty) {
      setState(() {
        _result = null;
        _error = null;
      });
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await music.client!.search(text);
      if (!mounted || seq != _seq) return;
      setState(() {
        _result = r;
        _error = null;
      });
    } on SubsonicException catch (e) {
      if (mounted && seq == _seq) setState(() => _error = e.message);
    } finally {
      if (mounted && seq == _seq) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final music = ref.watch(servicesProvider).music;
    final r = _result;
    final theme = Theme.of(context);
    return PageScaffold(
      title: 'Search',
      body: ListView(
        padding: pagePadding(context),
        children: [
          TextField(
            controller: _query,
            autofocus: true,
            decoration: InputDecoration(
              hintText: 'Artists, albums, songs',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _busy ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))) : null,
            ),
            onChanged: _changed,
            onSubmitted: (q) => unawaited(_search(q)),
          ),
          const SizedBox(height: 12),
          if (_error != null) Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          if (r != null && r.artists.isEmpty && r.albums.isEmpty && r.songs.isEmpty) const EmptyState(icon: Icons.search_off, title: 'Nothing found'),
          if (r != null && r.artists.isNotEmpty) ...[
            Text('Artists', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            for (final a in r.artists)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CoverArt(url: music.coverUrl(a.coverArt, size: 120), size: 44, round: true),
                title: Text(a.name),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(artistId: a.id, name: a.name))),
              ),
            const SizedBox(height: 8),
          ],
          if (r != null && r.albums.isNotEmpty) ...[
            Text('Albums', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            SizedBox(
              height: 214,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: r.albums.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, j) => SizedBox(width: 156, child: AlbumTile(album: r.albums[j], music: music)),
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (r != null && r.songs.isNotEmpty) ...[
            Text('Songs', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            for (var i = 0; i < r.songs.length; i++) SongTile(songs: r.songs, index: i, music: music, showCover: true),
          ],
        ],
      ),
    );
  }
}

// ---- pieces -----------------------------------------------------------------

class _PlayShuffle extends StatelessWidget {
  const _PlayShuffle({required this.songs, required this.music});
  final List<MusicSong> songs;
  final MusicService music;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: songs.isEmpty ? null : () => unawaited(music.playSongs(songs)),
            icon: const Icon(Icons.play_arrow),
            label: const Text('Play'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.tonalIcon(
            onPressed: songs.isEmpty ? null : () => unawaited(music.playSongs(songs, shuffle: true)),
            icon: const Icon(Icons.shuffle),
            label: const Text('Shuffle'),
          ),
        ),
      ]);
}

/// An album cover with its name and artist; opens the album.
class AlbumTile extends StatelessWidget {
  const AlbumTile({super.key, required this.album, required this.music, this.showArtist = true});
  final MusicAlbum album;
  final MusicService music;
  final bool showArtist;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '${album.name}${album.artist.isEmpty ? '' : ', ${album.artist}'}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: album.id, name: album.name))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AspectRatio(aspectRatio: 1, child: LayoutBuilder(builder: (_, c) => CoverArt(url: music.coverUrl(album.coverArt), size: c.maxWidth, radius: 10))),
          const SizedBox(height: 6),
          Text(album.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
          if (showArtist && album.artist.isNotEmpty)
            Text(album.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

/// A song in a list: tap plays the list from here; the menu adds it to the
/// queue.
class SongTile extends StatelessWidget {
  const SongTile({super.key, required this.songs, required this.index, required this.music, this.showCover = false});
  final List<MusicSong> songs;
  final int index;
  final MusicService music;
  final bool showCover;

  @override
  Widget build(BuildContext context) {
    final s = songs[index];
    final theme = Theme.of(context);
    final d = music.downloads;
    return ListenableBuilder(
      listenable: d == null ? music.player : Listenable.merge([music.player, d.songs, d.active]),
      builder: (context, _) {
        final p = music.player.value;
        final now = p.current?.id == s.id;
        final saved = d?.isDownloaded(s.id) ?? false;
        final busy = d?.active.value.containsKey(s.id) ?? false;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: showCover
              ? CoverArt(url: music.coverUrl(s.coverArt, size: 120), size: 44)
              : SizedBox(
                  width: 30,
                  child: Center(
                    child: now
                        ? Icon(p.playing ? Icons.graphic_eq : Icons.pause, color: theme.colorScheme.primary, size: 20)
                        : Text('${s.track ?? index + 1}', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                ),
          title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: now ? theme.colorScheme.primary : null, fontWeight: now ? FontWeight.w600 : null)),
          subtitle: Text(s.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (busy)
              const Padding(padding: EdgeInsets.only(right: 6), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)))
            else if (saved)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Icon(Icons.download_done, size: 16, color: theme.colorScheme.onSurfaceVariant, semanticLabel: 'Downloaded'),
              ),
            if (s.starred) Icon(Icons.favorite, size: 16, color: theme.colorScheme.primary),
            if (s.duration != null) Padding(padding: const EdgeInsets.only(left: 6), child: Text(fmtClock(s.duration!), style: theme.textTheme.bodySmall)),
            PopupMenuButton<String>(
              tooltip: 'More for ${s.title}',
              onSelected: (v) {
                switch (v) {
                  case 'next':
                    music.playNext(s);
                    showSnack(context, '"${s.title}" plays next');
                  case 'queue':
                    music.addToQueue(s);
                    showSnack(context, '"${s.title}" added to Up Next');
                  case 'album':
                    if (s.albumId != null) unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: s.albumId!, name: s.album))));
                  case 'artist':
                    if (s.artistId != null) unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(artistId: s.artistId!, name: s.artist))));
                  case 'download':
                    if (!music.download([s])) showSnack(context, 'The music server is not set up.', error: true);
                  case 'stop':
                    d?.cancel(s.id);
                  case 'undownload':
                    if (d != null) unawaited(d.remove(s.id));
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'next', child: ListTile(leading: Icon(Icons.playlist_play), title: Text('Play next'))),
                const PopupMenuItem(value: 'queue', child: ListTile(leading: Icon(Icons.playlist_add), title: Text('Add to Up Next'))),
                if (s.albumId != null) const PopupMenuItem(value: 'album', child: ListTile(leading: Icon(Icons.album_outlined), title: Text('Go to the album'))),
                if (s.artistId != null) const PopupMenuItem(value: 'artist', child: ListTile(leading: Icon(Icons.mic_none), title: Text('Go to the artist'))),
                // 1.8.0 downloads (not in the browser).
                if (d != null && !saved && !busy) const PopupMenuItem(value: 'download', child: ListTile(leading: Icon(Icons.download_outlined), title: Text('Download'))),
                if (busy) const PopupMenuItem(value: 'stop', child: ListTile(leading: Icon(Icons.close), title: Text('Stop the download'))),
                if (saved) const PopupMenuItem(value: 'undownload', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Remove the download'))),
              ],
            ),
          ]),
          onTap: () => unawaited(music.playSongs(songs, start: index)),
        );
      },
    );
  }
}

// ---- downloads (1.8.0) --------------------------------------------------------

/// The songs saved on this device (Music > Downloaded, and from the
/// Settings search). They play without the music server too.
class DownloadedMusic extends StatelessWidget {
  const DownloadedMusic({super.key, required this.music});
  final MusicService music;

  @override
  Widget build(BuildContext context) {
    final d = music.downloads;
    if (d == null) {
      return const EmptyState(icon: Icons.download_outlined, title: 'No downloads here', message: 'Songs are downloaded in the HomeOps app on a phone, a tablet or a computer.');
    }
    return ListenableBuilder(
      listenable: Listenable.merge([d.songs, d.active, d.lastError]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
        final songs = d.sorted();
        final active = d.active.value.values.toList();
        final error = d.lastError.value;
        return ListView(
          padding: pagePadding(context),
          children: [
            AppCard(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SectionHeader(
                  title: 'On this device',
                  icon: Icons.download_done_outlined,
                  subtitle: songs.isEmpty ? 'Nothing downloaded yet' : '${songs.length} song${songs.length == 1 ? '' : 's'} · ${Fmt.bytes(d.totalBytes)}',
                ),
                Text(
                  'Downloaded songs play without the music server. They are kept in HomeOps\' own data on this device, so the phone '
                  'counts them as HomeOps\' data, not as the size of the app. They are not in your music library, photos or backups, '
                  'and removing HomeOps removes them.',
                  style: muted,
                ),
                const SizedBox(height: 12),
                Text('Download as', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                _QualityChoice(downloads: d),
                if (songs.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        final ok = await confirmAction(
                          context,
                          title: 'Remove all downloads?',
                          message: 'The ${songs.length} song${songs.length == 1 ? ' is' : 's are'} removed from this device (${Fmt.bytes(d.totalBytes)}). '
                              'They stay on the music server.',
                          confirmLabel: 'Remove all',
                          destructive: true,
                        );
                        if (ok) await d.removeAll();
                      },
                      icon: const Icon(Icons.delete_sweep_outlined, size: 18, color: AppColors.danger),
                      label: const Text('Remove all', style: TextStyle(color: AppColors.danger)),
                    ),
                  ),
                ],
              ]),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.error_outline, color: AppColors.danger, size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(error, style: theme.textTheme.bodySmall)),
                ]),
              ),
            if (active.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: Text('Downloading: ${active.length}', style: theme.textTheme.titleMedium)),
                TextButton(onPressed: () => unawaited(d.cancelAll()), child: const Text('Stop all')),
              ]),
              for (final t in active.take(30))
                ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  leading: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, value: t.running ? t.progress : 0)),
                  title: Text(t.song.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    !t.running ? 'Waiting' : (t.total == null ? Fmt.bytes(t.received) : '${Fmt.bytes(t.received)} of ${Fmt.bytes(t.total)}'),
                    maxLines: 1,
                  ),
                  trailing: IconButton(tooltip: 'Stop this download', icon: const Icon(Icons.close), onPressed: () => d.cancel(t.song.id)),
                ),
              if (active.length > 30) Text('and ${active.length - 30} more', style: muted),
            ],
            if (songs.isNotEmpty) ...[
              const SizedBox(height: 14),
              _PlayShuffle(songs: songs, music: music),
              const SizedBox(height: 8),
              for (var i = 0; i < songs.length; i++) SongTile(songs: songs, index: i, music: music, showCover: true),
            ] else if (active.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'Use "Download" on an album or a playlist, or in a song\'s menu (⋮).',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Original files or smaller MP3 copies (this device's choice).
class _QualityChoice extends StatefulWidget {
  const _QualityChoice({required this.downloads});
  final MusicDownloads downloads;

  @override
  State<_QualityChoice> createState() => _QualityChoiceState();
}

class _QualityChoiceState extends State<_QualityChoice> {
  @override
  Widget build(BuildContext context) {
    final q = widget.downloads.quality;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SegmentedButton<DownloadQuality>(
        segments: const [
          ButtonSegment(value: DownloadQuality.original, label: Text('Original')),
          ButtonSegment(value: DownloadQuality.smaller, label: Text('Smaller')),
        ],
        selected: {q},
        onSelectionChanged: (v) => setState(() => widget.downloads.quality = v.first),
      ),
      const SizedBox(height: 4),
      Text(
        q == DownloadQuality.original
            ? 'The files as they are on the music server (best sound; a lossless song can be 30 MB or more).'
            : 'MP3 copies at ${MusicDownloads.smallerKbps} kbit/s that the music server makes (about 7 MB for 5 minutes).',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ]);
  }
}

/// "Download" for an album or a playlist (not in the browser).
class _DownloadAll extends StatelessWidget {
  const _DownloadAll({required this.songs, required this.music});
  final List<MusicSong> songs;
  final MusicService music;

  @override
  Widget build(BuildContext context) {
    final d = music.downloads;
    if (d == null || songs.isEmpty) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([d.songs, d.active]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final saved = songs.where((s) => d.isDownloaded(s.id)).length;
        final busy = songs.where((s) => d.active.value.containsKey(s.id)).length;
        if (saved == songs.length) {
          return Padding(
            padding: const EdgeInsets.only(top: 6),
            // Wraps on a narrow phone or with large text.
            child: Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Icon(Icons.download_done, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Text('Downloaded on this device', style: theme.textTheme.bodyMedium),
              TextButton(
                onPressed: () async {
                  final ok = await confirmAction(
                    context,
                    title: 'Remove these downloads?',
                    message: 'The ${songs.length} song${songs.length == 1 ? ' is' : 's are'} removed from this device. They stay on the music server.',
                    confirmLabel: 'Remove',
                    destructive: true,
                  );
                  if (!ok) return;
                  for (final s in songs) {
                    await d.remove(s.id);
                  }
                },
                child: const Text('Remove'),
              ),
            ]),
          );
        }
        final label = busy > 0
            ? 'Downloading: $saved of ${songs.length}'
            : (saved > 0 ? 'Download the other ${songs.length - saved}' : 'Download');
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Center(
            child: TextButton.icon(
              onPressed: busy > 0
                  ? null
                  : () {
                      if (!music.download(songs)) showSnack(context, 'The music server is not set up.', error: true);
                    },
              icon: Icon(busy > 0 ? Icons.downloading : Icons.download_outlined, size: 18),
              label: Text(label),
            ),
          ),
        );
      },
    );
  }
}

/// "3:07".
String fmtClock(Duration d) {
  final s = d.inSeconds.abs();
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  final t = h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '$m:${sec.toString().padLeft(2, '0')}';
  return d.isNegative ? '-$t' : t;
}

/// "1 h 12 min" / "42 min".
String fmtLength(Duration d) {
  final m = d.inMinutes;
  return m >= 60 ? '${m ~/ 60} h ${m % 60} min' : '${max1(m)} min';
}

int max1(int m) => m < 1 ? 1 : m;
