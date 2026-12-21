# eptran KOReader eklentisi

KOReader içinden eptran kütüphanesini kullanmak için.

- **Kütüphane:** ciltleri listeler, epub'ı indirir ve açar.
- **Güncellemeler:** okuyucu düzeltmeleri birleşince Release'teki epub güncellenir; eklenti
  bunu görüp yenisini indirmeyi önerir. Okuma konumu ve notlar korunur.
- **Düzeltme öner:** eptran'dan indirilen bir kitapta metin seçince vurgulama menüsünde
  "Düzeltme öner (eptran)" çıkar. Öneri sitedeki kuyruğa gider, oradan kütüphaneye PR
  olarak açılır ve onaylanınca girer (sitedeki "düzelt" düğmesiyle aynı yol).

## Kurulum

1. [eptran.koplugin.zip](https://github.com/dpentx/eptran-library/releases/download/koreader/eptran.koplugin.zip)
   dosyasını indir ve aç.
2. Çıkan `eptran.koplugin` klasörünü KOReader'ın `plugins/` klasörüne kopyala
   (Kindle: `koreader/plugins/`, Kobo: `.adds/koreader/plugins/`, Android:
   `koreader/plugins/`).
3. KOReader'ı yeniden başlat. Menü: **Araçlar → eptran**.

Kitaplar varsayılan olarak ana klasördeki `eptran/` altına `<slug>_tr.epub` adıyla iner;
klasör Ayarlar'dan değiştirilebilir. Dosya adını değiştirmemek iyi olur: eklenti eptran
kitabını adından tanır (eklenti üzerinden indirilenleri yeniden adlandırılsa da bulur).

## Nasıl çalışır

- Liste: `catalog.json` (repo kökü, raw adres; GitHub API kotası harcamaz).
- Güncelleme: GitHub Releases API'deki asset `updated_at` değeri, indirme sırasında
  kaydedilenle karşılaştırılır. API kotası (saatte 60 istek, oturumsuz) dolarsa liste yine
  çalışır, yalnızca "güncelleme var" işareti görünmez.
- Öneri: `POST <site>/api/suggestions` gövdesi `{sourceKey, chapterIndex, selectedText,
  contextBefore, contextAfter, suggestedText, note}`. `chapterIndex`, epub içindekiler
  listesindeki üst düzey sıradır (0 tabanlı) ve kütüphanedeki `NNN.txt` = `chapterIndex + 1`.

Kod: `eptranlib.lua` KOReader'a bağımsız mantık (test edilebilir), `main.lua` arayüz ve ağ.
