import 'dart:typed_data';

/// Windows, Android, iPhone: there is no web page.
Uri? pageOrigin() => null;

/// Opens the website's sign-in page (only in the browser).
void goToSignIn() {}

/// Hands [bytes] to the browser as a download named [name] (only there).
void saveInBrowser(String name, Uint8List bytes) {}
