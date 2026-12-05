import 'package:archive/archive.dart' show GZipDecoder, GZipEncoder;

/// HomeOps Web: the same gzip format in pure Dart (browsers have no zlib for
/// Dart code that must run without waiting).
List<int> gzipEncode(List<int> data) => GZipEncoder().encode(data) ?? const [];

List<int> gzipDecode(List<int> data) => GZipDecoder().decodeBytes(data);
