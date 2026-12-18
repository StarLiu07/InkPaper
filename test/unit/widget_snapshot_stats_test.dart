// ============================================================
// 单元测试 · 桌面小组件快照的统计与置顶字段
// 周/月统计组件完全靠这份快照出图，日期分组错了整个格子墙就偏一天
// ============================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/models/widget_stat_note.dart';
import 'package:inkpaper/services/widget_snapshot_service.dart';
import 'package:inkpaper/utils/tag_input_helper.dart';

void main() {
  Note note({
    required String id,
    required String content,
    required DateTime createdAt,
    bool isPinned = false,
  }) =>
      Note(
        id: id,
        content: content,
        createdAt: createdAt,
        updatedAt: createdAt,
        isPinned: isPinned,
      );

  Map<String, Object?> asMap(Object? value) => value! as Map<String, Object?>;

  List<int> asInts(Object? value) => (value! as List<Object?>).cast<int>();

  Map<String, Object?> build(List<Note> notes) =>
      WidgetSnapshotService.debugBuildSnapshot(
        notes: notes,
      );

  /// 直接喂「库里的原始 ISO 串」，模拟本地写法与 Memos 伪 UTC 混存。
  Map<String, Object?> buildFromRows(List<WidgetStatNote> rows) =>
      WidgetSnapshotService.debugBuildSnapshotFromRows(
        notes: rows,
      );

  group('WidgetSnapshotService 统计', () {
    test('WS-S01 周统计按周一起算，todayIndex 指向今天', () {
      final now = DateTime.now();
      final snapshot = build(<Note>[]);
      final week = asMap(asMap(snapshot['stats'])['week']);

      expect(asInts(week['days']).length, 7);
      expect(week['todayIndex'], now.weekday - 1);
    });

    test('WS-S02 今天记了几条就点几格，总数对得上', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day, 9);
      final snapshot = build(<Note>[
        note(id: 'a', content: '一', createdAt: today),
        note(
          id: 'b',
          content: '二',
          createdAt: today.add(const Duration(hours: 1)),
        ),
        note(
          id: 'c',
          content: '三',
          createdAt: today.add(const Duration(hours: 2)),
        ),
      ]);
      final week = asMap(asMap(snapshot['stats'])['week']);

      expect(asInts(week['days'])[now.weekday - 1], 3);
      expect(week['total'], 3);
    });

    test('WS-S03 月统计的格子数等于当月天数，并带上 1 号是周几与今天的位置', () {
      final now = DateTime.now();
      final snapshot = build(<Note>[]);
      final month = asMap(asMap(snapshot['stats'])['month']);

      expect(
        asInts(month['days']).length,
        DateTime(now.year, now.month + 1, 0).day,
      );
      expect(month['firstWeekday'], DateTime(now.year, now.month).weekday);
      // 月格子墙是顺序铺的，今天那格要能描边，所以必须带出今天的下标。
      expect(month['todayIndex'], now.day - 1);
    });

    test('WS-S04 月统计能把不同日期的笔记分到各自格子', () {
      final now = DateTime.now();
      final snapshot = build(<Note>[
        note(
          id: 'a',
          content: '一号早',
          createdAt: DateTime(now.year, now.month, 1, 8),
        ),
        note(
          id: 'b',
          content: '一号晚',
          createdAt: DateTime(now.year, now.month, 1, 20),
        ),
      ]);
      final days = asInts(asMap(asMap(snapshot['stats'])['month'])['days']);

      expect(days.first, 2);
      expect(days.skip(1).every((count) => count == 0), isTrue);
    });

    test('WS-S05 置顶笔记单独进 pinnedNote，并带上长预览', () {
      final now = DateTime.now();
      final snapshot = build(<Note>[
        note(
          id: 'pinned',
          content: '置顶这条',
          createdAt: now.subtract(const Duration(days: 3)),
          isPinned: true,
        ),
        note(
          id: 'normal',
          content: '普通这条',
          createdAt: now.subtract(const Duration(days: 1)),
        ),
      ]);
      final pinned = snapshot['pinnedNote'];

      expect(pinned, isNotNull);
      expect(asMap(pinned)['id'], 'pinned');
      expect(asMap(pinned)['previewLong'], contains('置顶这条'));
    });

    test('WS-S06 没有置顶笔记时 pinnedNote 为 null，不留空壳', () {
      final snapshot = build(<Note>[
        note(id: 'a', content: '随便一条', createdAt: DateTime.now()),
      ]);

      expect(snapshot['pinnedNote'], isNull);
    });

    test('WS-S07 软删的笔记不进统计也不当置顶', () {
      final snapshot = build(<Note>[
        Note(
          id: 'deleted',
          content: '删掉的',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
          isPinned: true,
          rowStatus: 'ARCHIVED',
        ),
      ]);
      final stats = asMap(snapshot['stats']);

      expect(asMap(stats['week'])['total'], 0);
      expect(snapshot['pinnedNote'], isNull);
    });
  });

  group('WidgetSnapshotService · 时间口径（OPT-04B）', () {
    String two(int v) => v.toString().padLeft(2, '0');
    final now = DateTime.now();
    final dayKey = '${now.year}-${two(now.month)}-${two(now.day)}';

    WidgetStatNote row({
      required String id,
      required String displayIso,
      bool isPinned = false,
    }) =>
        WidgetStatNote(
          id: id,
          content: '内容 $id',
          createdAtIso: displayIso,
          updatedAtIso: displayIso,
          displayTimeIso: displayIso,
          isPinned: isPinned,
        );

    /// 当月第 [day] 天落在月统计格子的条数
    int countOnMonthDay(Map<String, Object?> snapshot, int day) {
      final month = asMap(asMap(snapshot['stats'])['month']);
      return asInts(month['days'])[day - 1];
    }

    test('WS-S08 伪 UTC 与本地写法按挂钟归到同一天', () {
      final snapshot = buildFromRows(<WidgetStatNote>[
        // Memos 把北京时间当 UTC 存：字段值 23:30 就是 23:30
        row(id: 'remote-late', displayIso: '${dayKey}T23:30:00.000Z'),
        row(id: 'local-morning', displayIso: '${dayKey}T09:00:00.000'),
      ]);

      expect(
        countOnMonthDay(snapshot, now.day),
        2,
        reason: '换算成绝对时刻的话，23:30Z 会落到次日 07:30，这一格就只剩 1 条',
      );
    });

    test('WS-S09 多条置顶取挂钟更晚的那条，不受 Z 后缀影响', () {
      final snapshot = buildFromRows(<WidgetStatNote>[
        row(
          id: 'pinned-remote',
          displayIso: '${dayKey}T02:00:00.000Z',
          isPinned: true,
        ),
        row(
          id: 'pinned-local',
          displayIso: '${dayKey}T09:00:00.000',
          isPinned: true,
        ),
      ]);

      expect(
        asMap(snapshot['pinnedNote'])['id'],
        'pinned-local',
        reason: '挂钟 09:00 晚于 02:00；按绝对时刻算会把远端那条排前面',
      );
    });

    test('WS-S10 坏行（空时间串）不让整份快照失败', () {
      final snapshot = buildFromRows(<WidgetStatNote>[
        WidgetStatNote(
          id: 'broken',
          content: '时间字段是空的',
          createdAtIso: '',
          updatedAtIso: '',
        ),
        row(id: 'good', displayIso: '${dayKey}T09:00:00.000'),
      ]);

      expect(snapshot['stats'], isNotNull);
      expect(countOnMonthDay(snapshot, now.day), 1);
    });

    test('WS-S11 快速记录标签和编辑器一样兼顾频次与时效', () {
      final entries = <TagUsageEntry>[
        for (var i = 0; i < 20; i++)
          (
            tags: ['常用'],
            updatedAt: now.subtract(const Duration(days: 2)),
          ),
        (tags: ['新标签'], updatedAt: now),
      ];
      final rows = <WidgetStatNote>[
        for (final (index, entry) in entries.indexed)
          WidgetStatNote(
            id: 'tag-note-$index',
            content: '笔记 $index',
            tags: entry.tags,
            createdAtIso: entry.updatedAt.toIso8601String(),
            updatedAtIso: entry.updatedAt.toIso8601String(),
          ),
      ];

      final expected = rankTagsByUsage(notes: entries, now: now);
      expect(expected, ['常用', '新标签']);
      expect(buildFromRows(rows)['quickTags'], expected);
    });
  });

  group('WidgetSnapshotService · 置顶待办快照', () {
    test('WS-S12 置顶待办输出结构化清单、统计与标题', () {
      final now = DateTime.now();
      final snapshot = build(<Note>[
        note(
          id: 'pinned-todo',
          isPinned: true,
          createdAt: now,
          content: '# 今日计划\n\n'
              '- [x] **已完成** [文档](https://example.com)\n'
              '- [ ] 待办 `代码` ~~旧~~ __重点__\n'
              '\n#计划 #发布',
        ),
      ]);

      final pinned = asMap(snapshot['pinnedNote']);
      final todos = (pinned['todos']! as List<Object?>)
          .map(asMap)
          .toList(growable: false);

      expect(todos, hasLength(2));
      expect(todos[0], <String, Object?>{
        'line': 3,
        'checked': false,
        'text': '待办 代码 旧 重点',
      });
      expect(todos[1], <String, Object?>{
        'line': 2,
        'checked': true,
        'text': '已完成 文档',
      });
      expect(pinned['todoStats'], <String, int>{
        'total': 2,
        'completed': 1,
        'pending': 1,
      });
      expect(pinned['title'], '今日计划');
    });

    test('WS-S13 标题跳过空行、图片、纯标签与围栏，无待办时为空', () {
      final now = DateTime.now();
      final withTitle = asMap(
        build(<Note>[
          note(
            id: 'title-pinned',
            isPinned: true,
            createdAt: now,
            content: '\n![图](https://example.com/a.png)\n\n'
                '#标签 #另一个\n\n> ## 真实标题 #计划\n'
                '- [ ] 待办',
          ),
        ])['pinnedNote'],
      );
      expect(withTitle['title'], '真实标题');

      final noTitle = asMap(
        build(<Note>[
          note(
            id: 'no-title',
            isPinned: true,
            createdAt: now,
            content: '- [ ] 第一项\n- [x] 第二项',
          ),
        ])['pinnedNote'],
      );
      expect(noTitle['title'], '');

      final plain = asMap(
        build(<Note>[
          note(
            id: 'plain-title',
            isPinned: true,
            createdAt: now,
            content: '# 普通标题\n\n正文',
          ),
        ])['pinnedNote'],
      );
      expect(plain['title'], '');
    });

    test('WS-S14 置顶多行普通笔记保留换行与列表项目符号', () {
      final now = DateTime.now();
      final snapshot = build(<Note>[
        note(
          id: 'multiline-pinned',
          isPinned: true,
          createdAt: now,
          content: '# 周记\n\n'
              '- 第一件事\n'
              '* 第二件事\n'
              '+ 第三件事\n\n'
              '**加粗**和[链接](https://example.com)与`代码`',
        ),
      ]);

      final pinned = asMap(snapshot['pinnedNote']);
      const expected = '周记\n\n'
          '• 第一件事\n'
          '• 第二件事\n'
          '• 第三件事\n\n'
          '加粗和链接与代码';
      expect(pinned['preview'], expected);
      expect(pinned['previewLong'], expected);
      expect(pinned['title'], '');
      expect(pinned['todos'], isEmpty);
      expect(pinned['todoStats'], <String, int>{
        'total': 0,
        'completed': 0,
        'pending': 0,
      });

      final todoPinned = asMap(
        build(<Note>[
          note(
            id: 'todo-fallback',
            isPinned: true,
            createdAt: now,
            content: '- [ ] 未完成\n- [x] 已完成',
          ),
        ])['pinnedNote'],
      );
      expect(todoPinned['preview'], '☐ 未完成\n☑ 已完成');
    });

    test('WS-S15 代码块围栏内的待办行不进入清单与统计', () {
      final now = DateTime.now();
      final pinned = asMap(
        build(<Note>[
          note(
            id: 'fenced-pinned',
            isPinned: true,
            createdAt: now,
            content: '计划\n'
                '```\n'
                '- [ ] 代码块里的\n'
                '- [x] 也不是待办\n'
                '```\n'
                '- [ ] 真正待办',
          ),
        ])['pinnedNote'],
      );

      final todos = (pinned['todos']! as List<Object?>)
          .map(asMap)
          .toList(growable: false);
      expect(todos, hasLength(1));
      expect(todos.single, <String, Object?>{
        'line': 5,
        'checked': false,
        'text': '真正待办',
      });
      expect(pinned['todoStats'], <String, int>{
        'total': 1,
        'completed': 0,
        'pending': 1,
      });
      expect(pinned['title'], '计划');
    });

    test('WS-S16 待办数组最多保留 50 条，统计仍按全量计算', () {
      final now = DateTime.now();
      final content = <String>[
        for (var i = 0; i < 40; i++) '- [ ] 未完成$i',
        for (var i = 0; i < 20; i++) '- [x] 已完成$i',
      ].join('\n');
      final pinned = asMap(
        build(<Note>[
          note(
            id: 'many-todos',
            isPinned: true,
            createdAt: now,
            content: content,
          ),
        ])['pinnedNote'],
      );

      final todos = (pinned['todos']! as List<Object?>)
          .map(asMap)
          .toList(growable: false);
      expect(todos, hasLength(50));
      expect(todos.first['text'], '未完成0');
      expect(todos.last['text'], '已完成9');
      expect(pinned['todoStats'], <String, int>{
        'total': 60,
        'completed': 20,
        'pending': 40,
      });
    });
  });
}
