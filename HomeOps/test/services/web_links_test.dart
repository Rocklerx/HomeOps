import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/models/docker.dart';
import 'package:homeops/services/docker/docker_parsers.dart';
import 'package:homeops/services/docker/web_links.dart';

DockerContainer ct(
  String name,
  String image, {
  String ports = '',
  String networks = 'media_default',
  String? networkMode,
  Map<String, String> labels = const {},
  String? id,
}) =>
    DockerContainer(
      id: id ?? '${name.hashCode.abs()}'.padRight(64, '0'),
      name: name,
      image: image,
      state: ContainerState.running,
      status: 'Up 2 hours',
      ports: ports,
      networks: networks,
      networkMode: networkMode,
      labels: labels,
    );

List<String> urls(DockerContainer c, {String host = '192.168.1.10', List<DockerContainer> all = const []}) =>
    WebLinks.derive(c, host: host, all: all).where((l) => !l.localOnly).map((l) => l.url.toString()).toList();

void main() {
  group('docker ps fields', () {
    test('ports: IPv4/IPv6 duplicates merged, exposed-only and ranges handled', () {
      final p = WebLinks.parsePorts(
        '0.0.0.0:8096->8096/tcp, :::8096->8096/tcp, 8920/tcp, 127.0.0.1:5432->5432/tcp, [::]:80->80/tcp, '
        '0.0.0.0:6881-6882->6881-6882/udp',
      );
      expect(p.where((m) => m.published).map((m) => '${m.hostIp}:${m.hostPort}->${m.containerPort}'),
          ['0.0.0.0:8096->8096', '127.0.0.1:5432->5432', ':::80->80']);
      expect(p.where((m) => !m.published).map((m) => m.containerPort), [8920]);
      expect(p.firstWhere((m) => m.containerPort == 5432).loopbackOnly, isTrue);
    });

    test('labels: values with commas survive, only useful labels are kept', () {
      final l = DockerParsers.parseLabels(
        'com.docker.compose.project=media,com.docker.compose.depends_on=gluetun:service_started:false,'
        'redis:service_healthy:true,homepage.href=http://x:8096,traefik.http.middlewares.a.basicauth.users=u:\$apr1\$hash',
      );
      expect(l['com.docker.compose.depends_on'], 'gluetun:service_started:false,redis:service_healthy:true');
      expect(l['homepage.href'], 'http://x:8096');
      expect(DockerParsers.keepLabel('homepage.href'), isTrue);
      expect(DockerParsers.keepLabel('traefik.http.routers.sonarr.rule'), isTrue);
      expect(DockerParsers.keepLabel('traefik.http.middlewares.a.basicauth.users'), isFalse);
      expect(DockerParsers.keepLabel('com.docker.compose.depends_on'), isTrue);
    });

    test('docker ps JSON: networks and kept labels are read', () {
      final list = DockerParsers.parsePs(
        '{"ID":"${'a' * 64}","Names":"jellyfin","Image":"jellyfin/jellyfin","State":"running","Status":"Up 1 hour",'
        '"Ports":"","Networks":"host","Labels":"com.docker.compose.project=media,secret.thing=x,homepage.name=Jellyfin"}',
      );
      final c = list.single;
      expect(c.networks, 'host');
      expect(c.usesHostNetwork, isTrue);
      expect(c.labels, {'homepage.name': 'Jellyfin'});
      expect(c.composeProject, 'media');
    });

    test('inspect line: the network mode field is optional', () {
      final id = 'b' * 64;
      final m = DockerParsers.parseInspectLines('$id|0||2026-11-27T10:00:00Z|running|container:${'c' * 64}\n'
          '${'d' * 64}|2||2026-11-27T10:00:00Z|exited');
      expect(m[id]!.networkMode, 'container:${'c' * 64}');
      expect(m['d' * 64]!.networkMode, isNull);
      expect(m['d' * 64]!.restarts, 2);
    });

    test('image names', () {
      expect(WebLinks.imageName('lscr.io/linuxserver/sonarr:latest'), 'sonarr');
      expect(WebLinks.imageName('ghcr.io/immich-app/immich-server:release'), 'immich-server');
      expect(WebLinks.imageName('postgres@sha256:abc'), 'postgres');
      expect(WebLinks.imageName('jellyfin/jellyfin'), 'jellyfin');
    });
  });

  group('web addresses', () {
    test('published port of a known app', () {
      expect(urls(ct('jellyfin', 'jellyfin/jellyfin:latest', ports: '0.0.0.0:8096->8096/tcp, :::8096->8096/tcp')),
          ['http://192.168.1.10:8096']);
    });

    test('the app\'s own port comes first; other web ports follow', () {
      expect(urls(ct('sonarr', 'lscr.io/linuxserver/sonarr', ports: '0.0.0.0:9000->9000/tcp, 0.0.0.0:8989->8989/tcp')),
          ['http://192.168.1.10:8989', 'http://192.168.1.10:9000']);
    });

    test('host networking uses the app\'s usual port', () {
      expect(urls(ct('jellyfin', 'jellyfin/jellyfin', networks: 'host', networkMode: 'host')), ['http://192.168.1.10:8096']);
      expect(urls(ct('mystery', 'someone/mystery', networks: 'host', networkMode: 'host')), isEmpty);
    });

    test('qBittorrent behind Gluetun: port published on Gluetun, link shown on qBittorrent only', () {
      final gluetun = ct('gluetun', 'qmcgaw/gluetun',
          id: 'f' * 64, ports: '0.0.0.0:8080->8080/tcp, 0.0.0.0:8888->8888/tcp, 0.0.0.0:6881->6881/tcp');
      final qbit = ct('qbittorrent', 'lscr.io/linuxserver/qbittorrent', networks: '', networkMode: 'container:${'f' * 64}');
      final links = WebLinks.derive(qbit, host: '192.168.1.10', all: [gluetun, qbit]);
      expect(links.single.url.toString(), 'http://192.168.1.10:8080');
      expect(links.single.source, WebLinkSource.sharedNetwork);
      expect(urls(gluetun, all: [gluetun, qbit]), isEmpty);
    });

    test('databases and other services without a web page get no link', () {
      expect(urls(ct('db', 'postgres:16', ports: '0.0.0.0:5432->5432/tcp')), isEmpty);
      expect(urls(ct('cache', 'redis:7', ports: '0.0.0.0:6379->6379/tcp')), isEmpty);
      expect(urls(ct('ml', 'ghcr.io/immich-app/immich-machine-learning:release', ports: '0.0.0.0:3003->3003/tcp')), isEmpty);
    });

    test('a port published only on the server\'s loopback is marked, not offered', () {
      final links = WebLinks.derive(ct('kuma', 'louislam/uptime-kuma', ports: '127.0.0.1:3001->3001/tcp'), host: '192.168.1.10');
      expect(links.single.localOnly, isTrue);
      expect(WebLinks.primary(links), isNull);
    });

    test('labels from Homepage, Traefik and Caddy come first', () {
      expect(
        urls(ct('jf', 'jellyfin/jellyfin', ports: '0.0.0.0:8096->8096/tcp', labels: {'homepage.href': 'https://jellyfin.example.com'})),
        ['https://jellyfin.example.com', 'http://192.168.1.10:8096'],
      );
      expect(urls(ct('s', 'lscr.io/linuxserver/sonarr', labels: {'traefik.http.routers.sonarr.rule': 'Host(`sonarr.home.lan`)'})),
          ['https://sonarr.home.lan']);
      expect(urls(ct('r', 'lscr.io/linuxserver/radarr', labels: {'caddy': 'radarr.home.lan'})), ['https://radarr.home.lan']);
      expect(urls(ct('bad', 'x/y', labels: {'homepage.href': 'javascript:alert(1)'})), isEmpty);
    });

    test('https ports, paths and unknown images', () {
      expect(urls(ct('p', 'portainer/portainer-ce', ports: '0.0.0.0:9443->9443/tcp')), ['https://192.168.1.10:9443']);
      expect(urls(ct('plex', 'plexinc/pms-docker', ports: '0.0.0.0:32400->32400/tcp')), ['http://192.168.1.10:32400/web']);
      expect(urls(ct('app', 'me/app', ports: '0.0.0.0:8085->80/tcp, 0.0.0.0:2222->22/tcp')), ['http://192.168.1.10:8085']);
    });

    test('IPv6 server address is bracketed; no address means no port links', () {
      expect(urls(ct('jf', 'jellyfin/jellyfin', ports: '0.0.0.0:8096->8096/tcp'), host: 'fd7a:115c:a1e0::1'),
          ['http://[fd7a:115c:a1e0::1]:8096']);
      expect(WebLinks.derive(ct('jf', 'jellyfin/jellyfin', ports: '0.0.0.0:8096->8096/tcp'), host: null), isEmpty);
    });
  });
}
