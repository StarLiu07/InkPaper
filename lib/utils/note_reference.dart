import 'package:flutter/material.dart' show StringCharacters;
import 'package:inkpaper/utils/memos_content_helper.dart';

class NoteReference {
  const NoteReference(this.noteId, {this.title = ''});

  factory NoteReference.parse(String raw) {
    final queryStart = _queryParameter.firstMatch(raw)?.start ?? -1;
    var id = (queryStart < 0 ? raw : raw.substring(0, queryStart)).trim();
    if (id.startsWith('memos/')) {
      id = id.substring(6);
    }
    final encodedTitle = _titleParameter.firstMatch(raw)?.group(1) ?? '';
    return NoteReference(id, title: normalizeTitle(_decode(encodedTitle)));
  }

  static const fallbackTitle = '↗ 引用笔记';
  static final _queryParameter = RegExp(r'\?[a-zA-Z][\w-]*=');
  static final _titleParameter = RegExp('[?&]text=([^&]*)');
  static final _reference = RegExp(r'\[\[([^\]\n]+)\]\]');
  static final _sentenceEnd = RegExp(r'[。！？!?\n]|\.(?=\s|$)');
  static final _whitespace = RegExp(r'\s+');

  final String noteId;
  final String title;

  String get displayTitle => title.isEmpty ? fallbackTitle : title;
  String get href => 'ref:${Uri.encodeComponent(noteId)}';

  String get payload {
    if (title.isEmpty) {
      return noteId;
    }
    final encoded = Uri.encodeComponent(title)
        .replaceAll('*', '%2A')
        .replaceAll('~', '%7E')
        .replaceAll('_', '%5F');
    return '$noteId?text=$encoded';
  }

  static String? targetFromHref(String href) {
    if (href.startsWith('ref:')) {
      return _decode(href.substring(4));
    }
    if (href.startsWith('[[') && href.endsWith(']]') && href.length > 4) {
      return NoteReference.parse(href.substring(2, href.length - 2)).noteId;
    }
    return null;
  }

  static String defaultTitle(String content) {
    final source = content.replaceAllMapped(
      _reference,
      (match) => NoteReference.parse(match[1]!).title,
    );
    final visible = MemosContentHelper.previewVisibleText(source).trim();
    final end = _sentenceEnd.firstMatch(visible)?.start ?? visible.length;
    final sentence = normalizeTitle(visible.substring(0, end));
    return sentence.characters.take(20).toString();
  }

  static Set<String> targetsWithoutTitles(String content) => {
        for (final match in _reference.allMatches(content))
          if (NoteReference.parse(match[1]!) case final reference
              when reference.title.isEmpty && reference.noteId.isNotEmpty)
            reference.noteId,
      };

  static bool containsTarget(String content, String noteId) => _reference
      .allMatches(content)
      .any((match) => NoteReference.parse(match[1]!).noteId == noteId);

  static String normalizeTitle(String title) =>
      title.replaceAll(_whitespace, ' ').trim();

  static String _decode(String value) {
    try {
      return Uri.decodeComponent(value);
    } on Object {
      return value;
    }
  }
}
