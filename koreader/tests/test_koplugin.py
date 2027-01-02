"""
eptran KOReader eklentisinin testleri (KOReader olmadan, lupa/LuaJIT ile).

    pip install lupa
    python koreader/tests/test_koplugin.py koreader/eptran.koplugin
"""
import sys, lupa
try:
    from lupa.luajit21 import LuaRuntime
except ImportError:
    from lupa import LuaRuntime
D = sys.argv[1]
L = LuaRuntime(unpack_returned_tuples=True)
for f in ("main.lua", "eptranlib.lua", "_meta.lua", "eptranbg.lua", "eptranshelf.lua", "eptranreader.lua", "eptranupdate.lua"):
    src = open(f"{D}/{f}", encoding="utf-8").read()
    ok, err = L.eval("function(s, n) local f, e = (loadstring or load)(s, n); return f ~= nil, e end")(src, f)
    assert ok, (f, err)
print("sözdizimi tamam:", L.eval("_VERSION"))
L.execute(f'package.path = "{D}/?.lua;" .. package.path')
lib = L.require("eptranlib")
run = L.eval
t = lambda code: run(f"(function() local lib = require('eptranlib'); {code} end)()")
assert t('return lib.slugFromPath("/mnt/us/eptran/knh-13_tr.epub")') == "knh-13"
assert t('return lib.slugFromPath("/x/Other Book.epub")') is None
assert t('return lib.slugFromPath("knh-13_tr.epub.part")') is None
assert t('return lib.naturalLess("knh-2","knh-11")') is True
assert t('return lib.naturalLess("knh-11","knh-2")') is False
assert t('return lib.utf8Tail("çok güzel şiir", 4)') == "şiir"
assert t('return lib.utf8Head("İğneli ağaç", 3)') == "İğn"
assert t('return lib.utf8Len("ğüşıöç")') == 6
# toc: nav dışı üst düzey girişler + alt girişler
toc = 'local toc = {{depth=1,title="Karakter"},{depth=1,title="Bölüm 1"},{depth=2,title="alt"},{depth=1,title="Bölüm 2"}}'
assert t(toc + '; local i, ti = lib.chapterIndexFromToc(toc, 3); return i, ti') == (1, "Bölüm 1")
assert t(toc + '; return (lib.chapterIndexFromToc(toc, 4))') == 2
assert t(toc + '; return (lib.chapterIndexFromToc(toc, 1))') == 0
assert t(toc + '; return lib.chapterIndexFromToc(toc, 9)') is None
assert t(toc + '; return lib.topLevelCount(toc)') == 3
# release map
assert t('''local m = lib.releaseMap({
  {tag_name="knh-13", draft=false, assets={{name="knh-13_tr.epub", updated_at="T1", size=5, browser_download_url="u"}}},
  {tag_name="libtest", draft=true, assets={{name="libtest_tr.epub", updated_at="T", size=1}}},
  {tag_name="x", assets={{name="baska.epub"}}}})
  return m["knh-13"].updated_at, m["knh-13"].size, m["libtest"] == nil, m["x"] == nil''') == ("T1", 5, True, True)
assert t('return lib.volumeState(nil, nil, false)') == "yok"
assert t('return lib.volumeState({updated_at="A"}, {updated_at="A"}, true)') == "guncel"
assert t('return lib.volumeState({updated_at="A"}, {updated_at="B"}, true)') == "guncelleme"
assert t('return lib.volumeState({updated_at="A"}, nil, true)') == "bilinmiyor"
assert t('return lib.volumeState({updated_at="A"}, {updated_at="A"}, false)') == "yok"
# katalog
assert t('''local s = lib.parseCatalog({seriler={{ad="Seri", ciltler={
   {slug="knh-11", epub="e", baslik="B11"}, {slug="knh-2", epub="e"}, {slug="Kötü Slug", epub="e"}, {slug="knh-3"}}}}})
   return #s, #s[1].ciltler, s[1].ciltler[1].slug, s[1].ciltler[1].baslik, s[1].ciltler[2].slug''') == (1, 2, "knh-2", "knh-2", "knh-11")
assert t('return select(2, lib.parseCatalog({}))') == "katalog beklenen biçimde değil"
_cat = 'local s = lib.parseCatalog({seriler={{ad="S", ciltler={{slug="knh-1",epub="e"},{slug="knh-2",epub="e"},{slug="knh-11",epub="e"}}}}}); '
assert t(_cat + 'return lib.nextVolume(s, "knh-1").slug') == "knh-2"
assert t(_cat + 'return lib.nextVolume(s, "knh-2")') is None  # 3 yok: 11 önerilmez
assert t(_cat + 'return lib.nextVolume(s, "knh-11")') is None
assert t(_cat + 'return lib.nextVolume(s, "yok")') is None
assert t('return lib.nextVolume(nil, "knh-1")') is None
# öneri gövdesi
assert t('''local p = lib.buildSuggestion{slug="knh-13", chapterIndex=4, selected="  çöktü ", suggested="indi",
   before=string.rep("a", 50) .. "ğ", after="ş" .. string.rep("b", 60), note="baglam"}
   return p.sourceKey, p.chapterIndex, p.selectedText, p.note, lib.utf8Len(p.contextBefore), lib.utf8Len(p.contextAfter)''') == ("knh-13", 4, "çöktü", "baglam", 40, 40)
assert t('return select(2, lib.buildSuggestion{slug="k", chapterIndex=0, selected="a", suggested="a"})') == "Metinde henüz bir değişiklik yapmadın."
assert t('return select(2, lib.buildSuggestion{slug="k", chapterIndex=nil, selected="a", suggested="b"})') == "Bu metnin hangi bölümde olduğu bulunamadı."
assert t('return select(2, lib.buildSuggestion{slug="k", chapterIndex=0, selected=string.rep("ğ", 2001), suggested="b"})') is not None
print("eptranlib: tüm testler geçti")
assert t('return lib.volumeLabel("knh-15")') == "Cilt 15"
assert t('return lib.volumeLabel("knh-01")') == "Cilt 1"
assert t('return lib.volumeLabel("tek")') == "tek"
assert t('return lib.seriesSummary({ciltler={{slug="knh-1"},{slug="knh-12"}}})') == "2 cilt · son: Cilt 12"
assert t('return lib.seriesSummary({ciltler={}})') == "boş"
print("ek testler geçti")
assert t('''local s = lib.parseCatalog({seriler={{ad="S", ciltler={{slug="k-1", epub="e", ozet="Kısa özet."}, {slug="k-2", epub="e", ozet=""}}}}})
   return s[1].ciltler[1].ozet, s[1].ciltler[2].ozet == nil''') == ("Kısa özet.", True)
print("özet testi geçti")

# --- sürüm, uzak yol, katalogda kapak/kısa ad ---
assert t('return lib.versionNewer("1.10.0", "1.9.3")') is True
assert t('return lib.versionNewer("1.1.0", "1.1.0")') is False
assert t('return lib.versionNewer("1.1", "1.1.1")') is False
assert t('return lib.slugFromRemote("eptran://knh-11")') == "knh-11"
assert t('return lib.slugFromRemote("eptran://../x")') is None
assert t("""local s = lib.parseCatalog({seriler={{klasor="kusuriya", ad="Uzun Ad", kisa_ad="Kısa", ciltler={
   {slug="knh-1", epub="e", kapak="kusuriya/knh-1/cover.jpg"}, {slug="knh-2", epub="e", kapak="../../etc/x.jpg"}}}}})
   return s[1].klasor, s[1].kisa_ad, s[1].ciltler[1].kapak, s[1].ciltler[2].kapak == nil""") == (
    "kusuriya", "Kısa", "kusuriya/knh-1/cover.jpg", True)

# --- Bookshelf rafı kayıtları ---
SERIES = """local series = lib.parseCatalog({seriler={{klasor="kusuriya", ad="Uzun", kisa_ad="Kusuriya no Hitorigoto", ciltler={
  {slug="knh-11", epub="e", baslik="Vol 11", yazar="NH", kapak="kusuriya/knh-11/cover.jpg"},
  {slug="knh-1", epub="e", baslik="Vol 01", yazar="NH"}}}}})"""
r = t(SERIES + """
  local recs = lib.shelfRecords(series, {
    books = { ["knh-11"] = { path = "/b/knh-11_tr.epub", updated_at = "A" } },
    exists = function(p) return p == "/b/knh-11_tr.epub" end,
    cover = function(slug) return slug == "knh-11" and "/c/knh-11.jpg" or nil end,
    releases = { ["knh-11"] = { updated_at = "B" }, ["knh-1"] = { updated_at = "X" } } })
  local a, b = recs[1], recs[2]   -- doğal sıra: knh-1, knh-11
  return #recs, a.filepath, a.series_num, a.status, a.cover_image_path == nil,
         b.filepath, b.series_name, b.series_num, b.cover_image_path, b.display_title, b.eptran_state, b.status == nil""")
assert r == (2, "eptran://knh-1", "1", "unread", True,
             "/b/knh-11_tr.epub", "Kusuriya no Hitorigoto", "11", "/c/knh-11.jpg", "Vol 11 (güncelleme var)",
             "guncelleme", True), r
assert t(SERIES + '; local v, s = lib.findVolume(series, "knh-1"); return v.baslik, s.klasor') == ("Vol 01", "kusuriya")
assert t(SERIES + '; return lib.findVolume(series, "yok")') is None
print("raf mantığı: testler geçti")

# --- Çevirisi bekleyenler (library "bekleyenler" dalı) ---
assert t('return lib.normSlug("knh-04"), lib.normSlug("knh-4"), lib.normSlug("KNH-010"), lib.normSlug("tek")') == (
    "knh-4", "knh-4", "knh-10", "tek")
PEND = SERIES + """; local pend = assert(lib.parsePending({kitaplar={
  {slug="knh-4", durum="cevriliyor", sira=0, baslik="Vol 4", yazar="NH", seri="kusuriya", cilt=4,
   kapak_saat="knh-4/kapak-saat.jpg"},
  {slug="knh-05", durum="sirada", sira=1, baslik="Vol 5", kapak_saat="../x/kapak-saat.jpg"},
  {slug="yeni-01", durum="tuhaf", sira=2},
  {slug="knh-011", durum="onay-bekliyor", baslik="Vol 11 (yayımlandı)"},
  {slug="Kötü Slug"}, {durum="sirada"}, "çöp"}}))"""
assert t(PEND + "; return #pend, pend[2].kapak_saat == nil, pend[3].baslik, pend[3].durum, pend[1].yazar") == (
    4, True, "yeni-01", "sirada", "NH")
assert t('return select(2, lib.parsePending({}))') == "bekleyenler listesi beklenen biçimde değil"
# katalogda olan (knh-011 = knh-11) gizlenir; seri: listedeki seri ya da kısa ad öneki
assert t(PEND + """; local v = lib.visiblePending(pend, series)
  local function ser(p) local s = lib.pendingSeries(p, series); return s and s.klasor or "yok" end
  return #v, v[1].slug, v[3].slug, ser(v[1]), ser(v[2]), ser(v[3])""") == (
    3, "knh-4", "yeni-01", "kusuriya", "kusuriya", "yok")
assert t(PEND + "; return lib.pendingShort(pend[1]), lib.pendingShort(pend[2]), lib.pendingText(pend[2])") == (
    "çevriliyor", "sırada: 1.", "Çeviri sırasında: 1. kitap.")
assert t(PEND + "; return lib.pendingText(pend[4]), lib.pendingText({durum='hazirlaniyor'})") == (
    "Çevirisi bitti, yayımlanmak için onay bekliyor.", "Çevirisi bitti, epub hazırlanıyor.")
assert t('return lib.slugFromPending("eptran://bekleyen/knh-05"), lib.slugFromPending("eptran://bekleyen/../x"), '
         'lib.slugFromPending("eptran://knh-05")') == ("knh-05", None, None)
assert t('return lib.pendingCoverUrl("knh-4/kapak-saat.jpg") == lib.PENDING_BASE .. "knh-4/kapak-saat.jpg", '
         'lib.pendingCoverUrl("../a/b.jpg"), lib.pendingCoverUrl("a/b.png")') == (True, None, None)
r = t(PEND + """; local recs = lib.shelfRecords(series, { pending = pend,
    pending_cover = function(slug) return slug == "knh-4" and "/c/bekleyen-knh-4.jpg" or nil end })
  local by = {}; for _, x in ipairs(recs) do by[x.filepath] = x end
  local a, b, c = by["eptran://bekleyen/knh-4"], by["eptran://bekleyen/knh-05"], by["eptran://bekleyen/yeni-01"]
  return #recs, a.display_title, a.series_name, a.series_num, a.cover_image_path, a.status, a.eptran_pending,
         b.display_title, b.series_num, b.cover_image_path == nil, c.series_name == nil, c.series_num,
         by["eptran://bekleyen/knh-011"] == nil""")
assert r == (5, "Vol 4 (çevriliyor)", "Kusuriya no Hitorigoto", "4", "/c/bekleyen-knh-4.jpg", "unread", "knh-4",
             "Vol 5 (sırada: 1.)", "5", True, True, "1", True), r
assert t(PEND + '; local o = lib.pendingOfSeries(pend, series[1], series); return #o, o[1].slug, o[2].slug') == (
    2, "knh-4", "knh-05")
assert t(PEND + """; local s3 = lib.parseCatalog({seriler={{klasor="kusuriya", ad="S", ciltler={
    {slug="knh-3", epub="e"}, {slug="knh-11", epub="e"}}}}})
  local n = lib.nextPending(s3, pend, "knh-3")
  return n.slug, lib.nextPending(s3, pend, "knh-11"), lib.nextPending(s3, pend, "yok")""") == ("knh-4", None, None)
print("bekleyenler mantığı: testler geçti")

# --- Raf seri seri (1.6.0): üst düzeyde seri klasörleri, içinde cilt sırası ---
FOLD = PEND + """; local s2 = lib.parseCatalog({seriler={
    {klasor="kusuriya", ad="Uzun", kisa_ad="Kusuriya no Hitorigoto", ciltler={
      {slug="knh-11", epub="e", baslik="Vol 11", yazar="NH"}, {slug="knh-1", epub="e", baslik="Vol 01", yazar="NH"}}},
    {klasor="tek", ad="Tek Kitap", ciltler={{slug="tek-1", epub="e", baslik="Tek"}}}}})
  local recs = lib.shelfRecords(s2, { pending = pend, cover = function(slug) return slug == "knh-1" and "/c/knh-1.jpg" or nil end })
  local top = lib.seriesFolders(recs, s2)"""
r = t(FOLD + """
  local f = top[1]
  local nums = {}; for _, b in ipairs(f.books) do nums[#nums + 1] = b.series_num end
  return #top, f.is_folder, f.series, f.title, f.book_count, table.concat(nums, ","), f.cover_image_path,
         f.drill.eptran_series, f.filepath, top[2].title, top[2].is_folder == nil, top[3].title, top[3].eptran_pending""")
assert r == (3, True, True, "Kusuriya no Hitorigoto", 4, "1,4,5,11", "/c/knh-1.jpg", "kusuriya", "eptran://seri/kusuriya",
             "Tek", True, "yeni-01", "yeni-01"), r
assert t(FOLD + """; local m = lib.seriesMembers(recs, "kusuriya")
  local flat = lib.flatOrder(recs, s2)
  local a = {}; for _, x in ipairs(flat) do a[#a + 1] = x.eptran_slug or x.eptran_pending end
  return #m, m[1].series_num, table.concat(a, ",")""") == (4, "1", "knh-1,knh-4,knh-05,knh-11,tek-1,yeni-01")
assert t('local p, n = lib.page({1,2,3,4,5}, 1, 2); return #p, p[1], p[2], n') == (2, 2, 3, 5)
assert t('local p, n = lib.page({1,2,3}, 0, nil); return #p, n') == (3, 3)
assert t('local p, n = lib.page({1,2,3}, 5, 10); return #p, n') == (0, 3)
print("seri klasörleri: testler geçti")

# --- Yayımlanmış cildi olmayan seri (1.10.0): bekleyen ciltleri kendi klasöründe toplanır (ör. Monogatari) ---
MONO_W = "monogatari_series_v08_-_nekomonogatari__white___vertical___lucaz_"
NEW = SERIES + """; local pend = assert(lib.parsePending({
  seriler={monogatari={ad="Monogatari", kisa_ad="Monogatari"}, ["Kötü Ad"]={ad="x"}, kusuriya="çöp",
           bos={ad=function() end}},
  kitaplar={
    {slug="mono-7", durum="cevriliyor", sira=0, baslik="NEKOMONOGATARI (BLACK)", seri="monogatari", cilt=7,
     kapak_saat="mono-7/kapak-saat.jpg"},
    {slug=\"""" + MONO_W + """\", durum="sirada", sira=1, baslik="NEKOMONOKATARI WHITE", seri="monogatari", cilt=8},
    {slug="knh-4", durum="cevriliyor", sira=0, baslik="Vol 4", seri="kusuriya", cilt=4},
    {slug="yalniz-1", durum="sirada", sira=2, baslik="Yalnız", seri="yalniz"},
    {slug="serisiz", durum="sirada", sira=3, baslik="Serisiz"}}}))
  local groups = lib.withPendingSeries(series, pend)"""
# Liste dizi olarak kalır, seri adları yanında; bozuk adlar atılır.
assert t(NEW + """; return #pend, pend.seriler.monogatari.kisa_ad, pend.seriler["Kötü Ad"] == nil,
  pend.seriler.kusuriya == nil, pend.seriler.bos.ad == nil""") == (5, "Monogatari", True, True, True)
# Katalogdaki seri ve sırası aynen; katalogda olmayan iki seri sona, adıyla (yoksa klasör adıyla); girdi değişmez.
assert t(NEW + """; return #series, #groups, groups[1] == series[1], groups[2].klasor, groups[2].kisa_ad,
  groups[2].bekleyen, #groups[2].ciltler, groups[3].klasor, groups[3].ad, lib.seriesSummary(groups[2]),
  lib.seriesSummary({ciltler={}})""") == (1, 3, True, "monogatari", "Monogatari", True, 0, "yalniz", "yalniz",
                                          "çevirisi bekliyor", "boş")
assert t('return #lib.withPendingSeries(nil, nil), #lib.withPendingSeries({}, {})') == (0, 0)
assert t('return lib.pendingLabel({slug="mono-7"}), lib.pendingLabel({slug="uzun_ad_v08_x_", cilt=8}), '
         'lib.pendingLabel({slug="belge"})') == ("Cilt 7", "Cilt 8", "belge")
# Rafta: Monogatari tek klasör, içinde iki bekleyen cilt sırayla; tek bekleyen kitaplı seri klasör olmaz.
r = t(NEW + """
  local recs = lib.shelfRecords(groups, { pending = pend,
    pending_cover = function(slug) return slug == "mono-7" and "/c/bekleyen-mono-7.jpg" or nil end })
  local top = lib.seriesFolders(recs, groups)
  local titles = {}; for _, x in ipairs(top) do titles[#titles + 1] = x.title end
  local mono
  for _, x in ipairs(top) do if x.eptran_series == "monogatari" then mono = x end end
  local inside = lib.volumeRecords(lib.seriesMembers(recs, "monogatari"))
  return table.concat(titles, "|"), mono.is_folder, mono.book_count, mono.cover_image_path, mono.series_name,
         inside[1].title, inside[2].title, inside[1].series_name""")
assert r == ("Kusuriya no Hitorigoto|Monogatari|Serisiz|Yalnız", True, 2, "/c/bekleyen-mono-7.jpg", "Monogatari",
             "Cilt 7 · çevriliyor", "Cilt 8 · sırada: 1.", "Monogatari"), r
# Kütüphane listesinde serinin ciltleri: yalnızca bekleyenler, cilt sırasıyla.
assert t(NEW + """; local o = lib.pendingOfSeries(pend, groups[2], groups)
  return #o, o[1].slug, o[2].cilt""") == (2, "mono-7", 8)
# Düz görünümde seri sırası: katalogdakiler önce, sonra yeni seri, serisizler en sonda.
assert t(NEW + """; local recs = lib.shelfRecords(groups, { pending = pend })
  local a = {}; for _, x in ipairs(lib.flatOrder(recs, groups)) do a[#a + 1] = x.eptran_slug or x.eptran_pending end
  return table.concat(a, ",")""") == "knh-1,knh-4,knh-11,mono-7," + MONO_W + ",yalniz-1,serisiz"
print("yayımlanmamış seri klasörleri: testler geçti")
# cihazdaki ciltleri tanıma
assert t('return lib.slugFromIdentifier("eptran-knh-1-tr")') == "knh-1"
assert t('return lib.slugFromIdentifier("uuid:12\\nEPTRAN-knh-11-tr\\n")') == "knh-11"
assert t('return lib.slugFromIdentifier("eptran-tr-1-tr")') == "tr-1"
assert t('return lib.slugFromIdentifier("eptran-knh-1-trx")') is None
assert t('return lib.slugFromIdentifier("isbn:978")') is None
assert t('return lib.slugFromIdentifier(nil)') is None
assert t('return lib.slugFromOpf([[<metadata><dc:identifier id="id">eptran-knh-2-tr</dc:identifier></metadata>]])') == "knh-2"
assert t('return lib.slugFromOpf([[<identifier>urn:x</identifier><dc:identifier>eptran-knh-3-tr</dc:identifier>]])') == "knh-3"
assert t('return lib.slugFromOpf("<dc:title>eptran-knh-4-tr</dc:title>")') is None
_ser = 'local S = {{ad="Uzun Ad", kisa_ad="Kusuriya no Hitorigoto", ciltler={{slug="knh-1"},{slug="knh-02"}}}}; '
assert t(_ser + 'return lib.slugFromProps({language="tr", series="kusuriya NO hitorigoto", series_index=2}, S)') == "knh-02"
assert t(_ser + 'return lib.slugFromProps({language="tr-TR", series="Uzun Ad", series_index="1"}, S)') == "knh-1"
assert t(_ser + 'return lib.slugFromProps({language="en", series="Kusuriya no Hitorigoto", series_index=1}, S)') is None
assert t(_ser + 'return lib.slugFromProps({language="tr", series="Kusuriya no Hitorigoto", series_index=7}, S)') is None
assert t(_ser + 'return lib.slugFromProps({identifiers="eptran-knh-9-tr", language="en"}, S)') == "knh-9"
assert t('local S = {{ad="A", ciltler={{slug="x-1"}}}, {ad="A", ciltler={{slug="y-1"}}}}; '
         'return lib.slugFromProps({language="tr", series="A", series_index=1}, S)') is None  # iki cilde uyuyor
_ad = ('local S = {{ad="S", ciltler={{slug="knh-1"},{slug="knh-2"},{slug="knh-3"}}}}; '
       'local ex = function(p) return p == "/var" end; ')
assert t(_ad + 'local u = lib.adoptLocal(S, {["knh-1"]={path="/var", updated_at="A"}}, {["knh-1"]={path="/b", size=1}}, nil, ex); '
         'return next(u) == nil') is True  # kayıttaki dosya duruyor
assert t(_ad + 'local u = lib.adoptLocal(S, {}, {["knh-2"]={path="/b", size=5}}, {["knh-2"]={size=5, updated_at="R"}}, ex); '
         'return u["knh-2"].path, u["knh-2"].updated_at, u["knh-2"].bulundu') == ("/b", "R", True)
assert t(_ad + 'local u = lib.adoptLocal(S, {}, {["knh-2"]={path="/b", size=4}}, {["knh-2"]={size=5, updated_at="R"}}, ex); '
         'return u["knh-2"].updated_at == nil, lib.volumeState(u["knh-2"], {size=5, updated_at="R"}, true)') == (True, "guncelleme")
assert t(_ad + 'local u = lib.adoptLocal(S, {["knh-3"]={path="/var", size=9}}, {}, {["knh-3"]={size=9, updated_at="R"}}, ex); '
         'return u["knh-3"].path, u["knh-3"].updated_at') == ("/var", "R")  # sürümü bilinmeyen kayıt boyutundan
print("cihazdaki ciltleri tanıma: testler geçti")

# --- eptranshelf.lua: KOReader modülleri taklit edilerek uçtan uca ---
L2 = LuaRuntime(unpack_returned_tuples=True)
L2.execute(f'package.path = "{D}/?.lua;" .. package.path')
L2.execute(r"""
scheduled = {}
local stubs = {
  datastorage = { getDataDir = function() return "/veri" end },
  ["ui/network/manager"] = { isConnected = function() return true end,
                             runWhenOnline = function(_, cb) cb() end },
  ["ui/uimanager"] = { scheduleIn = function(_, _, fn) scheduled[#scheduled + 1] = fn end },
  ["libs/libkoreader-lfs"] = { attributes = function(p, what)
      if FILES[p] then return what == "size" and 10 or "file" end
      if what == "mode" and p == "/veri/cache/eptran-covers" then return "directory" end
      return nil end,
    dir = function(d)
      local names = { ".", ".." }
      for path in pairs(FILES) do
        local base = path:match("^" .. d:gsub("%-", "%%-") .. "/([^/]+)$")
        if base then names[#names + 1] = base end
      end
      local i = 0
      return function() i = i + 1; return names[i] end
    end },
  logger = { info = function() end, warn = function(...) WARN = table.concat({...}, " ") end },
  util = { makePath = function() end },
}
for name, mod in pairs(stubs) do package.loaded[name] = mod end
-- Eski sürümden kalan, galeride görünen kapaklar (.nomedia yok) ve katalogda olmayan bir kapak.
FILES = { ["/b/knh-11_tr.epub"] = true,
          ["/veri/cache/eptran-covers/knh-11.jpg"] = true,
          ["/veri/cache/eptran-covers/knh-99.jpg"] = true }
os.rename = function(a, b) FILES[b] = true; FILES[a] = nil; return true end
os.remove = function(a) FILES[a] = nil end
local real_open = io.open
io.open = function(path, mode)
  if path:sub(1, 6) == "/veri/" then
    FILES[path] = true
    return { write = function() end, close = function() end }
  end
  return real_open(path, mode)
end
""")
L2.execute(r"""
local lib = require("eptranlib")
local Shelf = require("eptranshelf")
local saved = {}
local settings = { readSetting = function(_, k) return saved[k] end,
                   saveSetting = function(_, k, v) saved[k] = v end, flush = function() end }
local CATALOG = {seriler={{klasor="kusuriya", ad="Uzun", kisa_ad="KnH", ciltler={
   {slug="knh-11", epub="e11", baslik="Vol 11", kapak="kusuriya/knh-11/cover.jpg"},
   {slug="knh-12", epub="e12", baslik="Vol 12", kapak="kusuriya/knh-12/cover.jpg"}}}}}
local fetched, downloads, versions = {}, {}, 0
local registered, changed = nil, 0
local plugin = {
  settings = settings,
  ui = { bookshelf = { SOURCE_API = 1,
           registerSource = function(_, id, spec) registered = { id = id, spec = spec }; return true end,
           sourceChanged = function(_, id) changed = changed + 1 end } },
  books = function() return { ["knh-11"] = { path = "/b/knh-11_tr.epub", updated_at = "A" } } end,
  getJson = function(_, url)
     if url == lib.CATALOG_URL then return CATALOG end
     if url == lib.RELEASES_API then return {
       {tag_name="knh-11", assets={{name="knh-11_tr.epub", updated_at="B", size=5, browser_download_url="u11"}}},
       {tag_name="knh-12", assets={{name="knh-12_tr.epub", updated_at="C", size=5, browser_download_url="u12"}}}} end
  end,
  fetchFile = function(_, url, path) fetched[#fetched + 1] = url; FILES[path] = true; return true end,
  fetchVersion = function() return { surum = "1.0" } end,
  offerVersion = function(_, d) assert(d.surum == "1.0"); versions = versions + 1 end,
  refreshSuggestions = function() return 0, 0 end, announceSuggestions = function() end, sendQueued = function() end,
  toast = function(_, s) TOAST = s end,
  startDownload = function(_, vol, after, opts)
     downloads[#downloads + 1] = vol.slug; if after then after() end
     if opts and opts.on_done then opts.on_done("/b/" .. vol.slug .. "_tr.epub") end end,
  openBook = function() end,
  volumeDialog = function(_, vol, opts) DIALOG = vol.slug; opts.on_download() end,
}
assert(Shelf.register(plugin) == true, "kayıt")
assert(registered.id == "eptran" and registered.spec.api == 1 and registered.spec.remote_prefix == "eptran://")
local spec = registered.spec
local FLAT = { kind = "eptran", duz = true }
local first = spec.fetch(FLAT, nil, 0, 100)
assert(#first == 0 and #scheduled == 1, "ilk liste boş ve yenileme planlandı")
local COV = "/veri/cache/eptran-covers/"
assert(Shelf.ensureCoverDir(false) == "/veri/cache/eptran-covers", "var olan klasör düzeltilir")
assert(FILES[COV .. ".nomedia"], ".nomedia yazıldı")
assert(not FILES[COV .. "knh-11.jpg"] and not FILES[COV .. "knh-99.jpg"], "galeride taranmış eski kapaklar silindi")
assert(FILES["/b/knh-11_tr.epub"], "kitaba dokunulmadı")
scheduled[1]()
assert(changed == 1 and versions == 1 and #fetched == 0, "liste gelir gelmez, kapaklar beklenmeden raf yeniden çizildi")
assert(#spec.fetch(FLAT, nil, 0, 100) == 2 and #scheduled == 2 and saved.yenileme_kaydi.eksik, "kapaklar sırada")
scheduled[2]()
assert(changed == 2 and #fetched == 2 and not saved.yenileme_kaydi.eksik, "iki kapak indirildi, raf bir daha çizildi")
assert(FILES[COV .. "knh-11.jpg"] and FILES[COV .. "knh-12.jpg"], "kapaklar .nomedia'lı klasöre yeniden indi")
assert(saved.catalog_cache and saved.release_cache, "katalog ve release önbelleğe yazıldı")
local recs = spec.fetch(FLAT, nil, 0, 100)
assert(#recs == 2 and #scheduled == 2, "ikinci çizim ağsız, önbellekten")
assert(recs[1].filepath == "/b/knh-11_tr.epub" and recs[1].display_title == "Vol 11 (güncelleme var)")
assert(recs[1].cover_image_path == "/veri/cache/eptran-covers/knh-11.jpg")
assert(recs[2].filepath == "eptran://knh-12" and recs[2].series_name == "KnH" and recs[2].series_num == "12")
assert(spec.open(recs[1], {}) == "/b/knh-11_tr.epub")
local ctx_opened
assert(spec.open(recs[2], { open = function(p) ctx_opened = p end }) == true)
assert(downloads[1] == "knh-12" and ctx_opened == "/b/knh-12_tr.epub", "indir ve aç")
spec.info(recs[2], { open = function(p) ctx_opened = "info:" .. p end })
assert(DIALOG == "knh-12" and ctx_opened == "info:/b/knh-12_tr.epub")
assert(spec.owns({ filepath = "eptran://knh-1" }) and spec.owns({ filepath = "/x/knh-3_tr.epub" }))
assert(not spec.owns({ filepath = "/x/Hobbit.epub" }))
local done_called = false
FILES[COV .. "knh-98.jpg"] = true -- katalogdan çıkmış bir cildin kapağı
spec.refresh({}, nil, function() done_called = true end)
scheduled[#scheduled]()
assert(done_called and TOAST == "eptran güncel ✓", "yenileme done")
scheduled[#scheduled]()
assert(not FILES[COV .. "knh-98.jpg"], "katalogda olmayan kapak budandı")
assert(FILES[COV .. "knh-11.jpg"] and FILES[COV .. "knh-12.jpg"] and #fetched == 2, "var olanlar yeniden inmedi")
assert(Shelf.register({ ui = {} }) == false)
""")
print("eptranshelf: uçtan uca testler geçti")

L5 = LuaRuntime(unpack_returned_tuples=True)
L5.execute(f'package.path = "{D}/?.lua;" .. package.path')
L5.execute(r"""
scheduled = {}
local stubs = {
  datastorage = { getDataDir = function() return "/veri" end },
  ["ui/network/manager"] = { isConnected = function() return true end, runWhenOnline = function(_, cb) cb() end },
  ["ui/uimanager"] = { scheduleIn = function(_, _, fn) scheduled[#scheduled + 1] = fn end },
  ["libs/libkoreader-lfs"] = { attributes = function(p, what)
      if FILES[p] then return what == "size" and 10 or "file" end
      if what == "mode" and p == "/veri/cache/eptran-covers" then return "directory" end
      return nil end,
    dir = function(d)
      local names = { ".", ".." }
      for path in pairs(FILES) do
        local base = path:match("^" .. d:gsub("%-", "%%-") .. "/([^/]+)$")
        if base then names[#names + 1] = base end
      end
      local i = 0
      return function() i = i + 1; return names[i] end
    end },
  logger = { info = function() end, warn = function(...) WARN = table.concat({...}, " ") end },
  util = { makePath = function() end },
}
for name, mod in pairs(stubs) do package.loaded[name] = mod end
FILES = { ["/veri/cache/eptran-covers/.nomedia"] = true,
          ["/veri/cache/eptran-covers/bekleyen-eski.jpg"] = true }   -- listeden düşmüş bir kitap
os.rename = function(a, b) FILES[b] = true; FILES[a] = nil; return true end
os.remove = function(a) FILES[a] = nil end
local lib = require("eptranlib")
local Shelf = require("eptranshelf")
local saved = {}
local settings = { readSetting = function(_, k) return saved[k] end,
                   saveSetting = function(_, k, v) saved[k] = v end, flush = function() end }
CATALOG = {seriler={{klasor="kusuriya", ad="Uzun", kisa_ad="KnH", ciltler={
   {slug="knh-3", epub="e3", baslik="Vol 3", kapak="kusuriya/knh-3/cover.jpg"}}}}}
PENDING = {kitaplar={
   {slug="knh-4", durum="cevriliyor", sira=0, baslik="Vol 4", seri="kusuriya", cilt=4, kapak_saat="knh-4/kapak-saat.jpg"},
   {slug="knh-05", durum="sirada", sira=1, baslik="Vol 5", kapak_saat="knh-05/kapak-saat.jpg"},
   {slug="knh-03", durum="onay-bekliyor", baslik="Vol 3 (aynı cilt)", kapak_saat="knh-03/kapak-saat.jpg"}}}
local fetched, dialogs = {}, {}
local registered
local plugin = {
  settings = settings,
  ui = { bookshelf = { SOURCE_API = 1,
           registerSource = function(_, id, spec) registered = spec; return true end,
           sourceChanged = function() end } },
  books = function() return {} end,
  getJson = function(_, url)
     if url == lib.CATALOG_URL then return CATALOG end
     if url == lib.PENDING_URL then return PENDING end
  end,
  fetchFile = function(_, url, path) fetched[#fetched + 1] = url; FILES[path] = true; return true end,
  fetchVersion = function() end, offerVersion = function() end,
  refreshSuggestions = function() end, announceSuggestions = function() end, sendQueued = function() end,
  toast = function() end,
  pendingDialog = function(_, p) dialogs[#dialogs + 1] = p.slug end,
}
assert(Shelf.register(plugin))
local spec = registered
local FLAT = { kind = "eptran", duz = true }
spec.fetch(FLAT, nil, 0, 100)
scheduled[#scheduled]() scheduled[#scheduled]() -- listeler, sonra kapaklar
local COV = "/veri/cache/eptran-covers/"
assert(FILES[COV .. "bekleyen-knh-4.jpg"] and FILES[COV .. "bekleyen-knh-05.jpg"], "saatli kapaklar indi")
assert(not FILES[COV .. "bekleyen-knh-03.jpg"], "katalogdaki cildin bekleyen kapağı inmez")
assert(not FILES[COV .. "bekleyen-eski.jpg"], "listeden düşen kitabın kapağı silindi")
local seen = {}
for _, u in ipairs(fetched) do seen[u] = true end
assert(seen[lib.PENDING_BASE .. "knh-4/kapak-saat.jpg"] and seen[lib.PENDING_BASE .. "knh-05/kapak-saat.jpg"])
assert(saved.pending_cache == PENDING, "liste önbelleğe yazıldı")
local recs = spec.fetch(FLAT, nil, 0, 100)
local by = {}
for _, r in ipairs(recs) do by[r.filepath] = r end
local r4 = by["eptran://bekleyen/knh-4"]
assert(#recs == 3 and r4 and by["eptran://bekleyen/knh-05"] and not by["eptran://bekleyen/knh-03"], "#" .. #recs)
assert(r4.cover_image_path == COV .. "bekleyen-knh-4.jpg" and r4.series_name == "KnH" and r4.series_num == "4")
assert(spec.owns(r4) and spec.owns({ filepath = "eptran://bekleyen/knh-05" }))
assert(spec.open(r4, {}) == true and dialogs[1] == "knh-4", "dokununca durum")
spec.info(by["eptran://bekleyen/knh-05"], {})
assert(dialogs[2] == "knh-05", "uzun basınca durum")
-- katalog kapakları budanırken saatli kapaklar korunur; kitap yayımlanınca saatli kapağı silinir
FILES[COV .. "knh-3.jpg"] = true
CATALOG.seriler[1].ciltler[2] = {slug="knh-4", epub="e4", baslik="Vol 4", kapak="kusuriya/knh-4/cover.jpg"}
PENDING.kitaplar[1] = nil; PENDING.kitaplar[1] = PENDING.kitaplar[2]; PENDING.kitaplar[2] = PENDING.kitaplar[3]; PENDING.kitaplar[3] = nil
spec.refresh({}, nil, function() end)
scheduled[#scheduled]() scheduled[#scheduled]()
assert(not FILES[COV .. "bekleyen-knh-4.jpg"], "yayımlanan kitabın saatli kapağı silindi")
assert(FILES[COV .. "bekleyen-knh-05.jpg"] and FILES[COV .. "knh-3.jpg"] and FILES[COV .. "knh-4.jpg"])
recs = spec.fetch(FLAT, nil, 0, 100)
by = {}
for _, r in ipairs(recs) do by[r.filepath] = r end
assert(by["eptran://knh-4"] and not by["eptran://bekleyen/knh-4"], "yayımlanınca katalog kaydı")
-- ağ yokken: son bilinen liste (ayarlardan)
Shelf.pending = nil
assert(#spec.fetch(FLAT, nil, 0, 100) == 3, "önbellekten")
""")
L5.execute(r"""
local lib = require("eptranlib")
local Shelf = require("eptranshelf")
local spec = Shelf.spec()
assert(spec.own_series == true and spec.spines == true and spec.list == nil and type(spec.fetch) == "function")
local top, total = spec.fetch({ kind = "eptran" }, nil, 0, 10)
assert(total == 1 and #top == 1 and top[1].is_folder and top[1].series, "tek seri: tek klasör")
local drill = spec.open_folder(top[1])
assert(drill.eptran_series == "kusuriya" and drill.label == "KnH")
local vols, n = spec.fetch({ kind = "eptran" }, drill, 0, 10)
local slugs = {}
for _, r in ipairs(vols) do slugs[#slugs + 1] = r.eptran_slug or r.eptran_pending end
assert(n == 3 and table.concat(slugs, ",") == "knh-3,knh-4,knh-05", table.concat(slugs, ","))
local page2, n2 = spec.fetch({ kind = "eptran" }, drill, 2, 2)
assert(#page2 == 1 and n2 == 3 and (page2[1].eptran_pending == "knh-05"), "sayfalama")
local rows = spec.editor_rows({ source = { kind = "eptran" } })
local btn = rows[1][1]
local draft = { source = { kind = "eptran" } }
assert(btn.text(draft) == "Görünüm: seriler")
local redrawn = false
btn.callback(draft, function() redrawn = true end)
assert(redrawn and draft.source.duz == true and btn.text(draft) == "Görünüm: bütün ciltler")
btn.callback(draft, function() end)
assert(draft.source.duz == nil)
local SHOWN
Shelf.plugin.seriesDialog = function(_, rec) SHOWN = rec end
spec.folder_info(top[1], {})
assert(SHOWN == top[1], "seri klasörüne uzun basma")
-- katalog yokken: yükleniyor / alınamadı
local saved_series = Shelf.series
Shelf.series = nil
Shelf.refreshing = true
local t1, h1, o1 = spec.empty({}, nil)
assert(o1 and o1.loading and h1:find("yükleniyor"))
Shelf.refreshing = false
local _, h2, o2 = spec.empty({}, nil)
assert(o2 == nil and h2:find("alınamadı"))
Shelf.series = saved_series
""")
print("eptranshelf: bekleyenler uçtan uca testleri geçti")
# Yayımlanmış cildi olmayan seri (1.10.0): rafın üst düzeyinde kendi klasörü, içinde bekleyen ciltleri.
L5.execute(r"""
local lib = require("eptranlib")
local Shelf = require("eptranshelf")
local spec = Shelf.spec()
local saved_series, saved_pending = Shelf.series, Shelf.pending
Shelf.series = lib.parseCatalog({seriler={{klasor="kusuriya", ad="Uzun", kisa_ad="KnH", ciltler={
   {slug="knh-3", epub="e3", baslik="Vol 3"}, {slug="knh-4", epub="e4", baslik="Vol 4"}}}}})
Shelf.pending = lib.parsePending({seriler={monogatari={ad="Monogatari", kisa_ad="Monogatari"}}, kitaplar={
   {slug="mono-7", durum="cevriliyor", sira=0, baslik="NEKOMONOGATARI (BLACK)", seri="monogatari", cilt=7},
   {slug="mono-w", durum="sirada", sira=1, baslik="NEKOMONOKATARI WHITE", seri="monogatari", cilt=8}}})
local top, total = spec.fetch({ kind = "eptran" }, nil, 0, 10)
local titles = {}
for _, x in ipairs(top) do titles[#titles + 1] = x.title .. (x.is_folder and "/" or "") end
assert(total == 2 and table.concat(titles, ",") == "KnH/,Monogatari/", table.concat(titles, ","))
local mono = top[2]
assert(mono.book_count == 2 and mono.series_name == "Monogatari")
local drill = spec.open_folder(mono)
assert(drill.eptran_series == "monogatari" and drill.label == "Monogatari")
local vols = spec.fetch({ kind = "eptran" }, drill, 0, 10)
assert(#vols == 2 and vols[1].eptran_pending == "mono-7" and vols[1].title == "Cilt 7 · çevriliyor"
       and vols[2].title == "Cilt 8 · sırada: 1.", vols[1].title)
local flat = spec.fetch({ kind = "eptran", duz = true }, nil, 0, 10)
local order = {}
for _, x in ipairs(flat) do order[#order + 1] = x.eptran_slug or x.eptran_pending end
assert(table.concat(order, ",") == "knh-3,knh-4,mono-7,mono-w", table.concat(order, ","))
Shelf.series, Shelf.pending = saved_series, saved_pending
""")
print("eptranshelf: yayımlanmamış seri klasörü testleri geçti")

# --- eptranupdate.lua: kendini güncelleme (gerçek geçici klasörde; lfs Python'dan taklit) ---
import os as _os, tempfile as _tf, shutil as _sh
L3 = LuaRuntime(unpack_returned_tuples=True)
L3.execute(f'package.path = "{D}/?.lua;" .. package.path')
_g = L3.globals()
def _attr(p, what=None):
    if _os.path.isdir(p): return "directory"
    if _os.path.isfile(p): return "file" if what in (None, "mode") else _os.path.getsize(p)
    return None
_g.py_attr = _attr
_g.py_list = lambda p: L3.table_from(sorted(_os.listdir(p)))
_g.py_mkdir = lambda p: (_os.mkdir(p) or True)
_g.py_rmdir = lambda p: (_os.rmdir(p) or True)
L3.execute(r"""
package.loaded["libs/libkoreader-lfs"] = {
  attributes = function(p, what) return py_attr(p, what) end,
  mkdir = function(p) return py_mkdir(p) end,
  rmdir = function(p) return py_rmdir(p) end,
  dir = function(p)
    local names, i = py_list(p), 0
    return function() i = i + 1; return names[i] end
  end,
}
""")
_root = _tf.mkdtemp(prefix="eptran-upd-")
_plug = _os.path.join(_root, "plugins", "eptran.koplugin")
_os.makedirs(_plug)
for name, body in {"main.lua": "return 1", "_meta.lua": "return {}", "eptranlib.lua": 'local M={} M.PLUGIN_VERSION = "1.3.0" return M',
                   "eptranshelf.lua": "return {}", "eptranreader.lua": "return {}",
                   "eptranupdate.lua": "return {}"}.items():
    open(_os.path.join(_plug, name), "w").write(body)
_g.PLUG = _plug
import zipfile as _zf0
_okzip = _os.path.join(_root, "tam.zip")
with _zf0.ZipFile(_okzip, "w", _zf0.ZIP_DEFLATED) as _z0:
    _z0.writestr("eptran.koplugin/main.lua", "return 2\n" * 500)
_b0 = open(_okzip, "rb").read()
open(_os.path.join(_root, "yarim.zip"), "wb").write(_b0[: len(_b0) // 2])
open(_os.path.join(_root, "sinirda.zip"), "wb").write(_b0[: -22])  # yalnızca son kayıt eksik
_cmt = _os.path.join(_root, "yorumlu.zip")
with _zf0.ZipFile(_cmt, "w") as _z0:
    _z0.writestr("a.txt", "PK\x05\x06 içerikte imza")
    _z0.comment = b"yorum PK\x05\x06 burada"
_g.OKZIP, _g.ROOT3 = _okzip, _root
r = L3.execute(r"""
local U = require("eptranupdate")
-- sahte ffi/archiver: zip içeriği bellekte
local function fakeArchiver(entries)
  local R = {}
  function R:new() return setmetatable({ entries = entries }, { __index = R }) end
  function R:open() return true end
  function R:iterate()
    local i = 0
    return function() i = i + 1; local e = self.entries[i]; if e then return { path = e[1], mode = e[3] or "file", size = #e[2] } end end
  end
  function R:extractToMemory(p) for _, e in ipairs(self.entries) do if e[1] == p then return e[2] end end end
  function R:close() end
  return { Reader = R }
end
local NEW = {
  { "eptran.koplugin/", "", "directory" },
  { "eptran.koplugin/main.lua", "return 2" },
  { "eptran.koplugin/_meta.lua", "return { name = 'eptran' }" },
  { "eptran.koplugin/eptranlib.lua", 'local M={} M.PLUGIN_VERSION = "1.3.1" return M' },
  { "eptran.koplugin/eptranshelf.lua", "return {}" },
  { "eptran.koplugin/eptranupdate.lua", "return {}" },
  { "eptran.koplugin/eptranreader.lua", "return {}" },
  { "eptran.koplugin/eptranbg.lua", "return {}" }, -- kurulu sürümde olmayan dosya
  { "eptran.koplugin/../kotu.lua", "os.exit()" },
  { "baska/x.lua", "return 0" },
}
local files = assert(U.readZipArchiver(OKZIP, fakeArchiver(NEW)))
assert(files["main.lua"] == "return 2" and files["../kotu.lua"] == nil and files["x.lua"] == nil)
-- doğrulama: beklenen sürüm, eksik dosya, bozuk lua
assert(U.validate(files, "1.3.1", loadstring) == "1.3.1")
local v, why = U.validate(files, "1.3.2", loadstring); assert(v == nil and why:find("beklenen 1.3.2"))
local broken = {}; for k, c in pairs(files) do broken[k] = c end; broken["main.lua"] = "return ((("
v, why = U.validate(broken, nil, loadstring); assert(v == nil and why:find("bozuk dosya: main.lua"))
local missing = {}; for k, c in pairs(files) do missing[k] = c end; missing["eptranshelf.lua"] = nil
v, why = U.validate(missing, nil, loadstring); assert(v == nil and why:find("eksik dosya"))
-- kurulum: yedek alınır, yeni dosyalar yazılır
assert(not U.hasBackup(PLUG))
assert(U.install(PLUG, files))
local fh = io.open(PLUG .. "/main.lua"); local now = fh:read("*a"); fh:close()
assert(now == "return 2", now)
fh = assert(io.open(PLUG .. "/eptranbg.lua"), "yeni dosya da kuruldu"); fh:close()
assert(U.hasBackup(PLUG))
-- önceki sürüme dönüş
assert(U.restore(PLUG))
fh = io.open(PLUG .. "/main.lua"); now = fh:read("*a"); fh:close()
assert(now == "return 1", now)
-- yazma hatası: eski dosyaların hiçbirine dokunulmaz, geçici dosyalar temizlenir
py_mkdir(PLUG .. "/main.lua.yeni")  -- bu adla dosya yazılamaz
local okx, ex = U.install(PLUG, files)
assert(okx == nil and ex:find("dokunulmadı"), ex)
for _, n in ipairs({ "main.lua", "eptranlib.lua", "_meta.lua" }) do
  fh = io.open(PLUG .. "/" .. n); now = fh:read("*a"); fh:close()
  assert(not now:find("1.3.1") and now ~= "return 2", n .. ": " .. now)
end
for name in require("libs/libkoreader-lfs").dir(PLUG) do assert(not name:find("%.yeni$"), name) end
-- eski KOReader yolu: unpack ile geçici klasöre açılmış gibi
local staging = PLUG:match("^(.*)/[^/]+$") .. "/" .. U.STAGING
local files2 = assert(U.readZipUnpack(OKZIP, function(_, dest)
  local d = dest .. "/eptran.koplugin"; U.makePath(d)
  for _, e in ipairs(NEW) do
    local rel = U.safeEntry(e[1]); if rel and not rel:find("/") and (e[3] or "file") == "file" then
      local f = io.open(d .. "/" .. rel, "wb"); f:write(e[2]); f:close() end
  end
  return true
end, staging))
assert(files2["eptranlib.lua"]:find("1.3.1"))
local lfs = require("libs/libkoreader-lfs")
assert(lfs.attributes(staging, "mode") == nil, "geçici klasör silindi")
-- güvenli yol kontrolü
assert(U.safeEntry("eptran.koplugin/a/b.lua") == "a/b.lua")
-- listeleme sessizce erken biterse (yarım indirme) arşivin hata bilgisi yüzünden reddedilir
local cut = fakeArchiver({ NEW[1], NEW[2] })
function cut.Reader:open() self.err = "Truncated input file"; return true end
local f3, e3 = U.readZipArchiver(OKZIP, cut)
assert(f3 == nil and e3:find("yarım"), e3)
-- zip bütünlüğü: tam / yarım / yalnızca son kaydı eksik / yorumlu / olmayan dosya
assert(U.zipComplete(OKZIP) == true)
assert(U.zipComplete(ROOT3 .. "/yarim.zip") == false)
assert(U.zipComplete(ROOT3 .. "/sinirda.zip") == false)
assert(U.zipComplete(ROOT3 .. "/yorumlu.zip") == true)
assert(U.zipComplete(ROOT3 .. "/yok.zip") == false)
local f4, e4 = U.readZipArchiver(ROOT3 .. "/yarim.zip", fakeArchiver(NEW))
assert(f4 == nil and e4:find("yarım inmiş"), e4)
assert(U.safeEntry("eptran.koplugin//x") == nil and U.safeEntry("eptran.koplugin/x y.lua") == nil)
return "ok"
""")
_sh.rmtree(_root, ignore_errors=True)
print("eptranupdate: testler geçti")

# --- main.lua: kendini güncelleme akışı uçtan uca (KOReader modülleri taklit edilir) ---
import re as _re, zipfile as _zf, io as _io, json as _json
L4 = LuaRuntime(unpack_returned_tuples=True)
L4.execute(f'package.path = "{D}/?.lua;" .. package.path')
g4 = L4.globals()
root4 = _tf.mkdtemp(prefix="eptran-main-")
plug4 = _os.path.join(root4, "plugins", "eptran.koplugin")
_os.makedirs(plug4)
OLD = {"main.lua": "return 'eski'", "_meta.lua": "return {}", "eptranshelf.lua": "return {}",
       "eptranlib.lua": 'local M = {} M.PLUGIN_VERSION = "1.2.0" return M'}
for n, b in OLD.items():
    open(_os.path.join(plug4, n), "w").write(b)
NEWVER = _re.search(r'PLUGIN_VERSION\s*=\s*"([\d.]+)"', open(f"{D}/eptranlib.lua", encoding="utf-8").read()).group(1)
_buf = _io.BytesIO()
with _zf.ZipFile(_buf, "w", _zf.ZIP_DEFLATED) as _z:  # CI'deki "zip -qr" ile aynı düzen
    _z.writestr("eptran.koplugin/", "")
    for _n in sorted(_os.listdir(D)):
        if _os.path.isfile(f"{D}/{_n}"):
            _z.write(f"{D}/{_n}", "eptran.koplugin/" + _n)
HTTP = {"https://objects.example/eptran.koplugin.zip": _buf.getvalue(),
        L4.eval('require("eptranlib").VERSION_URL'): _json.dumps({"surum": NEWVER, "not": "deneme"}).encode()}
def _zip_entries(path):
    try:
        z = _zf.ZipFile(path)
    except Exception as e:
        return None, str(e)
    return L4.table_from([L4.table_from({"path": i.filename, "mode": "directory" if i.is_dir() else "file",
                                         "size": i.file_size}) for i in z.infolist()]), None
g4.py_attr = _attr
g4.py_list = lambda p: L4.table_from(sorted(_os.listdir(p)))
g4.py_mkdir = lambda p: (_os.mkdir(p) or True)
g4.py_rmdir = lambda p: (_os.rmdir(p) or True)
g4.py_makedirs = lambda p: (_os.makedirs(p, exist_ok=True) or True)
g4.py_zip_entries = _zip_entries
g4.py_zip_read = lambda path, name: _zf.ZipFile(path).read(name)
g4.py_http_body = lambda url: HTTP.get(url)
g4.py_json = lambda s: L4.table_from(_json.loads(s))
g4.ROOT, g4.PLUG = root4, plug4
L4.execute(r"""
local function W() return {
  new = function(self, o) o = o or {}; o._class = self; return o end,
  extend = function(self, o) o = o or {}; return setmetatable(o, { __index = self }) end,
} end
InfoMessage, ConfirmBox = W(), W()
shown, restart_text = {}, nil
local P = package.loaded
P["ui/widget/infomessage"], P["ui/widget/confirmbox"] = InfoMessage, ConfirmBox
P["ui/widget/inputdialog"], P["ui/widget/menu"], P["ui/widget/container/widgetcontainer"] = W(), W(), W()
P["ui/widget/inputtext"] = W()
P["datastorage"] = { getDataDir = function() return ROOT end, getSettingsDir = function() return ROOT end }
P["luasettings"] = { open = function() return {} end }
P["ui/network/manager"] = { runWhenOnline = function(_, f) f() end, isOnline = function() return true end }
P["ui/uimanager"] = {
  show = function(_, w) shown[#shown + 1] = w end, close = function() end, forceRePaint = function() end,
  askForRestart = function(_, text) restart_text = text end,
  scheduleIn = function() end, nextTick = function() end, unschedule = function() end,
}
P["json"] = { decode = function(s) return py_json(s) end, encode = function() return "{}" end }
P["libs/libkoreader-lfs"] = {
  attributes = function(p, what) return py_attr(p, what) end,
  mkdir = function(p) return py_mkdir(p) end, rmdir = function(p) return py_rmdir(p) end,
  dir = function(p) local names, i = py_list(p), 0; return function() i = i + 1; return names[i] end end,
}
P["logger"] = { warn = print, info = function() end, dbg = function() end, err = print }
P["ltn12"] = {
  sink = {
    file = function(fh) return function(c) if c then fh:write(c) else fh:close() end return 1 end end,
    table = function(t) return function(c) if c then t[#t + 1] = c end return 1 end end,
  },
  source = { string = function(s) return function() local x = s; s = nil; return x end end },
}
P["socket"] = { skip = function(d, ...) return select(d + 1, ...) end }
P["socketutil"] = { set_timeout = function() end, reset_timeout = function() end }
P["util"] = { makePath = function(p) return py_makedirs(p) end }
P["ffi/util"] = { template = function(s, ...)
  local a = { ... }; return (s:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end)) end }
P["eptranshelf"] = { register = function() end, changed = function() end, fetchReleases = function() end }
http_log = {}
P["socket.http"] = { request = function(t)
  http_log[#http_log + 1] = t.url
  if t.url == require("eptranupdate").ZIP_URL then
    return 1, 302, { location = "https://objects.example/eptran.koplugin.zip" }
  end
  local body = py_http_body(t.url)
  if not body then return 1, 404, {} end
  t.sink(body); t.sink(nil)
  return 1, 200, {}
end }
local R = {}; R.__index = R
function R:new() return setmetatable({}, R) end
function R:open(p)
  local list, err = py_zip_entries(p)
  if not list then self.err = err; return nil end
  self.list, self.file = list, p; return true
end
function R:iterate() local i, list = 0, self.list; return function() i = i + 1; return list[i] end end
function R:extractToMemory(name) return py_zip_read(self.file, name) end
function R:close() end
ARCHIVER = { Reader = R }
P["ffi/archiver"] = ARCHIVER
""")
L4.execute(f'Eptran = dofile("{D}/main.lua")')
L4.execute(r"""
local saved = {}
inst = setmetatable({ path = PLUG, settings = {
  readSetting = function(_, k) return saved[k] end, saveSetting = function(_, k, v) saved[k] = v end,
  flush = function() end,
} }, { __index = Eptran })
""")
def _read(p):
    return open(p, "rb").read()
def _last():
    return L4.eval("shown[#shown]")
# 1) Yeni sürüm bildirimi -> "Güncelle" -> indir (yönlendirmeli), doğrula, yedekle, kur
L4.execute('require("eptranlib").PLUGIN_VERSION = "1.2.0"')
L4.execute("inst:offerVersion(inst:fetchVersion())")
box = _last()
assert box["ok_text"] == "Güncelle" and NEWVER in box["text"], box["text"]
box["ok_callback"]()
assert L4.eval("restart_text") and NEWVER in L4.eval("restart_text"), _last()["text"]
for _n in _os.listdir(D):
    if _os.path.isfile(f"{D}/{_n}"):
        assert _read(f"{plug4}/{_n}") == _read(f"{D}/{_n}"), _n
_bak = _os.path.join(root4, "plugins", ".eptran.koplugin.yedek")
assert all(_read(f"{_bak}/{n}") == b.encode() for n, b in OLD.items())
assert not _os.path.exists(f"{root4}/cache/eptran.koplugin.zip"), "indirilen zip silinmeli"
assert not _os.path.exists(_os.path.join(root4, "plugins", ".eptran-guncelleme"))
assert L4.eval("http_log[#http_log]") == "https://objects.example/eptran.koplugin.zip"
# 2) Release henüz eski sürümdeyse kurulmaz, dosyalara dokunulmaz
L4.execute("restart_text = nil; inst:selfUpdate('9.9.9')")
_msg = _last()["text"]
assert "beklenen 9.9.9" in _msg and "Elle güncelleme" in _msg and L4.eval("restart_text") is None, _msg
assert _read(f"{plug4}/main.lua") == _read(f"{D}/main.lua")
# 3) Önceki sürüme dönüş
assert L4.eval("require('eptranupdate').hasBackup(PLUG)") is True
L4.execute("inst:rollbackPlugin()")
_last()["ok_callback"]()
assert _read(f"{plug4}/main.lua") == b"return 'eski'" and "Önceki sürüm" in L4.eval("restart_text")
# 4) İndirme başarısız -> elle kurulum tarifi
HTTP.pop("https://objects.example/eptran.koplugin.zip")
L4.execute("inst:selfUpdate(nil)")
assert "indirilemedi" in _last()["text"] and "Elle güncelleme" in _last()["text"], _last()["text"]
# 5) Zip açacak araç yoksa (çok eski KOReader) -> elle kurulum tarifi
HTTP["https://objects.example/eptran.koplugin.zip"] = _buf.getvalue()
L4.execute(r"""
package.loaded["ffi/archiver"] = nil
package.preload["ffi/archiver"] = function() error("libarchive yok") end
package.loaded["device"] = {}
inst:selfUpdate(nil)
""")
assert "zip açılamıyor" in _last()["text"], _last()["text"]
assert _read(f"{plug4}/main.lua") == b"return 'eski'"
# 6) Kitabın sonu: sıradaki cilt önerisi (her cilt için bir kez; numarada boşluk varsa yok)
L4.execute(r"""
package.loaded["ui/uimanager"].scheduleIn = function(_, _, f) f() end
shown, downloads, opened = {}, {}, {}
inst.download = function(_, vol) downloads[#downloads + 1] = vol.slug end
inst.openBook = function(_, p) opened[#opened + 1] = p end
inst.settings:saveSetting("catalog_cache", { seriler = { { ad = "Seri", klasor = "kusuriya", ciltler = {
  { slug = "knh-1", epub = "e1", baslik = "Cilt Bir" }, { slug = "knh-2", epub = "e2", baslik = "Cilt İki" },
  { slug = "knh-11", epub = "e11", baslik = "Cilt On Bir" } } } } })
inst.ui = { document = { file = "/kitaplar/knh-1_tr.epub" } }
inst:onEndOfBook()
""")
box = _last()
assert box and "Bu cildi bitirdin" in box["text"] and "Cilt 2 — Cilt İki" in box["text"], box and box["text"]
assert box["ok_text"] == "İndir"
box["ok_callback"]()
assert L4.eval("downloads[1]") == "knh-2"
L4.execute("shown = {}; inst:onEndOfBook()")
assert L4.eval("#shown") == 0, "aynı cilt için ikinci kez sorulmamalı"
# cihazdaki sıradaki cilt: "Aç"
_f = _os.path.join(root4, "knh-2_tr.epub"); open(_f, "wb").write(b"x")
L4.globals().KNH2 = _f
L4.execute(r"""
shown = {}
inst.settings:saveSetting("books", { ["knh-2"] = { path = KNH2 } })
inst:offerVolume(require("eptranlib").findVolume(inst:cachedSeries(), "knh-2"), false)
""")
box = _last()
assert box["ok_text"] == "Aç" and "cihazda" in box["text"] and "bitirdin" not in box["text"], box["text"]
box["ok_callback"]()
assert L4.eval("opened[1]") == _f
# 2. cildin sonu: sıradaki numara (3) katalogda yok -> öneri yok ("Cilt 11" önerilmez)
L4.execute('shown = {}; inst.ui = { document = { file = "/kitaplar/knh-2_tr.epub" } }; inst:onEndOfBook()')
assert L4.eval("#shown") == 0
# eptran kitabı değilse hiçbir şey olmaz
L4.execute('inst.ui = { document = { file = "/kitaplar/Baska Kitap.epub" } }; inst:onEndOfBook()')
assert L4.eval("#shown") == 0
# 7) Düzeltme kutusu: sil tuşuna basılı tutmak yalnızca bir kelime siler; "Sıfırla" seçilen metne döner
L4.execute(r"""
local ID = package.loaded["ui/widget/inputdialog"]
ID.new = function(self, o) o._class = self; LAST_DIALOG = o
  o.onShowKeyboard = function() end
  o.getInputText = function(d) return d.input end
  o.setInputText = function(d, t, e, c) d.reset_args = { t, e, c } end
  return o end
package.loaded["util"].cleanupSelectedText = function(s) return s end
shown = {}
inst.ui = { document = { file = "/kitaplar/knh-1_tr.epub",
                         getSelectedWordContext = function() return "önce", "sonra" end },
            toc = { fillToc = function() end, getTocIndexByPage = function() return 2 end,
                    toc = { { depth = 1, title = "Bölüm 1" }, { depth = 1, title = "Bölüm 2" } } } }
inst:startSuggestion({ selected_text = { text = "Kadın usulca gülümsedi", pos0 = "a", pos1 = "b" },
                       onClose = function() end, clear = function() end })
local d = LAST_DIALOG
assert(d and d.input == "Kadın usulca gülümsedi" and d.allow_newline == false, "öneri kutusu açıldı")
local IT = d.inputtext_class
assert(IT and IT ~= package.loaded["ui/widget/inputtext"], "kendi kutu sınıfı")
local calls = {}
local box = setmetatable({ delWord = function(_, left) calls[#calls + 1] = "kelime:" .. tostring(left) end,
                           delChar = function() calls[#calls + 1] = "harf" end }, { __index = IT })
box:delToStartOfLine()
assert(calls[1] == "kelime:true", "basılı tutma imlecin solundaki kelimeyi siler: " .. tostring(calls[1]))
local old_box = setmetatable({ delChar = function() calls[#calls + 1] = "harf" end }, { __index = IT })
old_box:delToStartOfLine()
assert(calls[2] == "harf", "delWord yoksa bir harf")
local reset
for _, row in ipairs(d.buttons) do for _, b in ipairs(row) do if b.text == "Sıfırla" then reset = b end end end
assert(reset, "Sıfırla düğmesi")
reset.callback()
assert(d.reset_args[1] == "Kadın usulca gülümsedi" and d.reset_args[3] == false, "seçilen metne döndü, imleç sonda")
""")
L4.execute(r"""
shown = {}
package.loaded["eptranshelf"].pending = nil
inst.settings:saveSetting("pending_cache", { kitaplar = {
  { slug = "knh-03", durum = "cevriliyor", sira = 0, baslik = "Volume 3", yazar = "Yazar" },
  { slug = "knh-04", durum = "sirada", sira = 1, baslik = "Volume 4" } } })
inst.ui = { document = { file = "/kitaplar/knh-2_tr.epub" } }
inst:onEndOfBook()
""")
_box = _last()
assert _box and "Sıradaki cilt (Cilt 3) henüz yayımlanmadı" in _box["text"] and "Şu an çevriliyor." in _box["text"], _box
L4.execute('shown = {}; inst:onEndOfBook()')
assert L4.eval("#shown") == 0, "bekleyen cilt için de bir kez söylenir"
L4.execute(r"""
local lib = require("eptranlib")
local s = inst:cachedSeries()[1]
ITEMS = inst:volumeItems(s)
""")
_items = L4.eval("ITEMS")
_texts = [(_items[i]["text"], _items[i]["mandatory"]) for i in range(1, len(_items) + 1)]
assert [x[0][:7].strip() for x in _texts] == ["Cilt 1", "Cilt 2", "Cilt 3", "Cilt 4", "Cilt 11"], _texts  # kendi sırasında
assert _texts[2:4] == [("Cilt 3 — Volume 3", "çevriliyor"), ("Cilt 4 — Volume 4", "sırada: 1.")], _texts
L4.execute("shown = {}; ITEMS[3].callback()")
_t = _last()["text"]
assert _t.startswith("Volume 3\nYazar\n\nŞu an çevriliyor.") and "yayımlanınca" in _t, _t
L4.execute(r"""
shown = {}
inst:seriesDialog({ title = "Seri", books = { { filepath = "/b/x_tr.epub" }, { filepath = "eptran://knh-2" },
                                               { filepath = "eptran://bekleyen/knh-3", eptran_pending = "knh-3" } } })
""")
_t = _last()["text"]
assert _t.startswith("Seri\n\n2 cilt yayımlandı, 1 tanesi cihazda.\n1 cildin çevirisi bekliyor.") and "Dokununca" in _t, _t
# Yayımlanmış cildi olmayan seri (1.10.0): kütüphane listesinde kendi satırı, dokununca bekleyen ciltleri.
L4.execute(r"""
package.loaded["eptranshelf"].pending = nil
inst.settings:saveSetting("pending_cache", { seriler = { monogatari = { ad = "Monogatari", kisa_ad = "Monogatari" } },
  kitaplar = {
  { slug = "mono-7", durum = "cevriliyor", sira = 0, baslik = "NEKOMONOGATARI (BLACK)", seri = "monogatari", cilt = 7 },
  { slug = "mono-w", durum = "sirada", sira = 1, baslik = "NEKOMONOKATARI WHITE", seri = "monogatari", cilt = 8 } } })
local SH = package.loaded["eptranshelf"]
SH.lastRefresh = SH.lastRefresh or function() return os.time() end   -- bu düzenekte raf modülü taklit
LIB_ITEMS = inst:libraryItems(inst:cachedSeries())
for _, it in ipairs(LIB_ITEMS) do if it.text == "Monogatari" then MONO_ROW = it end end
shown = {}
MONO_ITEMS = nil
local showList = inst.showList
inst.showList = function(_, title, items) MONO_TITLE, MONO_ITEMS = title, items end
MONO_ROW.callback()
inst.showList = showList
""")
assert L4.eval("MONO_ROW.mandatory") == "çevirisi bekliyor"
assert L4.eval("MONO_TITLE") == "Monogatari"
_mi = L4.eval("MONO_ITEMS")
assert [(_mi[i]["text"], _mi[i]["mandatory"]) for i in range(1, len(_mi) + 1)] == [
    ("Cilt 7 — NEKOMONOGATARI (BLACK)", "çevriliyor"), ("Cilt 8 — NEKOMONOKATARI WHITE", "sırada: 1.")], _mi
L4.execute('package.loaded["eptranshelf"].pending = nil; inst.settings:saveSetting("pending_cache", nil)')
# 8) Cihazdaki cilt (başka adla, başka klasörde) yerinde güncellenir: yan dosyası (ilerleme) korunur,
#    indirme klasörüne ikinci bir kopya inmez. Kayıtta olmayan cilt indirme klasörüne iner.
_old11 = _os.path.join(root4, "kitaplar", "Natsu Hyuuga - Cilt 11.epub")
_os.makedirs(_os.path.dirname(_old11), exist_ok=True)
open(_old11, "wb").write(b"eski baski")
HTTP["https://example.test/knh-11_tr.epub"] = b"yeni baski!!"
HTTP["https://example.test/knh-12_tr.epub"] = b"on iki"
L4.globals().OLD11 = _old11
L4.globals().DLDIR = _os.path.join(root4, "eptran")
L4.execute(r"""
shown = {}
inst.settings:saveSetting("download_dir", DLDIR)
inst.settings:saveSetting("books", { ["knh-11"] = { path = OLD11, size = 10, bulundu = true } })
inst.release_map = {
  ["knh-11"] = { url = "https://example.test/knh-11_tr.epub", size = 12, updated_at = "T2" },
  ["knh-12"] = { url = "https://example.test/knh-12_tr.epub", size = 6, updated_at = "T3" } }
DONE = {}
Eptran.download(inst, { slug = "knh-11", baslik = "Cilt On Bir", epub = "e11" }, nil,
                { on_done = function(p) DONE[#DONE + 1] = p end })
Eptran.download(inst, { slug = "knh-12", baslik = "Cilt On İki", epub = "e12" }, nil,
                { on_done = function(p) DONE[#DONE + 1] = p end })
""")
assert L4.eval("DONE[1]") == _old11, L4.eval("DONE[1]")
assert open(_old11, "rb").read() == b"yeni baski!!", "eski dosyanın yerine yazıldı"
assert not _os.path.exists(_os.path.join(root4, "eptran", "knh-11_tr.epub")), "ikinci kopya inmedi"
assert not _os.path.exists(_old11 + ".part")
_r11 = L4.eval('inst:books()["knh-11"]')
assert _r11["path"] == _old11 and _r11["updated_at"] == "T2" and _r11["size"] == 12 and _r11["bulundu"] is None
_new12 = _os.path.join(root4, "eptran", "knh-12_tr.epub")
assert L4.eval("DONE[2]") == _new12 and open(_new12, "rb").read() == b"on iki"
# 9) İndirirken ilerleme çubuğu: parça parça ilerler, hata olsa da kapanır; boyut bilinmiyorsa düz mesaj
L4.execute(r"""
BAR = { log = {}, open = 0, made = 0 }
package.loaded["ui/widget/progressbardialog"] = { new = function(_, o)
  BAR.made, BAR.max, BAR.title = BAR.made + 1, o.progress_max, o.title
  o.show = function() BAR.open = BAR.open + 1 end
  o.close = function() BAR.open = BAR.open - 1 end
  o.reportProgress = function(_, n) BAR.log[#BAR.log + 1] = n; if BAR.boom then error("çizim") end end
  return o end }
local http = package.loaded["socket.http"]
local old = http.request
CHUNKED = true
http.request = function(t)
  if t.url == "https://example.test/knh-12_tr.epub" and not REDIR then
    REDIR = true; t.sink("yönlendirme"); t.sink(nil); return 1, 302, { location = t.url } end
  local body = py_http_body(t.url)
  if not body then return 1, 404, {} end
  for i = 1, #body, 2 do assert(t.sink(body:sub(i, i + 1))) end
  t.sink(nil); return 1, 200, {}
end
VOL = { slug = "knh-12", baslik = "Cilt On İki", epub = "https://example.test/knh-12_tr.epub" }
OPT = { on_done = function(p) DONE[#DONE + 1] = p end }
Eptran.download(inst, VOL, nil, OPT)
assert(table.concat(BAR.log, ",", #BAR.log - 2) == "2,4,6", table.concat(BAR.log, ","))
assert(BAR.max == 6 and BAR.open == 0 and #DONE == 3)
for _, n in ipairs(BAR.log) do assert(n <= 6, "yüzde yüzü aşmaz") end
BAR.boom = true; Eptran.download(inst, VOL, nil, OPT); BAR.boom = nil
assert(#DONE == 4 and BAR.open == 0, "çubuk hatası indirmeyi bozmaz")
inst.release_map["knh-12"].url = "https://example.test/yok"
Eptran.download(inst, VOL, nil, OPT)
assert(#DONE == 4 and BAR.open == 0, "başarısız indirmede çubuk kapanır")
inst.release_map["knh-12"] = nil
local made = BAR.made
Eptran.download(inst, VOL, nil, OPT)
assert(#DONE == 5 and BAR.made == made, "boyut bilinmiyorsa düz mesaj")
http.request = old
""")
assert open(_new12, "rb").read() == b"on iki"
_sh.rmtree(root4, ignore_errors=True)
print("main.lua güncelleme akışı, sıradaki cilt önerisi ve düzeltme kutusu: uçtan uca testler geçti")

# --- eptranshelf.lua: indirme kaydında olmayan, cihazdaki ciltler (gerçek geçici klasörde) ---
L8 = LuaRuntime(unpack_returned_tuples=True)
L8.execute(f'package.path = "{D}/?.lua;" .. package.path')
g8 = L8.globals()
root8 = _tf.mkdtemp(prefix="eptran-cihaz-")
dl8 = _os.path.join(root8, "eptran")
def _w8(rel, data=b"x"):
    p = _os.path.join(root8, rel)
    _os.makedirs(_os.path.dirname(p), exist_ok=True)
    open(p, "wb").write(data)
    return p
def _epub8(rel, ident):
    buf = _io.BytesIO()
    with _zf.ZipFile(buf, "w") as z:
        z.writestr("mimetype", "application/epub+zip")
        z.writestr("META-INF/container.xml", "<container/>")
        z.writestr("EPUB/content.opf", f'<package><metadata><dc:identifier id="id">{ident}</dc:identifier>'
                                       '<dc:language>tr</dc:language></metadata></package>')
        z.writestr("EPUB/Images/a.jpg", b"\0" * 64)
    return _w8(rel, buf.getvalue())
P8 = {
    "k1": _w8("eptran/knh-1_tr.epub", b"1234567"),                     # dosya adından
    "k2": _epub8("eptran/Natsu Hyuuga - Cilt 2.epub", "eptran-knh-2-tr"), # epub'ın kimliğinden (okunmamış)
    "k3": _w8("eptran/alt/kusuriya 3.epub", b"uc"),                     # alt klasör, kitap bilgisinden (seri+sıra)
    "en4": _w8("eptran/English Vol 4.epub"),                            # İngilizce asıl: tanınmamalı
    "sdr9": _w8("eptran/knh-9.sdr/knh-9_tr.epub"),                      # yan dosya klasörü: bakılmaz
    "gizli8": _w8("eptran/.gizli/knh-8_tr.epub"),                       # gizli klasör: bakılmaz
    "k5": _w8("Downloads/Apothecary 5.epub"),                          # okuma geçmişinden, kimlikle
    "other": _w8("Downloads/Baska Kitap.epub"),
    "k6": _w8("eptran/knh-6_tr.epub", b"alti!!"),                      # kayıttaki yolu artık yok (taşınmış)
    "k7old": _w8("kitap/knh-7_tr.epub"),                                # kayıttaki yol duruyor: dokunulmaz
    "k7dup": _w8("eptran/knh-7_tr.epub"),
    "deep": _w8("eptran/a/b/c/knh-10_tr.epub"),                         # SCAN_DEPTH (2) aşılıyor
}
SIDE8 = {
    P8["k3"]: {"language": "tr", "series": "  Kusuriya no  Hitorigoto ", "series_index": 3},
    P8["en4"]: {"language": "en", "series": "Kusuriya no Hitorigoto", "series_index": 4,
             "identifiers": "isbn:9781718364"},
    P8["k5"]: {"identifiers": "uuid:1234\neptran-knh-5-tr", "language": "tr"},
    P8["other"]: {"identifiers": "isbn:978", "language": "tr", "series": "Başka", "series_index": 1},
}
def _attr8(p, what=None):
    if _os.path.isdir(p): return "directory" if what in (None, "mode") else int(_os.path.getmtime(p))
    if _os.path.isfile(p):
        if what in (None, "mode"): return "file"
        if what == "size": return _os.path.getsize(p)
        if what == "modification": return int(_os.path.getmtime(p))
    return None
g8.py_attr = _attr8
g8.py_list = lambda p: L8.table_from(sorted(_os.listdir(p)))
def _zip8(path):
    z = _zf.ZipFile(path)
    return L8.table_from([L8.table_from({"path": i.filename, "mode": "file", "size": i.file_size})
                          for i in z.infolist()])
g8.py_zip_entries = _zip8
g8.py_zip_read = lambda path, name: _zf.ZipFile(path).read(name).decode()
g8.py_side = lambda p: L8.table_from(SIDE8[p]) if p in SIDE8 else None
g8.HIST = L8.table_from([L8.table_from({"file": P8["k5"]}), L8.table_from({"file": P8["other"]}),
                         L8.table_from({"file": _os.path.join(root8, "silinmis.epub")})])
g8.DL8, g8.K6, g8.K7OLD = dl8, P8["k6"], P8["k7old"]
L8.execute(r"""
local P = package.loaded
P["datastorage"] = { getDataDir = function() return "/veri-yok" end }
P["ui/network/manager"] = { isConnected = function() return false end, runWhenOnline = function(_, cb) cb() end }
P["ui/uimanager"] = { scheduleIn = function() end }
P["libs/libkoreader-lfs"] = {
  attributes = function(p, what) return py_attr(p, what) end,
  dir = function(p) local names, i = py_list(p), 0; return function() i = i + 1; return names[i] end end,
}
P["logger"] = { info = function() end, warn = function(...) WARN = table.concat({ ... }, " ") end }
P["util"] = { makePath = function() end }
SIDE_OPENS, ARC_OPENS = 0, 0
P["docsettings"] = {
  findSidecarFile = function(_, path) if py_side(path) then return path .. ".sdr/metadata.epub.lua" end end,
  openSettingsFile = function(f)
    SIDE_OPENS = SIDE_OPENS + 1
    local doc = f:gsub("%.sdr/metadata%.epub%.lua$", "")
    return { readSetting = function(_, k) if k == "doc_props" then return py_side(doc) end end }
  end,
}
P["readhistory"] = { hist = HIST }
local R = {}; R.__index = R
function R:new() return setmetatable({}, R) end
function R:open(p) ARC_OPENS = ARC_OPENS + 1; self.list, self.file = py_zip_entries(p), p; return true end
function R:iterate() local i, list = 0, self.list; return function() i = i + 1; return list[i] end end
function R:extractToMemory(name) return py_zip_read(self.file, name) end
function R:close() end
P["ffi/archiver"] = { Reader = R }

local lib = require("eptranlib")
Shelf = require("eptranshelf")
saved = { download_dir = DL8,
  catalog_cache = { seriler = { { klasor = "kusuriya", ad = "Eczacı Kızın Günlüğü", kisa_ad = "Kusuriya no Hitorigoto",
    ciltler = { { slug = "knh-1", epub = "e", baslik = "Vol 01" }, { slug = "knh-02", epub = "e", baslik = "Vol 02" },
                { slug = "knh-3", epub = "e", baslik = "Vol 03" }, { slug = "knh-4", epub = "e", baslik = "Vol 04" },
                { slug = "knh-5", epub = "e", baslik = "Vol 05" }, { slug = "knh-6", epub = "e", baslik = "Vol 06" },
                { slug = "knh-7", epub = "e", baslik = "Vol 07" }, { slug = "knh-8", epub = "e", baslik = "Vol 08" },
                { slug = "knh-9", epub = "e", baslik = "Vol 09" }, { slug = "knh-10", epub = "e", baslik = "Vol 10" } } } } },
  release_cache = { ["knh-1"] = { size = 7, updated_at = "R1" }, ["knh-3"] = { size = 999, updated_at = "R3" },
                    ["knh-6"] = { size = 6, updated_at = "U6" } },
  books = { ["knh-6"] = { path = "/eski/yer/knh-6_tr.epub", size = 6, updated_at = "U6" },
            ["knh-7"] = { path = K7OLD, updated_at = "U7" } },
}
FLUSHES = 0
plugin = {
  settings = { readSetting = function(_, k) return saved[k] end, saveSetting = function(_, k, v) saved[k] = v end,
               flush = function() FLUSHES = FLUSHES + 1 end },
  books = function(self) return self.settings:readSetting("books") or {} end,
  downloadDir = function(self) return self.settings:readSetting("download_dir") end,
  ui = { bookshelf = { SOURCE_API = 1, registerSource = function(_, _, spec) SPEC = spec; return true end } },
}
assert(Shelf.register(plugin))
Shelf.last_refresh = os.time()
TOP = SPEC.fetch({ kind = "eptran" }, nil, 0, 50)
VOLS = SPEC.fetch({ kind = "eptran" }, SPEC.open_folder(TOP[1]), 0, 50)
""")
_vols = L8.eval("VOLS")
_fp = {_vols[i]["eptran_slug"]: _vols[i]["filepath"] for i in range(1, len(_vols) + 1)}
_title = {_vols[i]["eptran_slug"]: _vols[i]["display_title"] for i in range(1, len(_vols) + 1)}
assert L8.eval("#TOP") == 1 and L8.eval("TOP[1].is_folder") is True
assert _fp["knh-1"] == P8["k1"], _fp
assert _fp["knh-02"] == P8["k2"], "OPF kimliği (eptran-knh-2-tr) sıfırlı slug'la (knh-02) eşleşti"
assert _fp["knh-3"] == P8["k3"], "alt klasördeki cilt kitap bilgisinden (Türkçe, seri adı + sıra)"
assert _fp["knh-4"] == "eptran://knh-4", "İngilizce asıl Türkçe cilt sanılmadı"
assert _fp["knh-5"] == P8["k5"], "okuma geçmişindeki cilt kimliğinden"
assert _fp["knh-6"] == P8["k6"], "taşınmış cildin yeni yeri"
assert _fp["knh-7"] == P8["k7old"], "kayıttaki yol duruyorsa ona dokunulmaz"
for _s in ("knh-8", "knh-9", "knh-10"):
    assert _fp[_s] == "eptran://" + _s, (_s, _fp[_s])
assert _title["knh-1"] == "Cilt 1" and _title["knh-6"] == "Cilt 6", _title
assert _title["knh-3"] == "Cilt 3 · güncelle", "boyutu Release'tekinden farklı: eski baskı olabilir"
_books = L8.eval("saved.books")
assert _books["knh-1"]["updated_at"] == "R1" and _books["knh-1"]["bulundu"] is True, "boyutu tutuyor: güncel"
assert _books["knh-6"]["updated_at"] == "U6" and _books["knh-6"]["path"] == P8["k6"], "taşınan dosyanın sürümü korundu"
assert _books["knh-3"]["updated_at"] is None and _books["knh-02"]["path"] == P8["k2"]
assert _books["knh-7"]["path"] == P8["k7old"] and _books["knh-7"]["updated_at"] == "U7"
assert all(k not in _books for k in ("knh-4", "knh-8", "knh-9", "knh-10")), list(_books.keys())
_fl, _so, _ao = L8.eval("FLUSHES"), L8.eval("SIDE_OPENS"), L8.eval("ARC_OPENS")
assert _fl == 1 and _ao == 1, (_fl, _ao)  # yalnızca adı tanınmayan, bilgisi olmayan dosyanın içine bakıldı
# İkinci çizim: tarama saklanır, kayıt yeniden yazılmaz.
L8.execute('SPEC.fetch({ kind = "eptran" }, nil, 0, 50)')
assert (L8.eval("FLUSHES"), L8.eval("SIDE_OPENS"), L8.eval("ARC_OPENS")) == (_fl, _so, _ao)
# Zorla yeniden tarama: her dosyanın sonucu saklı, yan dosyalar ve epub'lar yeniden okunmaz.
L8.execute('Shelf.localFiles(Shelf.series, true)')
assert (L8.eval("SIDE_OPENS"), L8.eval("ARC_OPENS")) == (_so, _ao), "dosya sonuçları saklandı"
# Dosya silinince cilt yeniden indirilmemiş görünür; değişen (yeniden yazılan) dosya yeniden okunur.
_os.remove(P8["k1"])
L8.execute('Shelf._local = nil; VOLS = SPEC.fetch({ kind = "eptran" }, { eptran_series = "kusuriya" }, 0, 50)')
_vols = L8.eval("VOLS")
assert [_vols[i]["filepath"] for i in range(1, len(_vols) + 1) if _vols[i]["eptran_slug"] == "knh-1"] == ["eptran://knh-1"]
# Kitap bilgisi olmayan, okunmamış, adı tanınmayan dosya için arşiv okuyucusu yoksa sonuç saklanmaz.
L8.execute(r"""
package.loaded["ffi/archiver"] = nil
package.preload["ffi/archiver"] = function() error("libarchive yok") end
""")
_w8("eptran/yeni indirilen.epub")
L8.execute('Shelf._local = nil; Shelf.localFiles(Shelf.series)')
assert L8.eval(f'Shelf._probe["{_os.path.join(root8, "eptran", "yeni indirilen.epub")}"]') is None
# Katalog yokken kayda dokunulmaz.
L8.execute('Shelf.series = nil')
assert L8.eval('Shelf.adopt(nil, true, plugin)') is False
_sh.rmtree(root8, ignore_errors=True)
print("eptranshelf: cihazdaki ciltler (kayıt dışı, taşınmış, başka adlı): testler geçti")

# --- Yenileme kaydı: KOReader kapanıp açılınca süre sıfırlanmaz, değişmeyen dosya yeniden inmez ---
assert t('return lib.agoText(5), lib.agoText(720), lib.agoText(3*3600), lib.agoText(3*86400)') == \
    ("az önce", "12 dk önce", "3 saat önce", "3 gün önce")
L9 = LuaRuntime(unpack_returned_tuples=True)
L9.execute(f'package.path = "{D}/?.lua;" .. package.path; PLUGDIR = "{D}"')
L9.execute(r"""
NOW, ONLINE, REQS, SIDE = 1000000, true, {}, 0
os.time = function() return NOW end
local P = package.loaded
P["datastorage"] = { getDataDir = function() return "/veri" end, getSettingsDir = function() return "/veri" end }
P["ui/network/manager"] = { isConnected = function() return ONLINE end,
  runWhenOnline = function(_, cb) WIFI = (WIFI or 0) + 1; cb() end }
queue = {}
P["ui/uimanager"] = { scheduleIn = function(_, _, f) queue[#queue + 1] = f end, show = function() end,
  close = function() end, forceRePaint = function() end, nextTick = function() end }
FILES = { ["/k/baska.epub"] = 7 }
P["libs/libkoreader-lfs"] = {
  attributes = function(p, w) if FILES[p] then return w == "mode" and "file" or FILES[p] end
    if w == "mode" and p:find("covers$") then return "directory" end end,
  dir = function() return function() end end }
P["logger"] = { info = function() end, warn = function(...) error(table.concat({ ... }, " ")) end }
P["util"] = { makePath = function() end }
P["readhistory"] = { hist = { { file = "/k/baska.epub" } } }
P["docsettings"] = { findSidecarFile = function(_, p) return p end, openSettingsFile = function()
  SIDE = SIDE + 1; return { readSetting = function() return { identifiers = "isbn:1", language = "tr" } end } end }
io.open = function() return { write = function() end, close = function() end } end
os.rename = function() return true end
os.remove = function() end
-- main.lua gerçek: istekler HTTP katmanında sayılır.
local function W() return { new = function(_, o) return o or {} end,
  extend = function(self, o) return setmetatable(o or {}, { __index = self }) end } end
for _, n in ipairs{ "infomessage", "confirmbox", "inputdialog", "inputtext", "menu", "container/widgetcontainer" } do
  P["ui/widget/" .. n] = W() end
P["luasettings"] = { open = function() return {} end }
P["json"] = { decode = function(s) return assert(loadstring("return " .. s))() end, encode = function() end }
P["ltn12"] = { sink = { table = function(t) return function(c) if c then t[#t + 1] = c end return 1 end end,
  file = function() return function() return 1 end end }, source = {} }
P["socket"] = { skip = function(d, ...) return select(d + 1, ...) end }
P["socketutil"] = { set_timeout = function() end, reset_timeout = function() end }
P["ffi/util"] = { template = function(s) return s end }
local lib0 = require("eptranlib")
BODY = {
  [lib0.CATALOG_URL] = '{seriler={{klasor="k",ad="S",ciltler={{slug="knh-1",epub="e"},{slug="knh-2",epub="e"}}}}}',
  [lib0.RELEASES_API] = '{{tag_name="knh-1",assets={{name="knh-1_tr.epub",updated_at="A",size=5}}}}',
  [lib0.PENDING_URL] = '{kitaplar={{slug="knh-3",durum="sirada",sira=1,baslik="V3",seri=function() end}}}',
  [lib0.VERSION_URL] = '{surum="1.0.0"}' }
ETAG = { [lib0.CATALOG_URL] = "c1", [lib0.RELEASES_API] = "r1", [lib0.PENDING_URL] = "p1" }
P["socket.http"] = { request = function(q)
  local inm = q.headers["If-None-Match"]
  local tag = ETAG[q.url]
  if not BODY[q.url] then return 1, 500, {} end
  if inm and inm == tag then REQS[#REQS + 1] = "304"; return 1, 304, {} end
  REQS[#REQS + 1] = "200"; q.sink(BODY[q.url]); return 1, 200, { etag = tag } end }
saved, FLUSH = { download_dir = "/yok" }, 0
function boot()   -- KOReader'ı kapatıp açmak: modül durumu gider, ayarlar kalır
  P["eptranshelf"], P["eptranlib"], queue, REQS, SIDE, FLUSH, WIFI, CIZIM = nil, nil, {}, {}, 0, 0, 0, 0
  lib, Shelf = require("eptranlib"), require("eptranshelf")
  local E = dofile(PLUGDIR .. "/main.lua")
  inst = setmetatable({ settings = { readSetting = function(_, k) return saved[k] end,
      saveSetting = function(_, k, v) saved[k] = v end, flush = function() FLUSH = FLUSH + 1 end },
    ui = { bookshelf = { SOURCE_API = 1, registerSource = function(_, _, s) SPEC = s; return true end,
      sourceChanged = function() CIZIM = CIZIM + 1 end } } },
    { __index = E })
  inst.showList = function(_, _, items) LIST = items end
  assert(Shelf.register(inst))
end
function drain() while #queue > 0 do local q = queue; queue = {}; for _, f in ipairs(q) do f() end end end
function draw() local r = SPEC.fetch({ kind = "eptran", duz = true }, nil, 0, 50)
  local n = #queue; drain(); return #r, n end
function reqs() return table.concat(REQS, ",") end

boot(); draw(); assert(reqs() == "200,200,200,200" and CIZIM == 1, "ilk açılış: " .. reqs())
draw(); assert(SIDE == 1 and saved.probe_cache["/k/baska.epub"].slug == false)
-- 10 dk sonra kapat-aç: ağa hiç çıkılmaz, dosyalar yeniden okunmaz, ayar yazılmaz
NOW = NOW + 600; boot()
local n, q = draw()
assert(n == 3 and q == 1 and reqs() == "200", "taze kayıt: yalnızca eklenti sürümüne bakılır, raf dolu")
draw(); assert(#REQS == 1, "sürüme açılış başına bir kez bakılır"); REQS = {}
assert(SIDE == 0 and FLUSH == 0, "dosya sonuçları kayıttan geldi")
-- kütüphane menüsü de eldeki kopyayla, Wi-Fi istemeden açılır; "Listeyi yenile" sunucuya sorar
inst:showLibrary()
assert(#REQS == 0 and WIFI == 0 and LIST[#LIST].text == "Listeyi yenile" and LIST[#LIST].mandatory == "10 dk önce")
LIST[#LIST].callback(); drain()
assert(reqs() == "304,304,304,200" and WIFI == 1 and LIST[1].text == "S" and LIST[#LIST].mandatory == "az önce", reqs())
-- süresi dolunca sorulur, değişmeyen inmez; değişen iner ve eşleşmemiş dosyaya yeniden bakılır
NOW = NOW + 3600; boot(); draw(); assert(reqs() == "304,304,304,200" and #Shelf.series[1].ciltler == 2, reqs())
assert(CIZIM == 0, "değişen yoksa raf yeniden çizilmez")
NOW = NOW + 3600; ETAG[lib.CATALOG_URL] = "c2"
BODY[lib.CATALOG_URL] = '{seriler={{klasor="k",ad="S",ciltler={{slug="knh-1",epub="e"},{slug="knh-2",epub="e"},{slug="knh-3",epub="e"}}}}}'
boot(); draw(); assert(reqs() == "200,304,304,200" and #Shelf.series[1].ciltler == 3, reqs())
draw(); assert(SIDE == 1, "yeni katalogla eşleşmemiş dosyaya yeniden bakıldı")
-- rafı aşağı çekmek süreye bakmaz
REQS = {}; SPEC.refresh({}, nil); drain(); assert(reqs() == "304,304,304,200", reqs())
-- ağ yokken: kayıt ilerlemez, 2 dk sonra yeniden denenir (hemen değil)
local at = saved.yenileme_kaydi.zaman
NOW = NOW + 3600; ONLINE = false; boot(); draw()
assert(#REQS == 0 and saved.yenileme_kaydi.zaman == at)
ONLINE = true; NOW = NOW + 60; draw(); assert(reqs() == "200", "katalog hemen denenmez, yalnızca eklenti sürümü sorulur"); REQS = {}
NOW = NOW + 90; draw(); assert(reqs() == "304,304,304,200", reqs())
-- önbelleği silinmiş, başka sürümün ya da gelecekteki (saat geri alınmış) kayıt kullanılmaz
saved.catalog_cache = nil; boot(); draw(); assert(REQS[1] == "200" and #Shelf.series == 1)
saved.yenileme_kaydi.surum = "0.1"; boot(); draw(); assert(reqs() == "200,200,200,200")
saved.yenileme_kaydi.zaman = NOW + 99999; boot(); draw(); assert(reqs() == "304,304,304,200")
-- bozuk yanıt: eski kopya ve etiketi kalır
NOW = NOW + 3600; ETAG[lib.CATALOG_URL] = "c3"; BODY[lib.CATALOG_URL] = "{}"; boot(); draw()
assert(#Shelf.series == 1 and saved.yenileme_kaydi.etag[lib.CATALOG_URL] == "c2")
""")
# JSON null (KOReader'da fonksiyon) ayarlara ulaşmaz: ulaşırsa ayar dosyası okunamaz hale gelir
assert L9.eval("""(function() local function has(v) if type(v) == "function" then return true end
  if type(v) == "table" then for _, x in pairs(v) do if has(x) then return true end end end return false end
  return saved.pending_cache ~= nil and not has(saved) end)()""") is True
_bozuk = 'return {\n    ["books"] = {\n        ["a"] = "x = function: 0x1,",\n    },\n    ["seri"] = function: 0x7f12ab,\n}'
L9.globals().BOZUK = _bozuk
L9.execute("""
local fixed = lib.repairSettings(BOZUK)
local t = loadstring(fixed)()
assert(t.books.a == "x = function: 0x1," and t.seri == nil)
assert(lib.repairSettings(fixed) == nil and lib.repairSettings("return {") == nil and lib.repairSettings(nil) == nil)
""")
print("yenileme kaydı: testler geçti")

# --- Güncelleme işareti ve bildirimi ---
L9.execute(r"""
local P = package.loaded
NOW = NOW + 3600; ONLINE = true
local lib0 = lib
BODY[lib0.CATALOG_URL] = '{seriler={{klasor="k",ad="S",ciltler={{slug="knh-1",epub="e",baslik="Vol 1"},{slug="knh-2",epub="e",baslik="Vol 2"}}}}}'
local function releases(at, size) BODY[lib0.RELEASES_API] = '{{tag_name="knh-1",assets={{name="knh-1_tr.epub",updated_at="' .. at
  .. '",size=' .. size .. ',browser_download_url="u"}}}}'; ETAG[lib0.RELEASES_API] = at end
local COV = "/veri/cache/eptran-covers/"
FILES["/k/knh-1_tr.epub"], FILES[COV .. "knh-1.jpg"], FILES[COV .. "knh-2.jpg"] = 5, 9, 9
os.rename = function(a, b) FILES[b], FILES[a] = FILES[a], nil; return true end
os.remove = function(a) FILES[a] = nil end
DRAWS = 0
P["ffi/blitbuffer"] = { COLOR_BLACK = 0, COLOR_WHITE = 1 }
P["ui/renderimage"] = { renderImageFile = function(_, f) if BROKEN then return nil end
  assert(FILES[f]); DRAWS = DRAWS + 1
  return { getWidth = function() return 400 end, getHeight = function() return 579 end, paintCircle = function() end,
    paintRect = function(_, x, y, w, h) assert(w > 0 and h > 0) end, writeToFile = function(_, p) FILES[p] = 8 end,
    free = function() end } end }
saved.books = { ["knh-1"] = { path = "/k/knh-1_tr.epub", size = 5, updated_at = "A" } }
SHOWN = {}
P["ui/uimanager"].show = function(_, w) SHOWN[#SHOWN + 1] = w end
local function said() local n = 0; for _, w in ipairs(SHOWN) do if (w.text or ""):find("yeni sürümü var") then n = n + 1 end end return n end
-- güncel: işaret ve bildirim yok
releases("A", 5); boot(); draw()
local r = SPEC.fetch({ kind = "eptran", duz = true }, nil, 0, 9)
assert(r[1].cover_image_path == COV .. "knh-1.jpg" and said() == 0 and DRAWS == 0)
-- Release yenilendi: bir kez haber verilir, kapak bir kez çizilir, seri klasöründe de görünür
NOW = NOW + 3600; releases("B", 6); boot(); draw(); draw()
r = SPEC.fetch({ kind = "eptran", duz = true }, nil, 0, 9)
assert(r[1].cover_image_path == COV .. "guncelleme-knh-1.jpg" and r[2].cover_image_path == COV .. "knh-2.jpg")
assert(DRAWS == 1 and said() == 1 and SHOWN[#SHOWN].ok_text == "Güncelle" and SHOWN[#SHOWN].text:find("Vol 1"))
assert(SPEC.fetch({ kind = "eptran" }, nil, 0, 9)[1].cover_image_path == COV .. "guncelleme-knh-1.jpg")
NOW = NOW + 3600; boot(); draw(); assert(said() == 1 and DRAWS == 1, "aynı sürüm ikinci kez söylenmez")
assert(FILES[COV .. "guncelleme-knh-1.jpg"], "budamada kalır")
-- dosya menüsündeki düğme, Release bilgisi yalnızca kayıttayken de çıkar
inst.release_map = nil
assert(inst:fileDialogRow("/k/knh-1_tr.epub", true)[1].text:find("yeni sürümü indir"))
-- indirmeden hemen önce Release bilgisi tazelenir: o arada yenilenen epub "eksik" sayılmaz
releases("C", 7)
inst.saveBook = function(_, _, i) SAVED = i; saved.books["knh-1"] = i end
BODY.u = "return"; local real_open = io.open
io.open = function(p) FILES[p] = 7; return { write = function() end, close = function() end } end
inst:download({ slug = "knh-1", baslik = "Vol 1" }, nil, { on_done = function() end })
io.open = real_open
assert(SAVED and SAVED.updated_at == "C" and FILES["/k/knh-1_tr.epub"] == 7)
r = SPEC.fetch({ kind = "eptran", duz = true }, nil, 0, 9)
assert(r[1].cover_image_path == COV .. "knh-1.jpg", "güncellenince işaret kalkar")
-- çizilemezse düz kapak kalır, her çizimde yeniden denenmez
FILES[COV .. "guncelleme-knh-1.jpg"] = nil; BROKEN = true; saved.books["knh-1"].updated_at = "A"
local warns = 0; P["logger"].warn = function() warns = warns + 1 end
for _ = 1, 3 do r = SPEC.fetch({ kind = "eptran", duz = true }, nil, 0, 9) end
assert(r[1].cover_image_path == COV .. "knh-1.jpg" and warns == 1)
""")
print("güncelleme işareti ve bildirimi: testler geçti")

# --- Eklentinin yeni sürüm bildirimi: katalog taze olsa da her açılışta bakılır ---
L9.execute(r"""
local function pops() local n = 0; for _, w in ipairs(SHOWN) do if (w.text or ""):find("eklentisinin yeni sürümü") then n = n + 1 end end return n end
package.loaded["logger"].warn = function() end
boot(); draw(); SHOWN = {}
BODY[lib.VERSION_URL] = '{surum="99.0"}'
NOW = NOW + 60; ONLINE = false; boot(); draw(); assert(pops() == 0 and #REQS == 0)
ONLINE = true; draw(); assert(pops() == 1 and reqs() == "200", "ağ gelince, katalog taze olsa da söylenir")
NOW = NOW + 60; boot(); draw(); assert(pops() == 1, "aynı gün yinelenmez")
NOW = NOW + 86400; boot(); draw(); assert(pops() == 2, "ertesi gün hatırlatır")
BODY[lib.VERSION_URL] = '{surum="99.1"}'; NOW = NOW + 60; boot(); draw(); assert(pops() == 3, "daha yeni sürüm hemen söylenir")
""")
print("eklenti sürüm bildirimi: testler geçti")

# --- 1.7.0: Önerilerim, yeni cilt, önceden indirme, "Bu kimdi?" ---
for _in, _want in {"Maomao’nun": "Maomao", "“Jinshi,": "Jinshi", "Ah-Duo Hanım’a": "Ah-Duo Hanım", "Şikyou’yu": "Şikyou",
                   " Büyük Lin’le ": "Büyük Lin", "Hanım": None, "a": None, "123": None, "...": None,
                   "bir iki üç dört beş": None}.items():
    L.globals().NM = _in
    assert t("return lib.cleanName(NM)") == _want, (_in, t("return lib.cleanName(NM)"))
assert t('return lib.isWholeName("", "’nun"), lib.isWholeName("", "dsay"), lib.isWholeName("", ""), lib.isWholeName("Ka", ""), '
         'lib.isWholeName("“", "."), lib.isWholeName(nil, nil), lib.isWholeName("Ö", "")') == (True, False, True, False, True, True, False)
# Sabit deneme verisi: kütüphanenin kendisine bakılsaydı her yeni ciltte sonuç değişirdi.
_real = {}
for _slug, _kim in {"knh-1": ["Jinshi", "Gyokuyou Hanım"], "knh-02": ["Jinshi", "Gyokuyou", "Lakan"],
                    "knh-3": ["Shisui"], "knh-11": ["Jinshi", "Lakan"], "knh-15": ["Jinshi"]}.items():
    _real[_slug] = {"kisa": _slug + " kısa.", "uzun": _slug + " uzun özet.", "acik_uclar": ["uç"],
                    "karakterler": {k: _slug + " tanımı" for k in _kim}}
L.globals().OZET = L.table_from({k: L.table_from({"karakterler": L.table_from(v["karakterler"])}) for k, v in _real.items()})
L.globals().SER = L.table_from([L.table_from({"klasor": "k", "ciltler": L.table_from([L.table_from({"slug": k}) for k in _real])})])
_pr = lambda slug, name, cur="false": t(f"""local out = {{}} for _, c in ipairs(lib.priorCharacters(SER, "{slug}", "{name}", function(s)
  return lib.parseSummary(OZET[s]).karakterler end, {cur})) do for _, k in ipairs(c.kisiler) do out[#out + 1] = c.cilt .. ":" .. k.ad end end
  return table.concat(out, "|")""")
assert _pr("knh-1", "Jinshi") == "", "ilk ciltte önceki tanım yok"
assert _pr("knh-02", "Jinshi") == "1:Jinshi" and _pr("knh-11", "Jinshi") == "2:Jinshi|1:Jinshi"
assert _pr("knh-11", "Gyokuyou Hanım").startswith("2:Gyokuyou")
assert _pr("knh-11", "Jinshi", "true") == "11:Jinshi|2:Jinshi" and _pr("knh-1", "Jinshi", "true") == "1:Jinshi"
assert "11:" not in _pr("knh-11", "Lakan") and _pr("knh-15", "Yokboyle") == ""

L9.execute(r"""
local P = package.loaded
local function find(pat) for i = #SHOWN, 1, -1 do if (SHOWN[i].text or ""):find(pat, 1, true) then return SHOWN[i] end end end
P["json"].encode = function() return "GOVDE" end
P["ui/uimanager"].show = function(_, w) SHOWN[#SHOWN + 1] = w end
POSTS, REPLY = 0, nil
local old = P["socket.http"].request
P["ltn12"].source.string = function() end
P["socket.http"].request = function(q)
  if q.method == "POST" then POSTS = POSTS + 1
    if not REPLY then return nil, "timeout" end
    q.sink(REPLY[2]); return 1, REPLY[1], {} end
  if q.url:find("status%?ids=") then ASKED = q.url; q.sink(STATUS); return 1, 200, {} end
  return old(q) end
BODY[lib.VERSION_URL] = '{surum="1.0.0"}'
local function sug(a, b) return { sourceKey = "knh-1", chapterIndex = 0, selectedText = a, suggestedText = b } end

-- çevrimdışı: kaydedilir, istek gitmez, Wi-Fi sorulmaz; KOReader kapanıp açılınca durur
SHOWN = {}; saved.oneriler = nil; ONLINE = false; boot(); WIFI = 0
inst:submitSuggestion(sug("a", "b"), "Bölüm 1"); inst:submitSuggestion(sug("c", "d"), "Bölüm 2")
assert(POSTS == 0 and WIFI == 0 and find("bağlantı gelince") and inst:countSuggestions("gonderilecek") == 2)
boot(); assert(inst:sendQueued() == false and POSTS == 0)
-- bağlı ama sunucu yok / meşgul: sırada kalır, ilk hatada durur
ONLINE = true; inst:sendQueued(); assert(POSTS == 1 and inst:countSuggestions("gonderilecek") == 2)
REPLY = { 429, "{}" }; inst:sendQueued(); assert(POSTS == 2 and inst:countSuggestions("gonderilecek") == 2)
-- bağlantı gelince (olay) ikisi de gider, bir kez
REPLY = { 201, '{ok=true,id="kimlik-0001"}' }; queue = {}
inst:onNetworkConnected(); queue[1](); queue = {}
assert(POSTS == 4 and inst:countSuggestions("pending") == 2 and find("Bekleyen 2 önerin gönderildi"))
assert(saved.oneriler[1].istek == nil and saved.oneriler[1].id == "kimlik-0001" and saved.oneriler[1].once == "c")
inst:onNetworkConnected(); assert(#queue == 0, "bekleyen yoksa iş yok")
-- kabul edilmeyen öneri yeniden denenmez, nedeni durur
REPLY = { 404, '{error="bölüm bulunamadı"}' }; inst:submitSuggestion(sug("e", "f"), "B")
assert(saved.oneriler[1].durum == "hata" and saved.oneriler[1].hata:find("HTTP") and inst:sendQueued() == false)
assert(find("Gönderilemedi: HTTP"), "kabul edilmeyenin nedeni hemen söylenir")
-- durum: birleşince bir kez söylenir
saved.oneriler[3].id = "kimlik-0002"
STATUS = '{{id="kimlik-0001",status="merged"},{id="kimlik-0002",status="pr_open"}}'
local function esitle() inst:announceSuggestions(inst:refreshSuggestions()) end
SHOWN = {}; esitle()
assert(ASKED:find("kimlik%-0001,kimlik%-0002") and find("1 önerin kütüphaneye girdi"))
SHOWN = {}; esitle(); assert(#SHOWN == 0 and not ASKED:find("0001"))
inst:showSuggestions(); assert(#LIST == 3 and LIST[1].mandatory == "gönderilemedi" and LIST[2].mandatory == "kütüphanede ✓"
  and LIST[3].mandatory == "onay bekliyor" and LIST[3].text == "a → b")
LIST[1].callback(); assert(SHOWN[#SHOWN].ok_text == "Sil"); inst.closeMenus = function() end
SHOWN[#SHOWN].ok_callback(); assert(#saved.oneriler == 2)
local many = {}; for i = 1, 130 do many[i] = { durum = i == 130 and "gonderilecek" or "merged" } end
assert(#lib.trimSuggestions(many) == 101, "gönderilmemiş öneri atılmaz")

-- yeni cilt: ilk çalışmada susar, sonra yalnızca yeni geleni bir kez söyler
saved.bilinen_ciltler = nil; saved.books = {}; SHOWN = {}
NOW = NOW + 3600; boot(); draw(); assert(not find("Yeni cilt") and saved.bilinen_ciltler["knh-2"])
NOW = NOW + 3600; ETAG[lib.CATALOG_URL] = "yeni"
BODY[lib.CATALOG_URL] = '{seriler={{klasor="k",ad="S",ciltler={{slug="knh-1",epub="e",baslik="Vol 1"},{slug="knh-2",epub="u2",baslik="Vol 2"},{slug="knh-3",epub="e",baslik="Vol 3"}}}}}'
local base = lib.RAW_BASE .. "k/"
BODY[base .. "knh-1/ozet.json"] = '{karakterler={Jinshi="Güzel hadım.",["Gyokuyou Hanım"]="Eş."}}'
BODY[base .. "knh-2/ozet.json"] = '{karakterler={Jinshi="Spoiler."}}'
boot(); draw(); assert(find("Yeni cilt yayımlandı") and find("• Vol 3") and saved["karakter_knh-1"] == nil)
assert(saved["ozet_knh-1"].karakterler.Jinshi == "Güzel hadım.", "karakterler saklandı")
SHOWN = {}; NOW = NOW + 3600; boot(); draw(); assert(not find("Yeni cilt"))

-- önceden indirme
local forks = {}
P["ffi/util"].runInSubProcess = function(f) forks[#forks + 1] = f; return #forks end
DONE_PID = false
P["ffi/util"].isSubProcessDone = function() return DONE_PID end
P["device"] = { isAndroid = function() return false end }
inst.ui.document = { file = "/k/knh-1_tr.epub", getPageCount = function() return 100 end }
inst.downloadDir = function() return "/k" end
saved.release_cache = { ["knh-2"] = { size = 7, updated_at = "Z", url = "u2" } }; inst.release_map = nil
queue = {}; inst:onPageUpdate(50); assert(#queue == 0)
inst:onPageUpdate(90); inst:onPageUpdate(91); assert(#queue == 1, "bir kez")
queue[1](); assert(#forks == 1 and #SHOWN == 0, "ayrı süreçte, pencere açmadan")
queue[2](); assert(#queue == 3, "bitmedi: yeniden bakılır")
assert(inst:prefetchNext("knh-1") == false, "aynı anda bir indirme")
BODY.u2 = "return"; local real_open = io.open
io.open = function(p) FILES[p] = 7; return { write = function() end, close = function() end } end
forks[1](); io.open = real_open
assert(FILES["/k/knh-2_tr.epub.hazir"] and not FILES["/k/knh-2_tr.epub"])
saved.books = {}; SAVED = nil; inst.saveBook = function(_, s, i) SAVED = i; saved.books[s] = i end
DONE_PID = true; queue[3]()
assert(FILES["/k/knh-2_tr.epub"] and SAVED.updated_at == "Z" and not FILES["/k/knh-2_tr.epub.hazir"])
assert(inst:prefetchNext("knh-1") == false and #forks == 1, "cihazda olan inmez")
FILES["/k/knh-2_tr.epub"] = nil; saved.books = {}
saved.onceden_indir = false; assert(inst:prefetchNext("knh-1") == false); saved.onceden_indir = nil
-- Android'de mobil veride inmez
P["device"].isAndroid = function() return true end
P["android"] = { getNetworkInfo = function() return 1, 2 end }; P["ffi"] = { C = { ANETWORK_WIFI = 1 } }
assert(inst:prefetchNext("knh-1") == false and #forks == 1, "mobil veri")
P["android"].getNetworkInfo = function() return 1, 1 end
BODY.u2 = nil; DONE_PID = true; queue = {}
assert(inst:prefetchNext("knh-1") == true and #forks == 2); forks[2](); queue[1]()
assert(not FILES["/k/knh-2_tr.epub"] and not FILES["/k/knh-2_tr.epub.arka"], "başarısız indirme iz bırakmaz")
-- süreç kapanamıyor ama dosya hazır: beklenmez, süreç öldürülür
local KILLED; P["ffi/util"].terminateSubProcess = function(p) KILLED = p end
DONE_PID = false; queue = {}
assert(inst:prefetchNext("knh-1") == true and #forks == 3); queue[1](); assert(not KILLED and #queue == 2, "inmeden dokunulmaz")
FILES["/k/knh-2_tr.epub.hazir"] = 7; queue[2]()
assert(KILLED == 3 and FILES["/k/knh-2_tr.epub"] == 7 and not FILES["/k/knh-2_tr.epub.hazir"])
FILES["/k/knh-2_tr.epub"] = nil; saved.books = {}
-- çok uzarsa bırakılır ve sonra yeniden denenebilir
queue = {}; assert(inst:prefetchNext("knh-1") == true and #forks == 4)
for i = 1, 120 do queue[i]() end
assert(KILLED == 4 and not FILES["/k/knh-2_tr.epub"]); DONE_PID = true
-- sona gelindiğinde Wi-Fi kapalıydı: bağlantı gelince iner; sona gelinmemiş kitapta bağlantı bir şey indirmez
P["device"].isAndroid = function() return false end
for _, a in ipairs{ { 95, 5 }, { 50, 4 } } do
  boot(); inst.ui.document = { file = "/k/knh-1_tr.epub", getPageCount = function() return 100 end }
  inst.downloadDir = function() return "/k" end; saved.oneriler = nil
  ONLINE = false; queue = {}; inst:onPageUpdate(a[1]); for _, f in ipairs(queue) do f() end
  assert(#forks == 4, "bağlantısız inmez")
  ONLINE = true; queue = {}; inst:onNetworkConnected(); for i = 1, #queue do queue[i]() end
  assert(#forks == a[2], a[1]); if a[2] == 5 then queue[#queue]() table.remove(forks) end
end

-- Küçük belge taklidi. bloklar: { { yol, sayfa, metin }, ... }; konum: yol .. "." .. bayt. Gerçek motorla
-- aynı işlevler; asıl davranış koreader/e2e'de gerçek KOReader'da denenir.
function BELGE(dosya, burada, bloklar, toplam)
  local kelime = {} -- her kelimenin blok, baş, son konumu (tırnak ve noktalama dışarıda)
  for i, b in ipairs(bloklar) do
    for p, w in b[3]:gmatch("()(%S+)") do
      for _, t in ipairs{ "“", "‘", "(" } do if w:sub(1, #t) == t then w = w:sub(#t + 1) p = p + #t end end
      local n repeat n = #w for _, t in ipairs{ "”", "’", ",", ".", "!", "?" } do if w:sub(-#t) == t then w = w:sub(1, -#t - 1) end end until #w == n
      if w ~= "" then kelime[#kelime + 1] = { i, p - 1, p - 1 + #w } end
    end
  end
  local function yer(x) local y, o = x:match("^(.*)%.(%d+)$"); for i, b in ipairs(bloklar) do if b[1] == y then return i, tonumber(o) end end end
  local function xp(i, o) return bloklar[i][1] .. "." .. o end
  local D = { file = dosya, SAYFA_SORULDU = 0 }
  function D:getCurrentPage() return burada end
  function D:getPageCount() return toplam or 100 end
  function D:getPageFromXPointer(x) self.SAYFA_SORULDU = self.SAYFA_SORULDU + 1 return bloklar[(yer(x))][2] end
  function D:findAllText(q)
    self.ARANAN = q
    local out = {}
    for i, b in ipairs(bloklar) do
      local s, e = b[3]:find(q, 1, true)
      while s do
        out[#out + 1] = { start = xp(i, s - 1), ["end"] = xp(i, e), matched_text = q, matched_word_suffix = b[3]:sub(e + 1):match("^%l+") }
        s, e = b[3]:find(q, e + 1, true)
      end
    end
    return out
  end
  function D:getPrevVisibleWordStart(x) local i, o = yer(x)
    for k = #kelime, 1, -1 do local w = kelime[k] if w[1] < i or (w[1] == i and w[2] < o) then return xp(w[1], w[2]) end end end
  function D:getNextVisibleWordEnd(x) local i, o = yer(x)
    for _, w in ipairs(kelime) do if w[1] > i or (w[1] == i and w[3] > o) then return xp(w[1], w[3]) end end end
  function D:getPrevVisibleChar(x) local i, o = yer(x)
    if o == 0 then i = i - 1 if i == 0 then return end o = #bloklar[i][3] end
    repeat o = o - 1 until not bloklar[i][3]:sub(o + 1, o + 1):find("[\128-\191]") return xp(i, o) end
  function D:getTextFromXPointers(a, b) local i, o = yer(a) local j, u = yer(b)
    if i == j then return bloklar[i][3]:sub(o + 1, u) end
    local t = { bloklar[i][3]:sub(o + 1) } for k = i + 1, j - 1 do t[#t + 1] = bloklar[k][3] end t[#t + 1] = bloklar[j][3]:sub(1, u)
    return table.concat(t, "\n") end
  return D
end
local function P_(f, n) return ("/body/DocFragment[%d]/body/p[%d]/text()"):format(f, n) end

-- Bu kimdi?: önceki cilt + okunan yere kadar; ileriden ve başka kelimeden sonuç yok
P["ui/widget/textviewer"] = { new = function(_, o) return o end }
inst.ui.document = BELGE("/k/knh-2_tr.epub", 20, {
  { P_(2, 1), 3, "hadım Jinshi, gülümsedi" }, { P_(2, 2), 5, "Jinshika başka biri" },
  { P_(3, 1), 20, "Jinshi’nin eli" }, { P_(3, 2), 21, "Jinshi ÖLDÜ" } }, 30)
inst.ui.toc = { getTocTitleByPage = function(_, x) return "Bölüm " .. x:match("DocFragment%[(%d+)") end }
SHOWN = {}; inst:whoIs("Jinshi")
assert(SHOWN[#SHOWN].text:find("^Bu ciltte:\nJinshi: Spoiler%.\n\nCilt 1:\nJinshi: Güzel hadım%."), SHOWN[#SHOWN].text)
saved.kim_bu_cilt = false -- ayardan kapatılınca yalnızca önceki cilt
SHOWN = {}; inst:whoIs("“Jinshi’nin")
local w = SHOWN[#SHOWN]
assert(w.title == "Jinshi" and inst.ui.document.ARANAN == "Jinshi")
assert(w.text:find("Cilt 1:\nJinshi: Güzel hadım.", 1, true) and w.text:find("2 kez geçiyor", 1, true), w.text)
assert(w.text:find("Bölüm 2, s. 3\n  hadım Jinshi, gülümsedi Jinshika başka biri…", 1, true), w.text)
assert(w.text:find("Bölüm 3, s. 20\n  Jinshi’nin eli…", 1, true), "ne önceki bölüm ne de sonraki sayfa: " .. w.text)
assert(not w.text:find("Spoiler") and not w.text:find("ÖLDÜ"), "spoiler yok")
-- düğmeler: sözlük penceresi ve seçim menüsü, yalnızca eptran kitabında
local spec, btn
inst.ui.dictionary = { addToDictButtons = function(_, s) spec = s end }
inst.ui.highlight = { addToHighlightDialog = function(_, _, f) btn = f end }
inst:registerWho()
assert(spec.show_func({ word = "Jinshi" }) and not spec.show_func({ word = "..." }))
assert(btn({ selected_text = { text = "Jinshi" } }).show_in_highlight_dialog_func())
-- eski KOReader (2026.03): düğmeler olayla gelir; yenisinde olay gelse de iki kez eklenmez
local rows = { {} }
inst:onDictButtonsReady({ word = "Jinshi" }, rows); assert(#rows == 1)
inst.ui.dictionary = {}
inst:onDictButtonsReady({ word = "..." }, rows); inst:onDictButtonsReady({ word = "Jinshi", is_wiki = true }, rows); assert(#rows == 1)
local closed; SHOWN = {}
inst:onDictButtonsReady({ word = "Jinshi", onClose = function() closed = true end }, rows)
rows[2][1].callback(); assert(closed and SHOWN[#SHOWN].title == "Jinshi")
inst.ui.document.file = "/x/Hobbit.epub"; assert(not spec.show_func({ word = "Jinshi" }))
""")
print("önerilerim, yeni cilt, önceden indirme, bu kimdi: testler geçti")

# --- 1.8.0: gerçek KOReader'da görülen kusurlar ---
for _xp, _w in {"/body/DocFragment[1]/body/nav/ol/li[3]/a/text().9": False, "/body/DocFragment[8]/body/h1/text().9": False,
                "/body/DocFragment[8]/body/h2[2]/text().0": False, "/body/DocFragment[8]/body/p[1]/text().58": True}.items():
    L.globals().XP = _xp
    assert t("return lib.isBodyText(XP)") is _w, _xp
assert t("return lib.isBodyText(nil)") is True
_pm = lambda pages, n=3: t("""local s = {} for p in ("%s"):gmatch("%%d+") do s[#s + 1] = { sayfa = tonumber(p) } end
  local f, l = lib.pickMentions(s, %d) local o = {} for _, m in ipairs(f) do o[#o + 1] = m.sayfa end
  return table.concat(o, ",") .. "|" .. (l and l.sayfa or "")""" % (pages, n))
assert _pm("4 4 4 5 9 12 12") == "4,5,9|12" and _pm("4 4") == "4|" and _pm("") == "|" and _pm("1 2 3") == "1,2,3|"
for (_a, _b), _w in {("haberi olmadığı bir hikâye", "haberi olmadığı bir öykü"): "…hikâye → …öykü",
                     ("a b c", "a b c d"): "…c → …c d", ("yok", "var"): "yok → var",
                     ("x eski y", "x yeni y"): "…eski… → …yeni…", ("fazla söz", "söz"): "fazla söz → söz"}.items():
    L.globals().DA, L.globals().DB = _a, _b
    assert t("return lib.diffText(DA, DB)") == _w, (_a, _b, t("return lib.diffText(DA, DB)"))
# klasör içindeki başlıklar: "Cilt N · durum"; asıl kayıtlar (klasörün kendi listesi) değişmez
assert t("""local r = { { title = "Uzun Ad 1", series_num = "1" }, { title = "Uzun Ad 2", series_num = "2", eptran_state = "guncelleme" },
  { title = "Uzun Ad 5", series_num = "5", eptran_durum = "çevriliyor" }, { title = "Numarasız" } }
  local v = lib.volumeRecords(r)
  return v[1].title .. "|" .. v[2].title .. "|" .. v[3].display_title .. "|" .. v[4].title .. "|" .. r[1].title""") \
    == "Cilt 1|Cilt 2 · güncelle|Cilt 5 · çevriliyor|Numarasız|Uzun Ad 1"
# üst panel yazısı: özet değil (sürpriz), ne yapılacağı
assert t("""local v = { bolum_sayisi = 34, ozet = "SON" }
  return lib.panelText(v, { size = 24188286 }, "yok") .. "|" .. lib.panelText({}, nil, "yok") .. "|" .. lib.panelText(v, nil, "guncelleme")
    .. "|" .. tostring(lib.panelText(v, nil, "guncel"))""") \
    == ("34 bölüm · ~23 MB. İndirip açmak için bir kez daha dokun.|İndirip açmak için bir kez daha dokun.|"
        "Yeni sürümü var. Güncellemek için kapağına uzun bas.|nil")
# sürpriz: ilk yarıda önce eski cildin tanımı; bu cildinki uyarıyla en altta
_who = """local p = { { cilt = 4, bu = true, kisiler = { { ad = "Shisui", tanim = "SON" } } }, %s }
  return lib.whoText(p, { { sayfa = 3, metin = "x" } }, %s)"""
_eski = '{ cilt = 3, kisiler = { { ad = "Shisui", tanim = "ILK" } } }'
_t = t(_who % (_eski, "true"))
assert _t.startswith("Cilt 3:\nShisui: ILK") and _t.index("İlk geçtiği yer:") < _t.index("ilerisini söyleyebilir):\nShisui: SON"), _t
assert t(_who % (_eski, "false")).startswith("Bu ciltte:\nShisui: SON\n\nCilt 3:")
assert t(_who % ("nil", "true")).startswith("Bu ciltte:\nShisui: SON"), "başka tanım yoksa üstte"
# önceki cildin özeti (gerçek ozet.json'larla)
_ps = lambda slug, eksik="": t(f"""local p = lib.previousSummary(SER, "{slug}", function(s)
  if s == "{eksik}" then return nil end return lib.parseSummary(OZ2[s]) end)
  return p and (p.slug .. " " .. tostring(p.arada) .. " " .. #lib.summaryText(p)) or nil""")
L.globals().OZ2 = L.table_from({k: L.table_from({"kisa": v["kisa"], "uzun": v["uzun"],
    "acik_uclar": L.table_from(v["acik_uclar"]), "karakterler": L.table_from(v["karakterler"])}) for k, v in _real.items()})
assert _ps("knh-1") is None and _ps("knh-02").startswith("knh-1 false ") and _ps("knh-3").startswith("knh-02 false ")
assert _ps("knh-3", "knh-02").startswith("knh-1 true "), "özeti olmayan cilt atlanır"
assert _ps("yok-1") is None
assert t('return lib.parseSummary("x") == nil and #lib.parseSummary({acik_uclar = {"a", 5, " "}}).uclar == 1') is True

L9.execute(r"""
local P = package.loaded
local function find(pat) for i = #SHOWN, 1, -1 do if (SHOWN[i].text or ""):find(pat, 1, true) then return SHOWN[i] end end end
-- "Bu kimdi?": içindekiler ve başlık sayılmaz, okunan yerden sonrasına bakılmaz
NOW = NOW + 3600; ONLINE = true; REPLY = nil
boot(); draw()
local dokuz = "bir iki üç dört beş altı yedi sekiz dokuz"
inst.ui.document = BELGE("/k/knh-2_tr.epub", 20, {
  { "/body/DocFragment[1]/body/nav/ol/li/a/text()", 1, "Jinshi İÇİNDEKİLER" },
  { "/body/DocFragment[3]/body/h1/text()", 3, "Jinshi BAŞLIK" },
  { "/body/DocFragment[3]/body/p[1]/text()", 3, "“Jinshi’nin eli,” dedi " .. dokuz .. " on onbir" },
  { "/body/DocFragment[9]/body/p[1]/text()", 50, "Jinshi İLERİDE" },
  { "/body/DocFragment[9]/body/p[2]/text()", 51, "Jinshi İLERİDE" } })
local toc = 0
inst.ui.toc = { getTocTitleByPage = function() toc = toc + 1; return "Bölüm" end }
SHOWN = {}; inst:whoIs("Jinshi")
local w = SHOWN[#SHOWN].text
assert(w:find("buraya kadar 1 kez", 1, true) and w:find("s. 3\n  “Jinshi’nin eli,” dedi " .. dokuz .. "…\n", 1, true), w)
assert(not w:find("İÇİNDEKİLER") and not w:find("BAŞLIK") and not w:find("İLERİDE") and toc == 1, w)
assert(inst.ui.document.SAYFA_SORULDU < 20, "okunan yerden sonraki sonuçlara tek tek bakılmaz")
-- hatırlatma: ilk kez başlanan ciltte bir kez; ortasından açılan ya da önceki cildi yeni okunmuş kitapta sorulmaz
BODY[lib.RAW_BASE .. "k/knh-1/ozet.json"] = '{kisa="K",uzun="UZUN OZET",acik_uclar={"Uç"},karakterler={}}'
ETAG[lib.CATALOG_URL] = "ozetli"; NOW = NOW + 3600; boot(); draw()
assert(saved["ozet_knh-1"].uzun == "UZUN OZET")
local page = 1
local function ac(slug) inst.ui.document = { file = "/k/" .. slug .. "_tr.epub", getCurrentPage = function() return page end,
  getPageCount = function() return 200 end }; queue = {}; SHOWN = {}; inst:onReaderReady(); queue[1](); return find("hatırlatılsın mı") end
saved.hatirlatilan = nil; saved.books = {}
assert(ac("knh-1") == nil and saved.hatirlatilan == nil, "ilk ciltte önceki yok")
local box = ac("knh-2"); assert(box and box.ok_text == "Hatırlat")
SHOWN = {}; box.ok_callback(); assert(find("UZUN OZET").title == "Cilt 1: ne olmuştu?" and find("• Uç"))
assert(ac("knh-2") == nil, "ikinci kez sorulmaz")
saved.hatirlatilan = nil; page = 50; assert(ac("knh-2") == nil and saved.hatirlatilan["knh-2"], "ortasından açılan kitap")
saved.hatirlatilan = nil; page = 1; saved.hatirlat = false; assert(ac("knh-2") == nil and saved.hatirlatilan == nil); saved.hatirlat = nil
saved.books = { ["knh-1"] = { path = "/k/knh-1_tr.epub" } }; FILES["/k/knh-1_tr.epub"] = NOW - 3600 -- yan dosya = kitap yolu (taklit)
assert(ac("knh-2") == nil and saved.hatirlatilan["knh-2"], "önceki cilt daha dün okundu")
saved.hatirlatilan = nil; FILES["/k/knh-1_tr.epub"] = NOW - 30 * 86400; assert(ac("knh-2"), "aylar önce okunmuş")
inst.ui.document = nil; queue = {}; inst:onReaderReady(); queue[1]() -- kitap hemen kapatıldı: hata yok
""")
print("1.8.0 düzeltmeleri: testler geçti")
