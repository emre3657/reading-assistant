import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../theme/app_theme.dart';
import '../../library/data/document_store.dart';
import 'listening_controller.dart';

enum ReadingTextSize {
  normal('Normal', 1),
  large('Büyük', 1.25),
  extraLarge('Çok büyük', 1.5);

  const ReadingTextSize(this.label, this.multiplier);
  final String label;
  final double multiplier;
}

enum ReadingTextAlignment {
  start('Sola', TextAlign.start),
  center('Ortaya', TextAlign.center),
  right('Sağa', TextAlign.right),
  justify('İki yana', TextAlign.justify);

  const ReadingTextAlignment(this.label, this.textAlign);
  final String label;
  final TextAlign textAlign;
}

enum ReadingLineSpacing {
  normal('Normal', 0),
  relaxed('Rahat', 0.25),
  wide('Geniş', 0.5);

  const ReadingLineSpacing(this.label, this.extraHeight);
  final String label;
  final double extraHeight;
}

enum ReadingPageView {
  plain('Sade'),
  book('Kitap');

  const ReadingPageView(this.label);
  final String label;
}

enum PageAnimationEffect {
  fade('Yumuşak belirme'),
  slide('Dikey kayma'),
  turn('Sayfa çevirme');

  const PageAnimationEffect(this.label);
  final String label;
}

enum BookmarkShape {
  strip('Şerit'),
  ribbon('Kurdele'),
  corner('Köşe ayracı');

  const BookmarkShape(this.label);
  final String label;
}

enum BookmarkColor {
  red('Kırmızı', Color(0xff9b303b), Color(0xffff9da3)),
  teal('Petrol', Color(0xff11655d), Color(0xff79d4c6)),
  blue('Mavi', Color(0xff344f97), Color(0xffaebfff)),
  purple('Mor', Color(0xff754481), Color(0xffe6b1f1));

  const BookmarkColor(this.label, this.light, this.dark);
  final String label;
  final Color light;
  final Color dark;

  Color forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

double? readingLineHeight(TextStyle? base, ReadingLineSpacing spacing) =>
    spacing == ReadingLineSpacing.normal
    ? base?.height
    : (base?.height ?? 1.5) + spacing.extraHeight;

TextStyle? readingInputTextStyle(
  BuildContext context,
  ReadingTextSize size,
  ReadingLineSpacing spacing,
) {
  if (size == ReadingTextSize.normal && spacing == ReadingLineSpacing.normal) {
    return null;
  }
  final theme = Theme.of(context);
  final defaultStyle = theme.useMaterial3
      ? theme.textTheme.bodyLarge
      : theme.textTheme.titleMedium;
  return TextStyle(
    fontSize: size == ReadingTextSize.normal
        ? null
        : (defaultStyle?.fontSize ?? 16) * size.multiplier,
    height: spacing == ReadingLineSpacing.normal
        ? null
        : readingLineHeight(defaultStyle, spacing),
  );
}

class ReadingPreferences extends ChangeNotifier {
  ReadingPreferences({DocumentStore? store})
    : _store = store ?? DocumentStore.instance;

  static final instance = ReadingPreferences();
  final DocumentStore _store;
  DocumentStore get store => _store;
  Future<void>? _loading;
  Future<void> _writeTail = Future.value();
  bool _ready = false;
  ReadingSpeed _speed = ReadingSpeed.normal;
  String? _deviceVoice;
  bool _autoNextPage = false;
  bool _followSentence = false;
  ReadingTextSize _textSize = ReadingTextSize.normal;
  ReadingTextAlignment _textAlignment = ReadingTextAlignment.start;
  ReadingLineSpacing _lineSpacing = ReadingLineSpacing.normal;
  ReadingPageView _pageView = ReadingPageView.plain;
  bool _pageAnimationEnabled = false;
  PageAnimationEffect _pageAnimationEffect = PageAnimationEffect.fade;
  BookmarkShape _bookmarkShape = BookmarkShape.ribbon;
  BookmarkColor _bookmarkColor = BookmarkColor.red;
  ThemeMode _themeMode = ThemeMode.system;
  AppPalette _themePalette = AppPalette.turquoise;
  bool _saveFailureReported = false;
  int _errorRevision = 0;
  int _claimedErrorRevision = 0;
  String? _errorMessage;
  bool _disposed = false;

  bool get ready => _ready;
  ReadingSpeed get speed => _speed;
  String? get deviceVoice => _deviceVoice;
  bool get autoNextPage => _autoNextPage;
  bool get followSentence => _followSentence;
  ReadingTextSize get textSize => _textSize;
  ReadingTextAlignment get textAlignment => _textAlignment;
  ReadingLineSpacing get lineSpacing => _lineSpacing;
  ReadingPageView get pageView => _pageView;
  bool get pageAnimationEnabled => _pageAnimationEnabled;
  PageAnimationEffect get pageAnimationEffect => _pageAnimationEffect;
  BookmarkShape get bookmarkShape => _bookmarkShape;
  BookmarkColor get bookmarkColor => _bookmarkColor;
  ThemeMode get themeMode => _themeMode;
  AppPalette get themePalette => _themePalette;
  Future<void> get pendingWrites => _writeTail;
  int get errorRevision => _errorRevision;
  String? get errorMessage => _errorMessage;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final row = await _store.loadReadingPreferences();
      _applyRow(row);
    } catch (_) {
      _errorMessage =
          'Okuma tercihleri yüklenemedi. Varsayılanlar kullanılıyor.';
      _errorRevision++;
      if (_disposed) debugPrint(_errorMessage);
    }
    try {
      _deviceVoice = await _store.loadDeviceVoice();
    } catch (_) {
      _errorMessage = 'Ses tercihi yüklenemedi. Varsayılan ses kullanılacak.';
      _errorRevision++;
      if (_disposed) debugPrint(_errorMessage);
    }
    _ready = true;
    if (!_disposed) notifyListeners();
  }

  void _applyRow(Map<String, Object?>? row) {
    _speed =
        ReadingSpeed.values.where((v) => v.name == row?['speed']).firstOrNull ??
        ReadingSpeed.normal;
    _autoNextPage = row?['auto_next_page'] == 1;
    _followSentence = row?['follow_sentence'] == 1;
    _textSize =
        ReadingTextSize.values
            .where((v) => v.name == row?['text_size'])
            .firstOrNull ??
        ReadingTextSize.normal;
    _textAlignment =
        ReadingTextAlignment.values
            .where((v) => v.name == row?['text_alignment'])
            .firstOrNull ??
        ReadingTextAlignment.start;
    _lineSpacing =
        ReadingLineSpacing.values
            .where((v) => v.name == row?['line_spacing'])
            .firstOrNull ??
        ReadingLineSpacing.normal;
    _pageView =
        ReadingPageView.values
            .where((v) => v.name == row?['page_view'])
            .firstOrNull ??
        ReadingPageView.plain;
    _pageAnimationEnabled = row?['page_animation_enabled'] == 1;
    _pageAnimationEffect =
        PageAnimationEffect.values
            .where((v) => v.name == row?['page_animation_effect'])
            .firstOrNull ??
        PageAnimationEffect.fade;
    _bookmarkShape =
        BookmarkShape.values
            .where((v) => v.name == row?['bookmark_shape'])
            .firstOrNull ??
        BookmarkShape.ribbon;
    _bookmarkColor =
        BookmarkColor.values
            .where((v) => v.name == row?['bookmark_color'])
            .firstOrNull ??
        BookmarkColor.red;
    _themeMode =
        ThemeMode.values
            .where((v) => v.name == row?['theme_mode'])
            .firstOrNull ??
        ThemeMode.system;
    _themePalette =
        AppPalette.values
            .where((v) => v.name == row?['theme_palette'])
            .firstOrNull ??
        AppPalette.turquoise;
  }

  /// Call only after pending writes have completed and the restore commits.
  void applyRestored(Map<String, Object?>? row) {
    _applyRow(row);
    _ready = true;
    _loading = Future.value();
    _saveFailureReported = false;
    _errorMessage = null;
    notifyListeners();
  }

  void setSpeed(ReadingSpeed speed) {
    if (!_ready || _speed == speed) return;
    _speed = speed;
    notifyListeners();
    _save();
  }

  void setDeviceVoice(String? value) {
    if (!_ready || _deviceVoice == value) return;
    _deviceVoice = value;
    notifyListeners();
    _writeTail = _writeTail.then((_) async {
      try {
        await _store.saveDeviceVoice(value);
        _saveFailureReported = false;
      } catch (_) {
        if (_disposed) {
          debugPrint('Ses tercihi kalıcı kaydedilemedi.');
          return;
        }
        if (!_saveFailureReported) {
          _saveFailureReported = true;
          _errorMessage = 'Ses tercihi kalıcı kaydedilemedi.';
          _errorRevision++;
          notifyListeners();
        }
      }
    });
  }

  void setAutoNextPage(bool value) {
    if (!_ready || _autoNextPage == value) return;
    _autoNextPage = value;
    notifyListeners();
    _save();
  }

  void setFollowSentence(bool value) {
    if (!_ready || _followSentence == value) return;
    _followSentence = value;
    notifyListeners();
    _save();
  }

  void setTextSize(ReadingTextSize value) {
    if (!_ready || _textSize == value) return;
    _textSize = value;
    notifyListeners();
    _save();
  }

  void setTextAlignment(ReadingTextAlignment value) {
    if (!_ready || _textAlignment == value) return;
    _textAlignment = value;
    notifyListeners();
    _save();
  }

  void setLineSpacing(ReadingLineSpacing value) {
    if (!_ready || _lineSpacing == value) return;
    _lineSpacing = value;
    notifyListeners();
    _save();
  }

  void setPageView(ReadingPageView value) {
    if (!_ready || _pageView == value) return;
    _pageView = value;
    notifyListeners();
    _save();
  }

  void setPageAnimationEnabled(bool value) {
    if (!_ready || _pageAnimationEnabled == value) return;
    _pageAnimationEnabled = value;
    notifyListeners();
    _save();
  }

  void setPageAnimationEffect(PageAnimationEffect value) {
    if (!_ready || _pageAnimationEffect == value) return;
    _pageAnimationEffect = value;
    notifyListeners();
    _save();
  }

  void setBookmarkShape(BookmarkShape value) {
    if (!_ready || _bookmarkShape == value) return;
    _bookmarkShape = value;
    notifyListeners();
    _save();
  }

  void setBookmarkColor(BookmarkColor value) {
    if (!_ready || _bookmarkColor == value) return;
    _bookmarkColor = value;
    notifyListeners();
    _save();
  }

  void setThemeMode(ThemeMode value) {
    if (!_ready || _themeMode == value) return;
    _themeMode = value;
    notifyListeners();
    _save();
  }

  void setThemePalette(AppPalette value) {
    if (!_ready || _themePalette == value) return;
    _themePalette = value;
    notifyListeners();
    _save();
  }

  void _save() {
    final speed = _speed.name;
    final auto = _autoNextPage;
    final follow = _followSentence;
    final textSize = _textSize.name;
    final textAlignment = _textAlignment.name;
    final lineSpacing = _lineSpacing.name;
    final pageView = _pageView.name;
    final pageAnimationEnabled = _pageAnimationEnabled;
    final pageAnimationEffect = _pageAnimationEffect.name;
    final bookmarkShape = _bookmarkShape.name;
    final bookmarkColor = _bookmarkColor.name;
    final themeMode = _themeMode.name;
    final themePalette = _themePalette.name;
    _writeTail = _writeTail.then((_) async {
      try {
        await _store.saveReadingPreferences(
          speed: speed,
          autoNextPage: auto,
          followSentence: follow,
          textSize: textSize,
          textAlignment: textAlignment,
          lineSpacing: lineSpacing,
          pageView: pageView,
          pageAnimationEnabled: pageAnimationEnabled,
          pageAnimationEffect: pageAnimationEffect,
          bookmarkShape: bookmarkShape,
          bookmarkColor: bookmarkColor,
          themeMode: themeMode,
          themePalette: themePalette,
        );
        _saveFailureReported = false;
      } catch (_) {
        if (_disposed) {
          debugPrint('Okuma tercihleri kalıcı kaydedilemedi.');
          return;
        }
        if (!_saveFailureReported) {
          _saveFailureReported = true;
          _errorMessage = 'Okuma tercihleri kalıcı kaydedilemedi.';
          _errorRevision++;
          notifyListeners();
        }
      }
    });
  }

  bool claimError(int revision) {
    if (revision <= _claimedErrorRevision) return false;
    _claimedErrorRevision = revision;
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class ReadingPreferencesScope extends InheritedWidget {
  const ReadingPreferencesScope({
    super.key,
    required this.preferences,
    required super.child,
  });

  final ReadingPreferences preferences;

  static ReadingPreferences? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ReadingPreferencesScope>()
      ?.preferences;

  static ReadingPreferences of(BuildContext context) =>
      maybeOf(context) ?? ReadingPreferences.instance;

  @override
  bool updateShouldNotify(ReadingPreferencesScope oldWidget) =>
      preferences != oldWidget.preferences;
}
