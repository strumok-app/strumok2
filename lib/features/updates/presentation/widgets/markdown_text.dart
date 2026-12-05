import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

/// Renders GitHub-flavored Markdown (release notes) as themed, non-interactive text.
///
/// Links are styled but neither tappable nor focusable, so D-pad focus stays on the dialog actions (TV).
class MarkdownText extends StatelessWidget {
  final String data;

  const MarkdownText(this.data, {super.key});

  @override
  Widget build(BuildContext context) {
    final nodes = md.Document(extensionSet: md.ExtensionSet.gitHubWeb, encodeHtml: false).parse(data);
    return _MarkdownBuilder(Theme.of(context)).blocks(nodes);
  }
}

class _MarkdownBuilder {
  static const _blockTags = {
    'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ul', 'ol', 'li', //
    'pre', 'blockquote', 'hr', 'table', 'div', 'section',
  };
  static final _htmlTag = RegExp(r'<!--[\s\S]*?-->|</?[A-Za-z][^>]*>');
  static final _htmlBreak = RegExp(r'^<br\s*/?>$', caseSensitive: false);
  static final _githubRef = RegExp(r'^https?://github\.com/[^/]+/[^/]+/(?:pull|issues)/(\d+)/?$');
  static final _githubCompare = RegExp(r'^https?://github\.com/[^/]+/[^/]+/compare/([^/?#]+)$');

  final ThemeData theme;

  _MarkdownBuilder(this.theme);

  ColorScheme get _scheme => theme.colorScheme;

  TextStyle get _monospace => const TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Consolas', 'Courier New']);

  Widget blocks(List<md.Node> nodes, {int depth = 0, double spacing = 8}) {
    final children = <Widget>[];
    final inline = <md.Node>[];
    void flushInline() {
      final paragraph = _paragraph(inline);
      inline.clear();
      if (paragraph != null) children.add(paragraph);
    }

    for (final node in nodes) {
      if (node is md.Element && _blockTags.contains(node.tag)) {
        flushInline();
        final block = _block(node, depth);
        if (block != null) children.add(block);
      } else {
        inline.add(node);
      }
    }
    flushInline();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: spacing,
      children: children,
    );
  }

  Widget? _block(md.Element element, int depth) {
    final children = element.children ?? const <md.Node>[];
    return switch (element.tag) {
      'h1' => _paragraph(children, style: theme.textTheme.titleLarge),
      'h2' => _paragraph(children, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
      'h3' ||
      'h4' ||
      'h5' ||
      'h6' => _paragraph(children, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
      'p' => _paragraph(
        children,
        style: element.attributes['class'] == 'markdown-alert-title'
            ? const TextStyle(fontWeight: FontWeight.bold)
            : null,
      ),
      'ul' || 'ol' => _list(element, depth),
      'pre' => _codeBlock(element),
      'blockquote' || 'div' => _quote(children, depth),
      'hr' => Divider(height: 1, color: _scheme.outlineVariant),
      'table' => _table(element),
      _ => blocks(children, depth: depth),
    };
  }

  Widget? _paragraph(List<md.Node> nodes, {TextStyle? style}) {
    final span = TextSpan(children: _inlines(nodes));
    if (span.toPlainText().trim().isEmpty) return null;
    return Text.rich(span, style: style);
  }

  Widget _list(md.Element list, int depth) {
    final ordered = list.tag == 'ol';
    var number = int.tryParse(list.attributes['start'] ?? '') ?? 1;
    final items = [for (final item in list.children ?? const <md.Node>[]) ?(item is md.Element ? item : null)];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        for (final item in items)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 24,
                child: Text(ordered ? '${number++}.' : (depth == 0 ? '•' : '◦'), textAlign: TextAlign.end),
              ),
              const SizedBox(width: 8),
              Expanded(child: blocks(item.children ?? const [], depth: depth + 1, spacing: 4)),
            ],
          ),
      ],
    );
  }

  Widget _codeBlock(md.Element pre) => DecoratedBox(
    decoration: BoxDecoration(color: _scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Text(pre.textContent.trimRight(), style: _monospace),
    ),
  );

  Widget _quote(List<md.Node> children, int depth) => DecoratedBox(
    decoration: BoxDecoration(
      border: Border(left: BorderSide(color: _scheme.outlineVariant, width: 3)),
    ),
    child: Padding(
      padding: const EdgeInsets.only(left: 12),
      child: blocks(children, depth: depth),
    ),
  );

  Widget? _table(md.Element table) {
    final rows = <List<md.Element>>[];
    void collectRows(md.Element element) {
      for (final child in element.children ?? const <md.Node>[]) {
        if (child is! md.Element) continue;
        if (child.tag == 'tr') {
          rows.add([for (final cell in child.children ?? const <md.Node>[]) ?(cell is md.Element ? cell : null)]);
        } else {
          collectRows(child);
        }
      }
    }

    collectRows(table);
    final columns = rows.fold(0, (count, row) => math.max(count, row.length));
    if (columns == 0) return null;
    return Table(
      border: TableBorder.all(color: _scheme.outlineVariant),
      children: [
        for (final row in rows)
          TableRow(
            children: [
              for (var i = 0; i < columns; i++)
                Padding(
                  padding: const EdgeInsets.all(6),
                  child: i < row.length
                      ? Text.rich(
                          TextSpan(children: _inlines(row[i].children ?? const [])),
                          style: row[i].tag == 'th' ? const TextStyle(fontWeight: FontWeight.bold) : null,
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
      ],
    );
  }

  List<InlineSpan> _inlines(List<md.Node> nodes) => [for (final node in nodes) ?_inline(node)];

  InlineSpan? _inline(md.Node node) {
    if (node is md.Text) return _text(node.text);
    if (node is! md.Element) return null;
    final children = node.children ?? const <md.Node>[];
    return switch (node.tag) {
      'strong' => TextSpan(
        style: const TextStyle(fontWeight: FontWeight.bold),
        children: _inlines(children),
      ),
      'em' => TextSpan(
        style: const TextStyle(fontStyle: FontStyle.italic),
        children: _inlines(children),
      ),
      'del' => TextSpan(
        style: const TextStyle(decoration: TextDecoration.lineThrough),
        children: _inlines(children),
      ),
      'code' => TextSpan(
        text: node.textContent,
        style: _monospace.copyWith(backgroundColor: _scheme.surfaceContainerHighest),
      ),
      'a' => TextSpan(
        style: TextStyle(color: _scheme.primary),
        children: _link(node),
      ),
      'br' => const TextSpan(text: '\n'),
      'img' => _text(node.attributes['alt'] ?? ''),
      'input' => TextSpan(text: node.attributes.containsKey('checked') ? '☑ ' : '☐ '),
      _ => TextSpan(children: _inlines(children)),
    };
  }

  /// Soft line breaks render as spaces; raw HTML (comments, `<details>`, ...) is hidden like on GitHub.
  InlineSpan? _text(String raw) {
    final text = raw
        .replaceAll('\n', ' ')
        .replaceAllMapped(_htmlTag, (match) => _htmlBreak.hasMatch(match[0]!) ? '\n' : '');
    return text.isEmpty ? null : TextSpan(text: text);
  }

  /// Bare GitHub URLs (auto-generated notes) are shortened to `#12` / `v1.0.0...v1.1.0`.
  List<InlineSpan> _link(md.Element link) {
    final href = link.attributes['href'];
    if (href != null && link.textContent == href) {
      final number = _githubRef.firstMatch(href)?[1];
      final label = number != null ? '#$number' : _githubCompare.firstMatch(href)?[1];
      return [TextSpan(text: label ?? href)];
    }
    return _inlines(link.children ?? const []);
  }
}
