// 标签处理工具类
// 提供统一的标签识别和提取逻辑

/// 获取改进的标签正则表达式
///
/// 规则（参考Obsidian/Notion/Logseq）：
/// - 排除URL中的#（不在://之后）
/// - 前缀要求：#前面不能是字母、数字、下划线、冒号、斜杠
/// - 排除连续##（Markdown标题）
/// - 标签内容不包含#
RegExp getTagRegex() => RegExp(
      r'(?<![\w:/])(?!##)#([^\s\[\],，、;；:：！!？?\n#]+)',
      unicode: true,
    );

final _urlRegex = RegExp(r'[a-zA-Z]+://[^\s\)]+');

/// 纯 Markdown 图片行（可以连续多张，行尾允许空白）。
final _pureImageLineRegex = RegExp(
  r'^\s*(?:!\[[^\]]*\]\([^)]+\)\s*)+$',
);

/// 代码围栏行的起始标记。
const String _fenceMarker = '```';

/// 按原文顺序返回标签区间，正文很长时也只扫描一遍 URL。
Iterable<RegExpMatch> tagMatchesOutsideUrls(String text) sync* {
  if (!text.contains('#')) {
    return;
  }
  final urls = _urlRegex.allMatches(text).iterator;
  var hasUrl = urls.moveNext();
  for (final tag in getTagRegex().allMatches(text)) {
    while (hasUrl && urls.current.end <= tag.start) {
      hasUrl = urls.moveNext();
    }
    if (!hasUrl ||
        tag.start < urls.current.start ||
        tag.end > urls.current.end) {
      yield tag;
    }
  }
}

/// 提取内容中的所有标签（排除URL中的#）
List<String> extractTagsFromContent(String content) => [
      for (final tag in tagMatchesOutsideUrls(content)) tag.group(1)!,
    ];

/// [extractTrailingTags] 的结果：展示用正文 + 从末尾纯标签行里抽出的标签。
///
/// 只用于展示层，不改写数据库里的原文。
typedef TrailingTagSplit = ({String bodyContent, List<String> trailingTags});

/// 把笔记末尾连续的「纯标签行」拆出来，交给卡片/详情页的标签胶囊渲染。
///
/// - 纯标签行：去掉该行所有 `tagMatchesOutsideUrls` 匹配后只剩空白，且至少有 1 个标签。
///   像 `今天在 #读书 记笔记` 这种混合行不算，留在正文里原位渲染。
/// - 末尾只有空行 / 纯 Markdown 图片行时会跳过它们继续往上找纯标签行；这些
///   空行与图片行原样留在正文里，媒体解析与图片间距都不受影响。
/// - 未闭合的代码围栏里 `#` 更可能是注释，整篇不做拆分。
/// - 返回的标签按原文从上到下、从左到右，按首次出现去重。
TrailingTagSplit extractTrailingTags(String content) {
  final unchanged = (bodyContent: content, trailingTags: const <String>[]);
  if (!content.contains('#')) {
    return unchanged;
  }
  if (_countFenceLines(content).isOdd) {
    return unchanged;
  }

  final lines = content.split('\n');

  // 末尾的空行与纯图片行原样保留：媒体解析按原始内容走，删掉正文里的图片行
  // 会让图片下方的间距塌掉。
  var tail = lines.length - 1;
  while (tail >= 0 && _isBlankOrImageLine(lines[tail])) {
    tail--;
  }
  if (tail < 0) {
    return unchanged;
  }

  var start = tail + 1;
  while (start > 0 && _isPureTagLine(lines[start - 1])) {
    start--;
  }
  if (start > tail) {
    return unchanged;
  }

  final trailingTags = <String>[];
  for (var i = start; i <= tail; i++) {
    for (final tag in extractTagsFromContent(lines[i])) {
      if (!trailingTags.contains(tag)) {
        trailingTags.add(tag);
      }
    }
  }
  if (trailingTags.isEmpty) {
    return unchanged;
  }

  // 被抽走的标签行上方多余的空行一并收掉，避免正文底下拖一截空白。
  var bodyEnd = start;
  while (bodyEnd > 0 && lines[bodyEnd - 1].trim().isEmpty) {
    bodyEnd--;
  }
  final bodyContent = <String>[
    ...lines.sublist(0, bodyEnd),
    ...lines.sublist(tail + 1),
  ].join('\n');
  return (bodyContent: bodyContent, trailingTags: trailingTags);
}

/// 该行去掉全部标签后是否只剩空白（且确实含有标签）。
bool _isPureTagLine(String line) {
  final matches = tagMatchesOutsideUrls(line).toList();
  if (matches.isEmpty) {
    return false;
  }
  final rest = StringBuffer();
  var cursor = 0;
  for (final match in matches) {
    rest.write(line.substring(cursor, match.start));
    cursor = match.end;
  }
  rest.write(line.substring(cursor));
  return rest.toString().trim().isEmpty;
}

bool _isBlankOrImageLine(String line) =>
    line.trim().isEmpty || _pureImageLineRegex.hasMatch(line);

/// 统计代码围栏行数：奇数表示最后一个围栏还没闭合。
int _countFenceLines(String content) {
  var count = 0;
  for (final line in content.split('\n')) {
    if (line.trimLeft().startsWith(_fenceMarker)) {
      count++;
    }
  }
  return count;
}

/// 检查标签是否在URL中
bool isTagInUrl(String line, int tagStart, int tagEnd) {
  final urlMatches = _urlRegex.allMatches(line);

  for (final match in urlMatches) {
    if (tagStart >= match.start && tagEnd <= match.end) {
      return true;
    }
  }

  return false;
}
