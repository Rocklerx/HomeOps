/// The browser page HomeOps Web runs in (1.7.0). Outside the browser these
/// do nothing (see web_page_io.dart).
library;

export 'web_page_io.dart' if (dart.library.js_interop) 'web_page_web.dart';
