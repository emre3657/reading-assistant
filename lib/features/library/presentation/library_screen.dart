import 'package:material_ui/material_ui.dart';

import '../../image_import/services/image_picker_service.dart';
import '../../image_import/services/image_rotation_service.dart';
import '../../image_import/services/text_recognition_service.dart';
import '../../listening/services/speech_service.dart';
import '../../listening/presentation/reading_preferences.dart';
import '../data/document_store.dart';
import '../data/saved_document.dart';
import '../data/turkish_text.dart';
import '../../image_import/presentation/image_import_screen.dart';
import 'document_contents_screen.dart';
import 'document_details_dialog.dart';
import 'categories_screen.dart';
import 'selection_app_bar.dart';

enum _DocumentAction { edit, delete }

enum _DateOrder { newest, oldest }

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    this.store,
    this.speechService,
    this.pickerService = const ImagePickerService(),
    this.textRecognitionService = const TextRecognitionService(),
    this.rotationService = const ImageRotationService(),
    this.previewImageBuilder = fileImageProvider,
  });

  final DocumentStore? store;

  /// An injected service remains owned by its caller.
  final SpeechService? speechService;
  final ImagePickerService pickerService;
  final TextRecognitionService textRecognitionService;
  final ImageRotationService rotationService;
  final PreviewImageBuilder previewImageBuilder;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  late Future<List<SavedDocument>> _documents;
  final _searchController = TextEditingController();
  final _listScroll = ScrollController();
  bool _opening = false;
  bool _deleting = false;
  int? _deletingId;
  final Set<String> _selectedCategories = {};
  _DateOrder _dateOrder = _DateOrder.newest;
  bool _loadingCategories = false;
  int _loadRevision = 0;
  bool _selecting = false;
  final Set<int> _selectedIds = {};
  List<SavedDocument> _visibleDocuments = const [];

  DocumentStore get _store =>
      widget.store ??
      context
          .getInheritedWidgetOfExactType<ReadingPreferencesScope>()
          ?.preferences
          .store ??
      DocumentStore.instance;
  bool get _busy => _opening || _deleting || _loadingCategories;

  @override
  void initState() {
    super.initState();
    _documents = _store.list();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _listScroll.dispose();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _documents = _loadDocuments(++_loadRevision);
    });
  }

  Future<List<SavedDocument>> _loadDocuments(int revision) async {
    final documents = await _store.list();
    if (_selectedCategories.isNotEmpty) {
      try {
        final categories = await _store.categories();
        if (mounted && revision == _loadRevision) {
          setState(() {
            _selectedCategories.retainAll(
              categories.map((c) => c.name).toSet(),
            );
          });
        }
      } catch (_) {
        if (mounted && revision == _loadRevision) {
          _showMessage('Kategoriler yenilenemedi. Tekrar deneyebilirsin.');
        }
      }
    }
    return documents;
  }

  Future<void> _openCategoryFilter() async {
    if (_busy) return;
    setState(() => _loadingCategories = true);
    final List<DocumentCategory> categories;
    try {
      categories = await _store.categories();
    } catch (_) {
      if (mounted) {
        setState(() => _loadingCategories = false);
        _showMessage('Kategoriler yüklenemedi. Tekrar deneyebilirsin.');
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _loadingCategories = false;
      _selectedCategories.retainAll(categories.map((c) => c.name).toSet());
    });
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, updatePanel) => SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.75,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Kategori',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                        ),
                        TextButton(
                          onPressed: _selectedCategories.isEmpty
                              ? null
                              : () {
                                  setState(_selectedCategories.clear);
                                  updatePanel(() {});
                                },
                          child: const Text('Temizle'),
                        ),
                      ],
                    ),
                  ),
                  if (_selectedCategories.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: Text('Tüm kategoriler'),
                    ),
                  for (final category in categories)
                    CheckboxListTile(
                      key: ValueKey('category-filter-${category.name}'),
                      title: Text(category.label),
                      value: _selectedCategories.contains(category.name),
                      onChanged: (selected) {
                        setState(() {
                          if (selected == true) {
                            _selectedCategories.add(category.name);
                          } else {
                            _selectedCategories.remove(category.name);
                          }
                        });
                        updatePanel(() {});
                      },
                    ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Kapat'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _manageCategories() async {
    if (_busy) return;
    setState(() => _opening = true);
    try {
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => CategoriesScreen(store: _store)),
      );
      if (mounted && changed == true) _reload();
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _createDocument() async {
    if (_busy || _selecting) return;
    setState(() => _opening = true);
    final preferences = ReadingPreferencesScope.maybeOf(context);
    final offset = _listScroll.hasClients ? _listScroll.offset : 0.0;
    final category = _selectedCategories.length == 1
        ? DocumentCategory(_selectedCategories.first, _selectedCategories.first)
        : null;
    int? saved;
    try {
      saved = await Navigator.of(context).push<int>(
        MaterialPageRoute(
          builder: (context) {
            final screen = ImageImportScreen(
              createFromLibrary: true,
              initialCategory: category,
              store: _store,
              speechService: widget.speechService,
              pickerService: widget.pickerService,
              textRecognitionService: widget.textRecognitionService,
              rotationService: widget.rotationService,
              previewImageBuilder: widget.previewImageBuilder,
            );
            return preferences == null
                ? screen
                : ReadingPreferencesScope(
                    preferences: preferences,
                    child: screen,
                  );
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
    if (!mounted || saved == null) return;
    _reload();
    try {
      await _documents;
    } catch (_) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listScroll.hasClients) {
        _listScroll.jumpTo(
          offset.clamp(0.0, _listScroll.position.maxScrollExtent),
        );
      }
    });
  }

  Future<void> _open(SavedDocument document) async {
    if (_busy) return;
    setState(() => _opening = true);
    var changed = false;
    final preferences = ReadingPreferencesScope.maybeOf(context);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (context) {
            final screen = DocumentContentsScreen(
              document: document,
              store: _store,
              speechService: widget.speechService,
              pickerService: widget.pickerService,
              textRecognitionService: widget.textRecognitionService,
              rotationService: widget.rotationService,
              previewImageBuilder: widget.previewImageBuilder,
              onUpdated: () => changed = true,
            );
            return preferences == null
                ? screen
                : ReadingPreferencesScope(
                    preferences: preferences,
                    child: screen,
                  );
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
    if (mounted && changed) _reload();
  }

  Future<void> _editDetails(SavedDocument document) async {
    if (_busy) return;
    setState(() => _opening = true);
    try {
      final updated = await showDocumentDetailsDialog(
        context: context,
        document: document,
        store: _store,
      );
      if (!mounted || updated == null) return;
      _reload();
      _showMessage('İçerik bilgileri güncellendi.');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _deleteDocument(SavedDocument document) async {
    if (_busy) return;
    setState(() => _deleting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) {
          final colors = Theme.of(dialogContext).colorScheme;
          return AlertDialog(
            title: const Text('Kayıt silinsin mi?'),
            content: Text(
              '“${document.title}” silinecek.\n\nBu işlem geri alınamaz.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Vazgeç'),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                ),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('Sil'),
              ),
            ],
          );
        },
      );
      if (!mounted || confirmed != true) return;
      setState(() => _deletingId = document.id);
      final deleted = await _store.delete(document.id);
      if (!mounted) return;
      _reload();
      _showMessage(
        deleted
            ? 'Kayıt silindi.'
            : 'Kayıt zaten kaldırılmış. Liste yenilendi.',
      );
    } catch (_) {
      if (mounted) _showMessage('Kayıt silinemedi. Tekrar deneyebilirsin.');
    } finally {
      if (mounted) {
        setState(() {
          _deleting = false;
          _deletingId = null;
        });
      }
    }
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  void _startSelection([int? id]) {
    if (_busy || _visibleDocuments.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _selecting = true;
      _selectedIds.clear();
      if (id != null) _selectedIds.add(id);
    });
  }

  void _toggleSelection(int id) {
    setState(() {
      if (!_selectedIds.add(id)) _selectedIds.remove(id);
    });
  }

  Future<void> _deleteSelected() async {
    if (_busy || _selectedIds.isEmpty) return;
    final selected = _visibleDocuments
        .where((document) => _selectedIds.contains(document.id))
        .toList();
    final ids = selected.map((document) => document.id).toSet();
    if (ids.length != _selectedIds.length) {
      _showMessage('Seçili kayıtlar değişti. Listeyi yenileyip tekrar dene.');
      return;
    }
    setState(() => _deleting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(
            selected.length == 1
                ? 'Kayıt silinsin mi?'
                : '${selected.length} kayıt silinsin mi?',
          ),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final document in selected.take(5))
                Text('“${document.title}”'),
              if (selected.length > 5)
                Text('ve ${selected.length - 5} kayıt daha'),
              const SizedBox(height: 16),
              Text(
                selected.length == 1
                    ? 'Kaydın içindeki sayfalar da silinecek. Bu işlem geri alınamaz.'
                    : 'Kayıtların içindeki sayfalar da silinecek. Bu işlem geri alınamaz.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Vazgeç'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Sil'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      final count = await _store.deleteDocuments(ids);
      if (!mounted) return;
      _exitSelection();
      _reload();
      _showMessage(count == 1 ? 'Kayıt silindi.' : '$count kayıt silindi.');
    } catch (_) {
      if (mounted) {
        _showMessage(
          'Kayıtlar silinemedi. Seçim korundu, tekrar deneyebilirsin.',
        );
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  Widget _buildDocumentMenu(SavedDocument document) {
    if (_deletingId == document.id) {
      return const SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              semanticsLabel: 'Kayıt siliniyor',
            ),
          ),
        ),
      );
    }
    return PopupMenuButton<_DocumentAction>(
      key: ValueKey('document-menu-${document.id}'),
      tooltip: 'Kayıt seçenekleri',
      enabled: !_busy,
      icon: const Icon(Icons.more_vert),
      onSelected: (action) {
        switch (action) {
          case _DocumentAction.edit:
            _editDetails(document);
          case _DocumentAction.delete:
            _deleteDocument(document);
        }
      },
      itemBuilder: (context) {
        final errorColor = Theme.of(context).colorScheme.error;
        return [
          const PopupMenuItem(
            value: _DocumentAction.edit,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.edit_outlined),
                SizedBox(width: 12),
                Text('Düzenle'),
              ],
            ),
          ),
          PopupMenuItem(
            value: _DocumentAction.delete,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.delete_outline,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 12),
                Text('Sil', style: TextStyle(color: errorColor)),
              ],
            ),
          ),
        ];
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<SavedDocument>>(
      future: _documents,
      builder: (context, snapshot) {
        final documents =
            snapshot.connectionState == ConnectionState.done &&
                !snapshot.hasError
            ? snapshot.data ?? const <SavedDocument>[]
            : const <SavedDocument>[];
        final query = normalizeTurkishCase(_searchController.text.trim());
        final filtered =
            documents.where((document) {
              return (_selectedCategories.isEmpty ||
                      _selectedCategories.contains(document.category.name)) &&
                  normalizeTurkishCase(document.title).contains(query);
            }).toList()..sort((a, b) {
              final date = a.createdAt.compareTo(b.createdAt);
              final comparison = date != 0 ? date : a.id.compareTo(b.id);
              return _dateOrder == _DateOrder.newest ? -comparison : comparison;
            });
        _visibleDocuments = filtered;
        return PopScope(
          canPop: !_selecting,
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop && _selecting && !_busy) _exitSelection();
          },
          child: Scaffold(
            floatingActionButton: _selecting
                ? null
                : FloatingActionButton.extended(
                    key: const ValueKey('new-document'),
                    onPressed: _busy ? null : _createDocument,
                    icon: const Icon(Icons.add),
                    label: const Text('Yeni kayıt'),
                  ),
            appBar: _selecting
                ? selectionAppBar(
                    count: _selectedIds.length,
                    busy: _busy,
                    onClose: _exitSelection,
                    onDelete: _deleteSelected,
                  )
                : AppBar(
                    title: const Text('Kayıtlarım'),
                    actions: [
                      PopupMenuButton<String>(
                        tooltip: 'Kayıtlarım menüsü',
                        enabled: !_busy,
                        onSelected: (action) {
                          if (action == 'select') {
                            _startSelection();
                          } else {
                            _manageCategories();
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'select',
                            enabled: !_busy && _visibleDocuments.isNotEmpty,
                            child: const Row(
                              children: [
                                Icon(Icons.checklist, size: 20),
                                SizedBox(width: 12),
                                Expanded(child: Text('Kayıt seç')),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'categories',
                            child: Row(
                              children: [
                                Icon(Icons.category_outlined, size: 20),
                                SizedBox(width: 12),
                                Expanded(child: Text('Kategorileri yönet')),
                              ],
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        onPressed: _busy ? null : _reload,
                        tooltip: 'Yenile',
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
            body: SafeArea(
              child: Column(
                children: [
                  if (_selecting)
                    selectAllCheckbox(
                      selectedCount: filtered
                          .where(
                            (document) => _selectedIds.contains(document.id),
                          )
                          .length,
                      totalCount: filtered.length,
                      busy: _busy,
                      onToggle: () => setState(() {
                        if (filtered.every(
                          (d) => _selectedIds.contains(d.id),
                        )) {
                          _selectedIds.clear();
                        } else {
                          _selectedIds.addAll(filtered.map((d) => d.id));
                        }
                      }),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextField(
                      key: const ValueKey('title-search'),
                      controller: _searchController,
                      enabled: !_selecting && !_busy,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Başlık ara',
                        prefixIcon: const Icon(Icons.search),
                        border: const OutlineInputBorder(),
                        suffixIcon: _searchController.text.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Aramayı temizle',
                                onPressed: _busy || _selecting
                                    ? null
                                    : () {
                                        _searchController.clear();
                                        setState(() {});
                                      },
                                icon: const Icon(Icons.clear),
                              ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(
                      left: 16,
                      right: 16,
                      bottom: 5,
                    ),
                    child: Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('category-filter-button'),
                          onPressed: _busy || _selecting
                              ? null
                              : _openCategoryFilter,
                          icon: Semantics(
                            label: _selectedCategories.isEmpty
                                ? null
                                : '${_selectedCategories.length} kategori seçili',
                            child: ExcludeSemantics(
                              child: Badge(
                                isLabelVisible: _selectedCategories.isNotEmpty,
                                label: Text('${_selectedCategories.length}'),
                                child: const Icon(Icons.filter_list),
                              ),
                            ),
                          ),
                          label: const Text('Kategori'),
                        ),
                        DropdownButton<_DateOrder>(
                          key: const ValueKey('date-order'),
                          value: _dateOrder,
                          underline: const SizedBox.shrink(),
                          items: const [
                            DropdownMenuItem(
                              value: _DateOrder.newest,
                              child: Text('En yeni'),
                            ),
                            DropdownMenuItem(
                              value: _DateOrder.oldest,
                              child: Text('En eski'),
                            ),
                          ],
                          onChanged: _busy || _selecting
                              ? null
                              : (value) {
                                  if (value != null) {
                                    setState(() => _dateOrder = value);
                                  }
                                },
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _buildDocumentList(snapshot, documents, filtered),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDocumentList(
    AsyncSnapshot<List<SavedDocument>> snapshot,
    List<SavedDocument> documents,
    List<SavedDocument> filtered,
  ) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const Center(child: CircularProgressIndicator());
    }
    if (snapshot.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Kayıtlar yüklenemedi.'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : _reload,
                child: const Text('Tekrar dene'),
              ),
            ],
          ),
        ),
      );
    }
    if (documents.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Henüz kayıt yok. Çıkardığın metni kaydederek başlayabilirsin.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    if (filtered.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Aramana veya filtrelerine uygun kayıt bulunamadı.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.separated(
      controller: _listScroll,
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: filtered.length,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final document = filtered[index];
        return ListTile(
          key: ValueKey('document-${document.id}'),
          leading: _selecting
              ? Semantics(
                  label: '${document.title} seçimi',
                  child: Checkbox(
                    value: _selectedIds.contains(document.id),
                    onChanged: _busy
                        ? null
                        : (_) => _toggleSelection(document.id),
                  ),
                )
              : const Icon(Icons.description_outlined),
          title: Text(document.title),
          subtitle: Text(document.category.label),
          trailing: _selecting ? null : _buildDocumentMenu(document),
          onTap: _busy
              ? null
              : () => _selecting
                    ? _toggleSelection(document.id)
                    : _open(document),
          onLongPress: _busy || _selecting
              ? null
              : () => _startSelection(document.id),
        );
      },
    );
  }
}
