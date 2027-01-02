# eptran KOReader eklentisi

KOReader içinden eptran kütüphanesini kullanmak için.

- **Kütüphane:** ciltleri listeler, epub'ı ilerleme çubuğuyla indirir ve açar. Çubuğa dokununca indirme
  durdurulabilir ya da arkaya alınabilir: o sırada başka kitap okunur, inince haber verilir.
- **Güncellemeler:** okuyucu düzeltmeleri birleşince Release'teki epub güncellenir; eklenti
  bunu görüp yenisini indirmeyi önerir. Birden çoksa "Hepsini güncelle" sırayla indirir. Okuma konumu ve
  notlar korunur.
- **Düzeltme öner:** eptran'dan indirilen bir kitapta metin seçince vurgulama menüsünde
  "Düzeltme öner (eptran)" çıkar. Öneri sitedeki kuyruğa gider, oradan kütüphaneye PR
  olarak açılır ve onaylanınca girer (sitedeki "düzelt" düğmesiyle aynı yol).
  Kutuda sil tuşu: dokununca bir harf, basılı tutunca ya da sola kaydırınca bir kelime siler
  (KOReader'da basılı tutmak satırın tamamını siler; bu kutuda bilerek değiştirildi).
  **Sıfırla** kutuyu seçilen metne döndürür; kutuya uzun basınca açılan "Pano"daki
  "Son silme işlemini geri al" da çalışır.

- **Sıradaki cilt:** bir cildin sonuna gelince aynı serinin bir sonraki cildi (numarası tam
  bir fazlası) kütüphanede varsa, cihazdaysa açmayı, değilse indirmeyi önerir. Her cilt için
  bir kez sorar; menüdeki "Sıradaki cilt" ile istendiğinde de açılır. KOReader'ın kendi kitap
  sonu davranışı (durum penceresi vb.) değişmez.
- **Çevirisi bekleyenler:** yüklenmiş ama henüz yayımlanmamış ciltler (sıradakiler ve çevirisi
  sürenler) kütüphane listesinde "Çevirisi bekleyenler" altında ve kendi serilerinin sonunda,
  durumlarıyla ("sırada: 2.", "çevriliyor") görünür. Serinin henüz yayımlanmış cildi yoksa (yeni başlayan
  bir seri) bekleyen ciltleri yine kendi serisinin altında toplanır (1.10.0). Bookshelf rafında kapaklarının
  üstünde saat vardır. Dokununca durumunu söyler; yayımlanınca normal cilt olarak gelir. Bir cildi bitirdiğinde
  sıradaki cilt henüz yayımlanmadıysa ama çevirisi bekliyorsa bunu da söyler.
- **Önerilerim:** bu cihazdan gönderdiğin düzeltmeler ve durumları (gönderildi, onay bekliyor,
  kütüphanede, kabul edilmedi). Ağ yokken yazılan öneri saklanır, bağlantı gelince kendiliğinden gider.
- **Bu kimdi?:** bir ada basılı tutunca (sözlük penceresinde ya da seçim menüsünde) o kişinin bu
  ciltteki ve önceki bir ciltteki tanımını, bir de bu ciltte **okuduğun yere kadar** geçtiği yerleri
  gösterir. Bu cildin tanımı cildin tamamına göre yazılmıştır, sonunu söyleyebilir: cildin ilk
  yarısında, kişi önceki bir ciltten tanınıyorsa, uyarısıyla en altta durur. Ayarlar'dan kapatılır.
- **Önceki ciltte ne oldu?:** yeni bir cilde başlarken önceki cildin özetini hatırlatmayı önerir (cilt
  başına bir kez; önceki cildi son üç günde okuduysan sormaz). Menüden her zaman açılır; önerme
  Ayarlar'dan kapatılır.
- **Yeni cilt:** kütüphaneye yeni cilt girince bir kez haber verir.
- **Önceden indirme:** cildin %90'ına gelince sıradaki cilt Wi-Fi'de arka planda iner (Ayarlar'dan
  kapatılır; mobil veride inmez).
- **Bookshelf rafı:** [Bookshelf](https://github.com/AndyHazz/bookshelf.koplugin) kuruluysa
  eptran kütüphanesi orada kapaklı, serili bir raf olarak eklenebilir (aşağıya bak).
- **Eklenti sürümü:** KOReader açılıp raf ilk görününce yeni sürüme bakar ve haber verir
  ("Sonra" dersen aynı sürümü ertesi gün hatırlatır); menüde "Eklenti sürümü"
  ile elle de denetlenebilir.

## Kurulum

1. [eptran.koplugin.zip](https://github.com/dpentx/eptran-library/releases/download/koreader/eptran.koplugin.zip)
   dosyasını indir ve aç.
2. Çıkan `eptran.koplugin` klasörünü KOReader'ın `plugins/` klasörüne kopyala
   (Kindle: `koreader/plugins/`, Kobo: `.adds/koreader/plugins/`, Android:
   `koreader/plugins/`).
3. KOReader'ı yeniden başlat. Menü: **Araçlar → eptran**.

Kitaplar varsayılan olarak ana klasördeki `eptran/` altına `<slug>_tr.epub` adıyla iner;
klasör Ayarlar'dan değiştirilebilir. Eklentiden önce, tarayıcıyla ya da OPDS ile indirilmiş,
yeri ya da adı değiştirilmiş ciltler de tanınır (1.6.1): indirme klasörü (iki düzey alt
klasörüyle) ve okuma geçmişi taranır; cilt dosya adından (`<slug>_tr.epub`), KOReader'ın kitap
bilgisinden (epub kimliği `eptran-<slug>-tr` ya da Türkçe seri adı + sıra numarası) ya da
epub'ın içindeki kimlikten tanınır ve indirme kaydına katılır. Sürümü bilinmeyen dosyanın boyutu
Release'tekiyle aynıysa güncel sayılır, değilse "güncelleme var" görünür. Güncelleme dosyayı
olduğu yerde değiştirir; ilerleme ve notlar (KOReader'ın yan dosyası) korunur, ikinci bir kopya
inmez.

## Bookshelf ile

Bookshelf, KOReader'a kapak ızgarası ve seri görünümü olan bir ana ekran ekleyen ayrı bir
eklentidir. İkisi birlikte kuruluysa:

1. Bookshelf'te yeni bir raf ekle (raf düzenleyicide **Source / grouping**).
2. Kaynak olarak **eptran kütüphanesi**'ni seç ve kaydet.

Rafta her seri tek bir klasör (seri kutuları açıksa kutu) olarak durur; dokununca o serinin
ciltleri kapaklarıyla, cilt sırasıyla açılır. Seri klasörüne uzun basınca kaç cildin yayımlandığı,
kaçının cihazda olduğu ve kaçının çevirisini beklediği çıkar. Tek cildi olan seri klasör değil, o
cildin kendisi olarak durur. Raf düzenleyicide **Görünüm: seriler** düğmesine dokununca **bütün
ciltler** görünümüne geçilir (bütün ciltler tek düzlemde, seri ve cilt sırasıyla). Çevirisi bekleyen
ciltler de serilerinin içinde durur: kapaklarının ortasında saat, başlıklarının yanında durumları
("sırada: 1.", "çevriliyor") yazar; dokununca ya da uzun basınca durumlarını söyler. İndirilmemiş bir
cilde bir kez dokununca üst panelde önizlenir, ikinci dokunuşta indirilir ve açılır; uzun
basınca bölüm sayısı, özet ve indirme penceresi çıkar. Yeni sürümü olan cildin kapağında
aşağı ok simgesi durur (seri klasörünün kapağında da), başlığında "(güncelleme var)" yazar ve her
sürüm için bir kez haber verilir; kitaba uzun basınca Eylemler'de **eptran: yeni sürümü indir**
çıkar (aynı düğme KOReader'ın kendi dosya menüsünde de var). Seri klasörünün içinde kapakların
altında kısa ad ve durum yazar: "Cilt 3", "Cilt 5 · çevriliyor", "Cilt 2 · güncelle". Üst panel
inmemiş ciltte bölüm sayısını ve boyutu gösterir. Rafı aşağı çekmek kataloğu
yeniler. Raf ağ yokken son bilinen hali gösterir; kapaklar cihazda önbelleğe alınır
(`cache/eptran-covers/`). Klasörde `.nomedia` olduğu için Android galerisinde görünmezler;
katalogdan çıkan ciltlerin kapakları yenilemede silinir. 1.4.0 ve öncesinden kalan kapaklar
galeriden düşsün diye 1.4.1 ilk açılışta onları bir kez silip yeniden indirir.

Bookshelf kurulu değilse eklenti eskisi gibi çalışır (Araçlar → eptran).

## Hareketler ve kısayollar

"eptran: kütüphane" ve "eptran: güncellemeleri denetle" KOReader eylemi olarak kayıtlıdır:
Ayarlar → Dokunma ve hareketler → Hareket yöneticisi'nden bir harekete (ör. köşeye dokunma)
atanabilir, Bookshelf'in başlat menüsüne de eklenebilir.

## Sürüm ve güncelleme

Eklentinin sürümü `eptranlib.lua`'daki `PLUGIN_VERSION`'dadır. Eklentiyi değiştiren her
değişiklikte bu ve `koreader/version.json`'daki `surum` birlikte artırılır.

1.3.0'dan itibaren eklenti kendini günceller (sessizce değil, onayla): daha yeni bir sürüm
görünce "Güncelle" diye sorar. Güncelleyici (`eptranupdate.lua`):

1. Release'teki zip'i indirir ve tam inip inmediğine bakar (zip'in sonundaki merkez dizin
   kaydı; yarım inen dosya reddedilir).
2. KOReader'ın arşiv kütüphanesiyle (`ffi/archiver`; eski sürümlerde `Device:unpackArchive`)
   açar. Yalnızca `eptran.koplugin/` altındaki sade adlı dosyaları alır.
3. Doğrular: gerekli dosyalar var mı, sürüm beklenen sürüm mü (Release henüz yenilenmediyse
   eski zip kurulmaz), her `.lua` dosyası derleniyor mu.
4. Mevcut dosyaları `plugins/.eptran.koplugin.yedek` klasörüne yedekler, yenilerini önce
   geçici adla (`.yeni`) yazar, hepsi yazılınca yerlerine taşır. Yazılamazsa eski dosyalara
   dokunulmaz; taşımada sorun olursa yedek geri konur.

Menüdeki "Eklentinin önceki sürümüne dön" yedeği geri yükler. Zip açılamazsa ya da bir adım
başarısız olursa elle kurulum tarifi gösterilir. 1.2.0 ve öncesinden 1.3.0'a geçiş bir
kereliğine elle yapılır.

## Testler

- `tests/test_koplugin.py`: KOReader olmadan, KOReader modüllerini taklit ederek (LuaJIT, birkaç saniye).
  Güncelleme akışı burada ayrıntılı denenir: yönlendirmeli indirme, doğrulama, yedekleme, yarım
  indirme, yazma hatası, geri dönüş, zip açacak araç olmayan eski KOReader.

  ```
  pip install lupa
  python koreader/tests/test_koplugin.py koreader/eptran.koplugin
  ```
- `tests/test_arkaplan.py`: arka plan işleri, gerçek alt süreçlerle (`os.fork`): sonucun taşınması, iptal,
  zaman aşımı, süreç açamayan cihaz, gönderirken eklenen öneri.
- `e2e/`: eklentiyi gerçek KOReader'ın ve Bookshelf'in içinde, ekrana dokunarak dener
  ([e2e/README.md](e2e/README.md)).

Hepsi geçmeden Release'teki zip değişmez (`koreader-plugin.yml`). Uçtan uca testler haftada bir en yeni
KOReader ve Bookshelf ile de çalışır (`koreader-e2e.yml`).

## Nasıl çalışır

- **Arayüz ağı beklemez** (1.9.0). KOReader ekranı da dokunuşları da tek bir iş parçacığında yürütür; orada
  beklenen her yanıt ekranı dondurur. Eklentinin bütün internet işleri ayrı bir süreçte yapılır
  (`eptranbg.lua`, `Bg.run`): aynı işlev önce orada gerçekten çalışır ve yanıtları kaydeder, sonra arayüzde o
  kayıttan çalışıp sonuçları işler. Eldeki liste hemen gösterilir, yenisi gelince yerinde tazelenir. Yeni bir
  istek eklerken onu `Bg.run`'ın `fetch`'ine koy; `fetch` pencere açmaz, inen dosyayı silmez. KOReader süreç
  açamıyorsa iş eskisi gibi doğrudan yapılır.
- Liste: `catalog.json` (repo kökü, raw adres; GitHub API kotası harcamaz).
- Güncelleme: GitHub Releases API'deki asset `updated_at` değeri, indirme sırasında
  kaydedilenle karşılaştırılır. API kotası (saatte 60 istek, oturumsuz) dolarsa liste yine
  çalışır, yalnızca "güncelleme var" işareti görünmez.
- JSON'daki `null`'lar ayarlara yazılmadan atılır (1.6.3): KOReader onları fonksiyona çevirir, ayar
  dosyası okunamaz olur ve her açılışta sıfırlanırdı. Bozulmuş dosya açılışta onarılır.
- Yenileme kaydı (1.6.2): son yenilemenin zamanı ve dosyaların sürüm etiketleri (ETag) ayarlarda
  tutulur. Son 30 dakikada yenilendiyse raf ve kütüphane menüsü ağa çıkmadan açılır, KOReader
  kapanıp açılmış olsa da; süre dolunca sunucuya "değişti mi" diye sorulur, değişmeyen dosya inmez
  (HTTP 304). Hemen yenilemek için rafı aşağı çek ya da menüde **Listeyi yenile**. Cihazdaki
  dosyaların tanıma sonuçları da saklanır.
- Öneri: `POST <site>/api/suggestions` gövdesi `{sourceKey, chapterIndex, selectedText,
  contextBefore, contextAfter, suggestedText, note}`. `chapterIndex`, epub içindekiler
  listesindeki üst düzey sıradır (0 tabanlı) ve kütüphanedeki `NNN.txt` = `chapterIndex + 1`.

Kod: `eptranlib.lua` KOReader'dan bağımsız mantık (test edilebilir), `main.lua` arayüz ve istekler, `eptranbg.lua`
arka plan işleri, `eptranshelf.lua` katalog, yenileme ve Bookshelf rafı, `eptranreader.lua` öneri kuyruğu, önceden
indirme ve "Bu kimdi?", `eptranupdate.lua` kendini güncelleme.
