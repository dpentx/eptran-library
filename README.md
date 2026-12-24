<p align="center"><img src=".github/logo.svg" width="96" height="96" alt=""></p>

<h1 align="center">eptran-library</h1>

eptran'ın bitmiş çevirilerinin kütüphanesi. Çeviri pipeline'ı (eptran reposundaki
GitHub Actions) staging dallarına yazar; kitap onaylanınca `main`'e alınır.
Bu repo public'tir ve **sadece çeviriyi** tutar: orijinal (İngilizce) metin
burada saklanmaz.

## Okuma

- **Site:** okuyucu sitesi bölümleri buradan okur.
- **Epub:** her cilt, etiketi cilt slug'ı olan Release'te (`<slug>_tr.epub`).
- **KOReader:** [`koreader/`](koreader/README.md) altındaki eklenti kütüphaneyi listeler,
  indirir, güncellemeleri bildirir ve okurken düzeltme önermeyi sağlar. Bookshelf eklentisi
  kuruluysa kütüphane orada kapaklı, serili bir raf olarak da eklenebilir.
- **OPDS:** her OPDS destekli okuyucu (KOReader, Moon+ Reader, Thorium...) okuyucu sitesinin
  `/opds` adresini katalog olarak ekleyip ciltleri doğrudan indirebilir.

## Yapı

```
catalog.json
<seri-slug>/
  index.json
  <cilt-slug>/
    001.txt
    002.txt
    ...
    cover.jpg
    status.json
    ozet.json      (varsa)
    hafiza.json    (varsa)
```

- `catalog.json`: bütün serilerin `index.json`'larının özeti (ciltler doğal sırayla, kapak
  yolu dahil). Pipeline her yayında baştan yazar, elle düzenlenmez. KOReader eklentisi
  kütüphaneyi bu tek dosyadan okur.
- `cover.jpg`: kitabın kapağı (orijinal epub'tan çıkarılır, ~400px). Varsa okuyucu
  ve izleme siteleri buradan gösterir; yoksa yer tutucu kullanılır. Pipeline
  yazar, elle düzenlenmez.
- `ozet.json`: cildin kısa ve uzun özeti, önemli karakterler, açık uçlar (Gemini; cilt
  bitince üretilir). `hafiza.json`: cildin çeviri hafızası (karakter adları, terimler).
  İkisi birlikte **bir sonraki cildin** çevirisine bağlam olarak verilir, böylece adlar ve
  hitaplar ciltler arasında tutarlı kalır. Kısa özet `catalog.json`'a da girer (OPDS ve
  KOReader kitap bilgisinde gösterir). Pipeline yazar, elle düzenlenmez.
- Metinler Türkçe tipografiyle yayımlanır: “kıvrık” tırnak, ’ kesme işareti, … ve —.
- `.golden/<slug>/`: okuyucu önerilerinden birleşenlerin önce/sonra çiftleri (çeviri
  kalitesi için aday havuzu). Her öneri PR'ıyla gelir, yalnızca birleşince girer. Hiçbir
  çeviri promptuna kendiliğinden aktarılmaz; hangi çiftin kullanılacağını insan seçer.

- Bölüm dosyaları sıfırla doldurulur (`001`, `002`, ...) ki sıralama bozulmasın.
  Dosya numarası sırayla bölüm sırasıdır; web sitesindeki bölüm sırası bununla
  birebir eşleşir.
- `status.json`, pipeline'ın o ciltteki durumunun bir **aynasıdır** (çeviri,
  review, QA, convert aşamaları). Asıl kopya eptran'daki kitap dalında durur;
  burası sadece okunur bilgi içindir, elle düzenlenmez.
- EPUB dosyaları repoda değil, Release'lerde durur (etiket = cilt slug'ı).

## Dallar

- `staging/<cilt-slug>`: kitap çevrilirken pipeline buraya her bölümü ve durum
  aynasını artımlı yazar. Kitabın onay PR'ı eptran'da merge olunca içeriği
  `main`'e alınır ve bu dal silinir.
- `main`: onaylanmış, yayımlanmış kitaplar.
- `oneri/*`: okuyucu düzeltme önerilerinin PR dalları. `yeniden/*`: kısmi yeniden çeviri
  PR dalları (eptran'daki `retranslate.yml`). İkisi de PR sonuçlanınca silinir; birleşince
  site ve Release'teki epub otomatik güncellenir.
- `bekleyenler`: çevirisi bekleyen kitaplar (sıradakiler ve çevirisi sürenler). `bekleyenler.json`
  listesi, `<slug>/kapak.jpg` kapakları ve KOReader eklentisinin gösterdiği, üstünde saat olan
  `<slug>/kapak-saat.jpg`. eptran'daki `scripts/pending_books.py` yazar; kitap yayımlanınca buradan düşer.
- `images` (planlı): PDF modunda çıkarılan görseller. Henüz kullanılmıyor.

## Bölüm dosyası biçimi

Bölüm dosyalarının iki biçimi vardır; hangisini gördüğünüz dala bağlıdır.

**`main` (yayın biçimi)** — okuyucu sitesinin ve düzeltme PR'larının gördüğü:

```
<başlık, ör. "Bölüm 1: ...">

<paragraf>

<paragraf>
```

İlk satır başlıktır, boş satırdan sonra paragraflar gelir (paragraflar boş
satırla ayrılır). Başlık satırında `#` ya da İngilizce başlık yoktur.

**`staging/*` (çalışma biçimi)** — pipeline'ın yazdığı, çeviri sürerken:

```
# <orijinal bölüm başlığı>

<çevrilmiş başlık satırı>

<paragraf>
```

İlk satır `# ` ile başlayan orijinal başlıktır. Kitap `main`'e alınırken
(promote) pipeline bu biçimi yayın biçimine çevirir; dönüşüm tekrar
uygulandığında değişmez. Kural eptran'daki `scripts/lib/chapter_format.py`
dosyasındadır (`convert.py`'deki `load_txt_chapters` ile aynı sonucu verir,
testle korunur). Bu dosyaları okuyan araçlar başlık/gövde ayırmasını kendi
başına yorumlamaz.

## index.json

```json
{
  "seri": "ornek-seri",
  "ad": "Örnek Seri",
  "ciltler": [
    {
      "slug": "cilt-01",
      "baslik": "Cilt 1",
      "yazar": null,
      "bolum_sayisi": 12,
      "epub": "https://github.com/dpentx/eptran-library/releases/download/<etiket>/<dosya>.epub"
    }
  ]
}
```

`ciltler` slug'a göre sıralıdır. Girdiyi pipeline yayın adımında üretir.

## Düzenleme

- Süren çeviriye dokunulmaz: `staging/*` dallarına sadece pipeline yazar.
- Yayımlanmış kitaplarda düzeltme, `main`'e açılan PR'larla yapılır (okuyucu
  önerileri bu yoldan gelecek). Yayın biçimini (ilk satır başlık, sonra
  gerisi) bozmamaya dikkat edin; dosya adı ve numarasını değiştirmeyin.
