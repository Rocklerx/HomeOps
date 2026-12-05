import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// The website's own address, for example https://c1.example.ts.net.
Uri? pageOrigin() => Uri.parse(web.window.location.origin);

/// Opens the website's sign-in page (the session ended or was never there).
void goToSignIn() => web.window.location.assign('/login');

/// Hands [bytes] to the browser as a download named [name] (the browser
/// saves it to its downloads folder or asks where).
void saveInBrowser(String name, Uint8List bytes) {
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS);
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name
    ..style.display = 'none';
  web.document.body?.append(a);
  a.click();
  a.remove();
  // The browser has read it once the download started.
  Timer(const Duration(seconds: 30), () => web.URL.revokeObjectURL(url));
}
