# eptran KOReader eklentisi

KOReader içinden eptran kütüphanesini kullanmak için.

- **Kütüphane:** ciltleri listeler, epub'ı indirir ve açar.
- **Güncellemeler:** okuyucu düzeltmeleri birleşince Release'teki epub güncellenir; eklenti
  bunu görüp yenisini indirmeyi önerir. Okuma konumu ve notlar korunur.
- **Düzeltme öner:** eptran'dan indirilen bir kitapta metin seçince vurgulama menüsünde
  "Düzeltme öner (eptran)" çıkar. Öneri sitedeki kuyruğa gider, oradan kütüphaneye PR
  olarak açılır ve onaylanınca girer (sitedeki "düzelt" düğmesiyle aynı yol).

- **Bookshelf rafı:** [Bookshelf](https://github.com/AndyHazz/bookshelf.koplugin) kuruluysa
  eptran kütüphanesi orada kapaklı, serili bir raf olarak eklenebilir (aşağıya bak).
- **Eklenti sürümü:** yeni sürüm çıkınca bir kez haber verir; menüde "Eklenti sürümü"
  ile elle de denetlenebilir.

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

## Bookshelf ile

Bookshelf, KOReader'a kapak ızgarası ve seri görünümü olan bir ana ekran ekleyen ayrı bir
eklentidir. İkisi birlikte kuruluysa:

1. Bookshelf'te yeni bir raf ekle (raf düzenleyicide **Source / grouping**).
2. Kaynak olarak **eptran kütüphanesi**'ni seç ve kaydet.

Rafta bütün ciltler kapaklarıyla, seri adı ve cilt numarasıyla görünür. İndirilmemiş bir
cilde bir kez dokununca üst panelde önizlenir, ikinci dokunuşta indirilir ve açılır; uzun
basınca bölüm sayısı, özet ve indirme penceresi çıkar. Yeni sürümü olan cildin başlığında
"(güncelleme var)" yazar; kitaba uzun basınca Eylemler'de **eptran: yeni sürümü indir**
çıkar (aynı düğme KOReader'ın kendi dosya menüsünde de var). Rafı aşağı çekmek kataloğu
yeniler. Raf ağ yokken son bilinen hali gösterir; kapaklar cihazda önbelleğe alınır.

Bookshelf kurulu değilse eklenti eskisi gibi çalışır (Araçlar → eptran).

## Hareketler ve kısayollar

"eptran: kütüphane" ve "eptran: güncellemeleri denetle" KOReader eylemi olarak kayıtlıdır:
Ayarlar → Dokunma ve hareketler → Hareket yöneticisi'nden bir harekete (ör. köşeye dokunma)
atanabilir, Bookshelf'in başlat menüsüne de eklenebilir.

## Sürüm

Eklentinin sürümü `eptranlib.lua`'daki `PLUGIN_VERSION`'dadır. Eklentiyi değiştiren her
değişiklikte bu ve `koreader/version.json`'daki `surum` birlikte artırılır; eklenti daha yeni
bir sürüm görünce kullanıcıya bir kez haber verir. Testler (KOReader olmadan, LuaJIT ile):

```
pip install lupa
python koreader/tests/test_koplugin.py koreader/eptran.koplugin
```

Release'e yüklemeden önce iş akışı da bu testleri çalıştırır.

## Nasıl çalışır

- Liste: `catalog.json` (repo kökü, raw adres; GitHub API kotası harcamaz).
- Güncelleme: GitHub Releases API'deki asset `updated_at` değeri, indirme sırasında
  kaydedilenle karşılaştırılır. API kotası (saatte 60 istek, oturumsuz) dolarsa liste yine
  çalışır, yalnızca "güncelleme var" işareti görünmez.
- Öneri: `POST <site>/api/suggestions` gövdesi `{sourceKey, chapterIndex, selectedText,
  contextBefore, contextAfter, suggestedText, note}`. `chapterIndex`, epub içindekiler
  listesindeki üst düzey sıradır (0 tabanlı) ve kütüphanedeki `NNN.txt` = `chapterIndex + 1`.

Kod: `eptranlib.lua` KOReader'a bağımsız mantık (test edilebilir), `main.lua` arayüz ve ağ.
