// ============================================================
// OPT-06B-3 · 提醒记录保存的数据库层幂等
//
// 入口层的令牌去重（`ReminderSaveEntrypoints`）只防同一次触发在一轮运行里
// 重复落地。真正决定「库里有没有重复记录」的是这一层：
// - 同一个 `notificationId` 再写一次，只能命中同一行；
// - 那条记录可能已经被标成已读 / 已点击，重投不能把它覆盖回未读；
// - 同一笔记的两次独立触发（令牌不同）必须是两条记录。
//
// 另外验证新格式载荷不依赖 `NotificationService.noteIdMapping`：进程重启后
// 那个映射是空的，字符串笔记 ID 随载荷进来才存得下。
// ============================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/reminder_notification_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> _openTestDb() async {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;
  return databaseFactory.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: DatabaseService.schemaVersion,
      singleInstance: false,
      onConfigure: (db) async {
        // 提醒记录表对 notes 有外键，内存库也要打开约束才和真机一致。
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await DatabaseService.createSchema(db);
      },
    ),
  );
}

Note _note(String id) {
  final created = DateTime(2026, 4, 1, 10);
  return Note(
    id: id,
    content: '提醒正文来源 $id',
    createdAt: created,
    updatedAt: created,
    reminderTime: DateTime(2026, 4, 2, 7, 30),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database db;
  late AppProvider provider;
  final service = ReminderNotificationService();

  const noteId = 'uuid-reminder-1';
  const saveToken = '7-1700000000000';
  final triggerTime = DateTime.fromMillisecondsSinceEpoch(1700000000000);

  setUp(() async {
    db = await _openTestDb();
    DatabaseService.debugOverrideDatabase(db);
    provider = AppProvider();
    await DatabaseService.upsertNote(db, _note(noteId));
  });

  tearDown(() async {
    provider.dispose();
    DatabaseService.debugOverrideDatabase(null);
    await db.close();
  });

  Future<List<Map<String, Object?>>> rows() {
    return db.query('reminder_notifications', orderBy: 'triggered_at ASC');
  }

  group('同一次触发的重投', () {
    test('同一个令牌写两次只有一行', () async {
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );

      final stored = await rows();
      expect(stored, hasLength(1));
      expect(stored.single['id'], saveToken);
      expect(stored.single['note_id'], noteId);
    });

    test('已经读过的记录被重投时，已读状态保留', () async {
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );
      await service.markAsRead(saveToken);
      expect((await rows()).single['is_read'], 1);

      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );

      final stored = await rows();
      expect(stored, hasLength(1));
      expect(
        stored.single['is_read'],
        1,
        reason: '同一次触发重投不能把已读记录覆盖回未读',
      );
    });
  });

  group('同一笔记的两次独立触发', () {
    test('令牌不同就是两条记录', () async {
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '第一次提醒',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: '7-1700000000000',
      );
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '第二次提醒',
        body: '提醒正文',
        triggerTime: triggerTime.add(const Duration(days: 1)),
        notificationId: '7-1700086400000',
      );

      final stored = await rows();
      expect(stored, hasLength(2));
      expect(
        stored.map((row) => row['note_id']),
        <String>[noteId, noteId],
        reason: '同一笔记的两次触发各留一条',
      );
      expect(await service.getUnreadCount(), 2);
    });
  });

  group('不依赖内存映射', () {
    test('字符串笔记 ID 随载荷进来就能存，映射为空也不影响', () async {
      // 冷启动时 NotificationService.noteIdMapping 是空的——新格式载荷不需要它。
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );

      final stored = await rows();
      expect(stored.single['note_id'], noteId);
      expect(await service.getUnreadCount(), 1);
    });

    test('不传令牌时仍每次新建，保持老调用点行为', () async {
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
      );
      await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
      );

      expect(await rows(), hasLength(2));
    });
  });
}
