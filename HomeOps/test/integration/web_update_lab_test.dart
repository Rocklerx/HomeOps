// HomeOps Web update (1.8.0) in HomeOpsTestLab: WebLinkService.updateScript,
// the script the app runs on the owner's server, runs here in a throwaway
// home folder with stand-ins for docker (starts and stops the core as a plain
// process instead of the container) and curl (python3; the lab has no curl).
// Two updates: with the real website core (its sign-in gate must refuse
// anonymous visitors, first with an empty site, then with the new site), and
// with a "core" that lets everyone in (the website must be stopped before the
// new site goes in). Only 127.0.0.1 inside the lab is used.
@Tags(['lab'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeops/services/web/web_link_service.dart';

final String labHost = Platform.environment['HOMEOPS_LAB_HOST'] ?? '127.0.0.1';
final int labPort = int.tryParse(Platform.environment['HOMEOPS_LAB_PORT'] ?? '') ?? 2222;

bool _probeLab() {
  try {
    RawSynchronousSocket.connectSync(labHost, labPort).closeSync();
    return true;
  } catch (_) {
    return false;
  }
}

final bool _canControl = Platform.isWindows && labHost == '127.0.0.1';
final Object labSkip = !_probeLab() ? 'HomeOpsTestLab is not reachable at $labHost:$labPort' : (_canControl ? false : 'needs wsl.exe to run in the lab');

/// The compiled core (scripts/build_web_core.ps1), Linux x86_64.
final File _core = File('build/web_core/homeops-web-core');

/// C:\a\b -> /mnt/c/a/b (the lab sees Windows' drives there).
String _wsl(String windowsPath) {
  final p = File(windowsPath).absolute.path;
  return '/mnt/${p[0].toLowerCase()}${p.substring(2).replaceAll('\\', '/')}';
}

/// (No CR anywhere: a Windows checkout may give this file CRLF line ends.)
Future<String> _lab(String script) async {
  final r = await Process.run('wsl', ['-d', 'HomeOpsTestLab', '-u', 'root', '--exec', 'sh', '-c', script.replaceAll('\r', '')]);
  return '${r.stdout}${r.stderr}'.replaceAll('\r', '');
}

void _write(String path, String text) => File(path).writeAsStringSync(text.replaceAll('\r', ''));

const _docker = r'''#!/bin/sh
# docker stand-in: "restart" and "stop" of homeops-web run the core as a
# plain process; each call is noted with the number of files in site/.
W="$HOME/.homeops-web"
stopcore() {
  if [ -f "$W/core.pid" ]; then kill "$(cat "$W/core.pid")" 2>/dev/null || true; rm -f "$W/core.pid"; fi
  for i in 1 2 3 4 5 6 7 8 9 10; do ss -ltnH '( sport = :47900 )' | grep -q . || break; sleep 0.3; done
}
case "$1 $2" in
  "restart homeops-web")
    stopcore
    echo "restart site-files=$(ls -A "$W/site" | wc -l)" >> "$W/docker.calls"
    nohup "$W/bin/homeops-web-core" --config "$W/config.json" --site "$W/site" --host 127.0.0.1 --port 47900 > "$W/core.log" 2>&1 &
    echo $! > "$W/core.pid" ;;
  "stop homeops-web")
    stopcore
    echo stop >> "$W/docker.calls" ;;
  *) echo "docker stand-in: $*" >&2; exit 1 ;;
esac
''';

const _curl = r'''#!/usr/bin/env python3
# curl stand-in: only "curl -s -m N -o /dev/null -D - URL" (the headers).
import sys, http.client, urllib.parse
url = sys.argv[-1]
timeout = float(sys.argv[sys.argv.index('-m') + 1]) if '-m' in sys.argv else 10
u = urllib.parse.urlsplit(url)
try:
    c = http.client.HTTPConnection(u.hostname, u.port or 80, timeout=timeout)
    c.request('GET', (u.path or '/') + ('?' + u.query if u.query else ''))
    r = c.getresponse()
    out = 'HTTP/1.1 %d %s\r\n' % (r.status, r.reason)
    for k, v in r.getheaders():
        out += '%s: %s\r\n' % (k, v)
    sys.stdout.write(out + '\r\n')
except Exception:
    sys.exit(7)
''';

/// A "core" that lets everyone in (the failure the update must catch).
const _openCore = r'''#!/usr/bin/env python3
import sys, http.server
port = int(sys.argv[sys.argv.index('--port') + 1])
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type', 'text/plain')
        self.end_headers()
        self.wfile.write(b'open')
    def log_message(self, *a):
        pass
http.server.HTTPServer(('127.0.0.1', port), H).serve_forever()
''';

/// Sets up a home with the old core (the real one) running on an old site,
/// puts [newCore] and a new site in incoming/, runs the update script and
/// reports what is left. Removes everything again.
String _run(String dir, String newCore) => '''
set -u
D='$dir'
T=\$(mktemp -d /tmp/homeops-webupd.XXXXXX)
W="\$T/.homeops-web"
cleanup() {
  if [ -f "\$W/core.pid" ]; then kill "\$(cat "\$W/core.pid")" 2>/dev/null || true; fi
  rm -rf "\$T"
}
mkdir -p "\$T/shim" "\$W/bin" "\$W/site" "\$W/incoming" "\$T/new"
chmod 700 "\$W"
install -m 755 "\$D/docker" "\$T/shim/docker"
install -m 755 "\$D/curl" "\$T/shim/curl"
install -m 700 "\$D/core" "\$W/bin/homeops-web-core"
echo old > "\$W/site/index.html"
echo 'old()' > "\$W/site/main.dart.js"
export HOME="\$T" PATH="\$T/shim:\$PATH"
docker restart homeops-web
sleep 2
echo new > "\$T/new/index.html"
echo 'console.log(1)' > "\$T/new/main.dart.js"
tar -czf "\$W/incoming/homeops-web-site.tar.gz" -C "\$T/new" .
install -m 700 "$newCore" "\$W/incoming/homeops-web-core"
(cd "\$W/incoming" && sha256sum homeops-web-core homeops-web-site.tar.gz > SHA256SUMS.txt)
: > "\$W/docker.calls"
echo ---UPDATE---
sh -s < "\$D/update.sh" || echo "UPDATE_EXIT=\$?"
echo ---END---
echo "CALLS: \$(tr '\\n' '|' < "\$W/docker.calls")"
echo "INDEX: \$(cat "\$W/site/index.html" 2>/dev/null || echo none)"
echo "SITE_FILES: \$(ls -A "\$W/site" | wc -l)"
echo "LEFT: \$(cd "\$W" && ls -A | tr '\\n' ' ')"
echo "NEW_WAITING: \$(test -f "\$W/site.new/index.html" && echo yes || echo no)"
echo "LISTENING: \$(ss -ltnH '( sport = :47900 )' | wc -l)"
cleanup
echo "AFTER_CLEANUP_LISTENING: \$(ss -ltnH '( sport = :47900 )' | wc -l)"
echo LAB_DONE
''';

String _between(String out, String from, String to) {
  final a = out.indexOf(from), b = out.indexOf(to);
  return a < 0 || b < a ? '' : out.substring(a + from.length, b);
}

String? _field(String out, String name) => RegExp('^$name: (.*)\$', multiLine: true).firstMatch(out)?.group(1)?.trim();

void main() {
  group('HomeOps Web update script in HomeOpsTestLab', skip: labSkip, () {
    late Directory dir;
    setUpAll(() async {
      expect(await _lab("ss -ltnH '( sport = :47900 )' | wc -l"), startsWith('0'), reason: 'port 47900 is free in the lab');
      dir = Directory.systemTemp.createTempSync('homeops-webupd');
      _write('${dir.path}/update.sh', WebLinkService.updateScript);
      _write('${dir.path}/docker', _docker);
      _write('${dir.path}/curl', _curl);
      _write('${dir.path}/open_core.py', _openCore);
      if (_core.existsSync()) _core.copySync('${dir.path}/core');
    });
    tearDownAll(() {
      dir.deleteSync(recursive: true);
    });

    test('with the real core: the gate refuses anonymous visitors with an empty site, then the new site goes in', () async {
      final out = await _lab(_run(_wsl(dir.path), '\$D/core'));
      expect(out, contains('LAB_DONE'), reason: out);
      final update = _between(out, '---UPDATE---', '---END---');
      expect(WebLinkService.siteCheck(update), isNull, reason: update);
      expect(update, contains('UPDATE_DONE'));
      expect(update, isNot(contains('GATE_OPEN')));
      expect(_field(out, 'CALLS'), 'restart site-files=0|', reason: 'one restart, with the site still empty; never stopped');
      expect(_field(out, 'INDEX'), 'new');
      expect(_field(out, 'LEFT'), isNot(contains('site.old')));
      expect(_field(out, 'LEFT'), isNot(contains('site.new')));
      expect(_field(out, 'LISTENING'), '1', reason: 'the website runs');
      expect(_field(out, 'AFTER_CLEANUP_LISTENING'), '0');
    }, skip: _core.existsSync() ? false : 'needs build/web_core/homeops-web-core (scripts/build_web_core.ps1)', timeout: const Timeout(Duration(minutes: 3)));

    test('with a core that lets everyone in: stopped before the new site goes in', () async {
      final out = await _lab(_run(_wsl(dir.path), '\$D/open_core.py'));
      expect(out, contains('LAB_DONE'), reason: out);
      final update = _between(out, '---UPDATE---', '---END---');
      expect(update, contains('GATE_OPEN empty'), reason: update);
      expect(update, isNot(contains('UPDATE_DONE')));
      expect(WebLinkService.siteCheck(update), allOf(startsWith('STOP'), contains('stopped on the server before its pages went in')));
      expect(_field(out, 'CALLS'), 'restart site-files=0|stop|');
      expect(_field(out, 'SITE_FILES'), '0', reason: 'the new site was not put in');
      expect(_field(out, 'NEW_WAITING'), 'yes');
      expect(_field(out, 'LISTENING'), '0', reason: 'nothing answers any more');
    }, skip: _core.existsSync() ? false : 'needs build/web_core/homeops-web-core (the old core of the test)', timeout: const Timeout(Duration(minutes: 3)));
  });
}
