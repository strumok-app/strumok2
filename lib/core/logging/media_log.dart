import 'package:content_suppliers_api/content_suppliers_api.dart';

// Log descriptions of what is being opened. Supplier headers and full links are included on purpose: they are the
// usual reason a source fails.

String describeContent(String supplier, String id, [String title = '']) =>
    'supplier=$supplier id=$id${title.isEmpty ? '' : ' title="$title"'}';

/// [index] is the position in the list of [count] items, which differs from the item number in offline content.
String describeItem(ContentMediaItem item, {required int index, required int count}) {
  final section = item.section;
  return 'item=${item.number} itemTitle="${item.title}"${section == null ? '' : ' section="$section"'} '
      'itemPosition=${index + 1}/$count';
}

String describeSource(ContentMediaItemSource source, {Uri? link}) => [
  'source="${source.description}"',
  'kind=${source.kind.name}',
  if (source.language case final language?) 'language=${language.name}',
  if (source is VideoMediaItemSource) 'hlsProxy=${source.hlsProxy}',
  'headers=${source.headers}',
  if (link != null) 'url=$link',
].join(' ');

/// Only the first few names: a supplier can return well over a hundred subtitles.
String describeSourceNames(Iterable<ContentMediaItemSource> sources) {
  const shown = 5;
  final names = sources.take(shown).map((s) => '"${s.description}"').join(', ');
  final hidden = sources.length - shown;
  return '[$names${hidden > 0 ? ', … +$hidden more' : ''}]';
}
