class ImportedInterfaceFont {
  const ImportedInterfaceFont._(this.id, this.digest, this.name);

  final String id;
  final String digest;
  final String name;

  String get family => 'InkPaperImported_$digest';

  static final _fileName = RegExp(
    r'^font-([a-f0-9]{64})_((?:[a-zA-Z0-9_.!~*\x27()-]|%[0-9a-fA-F]{2}){1,170})\.(?:ttf|otf)$',
  );

  static ImportedInterfaceFont? parse(Object? value) {
    if (value is! String) {
      return null;
    }
    final match = _fileName.firstMatch(value);
    if (match == null || match.end != value.length) {
      return null;
    }
    try {
      final name = Uri.decodeComponent(match[2]!);
      return ImportedInterfaceFont._(value, match[1]!, name);
    } on FormatException {
      return null;
    }
  }
}
