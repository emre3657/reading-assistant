import 'package:sqflite/sqflite.dart';

import '../../listening/services/sentence_splitter.dart';
import 'backup_data.dart';
import 'document_page.dart';
import 'page_ocr_layout.dart';
import 'document_schema.dart';
import 'reading_position.dart';
import 'saved_document.dart';

class DuplicateCategoryException implements Exception {
  const DuplicateCategoryException();
}

enum CategoryDeletionProblem { lastCategory, missingCategory, invalidTarget }

class CategoryDeletionException implements Exception {
  const CategoryDeletionException(this.problem);
  final CategoryDeletionProblem problem;
}

class DocumentStore {
  /// An injected opener must return an already configured current database.
  DocumentStore({this.databaseOpener});

  static final instance = DocumentStore();

  final Future<Database> Function()? databaseOpener;
  Future<Database>? _databaseFuture;
  static Future<void> _positionTail = Future.value();

  Future<T> _queuePosition<T>(Future<T> Function() action) {
    final result = _positionTail.then((_) => action());
    _positionTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  /// Serializes position reads, writes and completion so older writes cannot
  /// overwrite a newer sentence or a completion.
  Future<void> saveReadingPosition({
    required int documentId,
    required int pageId,
    required int sentenceIndex,
    required String pageText,
  }) => _queuePosition(() async {
    if (sentenceIndex < 0) throw ArgumentError.value(sentenceIndex);
    final database = await _database;
    await database.transaction((txn) async {
      final page = await txn.query(
        'pages',
        columns: ['id'],
        where: 'document_id = ? AND id = ? AND text = ?',
        whereArgs: [documentId, pageId, pageText],
      );
      if (page.isEmpty) {
        throw StateError('Reading position page is missing or changed.');
      }
      final existing = await txn.query(
        'reading_positions',
        where: 'document_id = ?',
        whereArgs: [documentId],
      );
      final values = {
        'document_id': documentId,
        'page_id': pageId,
        'sentence_index': sentenceIndex,
        'page_text': pageText,
      };
      if (existing.isEmpty) {
        await txn.insert('reading_positions', values);
      } else if (existing.single['page_id'] != pageId ||
          existing.single['sentence_index'] != sentenceIndex ||
          existing.single['page_text'] != pageText) {
        await txn.update(
          'reading_positions',
          values,
          where: 'document_id = ?',
          whereArgs: [documentId],
        );
      }
    });
  });

  Future<ReadingPosition?> readingPosition(int documentId) =>
      _queuePosition(() async {
        final database = await _database;
        return database.transaction((txn) async {
          final rows = await txn.rawQuery(
            '''
            SELECT r.page_id, r.sentence_index, r.page_text,
                   p.id AS valid_page
            FROM reading_positions r
            LEFT JOIN pages p ON p.id = r.page_id
              AND p.document_id = r.document_id AND p.text = r.page_text
            WHERE r.document_id = ?
          ''',
            [documentId],
          );
          if (rows.isEmpty) return null;
          final row = rows.single;
          if (row['valid_page'] == null) {
            await txn.delete(
              'reading_positions',
              where: 'document_id = ?',
              whereArgs: [documentId],
            );
            return null;
          }
          return ReadingPosition(
            pageId: row['page_id'] as int,
            sentenceIndex: row['sentence_index'] as int,
            pageText: row['page_text'] as String,
          );
        });
      });

  Future<void> completeReadingPage({
    required int documentId,
    required int pageId,
  }) => _queuePosition(() async {
    final database = await _database;
    await database.rawDelete(
      '''
      DELETE FROM reading_positions
      WHERE document_id = ?
        AND ? = (
          SELECT id FROM pages WHERE document_id = ?
          ORDER BY position DESC, id DESC LIMIT 1
        )
    ''',
      [documentId, pageId, documentId],
    );
  });

  Future<ReadingPosition?> bookmark(int documentId) => _queuePosition(() async {
    final database = await _database;
    final rows = await database.rawQuery(
      '''
          SELECT b.page_id, b.sentence_index, b.page_text
          FROM bookmarks b
          JOIN pages p ON p.id = b.page_id AND p.document_id = b.document_id
            AND p.text = b.page_text
          WHERE b.document_id = ?
        ''',
      [documentId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return ReadingPosition(
      pageId: row['page_id'] as int,
      sentenceIndex: row['sentence_index'] as int,
      pageText: row['page_text'] as String,
    );
  });

  Future<void> saveBookmark({
    required int documentId,
    required int pageId,
    required int sentenceIndex,
    required String pageText,
  }) => _queuePosition(() async {
    final sentences = splitSentences(pageText);
    if (sentenceIndex < 0 ||
        (sentences.isEmpty
            ? sentenceIndex != 0
            : sentenceIndex >= sentences.length)) {
      throw ArgumentError.value(sentenceIndex);
    }
    final database = await _database;
    await database.transaction((txn) async {
      final page = await txn.query(
        'pages',
        columns: ['id'],
        where: 'document_id = ? AND id = ? AND text = ?',
        whereArgs: [documentId, pageId, pageText],
      );
      if (page.isEmpty) {
        throw StateError('Bookmark page is missing or changed.');
      }
      await txn.insert('bookmarks', {
        'document_id': documentId,
        'page_id': pageId,
        'sentence_index': sentenceIndex,
        'page_text': pageText,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  });

  Future<void> removeBookmark(int documentId) => _queuePosition(() async {
    final database = await _database;
    await database.delete(
      'bookmarks',
      where: 'document_id = ?',
      whereArgs: [documentId],
    );
  });

  Future<Database> get _database => _databaseFuture ??= _open();

  Future<BackupData> backupSnapshot() => _queuePosition(() async {
    final database = await _database;
    final tables = await database.transaction((txn) async {
      final tables = <String, List<Map<String, Object?>>>{};
      for (final name in backupColumns.keys) {
        tables[name] = [
          for (final row in await txn.query(name)) Map<String, Object?>.of(row),
        ];
      }
      return tables;
    });
    return validateBackupTables(tables);
  });

  Future<void> restoreBackup(BackupData backup) => _queuePosition(() async {
    final database = await _database;
    await database.transaction((txn) async {
      await txn.delete('documents');
      await txn.delete('categories');
      await txn.delete('reading_preferences');
      for (final table in backupColumns.keys) {
        for (final row in backup.tables[table]!) {
          await txn.insert(table, row);
        }
      }
    });
  });

  Future<Map<String, Object?>?> loadReadingPreferences() async {
    final database = await _database;
    final rows = await database.query('reading_preferences', where: 'id = 1');
    return rows.isEmpty ? null : rows.single;
  }

  Future<String?> loadDeviceVoice() async {
    final database = await _database;
    final rows = await database.query(
      'device_voice_preference',
      where: 'id = 1',
    );
    return rows.isEmpty ? null : rows.single['voice_key'] as String;
  }

  Future<void> saveDeviceVoice(String? voiceKey) async {
    final database = await _database;
    if (voiceKey == null) {
      await database.delete('device_voice_preference', where: 'id = 1');
    } else {
      await database.insert('device_voice_preference', {
        'id': 1,
        'voice_key': voiceKey,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<bool> hasCompletedIntro() async {
    final database = await _database;
    final rows = await database.query(
      'installation_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['intro_completed'],
    );
    return rows.isNotEmpty && rows.single['value'] == 1;
  }

  Future<void> completeIntro() async {
    final database = await _database;
    await database.insert('installation_settings', {
      'key': 'intro_completed',
      'value': 1,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<bool> isWelcomeGuidePending() async {
    final database = await _database;
    final rows = await database.query(
      'installation_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['welcome_guide_pending'],
    );
    return rows.isNotEmpty && rows.single['value'] == 1;
  }

  Future<void> completeWelcomeGuide() async {
    final database = await _database;
    await database.update(
      'installation_settings',
      {'value': 0},
      where: 'key = ?',
      whereArgs: ['welcome_guide_pending'],
    );
  }

  Future<void> saveReadingPreferences({
    required String speed,
    required bool autoNextPage,
    required bool followSentence,
    required String textSize,
    required String textAlignment,
    required String lineSpacing,
    String pageView = 'plain',
    bool pageAnimationEnabled = false,
    String pageAnimationEffect = 'fade',
    String bookmarkShape = 'ribbon',
    String bookmarkColor = 'red',
    String themeMode = 'system',
    String themePalette = 'turquoise',
  }) async {
    final database = await _database;
    await database.insert('reading_preferences', {
      'id': 1,
      'speed': speed,
      'auto_next_page': autoNextPage ? 1 : 0,
      'follow_sentence': followSentence ? 1 : 0,
      'text_size': textSize,
      'text_alignment': textAlignment,
      'line_spacing': lineSpacing,
      'page_view': pageView,
      'page_animation_enabled': pageAnimationEnabled ? 1 : 0,
      'page_animation_effect': pageAnimationEffect,
      'bookmark_shape': bookmarkShape,
      'bookmark_color': bookmarkColor,
      'theme_mode': themeMode,
      'theme_palette': themePalette,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Database> _open() async {
    try {
      final opener = databaseOpener;
      if (opener != null) return await opener();
      return await openDatabase(
        'reading_assistant.db',
        version: documentDatabaseVersion,
        onConfigure: configureDocumentDatabase,
        onCreate: createDocumentSchema,
        onUpgrade: upgradeDocumentSchema,
      );
    } catch (_) {
      _databaseFuture = null;
      rethrow;
    }
  }

  Future<List<DocumentCategory>> categories() async {
    final database = await _database;
    final rows = await database.query('categories', orderBy: 'rowid');
    return [
      for (final row in rows)
        DocumentCategory(row['id'] as String, row['label'] as String),
    ];
  }

  Future<int> categoryDocumentCount(DocumentCategory category) async {
    final database = await _database;
    final rows = await database.rawQuery(
      'SELECT COUNT(*) AS count FROM documents WHERE category = ?',
      [category.name],
    );
    return rows.single['count'] as int;
  }

  Future<void> deleteCategory(
    DocumentCategory category, {
    DocumentCategory? target,
  }) async {
    final database = await _database;
    await database.transaction((txn) async {
      final categories = await txn.query('categories', columns: ['id']);
      final ids = categories.map((row) => row['id'] as String).toSet();
      if (!ids.contains(category.name)) {
        throw const CategoryDeletionException(
          CategoryDeletionProblem.missingCategory,
        );
      }
      if (ids.length <= 1) {
        throw const CategoryDeletionException(
          CategoryDeletionProblem.lastCategory,
        );
      }
      final count =
          (await txn.rawQuery(
                'SELECT COUNT(*) AS count FROM documents WHERE category = ?',
                [category.name],
              )).single['count']
              as int;
      if ((target == null && count > 0) ||
          (target != null &&
              (target == category || !ids.contains(target.name)))) {
        throw const CategoryDeletionException(
          CategoryDeletionProblem.invalidTarget,
        );
      }
      if (target != null) {
        await txn.update(
          'documents',
          {'category': target.name},
          where: 'category = ?',
          whereArgs: [category.name],
        );
      }
      final deleted = await txn.delete(
        'categories',
        where: 'id = ?',
        whereArgs: [category.name],
      );
      if (deleted != 1) throw StateError('Category deletion failed.');
    });
  }

  Future<DocumentCategory> createCategory(String name) async {
    final label = name.trim();
    if (label.isEmpty) throw ArgumentError('Category name is empty.');
    final database = await _database;
    return database.transaction((txn) async {
      final normalized = normalizeCategoryName(label);
      if ((await txn.query(
        'categories',
        columns: ['id'],
        where: 'normalized_label = ?',
        whereArgs: [normalized],
      )).isNotEmpty) {
        throw const DuplicateCategoryException();
      }
      final random = await txn.rawQuery(
        'SELECT lower(hex(randomblob(16))) AS id',
      );
      final category = DocumentCategory('custom_${random.single['id']}', label);
      await txn.insert('categories', {
        'id': category.name,
        'label': label,
        'normalized_label': normalized,
      });
      return category;
    });
  }

  Future<DocumentCategory> renameCategory(
    DocumentCategory category,
    String name,
  ) async {
    final label = name.trim();
    if (label.isEmpty) throw ArgumentError('Category name is empty.');
    final database = await _database;
    return database.transaction((txn) async {
      final normalized = normalizeCategoryName(label);
      if ((await txn.query(
        'categories',
        columns: ['id'],
        where: 'normalized_label = ? AND id != ?',
        whereArgs: [normalized, category.name],
      )).isNotEmpty) {
        throw const DuplicateCategoryException();
      }
      final count = await txn.update(
        'categories',
        {'label': label, 'normalized_label': normalized},
        where: 'id = ?',
        whereArgs: [category.name],
      );
      if (count != 1) throw StateError('Category not found.');
      return DocumentCategory(category.name, label);
    });
  }

  Future<int> save({
    required String title,
    required DocumentCategory category,
    required String text,
    PageOcrLayout? ocrLayout,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || text.trim().isEmpty) {
      throw ArgumentError('Title and text must not be empty.');
    }
    final database = await _database;
    // Metadata and the first page must either both exist or neither exist.
    return database.transaction((transaction) async {
      final id = await transaction.insert('documents', {
        'title': cleanTitle,
        'category': category.name,
        'created_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      });
      final pageId = await transaction.insert('pages', {
        'document_id': id,
        'position': 0,
        'text': text,
      });
      if (ocrLayout != null) {
        await transaction.insert(
          'page_ocr_layout',
          ocrLayout.toDatabaseMap(pageId),
        );
      }
      return id;
    });
  }

  Future<int> savePages({
    required String title,
    required DocumentCategory category,
    required List<String> texts,
    List<PageOcrLayout?>? ocrLayouts,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty ||
        texts.isEmpty ||
        texts.any((t) => t.trim().isEmpty) ||
        (ocrLayouts != null && ocrLayouts.length != texts.length)) {
      throw ArgumentError('Title and page texts must not be empty.');
    }
    final database = await _database;
    return database.transaction((txn) async {
      final id = await txn.insert('documents', {
        'title': cleanTitle,
        'category': category.name,
        'created_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      });
      for (var i = 0; i < texts.length; i++) {
        final pageId = await txn.insert('pages', {
          'document_id': id,
          'position': i,
          'text': texts[i],
        });
        final ocrLayout = ocrLayouts?[i];
        if (ocrLayout != null) {
          await txn.insert('page_ocr_layout', ocrLayout.toDatabaseMap(pageId));
        }
      }
      return id;
    });
  }

  Future<void> appendPages({
    required int documentId,
    required List<String> texts,
    List<PageOcrLayout?>? ocrLayouts,
  }) async {
    if (texts.isEmpty ||
        texts.any((t) => t.trim().isEmpty) ||
        (ocrLayouts != null && ocrLayouts.length != texts.length)) {
      throw ArgumentError('Page texts must not be empty.');
    }
    final database = await _database;
    await database.transaction((txn) async {
      final owner = await txn.query(
        'documents',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [documentId],
      );
      if (owner.isEmpty) throw StateError('Document not found.');
      final rows = await txn.rawQuery(
        'SELECT COALESCE(MAX(position), -1) + 1 AS next_position FROM pages WHERE document_id = ?',
        [documentId],
      );
      final position = rows.single['next_position'] as int;
      for (var i = 0; i < texts.length; i++) {
        final pageId = await txn.insert('pages', {
          'document_id': documentId,
          'position': position + i,
          'text': texts[i],
        });
        final ocrLayout = ocrLayouts?[i];
        if (ocrLayout != null) {
          await txn.insert('page_ocr_layout', ocrLayout.toDatabaseMap(pageId));
        }
      }
    });
  }

  /// Legacy combined update retained for compatibility. New editors use
  /// updateDetails and updatePageText separately.
  Future<bool> update({
    required int id,
    required String title,
    required DocumentCategory category,
    required String text,
  }) => _queuePosition(() async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || text.trim().isEmpty) {
      throw ArgumentError('Title and text must not be empty.');
    }
    final database = await _database;
    return database.transaction((transaction) async {
      final documents = await transaction.query(
        'documents',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (documents.isEmpty) return false;

      final pages = await transaction.query(
        'pages',
        columns: ['id'],
        where: 'document_id = ?',
        whereArgs: [id],
      );
      if (pages.length != 1) {
        // Never silently overwrite a multi-page document through the old UI.
        throw StateError('Single-page update requires exactly one page.');
      }
      await transaction.update(
        'documents',
        {'title': cleanTitle, 'category': category.name},
        where: 'id = ?',
        whereArgs: [id],
      );
      final updated = await transaction.update(
        'pages',
        {'text': text},
        where: 'id = ?',
        whereArgs: [pages.single['id']],
      );
      if (updated != 1) throw StateError('Page update failed.');
      return true;
    });
  });

  /// Changes content metadata without writing to any page.
  Future<bool> updateDetails({
    required int id,
    required String title,
    required DocumentCategory category,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('Title must contain between 1 and 120 characters.');
    }
    final database = await _database;
    return await database.update(
          'documents',
          {'title': cleanTitle, 'category': category.name},
          where: 'id = ?',
          whereArgs: [id],
        ) >
        0;
  }

  /// Changes one page only; stale reader metadata can never overwrite details.
  Future<bool> updatePageText({
    required int documentId,
    required int pageId,
    required String text,
  }) => _queuePosition(() async {
    if (text.trim().isEmpty) {
      throw ArgumentError('Page text must not be empty.');
    }
    final database = await _database;
    return await database.update(
          'pages',
          {'text': text},
          where: 'id = ? AND document_id = ?',
          whereArgs: [pageId, documentId],
        ) >
        0;
  });

  /// Foreign-key cascade removes every page belonging to this document.
  Future<bool> delete(int id) async {
    final database = await _database;
    return await database.delete(
          'documents',
          where: 'id = ?',
          whereArgs: [id],
        ) >
        0;
  }

  Future<int> deleteDocuments(Set<int> ids) => _queuePosition(() async {
    if (ids.isEmpty) throw ArgumentError('No documents selected.');
    final database = await _database;
    return database.transaction((txn) async {
      var count = 0;
      for (final id in ids) {
        final deleted = await txn.delete(
          'documents',
          where: 'id = ?',
          whereArgs: [id],
        );
        if (deleted != 1) throw StateError('Document not found.');
        count += deleted;
      }
      return count;
    });
  });

  /// Lists content metadata with the first page as a preview adapter.
  Future<List<SavedDocument>> list() async {
    final database = await _database;
    final rows = await database.rawQuery('''
      SELECT d.id, d.title, d.category, c.label AS category_label, d.created_at,
        COALESCE((
          SELECT p.text FROM pages p
          WHERE p.document_id = d.id
          ORDER BY p.position, p.id LIMIT 1
        ), '') AS text
      FROM documents d
      JOIN categories c ON c.id = d.category
      ORDER BY d.created_at DESC, d.id DESC
    ''');
    return rows.map(SavedDocument.fromMap).toList(growable: false);
  }

  Future<SavedDocument?> getDocument(int id) async {
    final database = await _database;
    final rows = await database.rawQuery(
      '''
      SELECT d.id, d.title, d.category, c.label AS category_label, d.created_at,
        COALESCE((
          SELECT p.text FROM pages p WHERE p.document_id = d.id
          ORDER BY p.position, p.id LIMIT 1
        ), '') AS text
      FROM documents d JOIN categories c ON c.id = d.category WHERE d.id = ?
    ''',
      [id],
    );
    return rows.isEmpty ? null : SavedDocument.fromMap(rows.single);
  }

  /// Appends to this content, never creating a separate document.
  Future<DocumentPage> appendPage({
    required int documentId,
    required String text,
    PageOcrLayout? ocrLayout,
  }) async {
    if (text.trim().isEmpty) {
      throw ArgumentError('Page text must not be empty.');
    }
    final database = await _database;
    return database.transaction((transaction) async {
      final owner = await transaction.query(
        'documents',
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [documentId],
      );
      if (owner.isEmpty) throw StateError('Document not found.');
      final rows = await transaction.rawQuery(
        'SELECT COALESCE(MAX(position), -1) + 1 AS next_position '
        'FROM pages WHERE document_id = ?',
        [documentId],
      );
      final position = rows.single['next_position'] as int;
      final id = await transaction.insert('pages', {
        'document_id': documentId,
        'position': position,
        'text': text,
      });
      if (ocrLayout != null) {
        await transaction.insert(
          'page_ocr_layout',
          ocrLayout.toDatabaseMap(id),
        );
      }
      return DocumentPage(
        id: id,
        documentId: documentId,
        position: position,
        text: text,
        ocrLayout: ocrLayout,
      );
    });
  }

  /// Legacy combined operation; the page editor uses updatePageText instead.
  Future<bool> updatePage({
    required int documentId,
    required int pageId,
    required String title,
    required DocumentCategory category,
    required String text,
  }) => _queuePosition(() async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || text.trim().isEmpty) {
      throw ArgumentError('Title and text must not be empty.');
    }
    final database = await _database;
    return database.transaction((transaction) async {
      final page = await transaction.query(
        'pages',
        columns: ['id'],
        where: 'id = ? AND document_id = ?',
        whereArgs: [pageId, documentId],
      );
      if (page.isEmpty) return false;
      final count = await transaction.update(
        'documents',
        {'title': cleanTitle, 'category': category.name},
        where: 'id = ?',
        whereArgs: [documentId],
      );
      if (count != 1) throw StateError('Document update failed.');
      final updated = await transaction.update(
        'pages',
        {'text': text},
        where: 'id = ? AND document_id = ?',
        whereArgs: [pageId, documentId],
      );
      if (updated != 1) throw StateError('Page update failed.');
      return true;
    });
  });

  /// Removes only the selected page belonging to this content. Remaining
  /// positions stay stable; the UI numbers pages by their current list order.
  /// An empty content remains available for adding new pages.
  Future<bool> deletePage({
    required int documentId,
    required int pageId,
  }) async {
    final database = await _database;
    return await database.delete(
          'pages',
          where: 'id = ? AND document_id = ?',
          whereArgs: [pageId, documentId],
        ) >
        0;
  }

  Future<int> deletePages({
    required int documentId,
    required Set<int> pageIds,
  }) => _queuePosition(() async {
    if (pageIds.isEmpty) throw ArgumentError('No pages selected.');
    final database = await _database;
    return database.transaction((txn) async {
      var count = 0;
      for (final id in pageIds) {
        final deleted = await txn.delete(
          'pages',
          where: 'id = ? AND document_id = ?',
          whereArgs: [id, documentId],
        );
        if (deleted != 1) throw StateError('Page not found.');
        count += deleted;
      }
      return count;
    });
  });

  /// Saves a new page order for one content. [orderedPageIds] must contain
  /// every page of [documentId] exactly once. Returns false (and writes
  /// nothing) when the order and the 0..n-1 positions are already as given.
  ///
  /// Positions are first moved above the current maximum, so the unique
  /// (document_id, position) constraint never collides, then renumbered
  /// 0..n-1 (which also closes gaps left by deleted pages). Any failure rolls
  /// the whole transaction back.
  Future<bool> reorderPages({
    required int documentId,
    required List<int> orderedPageIds,
  }) async {
    final database = await _database;
    return database.transaction((transaction) async {
      final rows = await transaction.query(
        'pages',
        columns: ['id', 'position'],
        where: 'document_id = ?',
        whereArgs: [documentId],
        orderBy: 'position ASC, id ASC',
      );
      final currentIds = [for (final row in rows) row['id'] as int];

      if (orderedPageIds.length != currentIds.length ||
          orderedPageIds.toSet().length != orderedPageIds.length ||
          !currentIds.toSet().containsAll(orderedPageIds)) {
        throw ArgumentError(
          'Page ids must list every page of the document exactly once.',
        );
      }
      if (rows.isEmpty) return false;

      var unchanged = true;
      for (var i = 0; i < rows.length; i++) {
        if (currentIds[i] != orderedPageIds[i] || rows[i]['position'] != i) {
          unchanged = false;
          break;
        }
      }
      if (unchanged) return false;

      final maxPosition = rows
          .map((row) => row['position'] as int)
          .reduce((a, b) => a > b ? a : b);

      for (var i = 0; i < orderedPageIds.length; i++) {
        await transaction.update(
          'pages',
          {'position': maxPosition + 1 + i},
          where: 'id = ? AND document_id = ?',
          whereArgs: [orderedPageIds[i], documentId],
        );
      }
      for (var i = 0; i < orderedPageIds.length; i++) {
        final count = await transaction.update(
          'pages',
          {'position': i},
          where: 'id = ? AND document_id = ?',
          whereArgs: [orderedPageIds[i], documentId],
        );
        if (count != 1) throw StateError('Page reorder failed.');
      }
      return true;
    });
  }

  Future<List<DocumentPage>> pages(int documentId) async {
    final database = await _database;
    final rows = await database.rawQuery(
      '''
      SELECT p.*, l.image_width, l.image_height,
             l.source_text AS ocr_source_text,
             l.mapped_text AS ocr_mapped_text,
             l.lines_json AS ocr_lines_json
      FROM pages p
      LEFT JOIN page_ocr_layout l ON l.page_id = p.id
      WHERE p.document_id = ?
      ORDER BY p.position ASC, p.id ASC
      ''',
      [documentId],
    );
    return rows.map(DocumentPage.fromMap).toList(growable: false);
  }

  Future<List<HeaderDecision>> headerDecisions(int documentId) async {
    final database = await _database;
    final rows = await database.query(
      'document_header_decisions',
      where: 'document_id = ?',
      whereArgs: [documentId],
      orderBy: 'candidate_key ASC',
    );
    return rows.map(HeaderDecision.fromDatabaseMap).toList(growable: false);
  }

  Future<void> saveHeaderDecisions({
    required int documentId,
    required List<HeaderDecision> decisions,
  }) async {
    final database = await _database;
    await database.transaction((txn) async {
      for (final decision in decisions) {
        await txn.insert(
          'document_header_decisions',
          decision.toDatabaseMap(documentId),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}
