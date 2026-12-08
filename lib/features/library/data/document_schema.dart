import 'package:sqflite/sqflite.dart';

import 'saved_document.dart';
import 'turkish_text.dart';

const documentDatabaseVersion = 17;

const createDeviceVoicePreferenceSql = '''
CREATE TABLE device_voice_preference (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  voice_key TEXT NOT NULL
)
''';

const createInstallationSettingsSql = '''
CREATE TABLE IF NOT EXISTS installation_settings (
  key TEXT PRIMARY KEY,
  value INTEGER NOT NULL
)
''';

String normalizeCategoryName(String name) => normalizeTurkishCase(name.trim());

const createCategoriesSql = '''
CREATE TABLE categories (
  id TEXT PRIMARY KEY,
  label TEXT NOT NULL,
  normalized_label TEXT NOT NULL UNIQUE
)
''';

Future<void> createCategories(DatabaseExecutor database) async {
  await database.execute(createCategoriesSql);
  await ensureBuiltInCategories(database);
  final legacy = await database.rawQuery(
    'SELECT DISTINCT category FROM documents WHERE category NOT IN (SELECT id FROM categories)',
  );
  for (final row in legacy) {
    final id = row['category'] as String;
    var label = id.trim().isEmpty ? 'Eski kategori' : id.trim();
    var suffix = 1;
    final base = label;
    while ((await database.query(
      'categories',
      columns: ['id'],
      where: 'normalized_label = ?',
      whereArgs: [normalizeCategoryName(label)],
    )).isNotEmpty) {
      label = '$base (${suffix++})';
    }
    await database.insert('categories', {
      'id': id,
      'label': label,
      'normalized_label': normalizeCategoryName(label),
    });
  }
  await database.execute('''
    CREATE TRIGGER validate_document_category_insert
    BEFORE INSERT ON documents
    WHEN NOT EXISTS (SELECT 1 FROM categories WHERE id = NEW.category)
    BEGIN SELECT RAISE(ABORT, 'Invalid category'); END
  ''');
  await database.execute('''
    CREATE TRIGGER validate_document_category_update
    BEFORE UPDATE OF category ON documents
    WHEN NOT EXISTS (SELECT 1 FROM categories WHERE id = NEW.category)
    BEGIN SELECT RAISE(ABORT, 'Invalid category'); END
  ''');
  await database.execute('''
    CREATE TRIGGER prevent_referenced_category_delete
    BEFORE DELETE ON categories
    WHEN EXISTS (SELECT 1 FROM documents WHERE category = OLD.id)
    BEGIN SELECT RAISE(ABORT, 'Category is in use'); END
  ''');
}

Future<void> ensureBuiltInCategories(DatabaseExecutor database) async {
  for (final category in DocumentCategory.values) {
    final existing = await database.query(
      'categories',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [category.name],
    );
    if (existing.isEmpty) {
      await database.insert('categories', {
        'id': category.name,
        'label': category.label,
        'normalized_label': normalizeCategoryName(category.label),
      });
    }
  }
}

const createDocumentsSql = '''
CREATE TABLE documents (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  title TEXT NOT NULL,
  category TEXT NOT NULL,
  created_at INTEGER NOT NULL
)
''';

const createPagesSql = '''
CREATE TABLE pages (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  document_id INTEGER NOT NULL,
  position INTEGER NOT NULL CHECK (position >= 0),
  text TEXT NOT NULL,
  FOREIGN KEY (document_id) REFERENCES documents(id) ON DELETE CASCADE,
  UNIQUE (document_id, position)
)
''';

const createPageOcrLayoutSql = '''
CREATE TABLE page_ocr_layout (
  page_id INTEGER PRIMARY KEY,
  image_width INTEGER NOT NULL CHECK (image_width > 0),
  image_height INTEGER NOT NULL CHECK (image_height > 0),
  source_text TEXT NOT NULL,
  mapped_text TEXT,
  lines_json TEXT NOT NULL,
  FOREIGN KEY (page_id) REFERENCES pages(id) ON DELETE CASCADE
)
''';

const invalidatePageOcrMappingSql = '''
CREATE TRIGGER invalidate_page_ocr_mapping
AFTER UPDATE OF text ON pages
WHEN OLD.text != NEW.text
BEGIN
  UPDATE page_ocr_layout SET mapped_text = NULL WHERE page_id = OLD.id;
END
''';

const createDocumentHeaderDecisionsSql = '''
CREATE TABLE document_header_decisions (
  document_id INTEGER NOT NULL,
  candidate_key TEXT NOT NULL,
  kind TEXT NOT NULL,
  label TEXT NOT NULL,
  excluded INTEGER NOT NULL CHECK (excluded IN (0, 1)),
  PRIMARY KEY (document_id, candidate_key),
  FOREIGN KEY (document_id) REFERENCES documents(id) ON DELETE CASCADE
)
''';

const createReadingPositionsSql = '''
CREATE TABLE reading_positions (
  document_id INTEGER PRIMARY KEY,
  page_id INTEGER NOT NULL,
  sentence_index INTEGER NOT NULL CHECK (sentence_index >= 0),
  page_text TEXT NOT NULL,
  FOREIGN KEY (document_id) REFERENCES documents(id) ON DELETE CASCADE,
  FOREIGN KEY (page_id) REFERENCES pages(id) ON DELETE CASCADE
)
''';

const invalidateReadingPositionSql = '''
CREATE TRIGGER invalidate_reading_position
AFTER UPDATE OF text ON pages
WHEN OLD.text != NEW.text
BEGIN
  DELETE FROM reading_positions WHERE page_id = OLD.id;
END
''';

const createBookmarksSql = '''
CREATE TABLE bookmarks (
  document_id INTEGER PRIMARY KEY,
  page_id INTEGER NOT NULL,
  sentence_index INTEGER NOT NULL CHECK (sentence_index >= 0),
  page_text TEXT NOT NULL,
  FOREIGN KEY (document_id) REFERENCES documents(id) ON DELETE CASCADE,
  FOREIGN KEY (page_id) REFERENCES pages(id) ON DELETE CASCADE
)
''';

const resetBookmarkOnEditSql = '''
CREATE TRIGGER reset_bookmark_on_edit
AFTER UPDATE OF text ON pages
WHEN OLD.text != NEW.text
BEGIN
  UPDATE bookmarks SET sentence_index = 0, page_text = NEW.text
  WHERE page_id = OLD.id;
END
''';

const createReadingPreferencesSql = '''
CREATE TABLE reading_preferences (
  id INTEGER PRIMARY KEY CHECK (id = 1),
  speed TEXT NOT NULL,
  auto_next_page INTEGER NOT NULL
)
''';

const renameLegacyDocumentsSql = 'ALTER TABLE documents RENAME TO documents_v1';

const copyLegacyDocumentsSql = '''
INSERT INTO documents (id, title, category, created_at)
SELECT id, title, category, created_at FROM documents_v1
''';

const copyLegacyPagesSql = '''
INSERT INTO pages (document_id, position, text)
SELECT id, 0, text FROM documents_v1
''';

const dropLegacyDocumentsSql = 'DROP TABLE documents_v1';

Future<void> configureDocumentDatabase(Database database) async {
  // This must be enabled before the creation/upgrade transaction begins.
  await database.execute('PRAGMA foreign_keys = ON');
}

Future<void> createDocumentSchema(Database database, int version) async {
  await database.execute(createDocumentsSql);
  await database.execute(createPagesSql);
  if (version >= 16) {
    await database.execute(createPageOcrLayoutSql);
    await database.execute(invalidatePageOcrMappingSql);
    await database.execute(createDocumentHeaderDecisionsSql);
  }
  await database.execute(createReadingPositionsSql);
  await database.execute(invalidateReadingPositionSql);
  await database.execute(createReadingPreferencesSql);
  await database.execute(addFollowSentenceSql);
  await database.execute(addReadingTextSizeSql);
  await createCategories(database);
  await database.execute(addReadingTextAlignmentSql);
  await database.execute(addReadingLineSpacingSql);
  await database.execute(addReadingPageViewSql);
  await database.execute(addPageAnimationEnabledSql);
  await database.execute(addPageAnimationEffectSql);
  await database.execute(addBookmarkShapeSql);
  await database.execute(addBookmarkColorSql);
  await database.execute(addThemeModeSql);
  await database.execute(addThemePaletteSql);
  await database.execute(createBookmarksSql);
  await database.execute(resetBookmarkOnEditSql);
  await database.execute(createInstallationSettingsSql);
  if (version >= 17) {
    await database.execute(createDeviceVoicePreferenceSql);
  }
  await database.insert('installation_settings', {
    'key': 'welcome_guide_pending',
    'value': 1,
  });
}

const addFollowSentenceSql =
    'ALTER TABLE reading_preferences ADD COLUMN follow_sentence INTEGER NOT NULL DEFAULT 0';

const addReadingTextSizeSql =
    "ALTER TABLE reading_preferences ADD COLUMN text_size TEXT NOT NULL DEFAULT 'normal'";

const addReadingTextAlignmentSql =
    "ALTER TABLE reading_preferences ADD COLUMN text_alignment TEXT NOT NULL DEFAULT 'start'";

const addReadingLineSpacingSql =
    "ALTER TABLE reading_preferences ADD COLUMN line_spacing TEXT NOT NULL DEFAULT 'normal'";

const addReadingPageViewSql =
    "ALTER TABLE reading_preferences ADD COLUMN page_view TEXT NOT NULL DEFAULT 'plain'";

const addPageAnimationEnabledSql =
    'ALTER TABLE reading_preferences ADD COLUMN page_animation_enabled INTEGER NOT NULL DEFAULT 0';
const addPageAnimationEffectSql =
    "ALTER TABLE reading_preferences ADD COLUMN page_animation_effect TEXT NOT NULL DEFAULT 'fade'";
const addBookmarkShapeSql =
    "ALTER TABLE reading_preferences ADD COLUMN bookmark_shape TEXT NOT NULL DEFAULT 'ribbon'";
const addBookmarkColorSql =
    "ALTER TABLE reading_preferences ADD COLUMN bookmark_color TEXT NOT NULL DEFAULT 'red'";
const addThemeModeSql =
    "ALTER TABLE reading_preferences ADD COLUMN theme_mode TEXT NOT NULL DEFAULT 'system'";
const addThemePaletteSql =
    "ALTER TABLE reading_preferences ADD COLUMN theme_palette TEXT NOT NULL DEFAULT 'turquoise'";

Future<void> upgradeDocumentSchema(
  Database database,
  int oldVersion,
  int newVersion,
) async {
  if (oldVersion < 2 && newVersion >= 2) {
    // sqflite already runs onUpgrade inside a transaction. Do not nest one.
    await database.execute(renameLegacyDocumentsSql);
    await database.execute(createDocumentsSql);
    await database.execute(createPagesSql);
    await database.execute(copyLegacyDocumentsSql);
    await database.execute(copyLegacyPagesSql);
    await database.execute(dropLegacyDocumentsSql);
  }
  if (oldVersion < 3 && newVersion >= 3) {
    await database.execute(createReadingPositionsSql);
    await database.execute(invalidateReadingPositionSql);
  }
  if (oldVersion < 4 && newVersion >= 4) {
    await database.execute(createReadingPreferencesSql);
  }
  if (oldVersion < 5 && newVersion >= 5) {
    await database.execute(addFollowSentenceSql);
  }
  if (oldVersion < 6 && newVersion >= 6) {
    await database.execute(addReadingTextSizeSql);
  }
  if (oldVersion < 7 && newVersion >= 7) {
    await createCategories(database);
  }
  if (oldVersion < 8 && newVersion >= 8) {
    await database.execute(addReadingTextAlignmentSql);
  }
  if (oldVersion < 9 && newVersion >= 9) {
    await database.execute(addReadingLineSpacingSql);
  }
  if (oldVersion < 10 && newVersion >= 10) {
    await database.execute(createBookmarksSql);
    await database.execute(resetBookmarkOnEditSql);
  }
  if (oldVersion < 11 && newVersion >= 11) {
    await database.execute(addReadingPageViewSql);
  }
  if (oldVersion < 12 && newVersion >= 12) {
    await database.execute(addPageAnimationEnabledSql);
    await database.execute(addPageAnimationEffectSql);
  }
  if (oldVersion < 13 && newVersion >= 13) {
    await database.execute(addBookmarkShapeSql);
    await database.execute(addBookmarkColorSql);
  }
  if (oldVersion < 14 && newVersion >= 14) {
    await database.execute(addThemeModeSql);
    await database.execute(addThemePaletteSql);
  }
  if (oldVersion < 15 && newVersion >= 15) {
    await database.execute(createInstallationSettingsSql);
  }
  if (oldVersion < 16 && newVersion >= 16) {
    await database.execute(createPageOcrLayoutSql);
    await database.execute(invalidatePageOcrMappingSql);
    await database.execute(createDocumentHeaderDecisionsSql);
  }
  if (oldVersion < 17 && newVersion >= 17) {
    await database.execute(createDeviceVoicePreferenceSql);
  }
}
