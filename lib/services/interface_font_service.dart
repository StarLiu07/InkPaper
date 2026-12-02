import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:inkpaper/models/imported_interface_font.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class InterfaceFontService {
  InterfaceFontService({Future<Directory> Function()? supportDirectory})
      : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  static final instance = InterfaceFontService();
  static const maxFileSize = 48 * 1024 * 1024;
  final Future<Directory> Function() _supportDirectory;
  final _loaded = <String, Future<void>>{};

  Future<Directory> _directory() async =>
      Directory(p.join((await _supportDirectory()).path, 'interface_fonts'));

  Future<List<ImportedInterfaceFont>> list() async {
    final directory = await _directory();
    if (!await directory.exists()) {
      return [];
    }
    final fonts = <ImportedInterfaceFont>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is File) {
        final font = ImportedInterfaceFont.parse(p.basename(entry.path));
        if (font != null) {
          fonts.add(font);
        }
      }
    }
    return fonts..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<ImportedInterfaceFont> importFile(File source, String fileName) async {
    final extension = p.extension(fileName).toLowerCase();
    if (extension != '.ttf' && extension != '.otf') {
      throw const FormatException('Expected a TTF or OTF font');
    }
    final bytes = await _read(source);
    final hash = await compute(_validateAndHash, bytes);
    final name = p.basenameWithoutExtension(fileName).trim();
    final label = StringBuffer();
    for (final rune in name.runes) {
      final encoded = Uri.encodeComponent(String.fromCharCode(rune));
      if (label.length + encoded.length > 170) {
        break;
      }
      label.write(encoded);
    }
    if (label.isEmpty) {
      label.write('Font');
    }
    final candidate =
        ImportedInterfaceFont.parse('font-${hash}_$label$extension')!;
    final existing = (await list()).where((font) => font.digest == hash);
    final font = existing.firstOrNull ?? candidate;
    await _register(font, bytes);
    if (existing.isEmpty) {
      final directory = await _directory();
      await directory.create(recursive: true);
      final target = File(p.join(directory.path, font.id));
      final staging = await directory.createTemp('import-');
      try {
        final temporary = File(p.join(staging.path, 'font'));
        await temporary.writeAsBytes(bytes);
        await temporary.rename(target.path);
      } finally {
        await staging.delete(recursive: true);
      }
    }
    return font;
  }

  Future<void> prepare(String id) async {
    final font = ImportedInterfaceFont.parse(id);
    if (font == null) {
      return;
    }
    final pending = _loaded[font.family];
    if (pending != null) {
      return pending;
    }
    final directory = await _directory();
    final bytes = await _read(File(p.join(directory.path, font.id)));
    if (await compute(_validateAndHash, bytes) != font.digest) {
      throw const FormatException('Font file changed');
    }
    await _register(font, bytes);
  }

  Future<void> _register(ImportedInterfaceFont font, Uint8List bytes) async {
    final pending = _loaded.putIfAbsent(
      font.family,
      () => ui.loadFontFromList(bytes, fontFamily: font.family),
    );
    try {
      await pending;
    } on Object {
      _loaded.removeWhere((family, _) => family == font.family);
      rethrow;
    }
  }

  Future<Uint8List> _read(File file) async {
    final size = await file.length();
    if (size > maxFileSize) {
      throw const FormatException('Font is too large');
    }
    return file.readAsBytes();
  }
}

String _validateAndHash(Uint8List bytes) {
  if (bytes.length < 12 || bytes.length > InterfaceFontService.maxFileSize) {
    throw const FormatException('Invalid font size');
  }
  final data = ByteData.sublistView(bytes);
  final signature = data.getUint32(0);
  if (signature != 0x00010000 && signature != 0x4f54544f) {
    throw const FormatException('Unsupported font format');
  }
  final tables = data.getUint16(4);
  if (12 + tables * 16 > data.lengthInBytes) {
    throw const FormatException('Truncated font directory');
  }
  final requiredTags = {0x636d6170, 0x68656164, 0x6d617870}; // cmap, head, maxp
  for (var index = 0; index < tables; index++) {
    final entry = 12 + 16 * index;
    final offset = data.getUint32(entry + 8);
    final length = data.getUint32(entry + 12);
    if (offset + length > data.lengthInBytes) {
      throw const FormatException('Truncated font table');
    }
    if (length > 0) {
      requiredTags.remove(data.getUint32(entry));
    }
  }
  if (requiredTags.isNotEmpty) {
    throw const FormatException('Missing font tables');
  }
  return sha256.convert(bytes).toString();
}
