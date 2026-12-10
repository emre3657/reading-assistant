# Okuma Asistanı

Görsellerden metin çıkaran, yazılan veya yapıştırılan metinleri seslendiren ve içerikleri cihazda saklayan Flutter mobil uygulaması.

Android ve iOS hedeflenir. Geliştirme ve manuel kontroller Android Pixel 5 emülatöründe yapılmaktadır. Gerçek cihaz ve iOS doğrulaması henüz tamamlanmamıştır.

## Özellikler

Uygulama açılırken platform açılış ekranı gösterilir. İlk açılışta kısa, sessiz kitap animasyonu bir kez oynatılır; “Atla” veya sistemin hareket azaltma tercihiyle geçilebilir. Bu kurulum bilgisi yedeğe dahil edilmez.

Yeni kurulumlarda atlanabilir üç adımlı kısa tanıtım gösterilir. Ana menüdeki “Kullanım rehberi”nden konulara göz atabilir veya tanıtımı tekrar açabilirsin. Tanıtım durumu bu kuruluma aittir ve yedeğe alınmaz.

Ana menüdeki “Destek” ve “Gizlilik Politikası” bağlantıları harici tarayıcıda açılır ve internet bağlantısı gerektirir.

### Metin oluşturma ve OCR

- Galeriden görsel seçme, önizleme, değiştirme ve kaldırma.
- Kamerayla fotoğraf çekip aynı önizleme ve metin çıkarma akışında kullanma.
- “Belge tara” ile tek veya birden fazla sayfayı tarayıp mevcut metin çıkarma ve taslak akışına ekleme. Fotoğraf çekme ve galeri seçenekleri ayrıca kullanılabilir; bir görsel değiştirilirken yalnız bir sayfa taranır.
- Görseli sola veya sağa 90° döndürme.
- OCR öncesinde dört köşesi düzenlenebilen ve içinden sürüklenerek taşınabilen manuel kırpma ve perspektif düzeltme; mevcut metin varsa uygulamadan önce onay isteme. Bu işlem kitap kıvrımını düzeltmez.
- Latin karakter modeliyle cihaz üzerinde metin çıkarma.
- Görsel kullanmadan metin yazma veya yapıştırma.
- Metni onayla temizleme; yazma alanını temizleyerek kapatma.
- Metni elle düzeltme ve düzenlenmiş metni değiştiren işlemlerden önce onay isteme.
- Başarılı OCR sonrasında metin biçimlendirme bölümüne otomatik kaydırma.

OCR satırları konumlarına göre okuma sırasına yerleştirilmeye çalışılır. Ham metinde boş paragraf satırları varsa veya metin satırlarla kesin eşleşmiyorsa ham sıra korunur. “Satırları birleştir” seçeneği basılı satır sonlarını birleştirir; yerleşimden başlık, paragraf, liste ve belirgin dize ayrımlarını, ayrıca satır sonunda tireyle bölünmüş kelimeleri tahmin eder. Bu ayrımlar kesin değildir. Yeni görsel taslaklarında varsayılan olarak açıktır ve OCR öncesinde veya sırasında değiştirilebilir. Kapatıldığında satır sonları gösterilir; elle düzenleme varsa önce onay istenir. Ham OCR sonucu oturumda korunur.

Satır birleştirme açıkken, yerleşim ve metin aralıklarıyla güvenle belirlenen ayrı dipnotların arasına boş satır eklenir. Belirsiz durumlar değiştirilmez; eski kayıtlar yeniden yazılmaz.

Belge tarayıcı Android'de ML Kit’in tam modunu, iOS'ta VisionKit'i kullanır. Android'de tarayıcı bileşenleri ilk kullanımda Google Play Services tarafından indirilebilir; çevrimdışı ilk açılış garanti değildir. ML Kit açılamazsa paket bildirim vermeden kendi manuel kırpma yoluna geçebilir; bu yol büyük görselleri küçültüp JPEG olarak kaydeder. “Fotoğraf çek” alternatifi kullanılabilir. iOS tarayıcısı bazı cihazlarda kullanılamayabilir ve çoklu taramada sınırı aşan sayfaları sonradan atar; uygulama sayıyı bildirir. Görsel değiştirmede fazladan sayfa varsa hiçbir değişiklik uygulanmaz. Tarama sonrasında ikinci bir kırpma otomatik açılmaz; sonuç üzerinde mevcut kırpma ve döndürme araçları kullanılabilir. Tarayıcı işlemesi OCR başarısını garanti etmez.

### Sesli okuma

Metinler cihazın TTS motoruyla Türkçe seslendirilir.

- Başlatma, duraklatma, devam etme ve durdurma.
- Önceki/sonraki cümle ve başa dönme.
- Okunan cümleyi metinde vurgulama.
- Ses motoru kelime ilerlemesi bildirdiğinde okunan kelimeyi ayrıca arka plan ve alt çizgiyle vurgulama.
- Kayıtlı sayfada bir cümleye dokunup “Buradan oku” ile okumaya o cümleden başlama.
- İsteğe bağlı olarak okunan cümleyi otomatik takip etme; elle kaydırınca takip duraklatılır.
- 0.75×, 0.8×, 0.9×, 1×, 1.25× ve 1.5× hız seçenekleri.
- “Görünüm ve sesli okuma” içindeki “Ses” bölümü açılarak cihazdaki Türkçe sesler seçilip örnekleri dinlenebilir. Örnek dinlemek için aktif veya duraklatılmış okuma durdurulmalıdır; ses değişikliği sonraki okumada uygulanır.
- İlk ekran, sayfa ekleme ve kayıtlı sayfa okuma/düzenleme metinleri için yazı boyutu, hizalama ve satır aralığı seçenekleri.
- Metin ekranlarında altta kompakt dinleme kontrolleri bulunur; durdurma ve başa dönme “Diğer seçenekler” menüsündedir. Ana ekranda hız ve görünüm ayarları, üstteki “Diğer seçenekler” menüsündeki “Görünüm ve sesli okuma” üzerinden açılır.

Devam et, mevcut cümlenin başından okur. Okuma sırasında hız değiştirilirse aynı cümle yeni hızla yeniden başlar. İlk ekranda kaydetme veya Kayıtlarım'a geçiş ve kayıtlı sayfada düzenleme okumayı duraklatır; dönüşte Devam et ile sürdürülür. Değişen kayıtlı metin kaydedilirse eski okuma oturumu sona erer.

İlk ekranda ve sayfa eklerken metni düzenlemek veya okumayla çakışan görsel işlemleri başlatmak için onay istenir; vazgeçildiğinde okuma devam eder.

### İçerikler ve sayfalar

İçerikler yerleşik veya kullanıcı tarafından oluşturulan kategorilerle SQLite veritabanında saklanır. Her içerik birden fazla sıralı sayfa içerebilir.

- İlk ekrandaki metni yeni içeriğin ilk sayfası olarak kaydetme.
- “Kayıtlarım” ekranında başlık arama, çoklu kategori filtresi ve oluşturma tarihine göre sıralama.
- Kategori oluşturma, yeniden adlandırma ve kayıtları başka kategoriye taşıyarak silme.
- Mevcut içeriğe aynı ekranda galeri/OCR veya yazma/yapıştırma yoluyla sayfa ekleme.
- İlk ekranda veya sayfa eklerken galeriden tek ya da birden fazla görsel seçme; kamera ve galeriden aynı taslağa yeni sayfalar ekleme. Bir ekleme oturumunda en fazla 20 görsel bulunur; kayıtlı belgenin toplam sayfa sayısı sınırlanmaz. Taslaklar sıralanabilir, düzenleme ekranında aralarında geçiş yapılabilir ve sırayla OCR sonrası birlikte kaydedilebilir. Sayfaları eklerken boş metin varsa sıralamadaki ilk boş taslak açılır ve metin alanına kaydırılır.
- Açık sayfayı dinleme ve yalnızca o sayfanın metnini düzenleme.
- Sayfa düzenleme taslağını onayla temizleme; kayıt ayrıca kaydedilene kadar değişmez.
- Genel görünüm ayarındaki “Sayfa görünümü” Sade veya kâğıt tonlu Kitap olarak tüm ana metinlere uygulanır ve cihazda saklanır.
- Ana menüdeki “Tema” ile Sistem/Açık/Koyu görünümü ve Turkuaz, Mavi, Mor veya Yeşil paleti seçilebilir; seçimler cihazda ve yedekte saklanır.
- Kayıtlı sayfa okuma ayarlarında isteğe bağlı Yumuşak belirme, Dikey kayma veya kıvrımlı Sayfa çevirme geçişi ve önizlemesi bulunur; sistemin hareket azaltma tercihi uygulanır.
- Son dinlenen sayfa ve cümle cihazda saklanır; “Kaldığın yerden devam et” konumu gösterir, Sesli oku'ya basıldığında cümlenin başından okunur. Seslendirme başlatılamazsa tekrar denemede konum korunur. Sayfa metni değiştirilirse konum geçersiz olur; son sayfa tamamlanınca temizlenir.
- Her içeriğe bir manuel ayraç konabilir; okumaya devam etmek ayracı taşımaz. “Ayraca git” okumayı başlatmadan işaretli cümleyi açar. İşaretli sayfanın metni değişirse ayraç sayfanın başına döner.
- Okuma ayarlarında ayraç biçimi (Şerit, Kurdele veya Köşe ayracı) ve rengi seçilebilir; okuma başlarken görsel ayraç çekilir, kayıtlı konum korunur.
- Aynı içerikte tekrar eden üst satırlar, üstte veya altta ayrı algılanan sayfa numaraları ve sayfa altındaki numaralı dipnotlar için yeni adaylar bulunduğunda okuma engellenmeden “İncele” bildirimi gösterilir. “Yeni” etiketi henüz karar verilmemiş adayları belirtir; Kaydet, işaretlenmeyenler dahil gösterilen adayların kararlarını saklar. Yeni adaylar seçilene kadar okunur; görüntülenip süresi dolan veya incelemesi açılan adaylar için aynı okuma ekranında bildirim tekrarlanmaz. Sayfadan ayrılınca kaldırılan bildirim yeniden gösterilebilir. Seçimler yalnızca sesli okumayı etkiler; metin silinmez. İçerik ve kayıtlı sayfa menüsündeki “Sesli okumada atlanacaklar” ile belge genelindeki kararlar incelenip geri alınabilir. Okuma sırasında kaydedilen seçimler sonraki okuma başlatıldığında uygulanır. Sayfa numaraları ve dipnotlar tek seçimle topluca atlanabilir; “Bulunanları incele” bölümünde yanlış bulunanlar tek tek seçimden çıkarılır. Her numaranın ve her dipnotun kararı `document_header_decisions` tablosunda ayrı satırdır ve yedeğe dahildir; sonradan bulunan dipnotlar önceki onaylarla atlanmaz. Düzenlenmiş veya yerleşimi eşleşmeyen metinlerde aday çıkarılmaz; dört basamaklı sayılar ve başka metinle aynı OCR satırındaki numaralar güvenilir ayrım yapılamadığından önerilmez.
- Dipnot tespiti yalnızca sayfa altındaki, Arap rakamıyla numaralı notları arar (kaynak ve açıklama ayrımı yok). Not, gövdeden ayrı bir blok olduğunu gösteren yerleşim kanıtı gerektirir: harfleri gövdeden belirgin biçimde dar olmalı; tek başına notun üstünde ayrıca boşluk bulunmalıdır. Yalnız “altta ve sayıyla başlıyor” yeterli değildir; gövdeyle aynı boyda numaralı liste, tarih ve sayıyla başlayan gövde satırları aday olmaz. Her dipnotun satır aralıkları ayrı ayrı doğrulanır; sırası veya metin eşlemesi bozuk (örneğin tireyle birleşmiş ya da sağ parçası öne alınmış satırlı) bir dipnot kısmen dışlanmaz, hiç önerilmez. OCR’ın yanlış okuduğu numara düzeltilmez. Notun altında belirgin boşlukla ayrılan başlık, kaynak satırı veya alt bilgi nota katılmaz ve okunmaya devam eder. Notların gövdedeki işaretleri ve gövdeden notlara bağlantı sonraki aşamadır; işaret rakamı okunmaya devam eder.
- Başlık ve kategoriyi içerik menüsünden, sayfa metinlerinden bağımsız düzenleme.
- Menüden “Kayıt seç” veya “Sayfa seç” ile ya da öğeye uzun basarak çoklu seçim; “Tümünü seç” ile seçimleri topluca değiştirme ve onayla atomik silme. Tekli silme seçenekleri de kullanılabilir.
- Sayfa okuma ekranında önceki/sonraki düğmeleri veya sayfa göstergesine dokunup numara girerek kayıtlı sırada gezinme; geçişte okuma durdurulur ve yeni sayfa otomatik okunmaz. Düzenleme sırasında gezinme gizlenir; düzenlemeden vazgeçerken kaydedilmemiş değişiklikler için onay istenir.
- Çoklu taslak ayrıntısında (düzenlenebilir metnin dışında) ve kayıtlı sayfa okuma ekranında sağa veya sola kaydırarak sayfa değiştirme.
- Çok sayfalı içeriklerde “Görünüm ve sesli okuma” ayarlarındaki varsayılan kapalı “Sonraki sayfayı otomatik oku” anahtarı, sayfa doğal olarak bittiğinde sonraki sayfayı okur. Son veya boş sayfada okuma biter. Bekleyen geçiş Durdur, anahtarı kapatma veya arka plana geçme ile iptal edilir.
- Sayfaları basılı tutup (veya tutamaçtan) sürükleyerek yeniden sıralama; yeni sıra tek SQLite transaction'ıyla kaydedilir, hatada önceki sıra korunur.
- Ana ekrandaki “Yedekle ve geri yükle” menüsüyle belgeleri, kategorileri, sayfa sırasını, okuma konumlarını, ayraçları, genel tercihleri, mevcutsa OCR satır yerleşimini ve üst satır kararlarını yerel dosyaya yedekleme.

Yedek UTF-8 JSON biçimindedir: kökte `format: reading-assistant`, `version: 3` ve `data` bulunur. `data` içinde `categories`, `documents`, `pages`, `page_ocr_layout`, `document_header_decisions`, `reading_positions`, `bookmarks` ve `reading_preferences` kayıt dizileri SQLite alan adlarıyla yer alır. Sürüm 3, sürüm 2 ile aynı tabloları kullanır; tek fark `document_header_decisions` içinde `footnote` türünün geçerli olmasıdır. Sürüm 1, 2 ve 3 şifresiz ve şifreli yedekler açılabilir; sürüm 1 yedeklerinde OCR yerleşimi ve üst satır kararları bulunmaz. Dipnot desteğinden önceki bir uygulama sürümü, bu sürümün aldığı (sürüm 3) yedekleri “desteklenmeyen biçim” diyerek açmaz; yedek bu sürümde veya daha yenisinde geri yüklenmelidir. Geri yükleme mevcut kayıtları ve ayarları yedeğin içeriğiyle değiştirir. Kaydedilmemiş taslaklar ve geçici OCR görselleri yedeğe alınmaz; kayıtlı içeriklerde kalıcı görsel dosyası bulunmaz.

Şifreleme isteğe bağlıdır; şifresiz yedeklerin içeriği dosyaya erişen herkesçe okunabilir. Şifreli yedek için en az 12 karakterli parola gerekir. **Parola unutulursa yedek kurtarılamaz.** Şifreli JSON zarfında `format: reading-assistant-encrypted`, `version: 1`, `cipher: AES-256-GCM`, `kdf: PBKDF2-HMAC-SHA256`, `iterations: 600000`, Base64 `salt` (16 bayt), `nonce` (12 bayt), `ciphertext` ve `tag` (16 bayt) bulunur. Başlık alanları AES-GCM ek doğrulama verisi olarak korunur; eski şifresiz yedekler de açılabilir.

Son sayfa silindiğinde içerik kaydı korunur ve yeniden sayfa eklenebilir. Silme sonrasında kalan sayfalar ekranda kesintisiz numaralanır.

Sayfa ekleme ve metin düzenleme ekranlarından kaydedilmemiş metinle çıkarken düzenlemeye devam etme, kaydetmeden çıkma veya kaydedip çıkma seçenekleri sunulur. Ana ekranda kaydedilmemiş içerikle çıkış için onay istenir. Kaydetme hatasında taslak korunur. Sesli okumada atlanacaklar denetlenemezse yeniden denenebilir veya yalnız o okuma için tüm metin açıkça seçilebilir.

## Çevrimdışı çalışma ve veriler

- Hesap, backend, bulut OCR/TTS servisi veya API anahtarı kullanılmaz.
- Metinler yerel SQLite veritabanında tutulur. İçerik bilgileri `documents`, sayfalar `pages`, mevcut OCR satır geometrisi `page_ocr_layout`, içerik bazlı üst satır, sayfa numarası ve dipnot kararları `document_header_decisions` tablosundadır.
- Okuma hızı, yazı boyutu, metin hizalaması, satır aralığı, cümle takibi ve otomatik sonraki sayfa tercihleri uygulama genelinde cihazda saklanır.
- Ses tercihi cihaza özgüdür ve uygulama yedeğine dahil edilmez. Ses artık bulunamazsa varsayılan kullanılır.
- Fotoğraflar kayıtlı içeriğin parçası olarak saklanmaz; kullanıcının galerisindeki orijinaller silinmez.
- Taramalar işlem sırasında uygulamaya özel geçici alanda tutulur. Paket çıktıları kopyalama sonrasında temizlenmeye çalışılır; uygulamanın kopyaları taslakta veya OCR işleminde kullanıldıkları sürece korunur. Temizleme başarısız olursa veya işlem sırasında uygulama sonlandırılırsa geçici dosyalar kalabilir. Android paketinin yedekleme kuralları uygulamaya özel harici `Pictures` dizinini sistem bulut yedeği ve cihaz aktarımından çıkarır; mevcut Android otomatik yedekleme varsayılanları diğer uygulama verileri için devam eder.
- OCR satır metni, koordinatları ve görsel boyutları eşleşen OCR metniyle birlikte sayfa kaydedildiğinde yerel olarak saklanır. Metin düzenlenirse satır-metni eşlemesi geçersizleştirilir; ham OCR bilgisi kaynak olarak korunur ve artık otomatik dışlama için kullanılmaz. Eski kayıtlar ile elle yazılmış veya eşlemesi bulunmayan sayfalarda OCR yerleşimi olmayabilir. Satır sonu tireleriyle birleşen ardışık satırlar önceden eşlemeyi kesiyordu; eşleme düzeltildi. Eski kayıtlarda boş kalan satır aralıkları, yalnızca sayfa metni OCR metniyle aynıysa ve her aralık kendi satır metnini tam kapsıyorsa analiz sırasında bellekte yeniden türetilir; veritabanına ve kayıtlı metne hiçbir şey yazılmaz.

Android OCR modeli uygulamayla paketlenir; ilk kullanımda model indirmek gerekmez. Android **release** derlemesinde `INTERNET` izni kaldırılmıştır ve bu yapılandırmayla OCR emülatörde doğrulanmıştır. Debug/profile sürümleri geliştirme için internet izni taşıyabilir.

ML Kit telemetri bileşenleri içerir. Release internet izninin kaldırılması, bu bileşenlerin SDK içinde kapatılması anlamına gelmez.

Android'de yalnızca kurulu ve ağ gerektirmediğini bildiren Türkçe TTS sesleri listelenir; varsayılan davranış bu seslerden birini seçer. Ses verilerinin ilk kurulumu internet gerektirebilir. TTS motoru ayrı bir sistem uygulaması olabileceğinden uygulamanın internet izni, motorun ağ erişimini belirlemez. iOS sesleri için eklenti ağ gereksinimi bildirmez; çevrimdışı çalışma henüz doğrulanmamıştır.

## Geliştirme

Flutter SDK (en az 3.47 ve Dart 3.13.5) ve hedef platformun geliştirme araçları gereklidir. Mevcut minimum sürümler Android API 24 ve iOS 15.5'tir. iOS derlemesi için macOS/Xcode gerekir.

```bash
flutter pub get
dart format lib test
flutter analyze
flutter test
flutter run
```

Uygulama ikonlarını `assets/branding/app_icon.png` kaynağından yeniden üretmek için `dart run tool/generate_app_icons.dart` çalıştırın. Android adaptive ikonunun arka plan rengi `android/app/src/main/res/values/ic_launcher_background.xml` dosyasındadır.

Android release imzalama: Release derlemeleri `android/key.properties` içindeki upload key ile imzalanır; dosya veya keystore yoksa derleme açıklayıcı bir hatayla durur (debug anahtarına dönülmez). `key.properties` ve `*.jks` Git dışındadır; yedeğini güvenli bir yerde tutun.

```powershell
keytool -genkeypair -v -storetype JKS -keysize 2048 -validity 10000 -alias upload -keystore android\app\upload-keystore.jks
```

`android/key.properties`:

```properties
storeFile=app/upload-keystore.jks
storePassword=...
keyAlias=upload
keyPassword=...
```

```bash
flutter build appbundle --release
```

Temel bağımlılıklar: `material_ui`, `image_picker`, `google_mlkit_text_recognition`, `image`, `flutter_tts`, `sqflite`, `file_picker` ve `path_provider`. Sürümler için [pubspec.yaml](pubspec.yaml) ve [pubspec.lock](pubspec.lock) dosyalarına bakın.

Testler arayüz/controller akışlarını, metin biçimlendirmeyi, cümle bölmeyi ve gerçek SQLite üzerinde veritabanı işlemlerini kapsar. Sahte OCR/TTS servisleriyle geçen testler, gerçek motor veya cihaz davranışının doğrulandığı anlamına gelmez.

## Sınırlamalar

- OCR, Türkçe karakterleri, dipnotları ve kaynak numaralarını yanlış okuyabilir. Otomatik yazım düzeltme yoktur.
- Görsel yönü kullanıcı tarafından düzeltilir. Çok sütunlu metin ve tablolarda okuma sırası garanti edilmez.
- Satır birleştirme ve cümle bölme sezgiseldir; şiir ve şarkı sözlerinde satır birleştirme kapalı bırakılabilir.
- Otomatik sayfa geçişi yalnızca çok sayfalı kayıtlı içerik okuma ekranındadır.
- Arka planda/ekran kilitliyken dinleme desteklenmez.
- TTS eklentisi ilerleme olaylarında konuşma kimliği bildirmediğinden, aynı metin hemen yeniden okunurken gecikmiş bir olay kelime vurgusunu geçici olarak şaşırtabilir.
- Metin sürüm geçmişi ve bulut senkronizasyonu yoktur.
- Görsel seçici/kamera eklentisinin geçici dosyaları için genel temizlik henüz yoktur. Uygulamanın oluşturduğu kırpma kopyaları artık kullanılmadığında, döndürme kopyaları OCR tamamlanınca temizlenir; işlem sırasında uygulama sonlandırılırsa dosya kalabilir.
- Android, sayfa eklerken kamera açıkken uygulamayı sonlandırırsa fotoğraf yanlış içeriğe uygulanmaz; ilgili sayfada yeniden çekmek gerekir.
- Android, mevcut içeriğe çoklu görsel seçilirken uygulamayı sonlandırırsa görseller yanlış içeriğe eklenmez; seçim ilgili içerikten tekrarlanmalıdır.
- Android, mevcut taslağa görsel ekleme veya taslaktaki görseli değiştirme sırasında uygulamayı sonlandırırsa kaydedilmemiş taslak kurtarılamaz; işlem yeniden yapılmalıdır.
- İşletim sistemi tarayıcı açıkken uygulama sürecini sonlandırırsa tarama sonucu ve kaydedilmemiş taslaklar kurtarılmayabilir. Android yedek tarayıcısında büyük fotoğraflar paket tarafından yaklaşık 2048 piksel ölçeğine indirilebilir; normal kamera karşılaştırma için korunmuştur.

Kod ve çalışma kuralları için [Copilot talimatlarına](.github/copilot-instructions.md) bakın.
