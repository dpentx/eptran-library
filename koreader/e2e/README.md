# Uçtan uca testler

Eklentiyi gerçek KOReader (Linux sürümü) ve Bookshelf içinde dener: raf çizilir, kapaklara ve düğmelere
gerçekten dokunulur, kitap açılır, metin seçilir, KOReader kapatılıp yeniden açılır.

```
python koreader/e2e/calistir.py --koreader <KOReader klasörü> --bookshelf <bookshelf.koplugin> [--foto KLASÖR] [adım ...]
```

Gerekenler: `xvfb`, `pillow`, KOReader'ın `koreader-linux-x86_64-*.tar.xz` dosyası (reader.lua'nın olduğu
klasör verilir) ve Bookshelf'in zip'i. `--foto` verilirse önemli ekranların görüntüsü oraya yazılır;
CI'da çalışmanın dosyaları arasındadır.

| Dosya | İş |
|---|---|
| `calistir.py` | Adımlar. Her senaryo için KOReader'ı temiz ya da bir önceki evde açar, sonucu ve eklentinin uyarılarını okur. |
| `kitaplik.py` | Uydurma deneme kütüphanesi: katalog, Release listesi, kapaklar, özetler, epub'lar. Telifli metin yoktur. |
| `vekil.py` | Eklentinin bütün istekleri buraya gelir (ETag, 304, yönlendirme; yavaş, gecikmeli, kopuk ya da yanıtsız bağlantı). İnternete çıkılmaz, canlı siteye öneri gitmez. |
| `surucu.koplugin/` | KOReader'ın içinde çalışan sürücü: dokunma, seçme, ekrandaki yazıyı bulma, bekleme, arayüzün ne kadar donduğunu ölçme (`S.donma()`). Kullanıcıya giden zip'te yoktur. |
| `senaryolar/` | Adımların Lua dosyaları. `S.dogru(koşul, ad)` bir denetimdir. |

Yeni bir davranış eklerken senaryoya da bir `S.dogru` ekle; testin işe yaradığını görmek için davranışı
bozup testin kaldığına bak.
