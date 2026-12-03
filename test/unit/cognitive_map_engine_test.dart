import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/services/chinese_word_segmenter.dart';
import 'package:inkpaper/services/cognitive_map_engine.dart' as engine;

late ChineseWordSegmenter _wordIndex;

CognitiveMapData buildCognitiveMap(
  List<CognitiveMapNote> notes, {
  CognitiveMapData? previous,
}) =>
    engine.buildCognitiveMap(
      notes,
      previous: previous,
      wordBoundaries: _wordIndex.boundaries,
    );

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

/// 珊瑚礁十篇：同一主题、同一标签，用于验证重建时主题身份与坐标的稳定性。
final List<CognitiveMapNote> _reefNotes = <CognitiveMapNote>[
  _note(
    'c01',
    '珊瑚礁是热带浅海的生态系统。造礁石珊瑚靠共生藻提供能量，珊瑚礁的白化来自海水升温。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c02',
    '潜水看珊瑚礁：鹿角珊瑚分枝细密，脑珊瑚表面有沟槽。珊瑚礁的坡度决定鱼群分布。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c03',
    '珊瑚礁生长很慢，每年只长几毫米。珊瑚礁被破坏后恢复要几十年，白化后藻类覆盖挡住珊瑚附着。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c04',
    '样方法测珊瑚礁覆盖度，礁盘上活珊瑚占比不到三成，其余是藻类占据的死珊瑚。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c05',
    '珊瑚礁的鱼类多样性极高，雀鲷在珊瑚礁枝杈间躲避捕食者，结构越复杂鱼越多。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c06',
    '珊瑚礁最大的威胁是海水升温和酸化，珊瑚礁的钙化速率随酸度上升而下降，骨骼变疏松。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c07',
    '珊瑚礁修复把珊瑚断枝固定到礁盘上，等它重新长成珊瑚礁，成败取决于水质和藻类竞争。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c08',
    '夜潜看珊瑚礁：珊瑚礁在夜里伸出触手捕食浮游生物，白天收缩像石头。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c09',
    '珊瑚礁的潟湖一侧水流平缓，适合幼鱼生长；珊瑚礁外缘浪大，造礁珊瑚长得更结实。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c10',
    '珊瑚礁是海洋里的雨林，珊瑚礁面积不大却养着四分之一的海洋物种。',
    tags: const <String>['海洋'],
  ),
];

/// 摄影三篇：与珊瑚礁完全无关，用于验证重建后旧主题不被新主题顶掉。
final List<CognitiveMapNote> _photographyNotes = <CognitiveMapNote>[
  _note(
    'p01',
    '摄影的构图决定画面重心。摄影构图三分法只是起点，摄影里前景和中景要分层。',
    tags: const <String>['摄影'],
  ),
  _note(
    'p02',
    '摄影的曝光三角是光圈快门感光度。摄影曝光靠光圈控制景深，摄影快门控制动感。',
    tags: const <String>['摄影'],
  ),
  _note(
    'p03',
    '摄影的后期顺序影响画质。摄影后期先调白平衡再拉曲线，摄影锐化放到最后一步。',
    tags: const <String>['摄影'],
  ),
];

/// 烘焙三篇：重建时新加进来的主题。
final List<CognitiveMapNote> _bakingNotes = <CognitiveMapNote>[
  _note(
    'b01',
    '烘焙面包的关键是面筋。揉面到扩展阶段，蒸汽让表皮脆，烤箱前十分钟不要开门。',
    tags: const <String>['厨房'],
  ),
  _note(
    'b02',
    '烘焙蛋糕先打发蛋白到硬性发泡。温度低了会塌，烤箱要提前预热，模具不要抹太多油。',
    tags: const <String>['厨房'],
  ),
  _note(
    'b03',
    '烘焙饼干黄油要软化到手指压出坑。时间差两分钟颜色就不一样，出炉后还要在烤盘上放凉。',
    tags: const <String>['厨房'],
  ),
];

/// 主题 ID 冲突回归用：珊瑚四篇（a 是首成员，决定第一张地图的主题 ID）。
final List<CognitiveMapNote> _coralNotes = <CognitiveMapNote>[
  _note(
    'a',
    '珊瑚礁是热带浅海的生态系统。造礁石珊瑚靠共生藻提供能量，珊瑚礁的白化来自海水升温。',
    tags: const <String>['海洋'],
  ),
  _note(
    'b',
    '潜水看珊瑚礁：鹿角珊瑚分枝细密，脑珊瑚表面有沟槽。珊瑚礁的坡度决定鱼群分布。',
    tags: const <String>['海洋'],
  ),
  _note(
    'c',
    '珊瑚礁生长很慢，每年只长几毫米。珊瑚礁被破坏后恢复要几十年，白化后藻类覆盖挡住珊瑚附着。',
    tags: const <String>['海洋'],
  ),
  _note(
    'd',
    '样方法测珊瑚礁覆盖度，礁盘上活珊瑚占比不到三成，其余是藻类占据的死珊瑚。',
    tags: const <String>['海洋'],
  ),
];

/// 摄影三篇：重建时成员不变，主题 ID 与点坐标都该原样保留。
final List<CognitiveMapNote> _photoTrio = <CognitiveMapNote>[
  _note(
    'p',
    '摄影的构图决定画面重心。摄影构图三分法只是起点，摄影里前景和中景要分层。',
    tags: const <String>['摄影'],
  ),
  _note(
    'q',
    '摄影的曝光三角是光圈快门感光度。摄影曝光靠光圈控制景深，摄影快门控制动感。',
    tags: const <String>['摄影'],
  ),
  _note(
    'r',
    '摄影的后期顺序影响画质。摄影后期先调白平衡再拉曲线，摄影锐化放到最后一步。',
    tags: const <String>['摄影'],
  ),
];

/// 烘焙四篇：首成员是 `a`，与第一张地图珊瑚主题的首成员同名。
final List<CognitiveMapNote> _bakingQuad = <CognitiveMapNote>[
  _note(
    'a',
    '烘焙面包的关键是面筋。揉面到扩展阶段，蒸汽让表皮脆，烤箱前十分钟不要开门。',
    tags: const <String>['厨房'],
  ),
  _note(
    'x',
    '烘焙蛋糕先打发蛋白到硬性发泡。温度低了会塌，烤箱要提前预热，模具不要抹太多油。',
    tags: const <String>['厨房'],
  ),
  _note(
    'y',
    '烘焙饼干黄油要软化到手指压出坑。时间差两分钟颜色就不一样，出炉后还要在烤盘上放凉。',
    tags: const <String>['厨房'],
  ),
  _note(
    'z',
    '烘焙的温度和时间要记下来。面团发酵看体积不看钟，烤箱温差大就先测温再定配方。',
    tags: const <String>['厨房'],
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final dictionary = await rootBundle.load(chineseDictionaryAsset);
    _wordIndex = ChineseWordSegmenter(Uint8List.sublistView(dictionary));
  });

  group('认知地图引擎', () {
    test('共有字串停在不同词的中间时，只保留完整的词', () {
      final map = buildCognitiveMap([
        _note('h1', '山地徒步安全路线规划需要提前调查海拔，把补给站标在地图上。'),
        _note('h2', '山地徒步安全路线规划可以参考天气，避开落石和陡坡。'),
        _note('h3', '山地徒步安全路线规则主要是保障队员，确认天气后决定补给。'),
        ..._cookingNotes,
      ]);
      final theme = map.themes.singleWhere((t) => t.id == _themeOf(map, 'h1'));
      expect(theme.title, contains('山地徒步'));
      expect(theme.title, isNot(endsWith('路线规')));
      expect(theme.keywords.where((word) => word.endsWith('路线规')), isEmpty);
    });

    test('独立成行的真实三字主题名可以保留', () {
      final map = buildCognitiveMap([
        _note('b1', '读书会\n读书会讨论阅读感受，先交换书单和推荐理由。'),
        _note('b2', '读书会\n读书会定期交换书单，围绕阅读感受各自发言。'),
        _note('b3', '读书会\n读书会开场介绍推荐书单，再谈阅读感受。'),
        ..._cookingNotes,
      ]);
      final theme = map.themes.singleWhere((t) => t.id == _themeOf(map, 'b1'));
      expect(theme.title, '读书会');
    });

    test('主题名保留原文换行和技术名称，关键词不显示截断字串', () {
      final map = buildCognitiveMap([
        _note('p1', '项目复盘\n我们每周整理项目复盘记录，把决策和行动项写下来'),
        _note('p2', '项目复盘\n项目复盘可以检查延期原因，核对当时的依据'),
        _note('p3', '项目复盘\n这次用项目复盘梳理关键决策与后续行动'),
        _note('d1', 'Node.js 依赖管理\n锁文件固定 Node.js 依赖版本'),
        _note('d2', 'Node.js 依赖管理\n检查 Node.js 依赖的安装顺序'),
        _note('d3', 'Node.js 依赖管理\n升级 Node.js 依赖前先验证兼容性'),
      ]);
      final project =
          map.themes.singleWhere((t) => t.id == _themeOf(map, 'p1'));
      final dependency = map.themes.singleWhere(
        (t) => t.id == _themeOf(map, 'd1'),
      );
      expect(project.title, '项目复盘');
      expect(project.keywords, isNot(contains('目复盘')));
      expect(project.keywords, isNot(contains('项目复')));
      expect(dependency.title, 'Node.js 依赖管理');
      expect(dependency.keywords, isNot(contains('js')));
    });

    test('没有短标题时从不同笔记找完整的共有短语', () {
      final map = buildCognitiveMap([
        _note('p1', '我们每周整理项目复盘记录，把决策和行动项写下来'),
        _note('p2', '这次用项目复盘检查延期原因，核对当时的依据'),
        _note('p3', '月底项目复盘梳理关键决策与后续行动'),
        ..._cookingNotes,
      ]);
      final project =
          map.themes.singleWhere((t) => t.id == _themeOf(map, 'p1'));
      expect(project.title, '项目复盘');
      expect(project.keywords, isNot(contains('目复盘')));
    });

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

    test('MAP-01 重建时按完整成员匹配旧主题，成员没变就不动中心', () {
      final first = buildCognitiveMap(
        <CognitiveMapNote>[..._reefNotes, ..._photographyNotes],
      );
      final reefBefore = _themeOf(first, 'c01');
      final photoBefore = _themeOf(first, 'p01');
      expect(reefBefore, isNotNull);
      expect(photoBefore, isNotNull);
      expect(photoBefore, isNot(reefBefore), reason: '两批笔记应该各成主题');

      final reefThemeBefore = first.themes.firstWhere(
        (theme) => theme.id == reefBefore,
      );
      final photoThemeBefore = first.themes.firstWhere(
        (theme) => theme.id == photoBefore,
      );

      final second = buildCognitiveMap(
        <CognitiveMapNote>[
          ..._reefNotes,
          ..._photographyNotes,
          ..._bakingNotes,
        ],
        previous: first,
      );

      // 珊瑚礁与摄影的成员一个没变：主题 ID、中心、每个点的坐标都该原样保留。
      expect(_themeOf(second, 'c01'), reefBefore);
      expect(_themeOf(second, 'p01'), photoBefore);
      final reefThemeAfter = second.themes.firstWhere(
        (theme) => theme.id == reefBefore,
      );
      final photoThemeAfter = second.themes.firstWhere(
        (theme) => theme.id == photoBefore,
      );
      expect(reefThemeAfter.x, closeTo(reefThemeBefore.x, 1e-9));
      expect(reefThemeAfter.y, closeTo(reefThemeBefore.y, 1e-9));
      expect(photoThemeAfter.x, closeTo(photoThemeBefore.x, 1e-9));
      expect(photoThemeAfter.y, closeTo(photoThemeBefore.y, 1e-9));

      for (final note in <CognitiveMapNote>[
        ..._reefNotes,
        ..._photographyNotes,
      ]) {
        final before = first.pointFor(note.id)!;
        final after = second.pointFor(note.id)!;
        expect(after.themeId, before.themeId, reason: note.id);
        expect(after.x, closeTo(before.x, 1e-9), reason: note.id);
        expect(after.y, closeTo(before.y, 1e-9), reason: note.id);
      }

      // 新主题拿到独立 ID，不复用旧主题的位置。
      final bakingTheme = _themeOf(second, 'b01');
      expect(bakingTheme, isNotNull);
      expect(bakingTheme, isNot(reefBefore));
      expect(bakingTheme, isNot(photoBefore));
      expect(second.themes.length, 3);
    });

    test('MAP-01 新主题的 ID 不与沿用下来的旧主题撞车', () {
      // 第一张地图：珊瑚 a/b/c/d（首成员 a）+ 摄影 p/q/r。
      final first = buildCognitiveMap(<CognitiveMapNote>[
        ..._coralNotes,
        ..._photoTrio,
      ]);
      final coralBefore = _themeOf(first, 'a');
      final photoBefore = _themeOf(first, 'p');
      expect(coralBefore, isNotNull);
      expect(photoBefore, isNotNull);
      expect(photoBefore, isNot(coralBefore));

      // 重建：a 改成烘焙内容（首成员仍是 a），再加 x/y/z 组成烘焙主题；
      // 珊瑚只剩 b/c/d，摄影成员不变。
      final rebuilt = <CognitiveMapNote>[
        ..._coralNotes.skip(1),
        ..._photoTrio,
        ..._bakingQuad,
      ];
      final second = buildCognitiveMap(rebuilt, previous: first);

      // 珊瑚沿用原 ID，留下的笔记位置不动。
      expect(_themeOf(second, 'b'), coralBefore, reason: '珊瑚主题应沿用旧 ID');
      expect(_themeOf(second, 'c'), coralBefore);
      expect(_themeOf(second, 'd'), coralBefore);
      for (final noteId in <String>['b', 'c', 'd']) {
        final before = first.pointFor(noteId);
        final after = second.pointFor(noteId);
        expect(before, isNotNull);
        expect(after, isNotNull);
        expect(after!.x, closeTo(before!.x, 1e-9), reason: '$noteId 的 x 应保持');
        expect(after.y, closeTo(before.y, 1e-9), reason: '$noteId 的 y 应保持');
      }

      // 烘焙拿到独立 ID：既不是珊瑚的，也不是摄影的。
      final bakeAfter = _themeOf(second, 'a');
      expect(bakeAfter, isNotNull);
      expect(bakeAfter, isNot(coralBefore), reason: '新主题不能复用旧主题 ID');
      expect(bakeAfter, isNot(photoBefore));
      expect(_themeOf(second, 'x'), bakeAfter);
      expect(_themeOf(second, 'y'), bakeAfter);
      expect(_themeOf(second, 'z'), bakeAfter);

      // 两组笔记不混进彼此的主题。
      expect(_themeOf(second, 'b'), isNot(bakeAfter));
      expect(_themeOf(second, 'x'), isNot(coralBefore));
      expect(_themeOf(second, 'p'), photoBefore, reason: '摄影主题应沿用旧 ID');

      // 主题 ID 全局唯一，且与第一张地图的主题 ID 不重号。
      final ids = second.themes.map((theme) => theme.id).toList();
      expect(ids.toSet().length, ids.length, reason: '主题 ID 不能重复');
      final firstIds = first.themes.map((theme) => theme.id).toSet();
      for (final theme in second.themes) {
        if (theme.id == coralBefore || theme.id == photoBefore) {
          continue;
        }
        expect(firstIds.contains(theme.id), isFalse, reason: '新 ID 要避开旧地图');
      }

      // 同一份输入配同一张旧地图，重复重建结果完全一致。
      final again = buildCognitiveMap(rebuilt, previous: first);
      expect(_signature(again), _signature(second));
    });

    test('MAP-01 多级标签整体剥离，不把标签路径当正文', () {
      final data = buildCognitiveMap(<CognitiveMapNote>[
        // 只有标签，或标签 + 图片：剥完是空的，不该占点。
        _note('t1', '#工作/项目方案', tags: const <String>['工作/项目方案']),
        _note(
          't2',
          '#工作/项目方案\n![](file:///tmp/plan.png)',
          tags: const <String>['工作/项目方案'],
        ),
        _note(
          't3',
          '#工作/项目方案 #生活/旅行',
          tags: const <String>['工作/项目方案', '生活/旅行'],
        ),
        // 标签后面还有正文：照常参与建图，标签留在元数据里供筛选。
        _note(
          't4',
          '#工作/项目方案 今天把方案改完了，客户确认了范围。',
          tags: const <String>['工作/项目方案'],
        ),
        _note(
          't5',
          '#工作/项目方案 客户确认范围后进入排期，方案改完再报价。',
          tags: const <String>['工作/项目方案'],
        ),
        _note('t6', '今天把方案改完了，客户确认了范围。'),
      ]);

      expect(data.pointFor('t1'), isNull, reason: '只有多级标签的笔记不占点');
      expect(data.pointFor('t2'), isNull, reason: '多级标签 + 图片同样不占点');
      expect(data.pointFor('t3'), isNull, reason: '多个多级标签也没有正文');

      final tagged = data.pointFor('t4');
      expect(tagged, isNotNull);
      expect(tagged!.tags, <String>['工作/项目方案'], reason: '标签仍留在元数据里');
      expect(data.pointFor('t5'), isNotNull);
      expect(data.pointFor('t6'), isNotNull);
      expect(data.noteCount, 3);

      // 标签不参与建图：带标签和不带标签的同一段正文，结果必须逐字节一致。
      final bare = buildCognitiveMap(<CognitiveMapNote>[
        _note('t4', '今天把方案改完了，客户确认了范围。'),
        _note('t5', '客户确认范围后进入排期，方案改完再报价。'),
        _note('t6', '今天把方案改完了，客户确认了范围。'),
      ]);
      expect(_signature(data), _signature(bare));
    });
  });
}
