import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:reading_assistant/features/image_import/services/ocr_result.dart';
import 'package:reading_assistant/features/library/data/backup_data.dart';
import 'package:reading_assistant/features/library/data/document_schema.dart';
import 'package:reading_assistant/features/library/data/document_store.dart';
import 'package:reading_assistant/features/library/data/encrypted_backup.dart';
import 'package:reading_assistant/features/library/data/page_ocr_layout.dart';
import 'package:reading_assistant/features/library/data/saved_document.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database sourceDb;
  late Database targetDb;
  late DocumentStore source;
  late DocumentStore target;

  Future<Database> open() => databaseFactoryFfi.openDatabase(
    inMemoryDatabasePath,
    options: OpenDatabaseOptions(
      version: documentDatabaseVersion,
      singleInstance: false,
      onConfigure: configureDocumentDatabase,
      onCreate: createDocumentSchema,
      onUpgrade: upgradeDocumentSchema,
    ),
  );

  setUp(() async {
    sourceDb = await open();
    targetDb = await open();
    source = DocumentStore(databaseOpener: () async => sourceDb);
    target = DocumentStore(databaseOpener: () async => targetDb);
  });

  tearDown(() async {
    await sourceDb.close();
    await targetDb.close();
  });

  test('upgrades an existing v15 database with empty OCR metadata', () async {
    final oldDatabase = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 15,
        singleInstance: false,
        onConfigure: configureDocumentDatabase,
        onCreate: (database, _) async {
          await database.execute('''
            CREATE TABLE documents (
              id INTEGER PRIMARY KEY,
              title TEXT NOT NULL,
              category TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          await database.execute('''
            CREATE TABLE pages (
              id INTEGER PRIMARY KEY,
              document_id INTEGER NOT NULL,
              position INTEGER NOT NULL,
              text TEXT NOT NULL,
              FOREIGN KEY (document_id) REFERENCES documents(id)
                ON DELETE CASCADE
            )
          ''');
          await database.insert('documents', {
            'id': 1,
            'title': 'Eski içerik',
            'category': 'book',
            'created_at': 1,
          });
          await database.insert('pages', {
            'id': 2,
            'document_id': 1,
            'position': 0,
            'text': 'Eski sayfa.',
          });
        },
        onUpgrade: upgradeDocumentSchema,
      ),
    );
    addTearDown(oldDatabase.close);

    await upgradeDocumentSchema(oldDatabase, 15, documentDatabaseVersion);
    final store = DocumentStore(databaseOpener: () async => oldDatabase);
    expect((await store.pages(1)).single.text, 'Eski sayfa.');
    expect((await store.pages(1)).single.ocrLayout, isNull);
    expect(await store.headerDecisions(1), isEmpty);
  });

  PageOcrLayout layout(String text) {
    final lineText = text.split('\n').first;
    return PageOcrLayout(
      sourceText: text,
      imageWidth: 1000,
      imageHeight: 1400,
      mappedText: text,
      lines: [
        PageOcrLine.fromOcr(
          OcrLine(
            text: lineText,
            blockIndex: 0,
            left: 100,
            top: 40,
            right: 100 + lineText.length * 10,
            bottom: 60,
          ),
          textStart: 0,
          textEnd: lineText.length,
        ),
      ],
    );
  }

  Future<(int, BackupData)> createSnapshot() async {
    final id = await source.save(
      title: 'Kitap',
      category: DocumentCategory.book,
      text: 'Header\nBody.',
      ocrLayout: layout('Header\nBody.'),
    );
    await source.saveHeaderDecisions(
      documentId: id,
      decisions: const [
        HeaderDecision(
          key: 'header:header',
          kind: 'header',
          label: 'Header',
          excluded: true,
        ),
      ],
    );
    return (id, await source.backupSnapshot());
  }

  test(
    'persists OCR mapping and invalidates only its text match on edits',
    () async {
      final id = await source.savePages(
        title: 'Kitap',
        category: DocumentCategory.book,
        texts: ['Header\nBody.', 'Metinsiz düzen.'],
        ocrLayouts: [layout('Header\nBody.'), null],
      );
      var pages = await source.pages(id);
      var page = pages.first;
      expect(page.ocrLayout?.mappedText, page.text);
      expect(page.ocrLayout?.lines.single.textStart, 0);
      expect(pages.last.ocrLayout, isNull);

      await source.appendPage(
        documentId: id,
        text: 'Ek sayfa.',
        ocrLayout: layout('Ek sayfa.'),
      );
      await source.appendPages(
        documentId: id,
        texts: ['Toplu eklenen sayfa.'],
        ocrLayouts: [layout('Toplu eklenen sayfa.')],
      );
      pages = await source.pages(id);
      expect(pages[2].ocrLayout?.mappedText, 'Ek sayfa.');
      expect(pages[3].ocrLayout?.mappedText, 'Toplu eklenen sayfa.');

      await source.updatePageText(
        documentId: id,
        pageId: page.id,
        text: 'Düzenlendi.',
      );
      page = (await source.pages(id)).first;
      expect(page.ocrLayout?.sourceText, 'Header\nBody.');
      expect(page.ocrLayout?.mappedText, isNull);
      expect(page.ocrLayout?.lines.single.textStart, 0);
    },
  );

  test(
    'round-trips approved decisions and OCR layout through new backups',
    () async {
      final (id, backup) = await createSnapshot();
      final encoded = backup.encode();
      expect(
        BackupData.decode(encoded).tables['page_ocr_layout'],
        hasLength(1),
      );
      await target.restoreBackup(BackupData.decode(encoded));

      final restored = (await target.pages(id)).single;
      expect(restored.ocrLayout?.mappedText, restored.text);
      expect((await target.headerDecisions(id)).single.excluded, isTrue);

      final encrypted = await encryptBackup(encoded, 'test password');
      final envelope = (await inspectEncryptedBackup(encrypted))!;
      final plaintext = await decryptBackup(envelope, 'test password');
      await target.restoreBackup(BackupData.decode(plaintext));
      expect((await target.pages(id)).single.ocrLayout?.lines, hasLength(1));
      expect((await target.headerDecisions(id)).single.excluded, isTrue);
    },
  );

  test('round-trips per-number decisions and overwrites them without a schema change', () async {
    final id = await source.save(
      title: 'Kitap',
      category: DocumentCategory.book,
      text: 'Header\nBody.',
      ocrLayout: layout('Header\nBody.'),
    );
    const group = HeaderDecision(
      key: 'page-number-layout:top:2:abc',
      kind: 'page_number',
      label: 'Sayfa numaraları: 74, 76',
      excluded: false,
    );
    const first = HeaderDecision(
      key: 'page-number-item:1:0:2:abc',
      kind: 'page_number',
      label: 'Sayfa numarası: 74',
      excluded: true,
    );
    const second = HeaderDecision(
      key: 'page-number-item:2:0:2:def',
      kind: 'page_number',
      label: 'Sayfa numarası: 76',
      excluded: true,
    );
    await source.saveHeaderDecisions(
      documentId: id,
      decisions: [group, first, second],
    );
    await source.saveHeaderDecisions(
      documentId: id,
      decisions: [
        HeaderDecision(
          key: second.key,
          kind: second.kind,
          label: second.label,
          excluded: false,
        ),
      ],
    );

    final encoded = (await source.backupSnapshot()).encode();
    await target.restoreBackup(BackupData.decode(encoded));
    final restored = {
      for (final decision in await target.headerDecisions(id))
        decision.key: decision.excluded,
    };
    expect(restored, {group.key: false, first.key: true, second.key: false});

    final encrypted = await encryptBackup(encoded, 'test password');
    final plaintext = await decryptBackup(
      (await inspectEncryptedBackup(encrypted))!,
      'test password',
    );
    await target.restoreBackup(BackupData.decode(plaintext));
    expect(await target.headerDecisions(id), hasLength(3));
  });

  test(
    'loads legacy plaintext and encrypted payloads without OCR metadata',
    () async {
      final (_, current) = await createSnapshot();
      final payload = jsonDecode(utf8.decode(current.encode())) as Map;
      payload['version'] = 1;
      final data = payload['data'] as Map;
      data.remove('page_ocr_layout');
      data.remove('document_header_decisions');
      final legacyBytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
      final encryptedBytes = await encryptBackup(
        legacyBytes,
        'legacy password',
      );

      for (final (bytes, encrypted) in [
        (legacyBytes, false),
        (encryptedBytes, true),
      ]) {
        final plaintext = !encrypted
            ? bytes
            : await decryptBackup(
                (await inspectEncryptedBackup(bytes))!,
                'legacy password',
              );
        final legacy = BackupData.decode(plaintext);
        expect(legacy.tables['page_ocr_layout'], isEmpty);
        expect(legacy.tables['document_header_decisions'], isEmpty);
        await target.restoreBackup(legacy);
        final restoredId = legacy.tables['documents']!.single['id'] as int;
        expect((await target.pages(restoredId)).single.ocrLayout, isNull);
        expect(await target.headerDecisions(restoredId), isEmpty);
      }
    },
  );

  test('does not silently treat an incomplete v2 backup as legacy', () async {
    final (_, current) = await createSnapshot();
    final payload = jsonDecode(utf8.decode(current.encode())) as Map;
    final data = payload['data'] as Map;
    data.remove('page_ocr_layout');
    data.remove('document_header_decisions');

    expect(
      () => BackupData.decode(
        Uint8List.fromList(utf8.encode(jsonEncode(payload))),
      ),
      throwsFormatException,
    );
  });

  group('backup version 3', () {
    const footnote = HeaderDecision(
      key: 'footnote:1:10:20:abc',
      kind: 'footnote',
      label: 'Dipnot: 1. Kaynak.',
      excluded: true,
    );

    Future<(int, BackupData)> withFootnote() async {
      final (id, _) = await createSnapshot();
      await source.saveHeaderDecisions(documentId: id, decisions: [footnote]);
      return (id, await source.backupSnapshot());
    }

    Uint8List withVersion(BackupData backup, Object version) {
      final payload = jsonDecode(utf8.decode(backup.encode())) as Map;
      payload['version'] = version;
      return Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    }

    test('writes version 3 and restores footnote decisions', () async {
      final (id, backup) = await withFootnote();
      final encoded = backup.encode();
      expect((jsonDecode(utf8.decode(encoded)) as Map)['version'], 3);

      await target.restoreBackup(BackupData.decode(encoded));
      final restored = {
        for (final decision in await target.headerDecisions(id))
          decision.key: (decision.kind, decision.excluded),
      };
      expect(restored[footnote.key], ('footnote', true));
      expect(restored['header:header'], ('header', true));

      final encrypted = await encryptBackup(encoded, 'test password');
      final plaintext = await decryptBackup(
        (await inspectEncryptedBackup(encrypted))!,
        'test password',
      );
      await target.restoreBackup(BackupData.decode(plaintext));
      expect(
        (await target.headerDecisions(id)).map((d) => d.key),
        contains(footnote.key),
      );
    });

    test('still reads version 2 backups with the same tables', () async {
      final (id, backup) = await createSnapshot();
      final legacy = BackupData.decode(withVersion(backup, 2));
      await target.restoreBackup(legacy);
      expect((await target.headerDecisions(id)).single.key, 'header:header');
      expect((await target.pages(id)).single.ocrLayout, isNotNull);
    });

    test('rejects unknown versions and unknown decision kinds', () async {
      final (_, backup) = await withFootnote();
      expect(
        () => BackupData.decode(withVersion(backup, 4)),
        throwsFormatException,
      );
      final payload = jsonDecode(utf8.decode(backup.encode())) as Map;
      final rows =
          (payload['data'] as Map)['document_header_decisions'] as List;
      (rows.last as Map)['kind'] = 'sidenote';
      expect(
        () => BackupData.decode(
          Uint8List.fromList(utf8.encode(jsonEncode(payload))),
        ),
        throwsFormatException,
      );
    });
  });
}
