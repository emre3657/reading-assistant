import 'package:material_ui/material_ui.dart';

class WelcomeGuide extends StatefulWidget {
  const WelcomeGuide({super.key, required this.onComplete});

  final VoidCallback onComplete;

  @override
  State<WelcomeGuide> createState() => _WelcomeGuideState();
}

class _WelcomeGuideState extends State<WelcomeGuide> {
  int _step = 0;
  bool _finished = false;

  static const _steps = [
    (
      Icons.add_photo_alternate_outlined,
      'Görsel ekle',
      'Galeriden görsel seç, Fotoğraf çek veya Belge tara ile başla. '
          'İstersen Metin yaz veya yapıştır ile devam et.',
    ),
    (
      Icons.edit_note,
      'Metni hazırla',
      'Gerekirse görseli kırp veya döndür; Metni çıkar ile metni oluştur. '
          'Sonucu kontrol edip düzeltebilirsin.',
    ),
    (
      Icons.headphones,
      'Dinle ve sakla',
      'Sesli oku ile dinle; Metni kaydet ile daha sonra açmak üzere sakla.',
    ),
  ];

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onComplete();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, title, description) = _steps[_step];
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Kısa tanıtım')),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: ExcludeSemantics(
                    child: CircleAvatar(
                      radius: 56,
                      backgroundColor: colors.primaryContainer,
                      child: Icon(
                        icon,
                        size: 64,
                        color: colors.onPrimaryContainer,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Semantics(
                  liveRegion: true,
                  container: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Adım ${_step + 1} / ${_steps.length}',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      const SizedBox(height: 8),
                      ExcludeSemantics(
                        child: LinearProgressIndicator(
                          value: (_step + 1) / _steps.length,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(description, style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 24),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: _finish,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(64, 48),
                      ),
                      child: const Text('Atla'),
                    ),
                    if (_step > 0)
                      OutlinedButton(
                        onPressed: () => setState(() => _step--),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(64, 48),
                        ),
                        child: const Text('Geri'),
                      ),
                    FilledButton(
                      onPressed: _step == _steps.length - 1
                          ? _finish
                          : () => setState(() => _step++),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(64, 48),
                      ),
                      child: Text(
                        _step == _steps.length - 1 ? 'Başla' : 'İleri',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GuideScreen extends StatelessWidget {
  const GuideScreen({super.key});

  static const _bold = TextStyle(fontWeight: FontWeight.bold);
  static const _sections = [
    (
      Icons.add_photo_alternate_outlined,
      'Görsel ekleme',
      [
        [
          TextSpan(text: 'Galeriden görsel seç', style: _bold),
          TextSpan(text: ', '),
          TextSpan(text: 'Fotoğraf çek', style: _bold),
          TextSpan(text: ' veya '),
          TextSpan(text: 'Belge tara', style: _bold),
          TextSpan(text: ' ile başla.'),
        ],
        [
          TextSpan(text: 'Gerekirse '),
          TextSpan(text: 'Kırp', style: _bold),
          TextSpan(text: ', '),
          TextSpan(text: 'Sola döndür', style: _bold),
          TextSpan(text: ' veya '),
          TextSpan(text: 'Sağa döndür', style: _bold),
          TextSpan(text: ' araçlarını kullan.'),
        ],
        [
          TextSpan(text: 'Metni çıkar', style: _bold),
          TextSpan(text: ' ile metni oluştur.'),
        ],
      ],
      'Gerekirse taranan görseli yeniden kırpabilirsin.',
    ),
    (
      Icons.collections_outlined,
      'Çoklu taslaklar ve sayfalar',
      [
        [
          TextSpan(text: 'Birden çok görsel seçtiğinde '),
          TextSpan(text: 'Sayfa taslakları', style: _bold),
          TextSpan(text: ' açılır.'),
        ],
        [
          TextSpan(text: 'Sayfa ekle', style: _bold),
          TextSpan(text: ' ile ekle; '),
          TextSpan(text: 'Yukarı', style: _bold),
          TextSpan(text: ' ve '),
          TextSpan(text: 'Aşağı', style: _bold),
          TextSpan(text: ' ile sırala.'),
        ],
        [
          TextSpan(text: 'Tüm sayfalardan metin çıkar', style: _bold),
          TextSpan(text: ' ile henüz metin çıkarılmamış boş taslakları işle.'),
        ],
        [TextSpan(text: 'Bir taslağı açıp önceki ve sonraki sayfaya geç.')],
        [
          TextSpan(
            text:
                'Sayfalar arasında sağa veya sola kaydırarak da gezinebilirsin. '
                'Düzenlenebilir metnin dışından kaydır.',
          ),
        ],
      ],
      'Bir oturumda en fazla 20 görsel eklenir.',
    ),
    (
      Icons.edit_note,
      'Metni hazırlama',
      [
        [TextSpan(text: 'Çıkan metni kontrol edip düzelt.')],
        [
          TextSpan(text: 'Görsel kullanmadan başlamak için '),
          TextSpan(text: 'Metin yaz veya yapıştır', style: _bold),
          TextSpan(text: ' seçeneğini kullan.'),
        ],
        [
          TextSpan(text: 'Satırları birleştir', style: _bold),
          TextSpan(text: ' ile satır sonlarını düzenle.'),
        ],
      ],
      'Paragraf ve başlık ayrımları tahmin edilir.',
    ),
    (
      Icons.volume_up_outlined,
      'Sesli okuma',
      [
        [
          TextSpan(text: 'Sesli oku', style: _bold),
          TextSpan(text: ' ile başla; '),
          TextSpan(text: 'Duraklat', style: _bold),
          TextSpan(text: ', '),
          TextSpan(text: 'Devam et', style: _bold),
          TextSpan(text: ' ve cümle düğmelerini kullan.'),
        ],
        [
          TextSpan(text: 'Kayıtlı sayfada bir cümleye dokunup '),
          TextSpan(text: 'Buradan oku', style: _bold),
          TextSpan(text: ' seçeneğini kullan.'),
        ],
        [
          TextSpan(text: 'Elle kaydırdıktan sonra '),
          TextSpan(text: 'Okunan cümleye dön', style: _bold),
          TextSpan(text: ' ile takibe dön.'),
        ],
      ],
      'Ses motoru desteklerse okunan kelime de vurgulanır.',
    ),
    (
      Icons.playlist_remove,
      'Sesli okumada atlanacaklar',
      [
        [
          TextSpan(
            text: 'Okuma başladığında yeni adaylar bulunursa bildirimdeki ',
          ),
          TextSpan(text: 'İncele', style: _bold),
          TextSpan(
            text: ' ile üst başlıkları, sayfa numaralarını ve dipnotları seç.',
          ),
        ],
        [
          TextSpan(text: 'Kararlarını değiştirmek için '),
          TextSpan(text: 'Sesli okumada atlanacaklar', style: _bold),
          TextSpan(text: ' menüsünü aç.'),
        ],
      ],
      'Yalnız seçtiklerin atlanır; görünen metin değişmez. Dinleme sırasında '
          'kaydedilen seçimler sonraki dinlemede uygulanır. “Yeni”, henüz '
          'karar verilmemiş adayları gösterir. Tespit bazılarını bulamayabilir.',
    ),
    (
      Icons.library_books_outlined,
      'Kaydetme ve kayıtlar',
      [
        [
          TextSpan(text: 'Metni kaydet', style: _bold),
          TextSpan(text: ' ile başlık ve kategori seç.'),
        ],
        [
          TextSpan(text: 'Kayıtlarım', style: _bold),
          TextSpan(
            text: ' bölümünde içeriklerini aç, ara veya kategorilerini yönet.',
          ),
        ],
        [
          TextSpan(text: 'Yeni kayıt', style: _bold),
          TextSpan(text: ' oluştur veya içerikte '),
          TextSpan(text: 'Sayfa ekle', style: _bold),
          TextSpan(text: ' ile sayfa ekle.'),
        ],
        [
          TextSpan(
            text:
                'Kayıtlı sayfada önceki ve sonraki sayfa düğmelerini kullan. '
                'Sayfalar arasında sağa veya sola kaydırarak da gezinebilirsin.',
          ),
        ],
      ],
      null,
    ),
    (
      Icons.bookmark_border,
      'Kaldığın yer ve ayraç',
      [
        [
          TextSpan(text: 'Kaldığın yerden devam et', style: _bold),
          TextSpan(text: ' ile son dinlediğin konumu aç.'),
        ],
        [
          TextSpan(text: 'Ayrı bir yeri '),
          TextSpan(text: 'Ayraç koy', style: _bold),
          TextSpan(text: ' ile işaretle; '),
          TextSpan(text: 'Ayraca git', style: _bold),
          TextSpan(text: ' ile oraya dön.'),
        ],
      ],
      null,
    ),
    (
      Icons.palette_outlined,
      'Görünüm',
      [
        [
          TextSpan(text: 'Tema', style: _bold),
          TextSpan(text: ' ile renkleri değiştir.'),
        ],
        [
          TextSpan(text: 'Görünüm ve sesli okuma', style: _bold),
          TextSpan(text: ' ile yazıyı, sesi, hızı ve '),
          TextSpan(text: 'Okunan cümleyi takip et', style: _bold),
          TextSpan(text: ' ayarını değiştir.'),
        ],
      ],
      null,
    ),
    (
      Icons.backup_outlined,
      'Yedekleme ve geri yükleme',
      [
        [
          TextSpan(text: 'Yedekle ve geri yükle', style: _bold),
          TextSpan(text: ' bölümünü aç.'),
        ],
        [TextSpan(text: 'Yerel yedek oluştur veya bir yedeği aç.')],
      ],
      'Geri yükleme mevcut kayıt ve ayarları yedektekilerle değiştirir. '
          'Parolalı yedeğin parolasını unutursan yedek açılamaz.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Kullanım rehberi')),
      body: ListView(
        children: [
          ListTile(
            leading: const ExcludeSemantics(
              child: Icon(Icons.play_circle_outline),
            ),
            title: const Text('Kısa tanıtımı tekrar aç'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (context) =>
                    WelcomeGuide(onComplete: () => Navigator.of(context).pop()),
              ),
            ),
          ),
          for (final (icon, title, steps, note) in _sections)
            ExpansionTile(
              leading: ExcludeSemantics(child: Icon(icon)),
              title: Text(title),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var index = 0; index < steps.length; index++)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(text: '${index + 1}. '),
                                ...steps[index],
                              ],
                            ),
                          ),
                        ),
                      if (note != null)
                        Text(
                          'Not: $note',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
