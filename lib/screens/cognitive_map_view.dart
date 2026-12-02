import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:inkpaper/models/cognitive_map_models.dart';
import 'package:inkpaper/providers/app_provider.dart';
import 'package:inkpaper/screens/cognitive_map_screen.dart';
import 'package:inkpaper/screens/note_detail_screen.dart';
import 'package:inkpaper/services/cognitive_map_engine.dart';
import 'package:inkpaper/services/cognitive_map_repository.dart';
import 'package:inkpaper/services/database_service.dart';
import 'package:provider/provider.dart';

CognitiveMapData _buildMap(
  (List<CognitiveMapNote>, CognitiveMapData?) input,
) =>
    buildCognitiveMap(input.$1, previous: input.$2);

/// Owns the data source for one visit to the map.
class CognitiveMapView extends StatefulWidget {
  const CognitiveMapView({super.key});

  @override
  State<CognitiveMapView> createState() => _CognitiveMapViewState();
}

class _CognitiveMapViewState extends State<CognitiveMapView> {
  late final AppProvider _provider;
  late final CognitiveMapRepository _repository;
  late int _revision;
  var _pendingDeleteIds = const <String>{};

  @override
  void initState() {
    super.initState();
    _provider = context.read<AppProvider>();
    _revision = DatabaseService.notesRevision;
    _pendingDeleteIds = _provider.pendingDeletedNoteIds;
    _repository = CognitiveMapRepository(
      databaseService: _provider.databaseService,
      pendingDeleteIds: () => _provider.pendingDeletedNoteIds,
      build: (notes, previous) => compute(_buildMap, (notes, previous)),
    );
    _provider.addListener(_onNotesChanged);
  }

  void _onNotesChanged() {
    final revision = DatabaseService.notesRevision;
    final pending = _provider.pendingDeletedNoteIds;
    final changed = revision != _revision;
    if (!changed && setEquals(_pendingDeleteIds, pending)) {
      return;
    }
    _revision = revision;
    _pendingDeleteIds = pending;
    _repository.invalidate(rebuild: changed);
  }

  @override
  void dispose() {
    _provider.removeListener(_onNotesChanged);
    unawaited(_repository.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CognitiveMapScreen(
        source: _repository,
        loadNotes: _repository.loadOriginalNotes,
        orderNoteIds: _provider.databaseService.orderCognitiveMapNoteIds,
        onOpenNote: (note) {
          unawaited(
            Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => NoteDetailScreen(noteId: note.id),
              ),
            ),
          );
        },
      );
}
