import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/config/app_config.dart' as Config;
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/services/preferences_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// MI-01：Memos 账号体系退役后的两条底线。
///
/// 1. 老用户库里还留着 `memosApiUrl` / `lastToken` 这类字段，读配置不能炸，
///    而且要当场把它们从存储里抹掉（旧 token 曾以明文写进 SharedPreferences）。
/// 2. 已移除的远端写入 / 自动同步入口不许回流——它们在本地已经没有任何
///    消费方，回来说明有人把同步栈又接回来了。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const channel =
        MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readAll') {
        return <String, String>{};
      }
      return null;
    });
  });

  /// 旧版本写进 app_config 的账号相关字段。
  const legacyKeys = <String>[
    'isLocalMode',
    'memosApiUrl',
    'lastToken',
    'lastUsername',
    'lastServerUrl',
    'rememberLogin',
    'autoLogin',
    'autoSyncEnabled',
    'syncInterval',
    'defaultNoteVisibility',
  ];

  group('MI-01 旧账号配置', () {
    test('AppConfig.fromJson 直接忽略 Memos 字段', () {
      final config = AppConfig.fromJson(<String, dynamic>{
        'isDarkMode': true,
        'themeMode': 'dark',
        for (final key in legacyKeys) key: 'legacy-$key',
      });

      expect(config.isDarkMode, isTrue);
      expect(config.themeMode, 'dark');
      final json = config.toJson();
      for (final key in legacyKeys) {
        expect(json.containsKey(key), isFalse, reason: '配置不该再写出 $key');
      }
    });

    test('读取含旧账号字段的本地配置后把它们从存储里抹掉', () async {
      final legacyJson = <String, dynamic>{
        'isDarkMode': true,
        'themeMode': 'dark',
        'fontScale': 1.2,
        'isLocalMode': false,
        'memosApiUrl': 'https://memos.example.com',
        'lastToken': 'legacy-plain-token',
        'lastUsername': 'starstorm',
        'lastServerUrl': 'https://memos.example.com',
        'rememberLogin': true,
        'autoLogin': true,
        'autoSyncEnabled': true,
        'syncInterval': 5,
        'defaultNoteVisibility': 'PUBLIC',
      };
      SharedPreferences.setMockInitialValues(<String, Object>{
        Config.AppConfig.prefKeyAppConfig: jsonEncode(legacyJson),
      });

      final config = await PreferencesService().loadAppConfig();

      // 无关字段照旧读出来，用户感知不到这次迁移
      expect(config.isDarkMode, isTrue);
      expect(config.themeMode, 'dark');
      expect(config.fontScale, 1.2);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(Config.AppConfig.prefKeyAppConfig) ?? '';
      expect(raw, isNotEmpty);
      for (final key in legacyKeys) {
        expect(raw.contains('"$key"'), isFalse, reason: '存储里还留着 $key');
      }
      expect(raw.contains('legacy-plain-token'), isFalse);
      expect(raw.contains('memos.example.com'), isFalse);
    });

    test('旧配置里只有账号字段时也能正常加载', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        Config.AppConfig.prefKeyAppConfig: jsonEncode(<String, dynamic>{
          'isLocalMode': true,
          'memosApiUrl': 'https://memos.example.com',
          'lastToken': 't',
        }),
      });

      final config = await PreferencesService().loadAppConfig();

      expect(config.isDarkMode, isFalse);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(Config.AppConfig.prefKeyAppConfig) ?? '';
      expect(raw.contains('lastToken'), isFalse);
    });
  });

  group('MI-01 同步写路径不得回流', () {
    /// 移除清单里的入口，任何一个重新出现在 lib/ 都视为回归。
    const forbiddenSymbols = <String>[
      r'\bsyncNotesWithServer\b',
      r'\bsyncNotesToServer\b',
      r'\bsyncLocalToServer\b',
      r'\bsyncServerToLocal\b',
      r'\bsyncLocalReferencesToServer\b',
      r'\bstartAutoSync\b',
      r'\bstopAutoSync\b',
      r'\bcheckAndSyncOnLogin\b',
      r'\bloginWithPassword\b',
      r'\bregisterWithPassword\b',
      r'\bloginWithToken\b',
      r'\bflushPendingNoteDeletes\b',
      r'\bdeleteNoteFromServer\b',
      r'\bsetNoteVisibility\b',
      r'\bswitchToLocalMode\b',
      r'\bsetLocalMode\b',
      r'\bmemosApiService\b',
      r'\bresourceService\b',
      r'\bAuthStore\b',
      r'\bSyncStore\b',
      r'\.createMemo\(',
      r'\.updateMemo\(',
      r'\.deleteMemo\(',
      r'\.addMemoReference\(',
      r'\.setMemoRelations\(',
      r'\.updateMemoOrganizer\(',
      r'\.updateMemoVisibility\(',
    ];

    test('lib/ 不再出现远端写入与自动同步入口', () {
      final offenders = <String>[];
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.dart'));

      for (final file in files) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trimLeft();
          // 注释里可以提这些名字（说明性文字），代码里不行
          if (line.startsWith('//')) {
            continue;
          }
          for (final pattern in forbiddenSymbols) {
            if (RegExp(pattern).hasMatch(line)) {
              offenders.add('${file.path}:${i + 1}  $pattern  $line');
            }
          }
        }
      }

      expect(offenders, isEmpty, reason: offenders.join('\n'));
    });
  });
}
