import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/services/cognitive_map_engine.dart';

CognitiveMapNote _note(
  String id,
  String content, {
  List<String> tags = const <String>[],
  String createdAt = '2026-03-01T10:00:00Z',
}) =>
    CognitiveMapNote(
      id: id,
      content: content,
      createdAtIso: createdAt,
      tags: tags,
    );

/// 把结果拍成可比较的字符串：主题与点的顺序都已在引擎里排好。
String _signature(CognitiveMapData data) {
  final buffer = StringBuffer();
  for (final theme in data.themes) {
    buffer
      ..write('T|')
      ..write(theme.id)
      ..write('|')
      ..write(theme.title)
      ..write('|')
      ..write(theme.keywords.join(','))
      ..write('|')
      ..write(theme.representativeNoteIds.join(','))
      ..write('|')
      ..write(theme.x.toStringAsFixed(6))
      ..write(',')
      ..writeln(theme.y.toStringAsFixed(6));
  }
  for (final point in data.points) {
    buffer
      ..write('P|')
      ..write(point.noteId)
      ..write('|')
      ..write(point.themeId ?? '-')
      ..write('|')
      ..write(point.x.toStringAsFixed(6))
      ..write(',')
      ..writeln(point.y.toStringAsFixed(6));
  }
  return buffer.toString();
}

String? _themeOf(CognitiveMapData data, String noteId) =>
    data.pointFor(noteId)?.themeId;

/// 写作主题的三篇：标签各不相同，正文讲同一件事。
final List<CognitiveMapNote> _writingNotes = <CognitiveMapNote>[
  _note(
    'w1',
    '写作的时候最怕被打断。今天写了三千字，卡在第二段，后来发现是把顺序写反了，'
        '改完顺畅很多。写作中途反复删改会让节奏断掉，我通常一口气写完再回头读。',
    tags: const <String>['阅读'],
  ),
  _note(
    'w2',
    '关于写作的一点体会：先写完再修改。写作是把想法排队的动作，排队排顺了，'
        '句子自然就跟上来了。写完之后再改，比一边写一边改快得多。',
    tags: const <String>['随笔'],
  ),
  _note(
    'w3',
    '读书笔记：这本书讲写作方法，作者说写作最难的是坐下来写完第一句。'
        '读完记了三页摘抄，都是关于写作节奏和删改时机的。',
    tags: const <String>['读书'],
  ),
];

/// 做饭与跑步：两篇都挂「日常」标签，但内容毫无关系。
final List<CognitiveMapNote> _cookingNotes = <CognitiveMapNote>[
  _note(
    'c1',
    '今天做了番茄牛腩，炖了两个小时。番茄先炒出沙，牛腩焯水去沫，最后大火收汁。'
        '做饭的火候比调料重要，收汁收得太早汤就不浓了。',
    tags: const <String>['日常'],
  ),
  _note(
    'c2',
    '周末研究做饭：红烧肉要先煸出油，糖色炒到枣红再下肉。做饭这件事急不得，'
        '火候差一点，颜色和味道就都差一截。',
    tags: const <String>['日常'],
  ),
  _note(
    'c3',
    '做饭记录：清蒸鱼八分钟刚好，蒸久了肉就柴。蒸之前抹盐和姜片，'
        '出锅淋一勺热油，这是做饭里最容易见效的一步。',
    tags: const <String>['日常'],
  ),
];

final List<CognitiveMapNote> _runningNotes = <CognitiveMapNote>[
  _note(
    'r1',
    '晨跑五公里，配速六分半。跑到第三公里开始喘，后面反而顺了。'
        '跑步最难受的永远是起步那两公里。',
    tags: const <String>['日常'],
  ),
  _note(
    'r2',
    '跑步一年了，膝盖开始有点响。换了双缓震好的鞋，跑步距离降到三公里，'
        '跑完做拉伸。跑步这件事，膝盖比配速重要。',
    tags: const <String>['日常'],
  ),
  _note(
    'r3',
    '夜跑记录：今天跑了八公里，最后一公里冲刺。跑步之后睡得特别沉，'
        '早上起来腿有点酸，但跑步带来的清醒能撑一整天。',
    tags: const <String>['日常'],
  ),
];

/// 同义改写：换掉句式与顺序，保留「写作 / 写完再改 / 第一句」这组意思。
final CognitiveMapNote _paraphrase = _note(
  'w4',
  '坐下来写完第一句，后面就顺了。写作这件事，先写完再改，别在开头纠结。',
  tags: const <String>['灵感'],
);

/// 长文：主题词反复出现，但句式全不一样。
CognitiveMapNote _longNote() {
  final sentences = <String>[
    '写作的第一步是把想法写下来，不要管好不好。',
    '写作的时候我会先列三个小标题，再往里面填内容。',
    '删改放在写作结束之后，写的时候不回头。',
    '写作节奏比写作速度重要，一天写五百字也能写完一篇。',
    '写到一半卡住，通常是上一段的逻辑没交代清楚。',
    '写作练习里最有用的是抄写，抄一遍就知道句子怎么搭。',
    '写作的素材来自阅读，读到好的句子就记下来。',
    '写作最难的部分是开头，开头顺了后面都是体力活。',
    '修改的时候先看结构，再看句子，最后才看用词。',
    '写作不是灵感驱动，是坐下来这件事驱动。',
  ];
  final buffer = StringBuffer();
  for (var round = 0; round < 6; round++) {
    for (var i = 0; i < sentences.length; i++) {
      buffer
        ..write(sentences[(i + round) % sentences.length])
        ..write('第')
        ..write(round + 1)
        ..write('轮笔记里我把它记在第')
        ..write(i + 1)
        ..write('条。');
    }
  }
  return _note('w_long', buffer.toString(), tags: const <String>['写作']);
}

void main() {
  group('认知地图引擎', () {
    test('MAP-01 跨标签的同一主题会被聚到一起', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
      ]);

      final writingTheme = _themeOf(data, 'w1');
      expect(writingTheme, isNotNull, reason: '写作三篇应该归入某个主题');
      expect(_themeOf(data, 'w2'), writingTheme);
      expect(_themeOf(data, 'w3'), writingTheme);

      // 标签不同，但主题相同：标签只做筛选，不参与聚类。
      final theme = data.themes.firstWhere((item) => item.id == writingTheme);
      expect(theme.keywords, isNotEmpty);
      expect(theme.representativeNoteIds, isNotEmpty);
    });

    test('MAP-01 同标签不同主题不会被强行并组', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._cookingNotes,
        ..._runningNotes,
      ]);

      final cookingTheme = _themeOf(data, 'c1');
      final runningTheme = _themeOf(data, 'r1');

      expect(cookingTheme, isNotNull);
      expect(runningTheme, isNotNull);
      expect(cookingTheme, isNot(runningTheme), reason: '做饭与跑步只是标签相同');
      expect(_themeOf(data, 'c2'), cookingTheme);
      expect(_themeOf(data, 'c3'), cookingTheme);
      expect(_themeOf(data, 'r2'), runningTheme);
      expect(_themeOf(data, 'r3'), runningTheme);
    });

    test('MAP-01 同义改写仍然落进原主题', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
        _paraphrase,
      ]);

      final writingTheme = _themeOf(data, 'w1');
      expect(writingTheme, isNotNull);
      expect(_themeOf(data, 'w4'), writingTheme);
    });

    test('MAP-01 长文不会吞并别的主题', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
        _longNote(),
      ]);

      final writingTheme = _themeOf(data, 'w1');
      expect(_themeOf(data, 'w_long'), writingTheme);

      final theme = data.themes.firstWhere((item) => item.id == writingTheme);
      expect(theme.representativeNoteIds.length, lessThanOrEqualTo(3));
      // 长文属于写作主题，但做饭与跑步必须留在各自主题里。
      expect(_themeOf(data, 'c1'), isNot(writingTheme));
      expect(_themeOf(data, 'r1'), isNot(writingTheme));
    });

    test('MAP-01 只有附件的笔记不占地图上的点', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._writingNotes,
        _note('a1', '![](file:///tmp/photo.png)'),
        _note('a2', '![](file:///tmp/clip.mp4)\nhttps://example.com/post'),
        _note('a3', '   \n\n  '),
      ]);

      expect(data.pointFor('a1'), isNull);
      expect(data.pointFor('a2'), isNull);
      expect(data.pointFor('a3'), isNull);
      expect(data.noteCount, _writingNotes.length);
    });

    test('MAP-01 孤立笔记留在未归组', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
        _note('x1', '量子色动力学的渐近自由性质由贝塔函数的符号决定。'),
      ]);

      final point = data.pointFor('x1');
      expect(point, isNotNull, reason: '孤立笔记仍然画在图上');
      expect(point!.themeId, isNull);
      expect(point.isGrouped, isFalse);
      expect(data.ungroupedIn().length, greaterThan(0));
    });

    test('MAP-01 相同输入重复运行结果完全一致', () {
      final notes = <CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
        _paraphrase,
        _longNote(),
      ];

      final first = buildCognitiveMap(notes);
      final second = buildCognitiveMap(notes);
      expect(_signature(second), _signature(first));
    });

    test('MAP-01 重建复用旧坐标，新笔记才有新位置', () {
      final base = <CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
      ];
      final first = buildCognitiveMap(base);

      final grown = <CognitiveMapNote>[
        ...base,
        _note(
          'c4',
          '今晚又做饭：蒜蓉粉丝蒸扇贝，蒜要一半生一半熟，做饭的香气全在这一步。',
          tags: const <String>['日常'],
        ),
      ];
      final second = buildCognitiveMap(grown, previous: first);

      for (final note in base) {
        final before = first.pointFor(note.id)!;
        final after = second.pointFor(note.id)!;
        expect(after.x, closeTo(before.x, 1e-9), reason: note.id);
        expect(after.y, closeTo(before.y, 1e-9), reason: note.id);
        expect(after.themeId, before.themeId, reason: note.id);
      }
      expect(second.pointFor('c4'), isNotNull);
    });

    test('MAP-01 空语料得到空地图', () {
      final data = buildCognitiveMap(const <CognitiveMapNote>[]);
      expect(data.points, isEmpty);
      expect(data.themes, isEmpty);
      expect(data.noteCount, 0);
    });

    test('MAP-01 坐标始终落在 0–1 之间', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        ..._writingNotes,
        ..._cookingNotes,
        ..._runningNotes,
        _paraphrase,
        _longNote(),
        _note('x1', '量子色动力学的渐近自由性质由贝塔函数的符号决定。'),
      ]);

      for (final point in data.points) {
        expect(point.x, inInclusiveRange(0, 1));
        expect(point.y, inInclusiveRange(0, 1));
      }
      for (final theme in data.themes) {
        expect(theme.x, inInclusiveRange(0, 1));
        expect(theme.y, inInclusiveRange(0, 1));
      }
    });
  });
}
