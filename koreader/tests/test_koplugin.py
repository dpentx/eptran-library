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
for f in ("main.lua", "eptranlib.lua", "_meta.lua", "eptranshelf.lua"):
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
      return nil end },
  logger = { warn = function(...) WARN = table.concat({...}, " ") end },
  util = { makePath = function() end },
}
for name, mod in pairs(stubs) do package.loaded[name] = mod end
FILES = { ["/b/knh-11_tr.epub"] = true }
os.rename = function(a, b) FILES[b] = true; FILES[a] = nil; return true end
os.remove = function(a) FILES[a] = nil end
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
  checkPluginVersion = function() versions = versions + 1 end,
  download = function(_, vol, after, opts)
     downloads[#downloads + 1] = vol.slug; if after then after() end
     if opts and opts.on_done then opts.on_done("/b/" .. vol.slug .. "_tr.epub") end end,
  openBook = function() end,
  volumeDialog = function(_, vol, opts) DIALOG = vol.slug; opts.on_download() end,
}
assert(Shelf.register(plugin) == true, "kayıt")
assert(registered.id == "eptran" and registered.spec.api == 1 and registered.spec.remote_prefix == "eptran://")
local spec = registered.spec
local first = spec.list({ kind = "eptran" })
assert(#first == 0 and #scheduled == 1, "ilk liste boş ve yenileme planlandı")
scheduled[1]()
assert(changed == 1 and versions == 1, "yenileme sonrası raf yeniden çizildi")
assert(#fetched == 2, "iki kapak indirildi")
assert(saved.catalog_cache and saved.release_cache, "katalog ve release önbelleğe yazıldı")
local recs = spec.list({ kind = "eptran" })
assert(#recs == 2 and #scheduled == 1, "ikinci çizim ağsız, önbellekten")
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
spec.refresh({}, nil, function() done_called = true end)
scheduled[#scheduled]()
assert(done_called, "yenileme done")
assert(Shelf.register({ ui = {} }) == false)
""")
print("eptranshelf: uçtan uca testler geçti")
