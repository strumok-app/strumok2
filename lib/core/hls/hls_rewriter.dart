import 'dart:convert';

import 'hls_playlist.dart';

/// Rewrites a playlist so every playlist/segment request goes through the local HLS proxy at [proxy] (spec-12 §12.4).
/// Returned URIs are absolute: if mpv ever parses the playlist itself instead of FFmpeg, root-relative entries would
/// be taken as local file paths.
String rewriteHlsPlaylist(String text, Uri base, Uri proxy) {
  final lines = const LineSplitter().convert(text.startsWith('\uFEFF') ? text.substring(1) : text);
  final isMaster = lines.any((l) => l.trimLeft().startsWith('#EXT-X-STREAM-INF:'));

  var encrypted = false;
  var fmp4 = false;
  var nextByteRange = false;
  final out = StringBuffer();

  for (final raw in lines) {
    final line = raw.trim();
    var rewritten = line;
    if (line.startsWith('#')) {
      if (line.startsWith('#EXT-X-KEY:')) {
        encrypted = (parseHlsAttributes(_value(line))['METHOD'] ?? 'NONE') != 'NONE';
        // SPEC: keys stay on the origin; relative key URIs are made absolute so they don't resolve to the proxy.
        rewritten = _replaceUri(line, (uri) => base.resolve(uri).toString());
      } else if (line.startsWith('#EXT-X-BYTERANGE:')) {
        nextByteRange = true;
      } else if (line.startsWith('#EXT-X-MAP:')) {
        fmp4 = true;
        rewritten = _replaceUri(line, (uri) => hlsProxySegmentUrl(proxy, base.resolve(uri), fmp4: true).toString());
      } else if (line.startsWith('#EXT-X-MEDIA:') || line.startsWith('#EXT-X-I-FRAME-STREAM-INF:')) {
        rewritten = _replaceUri(line, (uri) => hlsProxyPlaylistUrl(proxy, base.resolve(uri)).toString());
      }
    } else if (line.isNotEmpty) {
      final uri = base.resolve(line);
      rewritten = isMaster
          ? hlsProxyPlaylistUrl(proxy, uri).toString()
          : hlsProxySegmentUrl(proxy, uri, fmp4: fmp4, passthrough: encrypted || nextByteRange).toString();
      nextByteRange = false;
    }
    out.writeln(rewritten);
  }
  return out.toString();
}

// SPEC: spec-12 §12.4 — FFmpeg judges segments by extension: the path one (`extension_picky`, on by default since the
// CVE-2023-6602 fix, rejects disallowed or mismatching ones) and whatever follows the last `.` of the whole URL
// (format probing). So endpoint paths carry real extensions, and the upstream URL is base64url-encoded so that its
// (often disguised, e.g. `.png`) extension appears nowhere in the proxy URL.
const hlsProxyMasterPath = '/master.m3u8';
const hlsProxyStreamPath = '/stream.m3u8';
const hlsProxyTsSegmentPath = '/segment.ts';
const hlsProxyFmp4SegmentPath = '/segment.mp4';

Uri hlsProxyPlaylistUrl(Uri proxy, Uri upstream, {bool master = false}) => proxy.replace(
  path: master ? hlsProxyMasterPath : hlsProxyStreamPath,
  queryParameters: {'url': _encodeUpstream(upstream)},
);

/// fMP4 segments are always passed through; [passthrough] only applies to TS.
Uri hlsProxySegmentUrl(Uri proxy, Uri upstream, {bool fmp4 = false, bool passthrough = false}) => proxy.replace(
  path: fmp4 ? hlsProxyFmp4SegmentPath : hlsProxyTsSegmentPath,
  queryParameters: {'url': _encodeUpstream(upstream), if (passthrough && !fmp4) 'passthrough': 'true'},
);

/// The upstream http(s) URL carried by a proxy request, or null when missing or invalid.
Uri? hlsProxyUpstream(Uri request) {
  final encoded = request.queryParameters['url'];
  if (encoded == null) return null;
  final Uri? uri;
  try {
    uri = Uri.tryParse(utf8.decode(base64Url.decode(base64Url.normalize(encoded))));
  } on FormatException {
    return null;
  }
  if (uri == null || !uri.hasAuthority || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
  return uri;
}

String _encodeUpstream(Uri upstream) => base64Url.encode(utf8.encode('$upstream')).replaceAll('=', '');

final _uriAttribute = RegExp(r'URI="([^"]*)"');

String _replaceUri(String line, String Function(String uri) replace) =>
    line.replaceFirstMapped(_uriAttribute, (m) => 'URI="${replace(m[1]!)}"');

String _value(String line) => line.substring(line.indexOf(':') + 1);
