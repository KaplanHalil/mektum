# GizliKasa

macOS için açık kaynaklı, parola korumalı şifreli dosya kasası.

Videolarınızı, PDF'lerinizi, resimlerinizi ve diğer belgelerinizi pencereye sürükleyin:
GizliKasa her dosyayı **AES-256-GCM** ile şifreleyip gizli bir kasada saklar. Dosyalar
uygulamanın içinden, **diske hiçbir zaman şifresiz kopya yazılmadan** görüntülenir.

## Özellikler

- 🔐 Açılışta ana parola sorulur (ilk açılışta oluşturulur)
- 🧊 AES-256-GCM şifreleme, PBKDF2-HMAC-SHA256 (600.000 tur) ile anahtar türetme
- 🙈 Kasa Finder'da görünmez: gizli klasör, rastgele UUID dosya adları, şifreli dosya adları, Spotlight dizini kapalı
- 🎬 Dahili video/ses oynatıcı: şifreli dosya parça parça **RAM'de** çözülerek oynatılır;
  QuickTime/IINA geçmişine, "Son Kullanılanlar"a ve "Şimdi Çalıyor" paneline kayıt düşmez
- 📄 Dahili PDF, resim ve metin görüntüleyici (tamamen bellekte)
- 🖐 Sürükle-bırak veya ⌘O ile dosya/klasör ekleme; isteğe bağlı olarak orijinalleri silme
- 🔒 Otomatik kilit: uyku, ekran kilidi, kullanıcı değişimi ve hareketsizlik (1/5/15 dk)
- 📵 Pencere ekran görüntüsü / ekran kaydı / ekran paylaşımında görünmez
- 🔑 Ana parola değiştirme (dosyalar yeniden şifrelenmeden)

## Kurulum

Gereksinim: macOS 13+, Swift 5.9+ (Xcode **veya** yalnızca Command Line Tools).

```bash
git clone <repo-url> GizliKasa && cd GizliKasa
./build.sh --test          # öz-testleri çalıştırır ve build/GizliKasa.app oluşturur
open build/GizliKasa.app
```

İsterseniz `build/GizliKasa.app`'ı `/Applications` klasörüne taşıyın.

## Güvenlik tasarımı

```
parola ──PBKDF2(600k, 16B tuz)──► KEK ──AES-GCM sarar──► DEK (rastgele 256-bit)
DEK ──AES-GCM──► index.bin  (dosya adları, boyutlar, her dosyanın kendi anahtarı)
dosya anahtarı ──AES-GCM, 1 MiB parçalar──► blobs/<uuid>
```

- Kasa konumu: `~/Library/Application Support/GizliKasa/.vault` (izinler `700/600`).
- `vault.json` yalnızca tuz, tur sayısı ve sarılmış anahtarı içerir — gizli bilgi yoktur.
- Her parça kendi nonce'u ve GCM etiketiyle şifrelenir. AAD = dosya kimliği + parça sırası +
  son-parça bayrağı; böylece parçaların değiştirilmesi, yer değiştirmesi veya kırpılması
  tespit edilir. Dosya boyutu da başlıkla karşılaştırılır.
- Video oynatma `AVAssetResourceLoaderDelegate` ile özel `gizlikasa://` şeması üzerinden
  yapılır; AVPlayer yalnızca istediği bayt aralığını alır, yalnızca ilgili parçalar çözülür.
- Kilitlenince anahtarlar ve çözülmüş önbellek bellekten atılır.

Dosya formatının ayrıntıları: [`Sources/GizliKasaCore/ChunkedCipher.swift`](Sources/GizliKasaCore/ChunkedCipher.swift)

## Bilinen sınırlamalar

- **Parolayı unutursanız dosyalar kurtarılamaz.** Arka kapı yoktur.
- Oynatıcı yalnızca macOS'un yerel olarak desteklediği biçimleri açar (MP4, MOV, M4V, MP3,
  M4A, WAV…). MKV/AVI gibi biçimler kasada güvenle saklanır ama dahili olarak oynatılamaz.
- "Orijinali sil" seçeneği dosyanın üzerine yazıp siler; ancak SSD/APFS'de bu, verinin fiziksel
  olarak geri getirilemeyeceğini **garanti etmez**. FileVault'u açık tutmanız önerilir.
- Ekranda görüntülenen içerik o an RAM'de şifresizdir; macOS bellek baskısında swap'a yazabilir
  (FileVault açıkken swap da şifrelidir).
- "Şifresiz Dışa Aktar" bilinçli olarak düz kopya oluşturur.
- Ad-hoc imzalıdır; başka bir Mac'te ilk açılışta sağ tık → Aç gerekebilir.

## Geliştirme

```bash
swift run GizliKasaSelfTest                      # şifreleme + kasa + video akışı testleri
GIZLIKASA_VAULT_PATH=/tmp/deneme/.vault swift run GizliKasa   # geçici kasayla çalıştır
```

Proje yapısı:

| Yol | İçerik |
| --- | --- |
| `Sources/GizliKasaCore` | Kripto, parçalı dosya formatı, kasa, video akış yükleyicisi |
| `Sources/GizliKasa` | SwiftUI arayüzü, görüntüleyiciler, macOS sertleştirmeleri |
| `Sources/GizliKasaSelfTest` | Bağımsız test programı (Command Line Tools'ta XCTest olmadığı için) |
| `build.sh` | Release derleme + `.app` paketi + ad-hoc imza |

Not: macOS 27 SDK'sında SwiftUI `@State` bir makro ve eklentisi yalnızca Xcode ile geliyor;
Command Line Tools ile derlenebilmek için `@ViewState` (= `SwiftUI.State`) kullanılıyor.

## Lisans

MIT — bkz. [LICENSE](LICENSE).
