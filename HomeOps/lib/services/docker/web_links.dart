import '../../models/docker.dart';

/// One `docker ps` port entry, e.g. `0.0.0.0:8096->8096/tcp`.
class PortMapping {
  const PortMapping({this.hostIp, this.hostPort, required this.containerPort, required this.proto});

  final String? hostIp;

  /// Null when the port is only exposed inside Docker, not published.
  final int? hostPort;
  final int containerPort;
  final String proto;

  bool get published => hostPort != null;
  bool get loopbackOnly => hostIp == '127.0.0.1' || hostIp == '::1' || hostIp == '[::1]';
}

enum WebLinkSource { custom, label, published, hostNetwork, sharedNetwork }

/// A web address for a container.
class WebLink {
  const WebLink({required this.url, required this.source, this.localOnly = false});

  final Uri url;
  final WebLinkSource source;

  /// The port is published on the server's loopback address only, so the
  /// address works on the server itself, not from this device.
  final bool localOnly;

  String get label => url.hasPort ? '${url.host}:${url.port}${url.path}' : '${url.host}${url.path}';
}

class _App {
  const _App(this.port, {this.https = false, this.path = '', this.ui = true});
  final int port;
  final bool https;
  final String path;

  /// False for containers without a web page (databases, VPN, workers).
  final bool ui;
}

/// Works out web addresses for containers (pure; unit tested).
abstract final class WebLinks {
  /// Default web ports of common self-hosted apps, keyed by image name
  /// (the last path part without tag). Used for host networking, shared
  /// networks and to pick the web port among several published ports.
  static const Map<String, _App> _apps = {
    'jellyfin': _App(8096),
    'emby': _App(8096),
    'embyserver': _App(8096),
    'plex': _App(32400, path: '/web'),
    'pms-docker': _App(32400, path: '/web'),
    'sonarr': _App(8989),
    'radarr': _App(7878),
    'lidarr': _App(8686),
    'readarr': _App(8787),
    'prowlarr': _App(9696),
    'bazarr': _App(6767),
    'whisparr': _App(6969),
    'jackett': _App(9117),
    'jellyseerr': _App(5055),
    'overseerr': _App(5055),
    'seerr': _App(5055),
    'qbittorrent': _App(8080),
    'qbittorrent-nox': _App(8080),
    'transmission': _App(9091),
    'deluge': _App(8112),
    'sabnzbd': _App(8080),
    'nzbget': _App(6789),
    'homepage': _App(3000),
    'homarr': _App(7575),
    'dashy': _App(8080),
    'heimdall': _App(80),
    'organizr': _App(80),
    'uptime-kuma': _App(3001),
    'immich-server': _App(2283),
    'filebrowser': _App(80),
    'portainer': _App(9443, https: true),
    'portainer-ce': _App(9443, https: true),
    'nextcloud': _App(80),
    'home-assistant': _App(8123),
    'homeassistant': _App(8123),
    'pihole': _App(80, path: '/admin'),
    'adguardhome': _App(3000),
    'grafana': _App(3000),
    'prometheus': _App(9090),
    'tautulli': _App(8181),
    'jellystat': _App(3000),
    'audiobookshelf': _App(80),
    'navidrome': _App(4533),
    'photoprism': _App(2342),
    'paperless-ngx': _App(8000),
    'vaultwarden': _App(80),
    'syncthing': _App(8384),
    'code-server': _App(8443),
    'dozzle': _App(8080),
    'glances': _App(61208),
    'netdata': _App(19999),
    'nginx-proxy-manager': _App(81),
    // No web page of their own:
    'gluetun': _App(8000, ui: false),
    'postgres': _App(5432, ui: false),
    'pgvecto-rs': _App(5432, ui: false),
    'vectorchord': _App(5432, ui: false),
    'mariadb': _App(3306, ui: false),
    'mysql': _App(3306, ui: false),
    'mongo': _App(27017, ui: false),
    'redis': _App(6379, ui: false),
    'valkey': _App(6379, ui: false),
    'immich-machine-learning': _App(3003, ui: false),
    'watchtower': _App(8080, ui: false),
    'flaresolverr': _App(8191, ui: false),
  };

  /// Ports that never serve a web page.
  static const Set<int> _notWeb = {
    21, 22, 23, 25, 53, 110, 139, 143, 445, 465, 587, 993, 995, 1883, 1900, 3306, 3478, 5353, 5432, 5672,
    6379, 6380, 6881, 7359, 8883, 11211, 27017, 51413, 51820,
  };

  static const Set<int> _httpsPorts = {443, 8443, 9443};

  /// Image name without registry, path and tag: `lscr.io/linuxserver/sonarr:latest` -> `sonarr`.
  static String imageName(String image) {
    var s = image.split('@').first;
    final slash = s.lastIndexOf('/');
    if (slash >= 0) s = s.substring(slash + 1);
    final colon = s.indexOf(':');
    if (colon >= 0) s = s.substring(0, colon);
    return s.toLowerCase();
  }

  static _App? _appFor(String image) {
    final n = imageName(image);
    final exact = _apps[n];
    if (exact != null) return exact;
    for (final e in _apps.entries) {
      if (n.contains(e.key)) return e.value;
    }
    return null;
  }

  /// Whether the container is known to have no web page.
  static bool hasNoWebPage(DockerContainer c) => _appFor(c.image)?.ui == false;

  static final _published = RegExp(r'^(?:(\[[0-9a-fA-F:]*\]|[0-9a-fA-F:.]*):)?(\d+)->(\d+)/(tcp|udp|sctp)$');
  static final _exposed = RegExp(r'^(\d+)/(tcp|udp|sctp)$');

  /// Parses the `Ports` field of `docker ps`. Port ranges are skipped.
  static List<PortMapping> parsePorts(String ports) {
    final out = <PortMapping>[];
    final seen = <String>{};
    for (final raw in ports.split(',')) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      final m = _published.firstMatch(t);
      if (m != null) {
        var ip = m[1];
        if (ip != null && ip.startsWith('[') && ip.endsWith(']')) ip = ip.substring(1, ip.length - 1);
        final p = PortMapping(
          hostIp: (ip == null || ip.isEmpty) ? null : ip,
          hostPort: int.parse(m[2]!),
          containerPort: int.parse(m[3]!),
          proto: m[4]!,
        );
        // IPv4 and IPv6 bindings of the same port count once, but a
        // loopback-only binding stays distinct.
        final key = '${p.hostPort}/${p.containerPort}/${p.proto}/${p.loopbackOnly}';
        if (seen.add(key)) out.add(p);
        continue;
      }
      final e = _exposed.firstMatch(t);
      if (e != null) {
        out.add(PortMapping(containerPort: int.parse(e[1]!), proto: e[2]!));
      }
    }
    return out;
  }

  static String _hostForUrl(String host) => host.contains(':') && !host.startsWith('[') ? '[$host]' : host;

  static Uri? _http(String text) {
    final u = Uri.tryParse(text.trim());
    if (u == null || !(u.scheme == 'http' || u.scheme == 'https') || u.host.isEmpty) return null;
    return u;
  }

  static final _hostRule = RegExp(r'Host\(\s*`([^`]+)`');

  /// Web addresses for [c]. [host] is the address HomeOps uses to reach the
  /// server right now; [all] are the other containers on the same server
  /// (needed when [c] shares another container's network). The first entry
  /// that is not [WebLink.localOnly] is the one to open.
  static List<WebLink> derive(DockerContainer c, {required String? host, List<DockerContainer> all = const []}) {
    final out = <WebLink>[];
    final seen = <String>{};
    void add(Uri u, WebLinkSource source, {bool localOnly = false}) {
      if (seen.add(u.toString())) out.add(WebLink(url: u, source: source, localOnly: localOnly));
    }

    for (final key in ['homepage.href', 'homepage.url']) {
      final u = c.labels[key] == null ? null : _http(c.labels[key]!);
      if (u != null) add(u, WebLinkSource.label);
    }
    for (final e in c.labels.entries) {
      if (!e.key.startsWith('traefik.http.routers.')) continue;
      for (final m in _hostRule.allMatches(e.value)) {
        final u = _http('https://${m[1]}');
        if (u != null) add(u, WebLinkSource.label);
      }
    }
    for (final e in c.labels.entries) {
      if (!(e.key == 'caddy' || e.key.startsWith('caddy_'))) continue;
      for (final part in e.value.split(RegExp(r'[\s,]+'))) {
        if (part.isEmpty || part.startsWith(':') || part.contains('{')) continue;
        final u = _http(part.contains('://') ? part : 'https://$part');
        if (u != null) add(u, WebLinkSource.label);
      }
    }

    final app = _appFor(c.image);
    if (host == null || host.trim().isEmpty || app?.ui == false) return out;
    final h = _hostForUrl(host.trim());

    Uri url(int port, {required int containerPort}) {
      final https = (app != null && containerPort == app.port && app.https) || _httpsPorts.contains(port);
      final path = (app != null && containerPort == app.port) ? app.path : '';
      return Uri.parse('${https ? 'https' : 'http'}://$h:$port$path');
    }

    if (c.usesHostNetwork) {
      if (app != null) add(url(app.port, containerPort: app.port), WebLinkSource.hostNetwork);
      return out;
    }

    var ports = parsePorts(c.ports);
    var source = WebLinkSource.published;
    final provider = c.sharedNetworkWith;
    if (provider != null) {
      // e.g. qBittorrent behind Gluetun: its port is published on Gluetun.
      final p = all.where((o) => o.id.startsWith(provider) || provider.startsWith(o.id)).firstOrNull;
      if (p == null || app == null) return out;
      ports = parsePorts(p.ports).where((m) => m.containerPort == app.port).toList();
      source = WebLinkSource.sharedNetwork;
    }

    final candidates = ports
        .where((p) => p.published && p.proto == 'tcp' && !_notWeb.contains(p.containerPort) && !_notWeb.contains(p.hostPort))
        .toList();
    // The app's own web port first, then the rest in listed order (a stable
    // partition; List.sort is not stable).
    final ordered = app == null
        ? candidates
        : [...candidates.where((p) => p.containerPort == app.port), ...candidates.where((p) => p.containerPort != app.port)];
    for (final p in ordered) {
      add(url(p.hostPort!, containerPort: p.containerPort), source, localOnly: p.loopbackOnly);
    }
    return [...out.where((l) => !l.localOnly), ...out.where((l) => l.localOnly)];
  }

  /// The link to open for [c], or null.
  static WebLink? primary(List<WebLink> links) => links.where((l) => !l.localOnly).firstOrNull;
}
