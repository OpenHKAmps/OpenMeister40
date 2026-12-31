import 'legacy_import.dart' show LegacyFolder;

const supportsLegacyImport = false;

Future<LegacyFolder> openLegacyFolder(String path, String extension) =>
    throw UnsupportedError('Catalog folder import requires a native app.');
