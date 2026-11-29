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

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:inkpaper/services/reminder_notification_service.dart';
import 'package:inkpaper/services/reminder_save_entrypoints.dart';
import 'package:inkpaper/services/reminder_save_payload.dart';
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

  // 写库失败必须如实回报，否则入口以为已交付、把令牌扣住不放，同一次触发就
  // 再也投不进来了。这里用一个 BEFORE INSERT 触发器让 SQLite 真拒绝写入，再
  // 撤掉触发器让同一个令牌重投，验证「第一次失败 → 恢复后成功 → 最终一行」。
  group('写库失败后同一令牌可以重投', () {
    Future<void> blockInserts() async {
      await db.execute('''
        CREATE TRIGGER reject_reminder_insert
        BEFORE INSERT ON reminder_notifications
        BEGIN
          SELECT RAISE(ABORT, 'database or disk is full');
        END
      ''');
    }

    Future<void> allowInserts() async {
      await db.execute('DROP TRIGGER reject_reminder_insert');
    }

    test('第一次写库被拒时如实返回失败，库里没有记录', () async {
      await blockInserts();

      final saved = await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );

      expect(
        saved,
        isFalse,
        reason: '写库抛异常时必须回报 false，不能吞掉当作已交付',
      );
      expect(await rows(), isEmpty);
    });

    test('恢复后同一令牌重投只落一行', () async {
      await blockInserts();
      final firstTry = await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );
      expect(firstTry, isFalse);

      await allowInserts();
      final secondTry = await provider.saveReminderNotificationToDatabase(
        noteIdString: noteId,
        title: '提醒标题',
        body: '提醒正文',
        triggerTime: triggerTime,
        notificationId: saveToken,
      );
      expect(secondTry, isTrue, reason: '恢复后同一次触发应该能补进来');

      final stored = await rows();
      expect(stored, hasLength(1));
      expect(stored.single['id'], saveToken);
    });

    test('经保存入口走真实 Provider：失败时释放令牌，重投只落一行', () async {
      final entrypoints = ReminderSaveEntrypoints(
        channel: const MethodChannel('inkpaper.test/reminder_save'),
        onSave: (ReminderSave save) =>
            provider.saveReminderNotificationToDatabase(
          noteIdString: save.noteIdString!,
          title: save.title,
          body: save.body,
          triggerTime: save.triggerTime,
          notificationId: save.saveToken,
        ),
      );
      final payload = <String, Object?>{
        'noteId': 7,
        'noteIdString': noteId,
        'saveToken': saveToken,
        'triggerTime': triggerTime.millisecondsSinceEpoch,
        'title': '提醒标题',
        'body': '提醒正文',
      };

      await blockInserts();
      expect(await entrypoints.handlePushed(payload), isFalse);
      expect(
        entrypoints.handledSaveCount,
        0,
        reason: '没落库就不能把令牌记成已处理，否则同一次触发再也投不进来',
      );
      expect(await rows(), isEmpty);

      await allowInserts();
      expect(await entrypoints.handlePushed(payload), isTrue);
      expect(await rows(), hasLength(1));
      expect(entrypoints.handledSaveCount, 1);

      // 已经成功之后再来一次同令牌，仍只保留一条。
      expect(await entrypoints.handlePushed(payload), isFalse);
      expect(await rows(), hasLength(1));
    });
  });
}
