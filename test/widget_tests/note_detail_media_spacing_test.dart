import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkpaper/models/app_config_model.dart';
import 'package:inkpaper/models/note_model.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/widgets/note_image_grid.dart';
import 'package:inkpaper/widgets/note_preview_text.dart';
import 'package:provider/provider.dart';

class _DetailProvider extends AppProvider {
  _DetailProvider(this.note, NoteBodyFont font)
      : appConfig = AppConfig(noteBodyFont: font);

  final Note note;

  @override
  final AppConfig appConfig;

  @override
  Note? getNoteById(String noteId) => note.id == noteId ? note : null;
}

void main() {
  testWidgets('详情正文与首张图片的间距不随图数或字体变化', (tester) async {
    for (final font in [
      NoteBodyFont.followInterface,
      NoteBodyFont.sourceHanSerif,
    ]) {
      for (final count in [1, 8]) {
        final images = List.generate(
          count,
          (index) => '![图](file:///image-$index.png)',
        ).join('  \n');
        final note = Note(
          id: 'detail-media',
          content: '第一段\n\n**最后一行**  \n$images',
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        );
        await tester.pumpWidget(
          ChangeNotifierProvider<AppProvider>(
            key: ValueKey((font, count)),
            create: (_) => _DetailProvider(note, font),
            child: MaterialApp(home: NoteDetailScreen(noteId: note.id)),
          ),
        );

        final body = find.descendant(
          of: find.byType(NotePreviewText),
          matching: find.byType(RichText),
        );
        final grid = find.byType(NoteImageGrid);
        expect(tester.widget<RichText>(body).text.toPlainText(), '第一段\n\n最后一行');
        expect(tester.widget<NoteImageGrid>(grid).imagePaths, hasLength(count));
        expect(
          tester.getTopLeft(grid).dy - tester.getBottomLeft(body).dy,
          closeTo(10, 0.01),
        );
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
