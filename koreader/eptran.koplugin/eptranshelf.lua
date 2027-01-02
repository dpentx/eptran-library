--[[
eptran kütüphanesini Bookshelf eklentisinde bir RAF olarak gösterir.

Bookshelf (github.com/AndyHazz/bookshelf.koplugin) diğer eklentilerin kendi raflarını
eklemesine izin verir (SOURCE_API sürüm 1). Okur Bookshelf'te yeni bir raf ekleyip kaynak olarak
"eptran kütüphanesi"ni seçince her seri tek bir klasör (seri kutusu) olarak görünür; dokununca
ciltleri kapaklarıyla, cilt sırasıyla açılır. Raf "fetch" kipinde: sırayı ve grupları eklenti
verir (eskiden "list" kipindeydi, bütün ciltler tek düzlemde başlığa göre diziliyordu; başka
seriler gelince karışacaktı). Raf düzenleyicide "Görünüm: bütün ciltler" düz listeyi verir.

  - İndirilmiş cilt gerçek dosyasıyla gelir; ilerlemeyi Bookshelf kendisi okur.
  - İndirilmemiş cilt "eptran://<slug>" olarak gelir; dokununca (ikinci dokunuş) indirilir
    ve açılır, uzun basınca ayrıntı ve indirme penceresi çıkar.
  - Yeni sürümü olan indirilmiş cildin kapağında aşağı ok simgesi durur (Shelf.updateCover),
    başlığında "(güncelleme var)" yazar ve her sürüm için bir kez haber verilir; kitaba uzun
    basınca (dosya menüsü / Bookshelf'in Eylemler sekmesi) "eptran: yeni sürümü indir" çıkar.
  - Çevirisi bekleyen ciltler (sıradakiler ve çevirisi sürenler) kapaklarının üstünde saatle,
    başlığın yanında durumuyla görünür; dokununca ya da uzun basınca durumu söyler.
  - Eklentinin indirme kaydında olmayan ama cihazda bulunan ciltler (eklentiden önce, tarayıcıyla
    ya da OPDS ile indirilmiş; yeri ya da adı değişmiş) de indirilmiş görünür: indirme klasörü
    ve okuma geçmişi taranır, bulunan cilt kayda katılır (bkz. Shelf.adopt).

Bookshelf kurulu değilse bu dosya hiçbir şey yapmaz; eklentinin kendi menüsü her zaman çalışır.

Ağ: Bookshelf kendisi hiçbir şey indirmez. Katalog, Release bilgisi ve kapaklar raf ilk
çizildiğinde (en çok 30 dakikada bir) ve rafı aşağı çekip yenileyince alınır (bkz. Shelf.refresh);
ağ yoksa son bilinen hal (ayarlarda saklı) gösterilir. İstekler ayrı süreçte gider, arayüz hiç
beklemez (bkz. eptranbg.lua). Son yenilemenin zamanı ve dosyaların sürüm etiketleri (ETag) ayarlarda
tutulur (bkz. Shelf.record): KOReader kapanıp açılınca süre sıfırlanmaz, süresi dolunca da değişmemiş
dosya yeniden indirilmez (HTTP 304).
]]

local DataStorage = require("datastorage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Bg = require("eptranbg")
local lib = require("eptranlib")

local Shelf = {
    ID = "eptran",
    REFRESH_EVERY = 30 * 60,
    RETRY_AFTER = 2 * 60,    -- ağ yoksa ya da katalog alınamadıysa bu kadar sonra yeniden denenir
    -- Oturum boyunca yaşayan durum (FileManager ve okuyucu ayrı eklenti örnekleri açar).
    plugin = nil,
    series = nil,
    pending = nil,
    last_refresh = 0,
    refreshing = false,      -- "liste" (katalog alınıyor), "ekler" (kapak, özet, öneri) ya da false
    _waiting = {},           -- süren yenilemenin sonucunu bekleyenler
    -- Cihazdaki ciltlerin taranması (bkz. Shelf.localFiles).
    version_checked = false, -- bu açılışta eklentinin yeni sürümüne bakıldı mı
    UPDATE_COVER_PREFIX = "guncelleme-",
    _badge_failed = {},
    LOCAL_TTL = 60,          -- saniye; indirme klasörü değişirse (mtime) beklemeden yeniden taranır
    SCAN_DEPTH = 2,          -- indirme klasörünün altında kaç düzey alt klasöre bakılır
    HISTORY_MAX = 100,       -- okuma geçmişinin en yeni kaç kaydına bakılır
    OPF_ENTRIES = 12,        -- OPF epub'ın başında olur; resimlerin arasında aranmaz
    OPF_MAX = 512 * 1024,
    _probe = {},             -- yol -> { mtime, slug|false }; ayarlarda da saklanır (probe_cache)
    _probe_loaded = false,
    _probe_dirty = false,
    _local = nil,
}

-- Arka plandaki iş bitince sonuç, o an açık olan ekranın (dosya yöneticisi ya da okuyucu) örneğine yazılır.
Bg.current = function() return Shelf.plugin end

local function fileExists(path)
    return type(path) == "string" and lfs.attributes(path, "mode") == "file"
end

--- dir içindeki, pred(ad) doğru olan dosya adları (listelenemezse boş; yenilemeyi bozmasın).
local function listNames(dir, pred)
    local names = {}
    pcall(function()
        for name in lfs.dir(dir) do
            if pred(name) then names[#names + 1] = name end
        end
    end)
    return names
end

function Shelf.coverDir()
    return DataStorage:getDataDir() .. "/cache/eptran-covers"
end

--[[
Kapak önbelleğini galeriden gizler. Android'de KOReader'ın veri klasörü paylaşılan depolamada
(/sdcard/koreader) olduğu için içindeki jpg'ler telefonun galerisinde görünüyordu; klasördeki
".nomedia" dosyası Android'in medya taramasını o klasör için kapatır (öbür cihazlarda etkisiz).
Klasör ".nomedia"sız eski bir sürümden kalmışsa içindeki kapaklar bir kez silinir: galeri zaten
taranmış bir resmi ancak dosya silinince bırakır. Kapaklar bir sonraki yenilemede yeniden iner.
create: klasör yoksa oluştur (yoksa yalnızca var olanı düzelt). Döner: klasör yolu ya da nil.
]]
function Shelf.ensureCoverDir(create)
    local dir = Shelf.coverDir()
    local existed = lfs.attributes(dir, "mode") == "directory"
    if not existed then
        if not create then return nil end
        util.makePath(dir)
    end
    local marker = dir .. "/.nomedia"
    if lfs.attributes(marker, "mode") == "file" then return dir end
    local fh = io.open(marker, "w")
    if not fh then return dir end -- yazılamıyorsa kapaklar yine çalışır, yalnızca galeride görünür
    fh:close()
    if existed then
        local stale = listNames(dir, function(n) return n:match("%.jpg$") or n:match("%.part$") end)
        for _, name in ipairs(stale) do os.remove(dir .. "/" .. name) end
    end
    return dir
end

-- Bekleyen kitapların (saatli) kapakları bu önekle durur; katalog kapaklarıyla karışmasın.
Shelf.PENDING_COVER_PREFIX = "bekleyen-"

local function isPendingCover(name)
    return name:sub(1, #Shelf.PENDING_COVER_PREFIX) == Shelf.PENDING_COVER_PREFIX
end

--- Katalogda artık olmayan ciltlerin kapaklarını siler (önbellek büyümesin).
function Shelf.pruneCovers(series_list)
    local dir = Shelf.coverDir()
    if not series_list or lfs.attributes(dir, "mode") ~= "directory" then return end
    local keep = {}
    for _, s in ipairs(series_list) do
        for _, v in ipairs(s.ciltler or {}) do
            keep[v.slug .. ".jpg"] = true
            keep[Shelf.UPDATE_COVER_PREFIX .. v.slug .. ".jpg"] = true
        end
    end
    local stale = listNames(dir, function(n)
        return n:match("%.jpg$") and not keep[n] and not isPendingCover(n)
    end)
    for _, name in ipairs(stale) do os.remove(dir .. "/" .. name) end
end

--- Artık beklemeyen (yayımlanmış ya da listeden düşmüş) kitapların saatli kapaklarını siler.
function Shelf.prunePendingCovers(pending)
    local dir = Shelf.coverDir()
    if not pending or lfs.attributes(dir, "mode") ~= "directory" then return end
    local keep = {}
    for _, p in ipairs(pending) do keep[Shelf.PENDING_COVER_PREFIX .. p.slug .. ".jpg"] = true end
    local stale = listNames(dir, function(n) return isPendingCover(n) and not keep[n] end)
    for _, name in ipairs(stale) do os.remove(dir .. "/" .. name) end
end

function Shelf.coverPath(slug)
    local path = Shelf.coverDir() .. "/" .. slug .. ".jpg"
    return fileExists(path) and path or nil
end

--[[
Kapağın ortasına "yeni sürümü var" simgesi çizer: siyah halkalı beyaz daire içinde, bir çizginin
üstüne inen ok. Siyah-beyaz olduğu için e-mürekkepte de okunur. bb: Blitbuffer.
]]
function Shelf.drawUpdateBadge(bb, Blitbuffer)
    local black, white = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    local w, h = bb:getWidth(), bb:getHeight()
    local cx, cy = math.floor(w / 2), math.floor(h / 2)
    local r = math.max(12, math.floor(math.min(w, h) * 0.19))
    local function px(f) return math.floor(r * f + 0.5) end
    bb:paintCircle(cx, cy, r, black)
    bb:paintCircle(cx, cy, r - math.max(2, px(0.13)), white)
    local half = math.max(1, px(0.11))
    local head_top, tip = cy - px(0.08), cy + px(0.36)
    bb:paintRect(cx - half, cy - px(0.56), 2 * half + 1, head_top - (cy - px(0.56)) + 1, black)
    for y = head_top, tip do -- ok başı: aşağı doğru daralan satırlar
        local half_row = math.floor(px(0.42) * (tip - y) / math.max(1, tip - head_top) + 0.5)
        bb:paintRect(cx - half_row, y, 2 * half_row + 1, 1, black)
    end
    bb:paintRect(cx - px(0.42), cy + px(0.48), 2 * px(0.42) + 1, math.max(2, px(0.13)), black)
end

--- Cildin simgeli kapağı (bir kez çizilip saklanır). Çizilemezse nil: düz kapak kalır.
--- Yenileme sürerken arayüzde çizilmez: arka plandaki iş hepsini çizer (bkz. fetchExtras).
function Shelf.updateCover(slug)
    local source = Shelf.coverPath(slug)
    if not source or Shelf._badge_failed[slug] then return nil end
    local target = Shelf.coverDir() .. "/" .. Shelf.UPDATE_COVER_PREFIX .. slug .. ".jpg"
    if fileExists(target) then return target end
    if Shelf.refreshing and (not Bg.mode or Bg.mode == "oynat") then return nil end
    local part = target .. ".part"
    local ok, err = pcall(function()
        local Blitbuffer = require("ffi/blitbuffer")
        local bb = require("ui/renderimage"):renderImageFile(source)
        assert(bb, "kapak okunamadı")
        Shelf.drawUpdateBadge(bb, Blitbuffer)
        bb:writeToFile(part, "jpg", 90)
        bb:free()
        assert((lfs.attributes(part, "size") or 0) > 0, "kapak yazılamadı")
        assert(os.rename(part, target))
    end)
    if ok then return target end
    os.remove(part)
    Shelf._badge_failed[slug] = true -- her çizimde yeniden denenmesin
    logger.warn("eptran: güncelleme simgesi çizilemedi:", slug, err)
    return nil
end

function Shelf.pendingCoverPath(slug)
    local path = Shelf.coverDir() .. "/" .. Shelf.PENDING_COVER_PREFIX .. slug .. ".jpg"
    return fileExists(path) and path or nil
end

--- Bekleyen kitap (slug ile); listede yoksa nil.
function Shelf.findPending(slug)
    for _, p in ipairs(Shelf.pending or {}) do
        if p.slug == slug then return p end
    end
    return nil
end

--- Son bilinen katalog (ağ olmadan da raf dolu görünsün diye ayarlarda saklanır).
function Shelf.loadCached()
    local p = Shelf.plugin
    if not p then return end
    if not Shelf.series then
        local raw = p.settings:readSetting("catalog_cache")
        if raw then
            Shelf.series = lib.parseCatalog(raw)
        end
    end
    if not p.release_map then
        p.release_map = p.settings:readSetting("release_cache")
    end
    if not Shelf.pending then
        local praw = p.settings:readSetting("pending_cache")
        Shelf.pending = praw and lib.parsePending(praw) or nil
    end
end

--[[
Yenileme kaydı (ayarlarda "yenileme_kaydi"): { surum, zaman, etag = { adres -> etiket } }.
Başka bir eklenti sürümünün kaydı kullanılmaz: önbellek biçimi değişmiş olabilir.
]]
function Shelf.record(plugin)
    local p = plugin or Shelf.plugin
    local rec = p and p.settings:readSetting("yenileme_kaydi")
    if type(rec) ~= "table" or rec.surum ~= lib.PLUGIN_VERSION or type(rec.etag) ~= "table" then
        rec = { surum = lib.PLUGIN_VERSION, etag = {} }
    end
    return rec
end

--- Son başarılı yenilemenin zamanı (0: hiç; saati geri alınmış cihazda gelecekteki kayıt sayılmaz).
function Shelf.lastRefresh(plugin)
    local at = tonumber(Shelf.record(plugin).zaman) or 0
    return at <= os.time() and at or 0
end

--- Katalog başarıyla alındı (ya da değişmediği öğrenildi).
function Shelf.markRefreshed(plugin)
    local p = plugin or Shelf.plugin
    local rec = Shelf.record(p)
    rec.zaman = os.time()
    Shelf.last_refresh = rec.zaman
    p.settings:saveSetting("yenileme_kaydi", rec)
end

--- Katalog alındı ama kapak ve özetler henüz inmedi. KOReader o arada kapanırsa işaret kalır ve bir
--- sonraki açılış yarım kalanı tamamlar.
function Shelf.markPartial(plugin, partial)
    local rec = Shelf.record(plugin)
    rec.eksik = partial or nil
    plugin.settings:saveSetting("yenileme_kaydi", rec)
end

--- Elde güncel sayılan bir katalog var mı (ağa çıkmaya gerek yok).
function Shelf.isFresh(plugin)
    return Shelf.series ~= nil and not Shelf.record(plugin).eksik
        and os.time() - Shelf.lastRefresh(plugin) <= Shelf.REFRESH_EVERY
end

--[[
JSON alır; cache_key'de saklı kopya duruyorsa son etiketi de yollar. accept(data) veriyi işler ve
saklanacak değeri döndürür (nil: beklenen biçimde değil; eski kopya ve etiketi kalır).
Döner: "yeni", "ayni" ya da nil, hata.
]]
function Shelf.fetchCached(plugin, url, cache_key, accept)
    local rec = Shelf.record(plugin)
    local etag = plugin.settings:readSetting(cache_key) ~= nil and rec.etag[url] or nil
    local data, err, new_etag = plugin:getJson(url, etag)
    if not data then
        if etag and err == lib.NOT_MODIFIED then return "ayni" end
        return nil, err
    end
    local value, verr = accept(data)
    if value == nil then return nil, verr end
    plugin.settings:saveSetting(cache_key, value)
    rec.etag[url] = new_etag
    plugin.settings:saveSetting("yenileme_kaydi", rec)
    return "yeni"
end

function Shelf.fetchCatalog(plugin)
    return Shelf.fetchCached(plugin, lib.CATALOG_URL, "catalog_cache", function(raw)
        local parsed, err = lib.parseCatalog(raw)
        if not parsed then return nil, err end
        Shelf.series = parsed
        -- Yeni ciltler gelmiş olabilir: eşleşmemiş dosyalara yeniden bakılsın.
        Shelf.loadProbes(plugin)
        for path, c in pairs(Shelf._probe) do
            if not c.slug then Shelf._probe[path] = nil; Shelf._probe_dirty = true end
        end
        Shelf._local = nil
        return raw
    end)
end

function Shelf.fetchReleases(plugin)
    return Shelf.fetchCached(plugin, lib.RELEASES_API, "release_cache", function(raw)
        if #raw == 0 then return nil end
        plugin.release_map = lib.releaseMap(raw)
        return plugin.release_map
    end)
end

--- Alınamazsa (ağ, dal henüz yok) son bilinen liste kalır.
function Shelf.fetchPending(plugin)
    return Shelf.fetchCached(plugin, lib.PENDING_URL, "pending_cache", function(raw)
        local parsed = lib.parsePending(raw)
        if not parsed then return nil end
        Shelf.pending = parsed
        return raw
    end)
end

function Shelf.changed()
    local p = Shelf.plugin
    local bs = p and p.ui and p.ui.bookshelf
    if bs and bs.sourceChanged then
        pcall(bs.sourceChanged, bs, Shelf.ID)
    end
end

--[[
Cihazdaki eptran ciltleri. Bakılan yerler: eklentinin indirme klasörü (SCAN_DEPTH düzey alt
klasörüyle) ve okuma geçmişi (başka klasörlerde okunmuş ciltler). Bir epub şu sırayla tanınır:
dosya adı (<slug>_tr.epub), KOReader'ın kitap bilgisi (açılmış kitaplarda kimlik ya da seri+sıra),
epub'ın içindeki kimlik (yalnızca indirme klasöründe, KOReader'ın arşiv okuyucusu varsa).
Sonuç LOCAL_TTL saniye saklanır; her dosyanın sonucu ayrıca (yol, değişme zamanı) ile saklanır,
yani her taramada yalnızca yeni ya da değişmiş dosyalar okunur.
]]

--- Açılmış kitabın KOReader bilgisi (doc_props) ve yan dosyasının (sidecar) olup olmadığı.
local function sidecarProps(path)
    local ok, DocSettings = pcall(require, "docsettings")
    if not ok or type(DocSettings) ~= "table" then return nil, false end
    local props, had = nil, false
    pcall(function()
        if DocSettings.findSidecarFile and DocSettings.openSettingsFile then
            local f = DocSettings:findSidecarFile(path)
            if f then
                had = true
                props = DocSettings.openSettingsFile(f):readSetting("doc_props")
            end
        elseif DocSettings.hasSidecarFile and DocSettings:hasSidecarFile(path) then
            had = true
            props = DocSettings:open(path):readSetting("doc_props")
        end
    end)
    return type(props) == "table" and props or nil, had
end

--- Epub'ın OPF'indeki kimlikten cilt adı. İkinci dönüş: bakılabildi mi (arşiv okuyucu var mı).
local function opfSlug(path)
    local ok, Archiver = pcall(require, "ffi/archiver")
    if not (ok and type(Archiver) == "table" and Archiver.Reader) then return nil, false end
    local slug
    local okr = pcall(function()
        local r = Archiver.Reader:new()
        if not r:open(path) then return end
        local n = 0
        for entry in r:iterate() do
            n = n + 1
            if entry.mode == "file" and tostring(entry.path):lower():match("%.opf$") then
                local size = tonumber(entry.size) or 0
                if size > 0 and size <= Shelf.OPF_MAX then
                    slug = lib.slugFromOpf(r:extractToMemory(entry.path))
                end
                break
            end
            if n >= Shelf.OPF_ENTRIES then break end
        end
        r:close()
    end)
    return slug, okr
end

--- Dosya sonuçlarını ayarlardan bir kez yükler (KOReader her açıldığında epub'lar yeniden okunmasın).
function Shelf.loadProbes(plugin)
    if Shelf._probe_loaded then return end
    Shelf._probe_loaded = true
    local saved = plugin.settings:readSetting("probe_cache")
    if type(saved) ~= "table" then return end
    for path, c in pairs(saved) do
        if type(c) == "table" and Shelf._probe[path] == nil then
            Shelf._probe[path] = { mtime = c.mtime, slug = c.slug }
        end
    end
end

--- Bir epub hangi eptran cildi (slug ya da nil). opts.opf: epub'ın içine de bak.
function Shelf.probe(path, series, opts)
    local by_name = lib.slugFromPath(path)
    if by_name then return by_name end
    local mtime = lfs.attributes(path, "modification")
    local c = Shelf._probe[path]
    if c and c.mtime == mtime then return c.slug or nil end
    local props, had = sidecarProps(path)
    local slug = lib.slugFromProps(props, series)
    -- Bilgisi okunmuş ama eşleşmemiş kitap: aynı dosya için bir daha okunmaz.
    local settled = slug ~= nil or (had and props ~= nil)
    -- Kitap bilgisinde kimlikler varsa epub'ın içinde başka kimlik yoktur (oradan okunur).
    local ids_known = props ~= nil and type(props.identifiers) == "string" and props.identifiers ~= ""
    if not slug and not ids_known and opts and opts.opf then
        local s, looked = opfSlug(path)
        slug = s
        settled = settled or looked
    end
    -- Bulunamayan ve hiçbir yoldan bakılamayan dosya saklanmaz: sonra açılınca bilgisi oluşur.
    if slug or settled then
        Shelf._probe[path] = { mtime = mtime, slug = slug or false }
        Shelf._probe_dirty = true
    end
    return slug
end

--- normSlug -> { path, size }: cihazda bulunan ciltler. force: saklananı yok say.
function Shelf.localFiles(series, force, plugin)
    local p = plugin or Shelf.plugin
    local dir
    if p and p.downloadDir then
        local okd, d = pcall(p.downloadDir, p)
        if okd and type(d) == "string" and d ~= "" then dir = d end
    end
    local dir_mtime = dir and lfs.attributes(dir, "modification") or nil
    local now = os.time()
    local cached = Shelf._local
    if not force and cached and now - cached.at < Shelf.LOCAL_TTL
            and cached.dir == dir and cached.dir_mtime == dir_mtime then
        return cached.found
    end
    if p then Shelf.loadProbes(p) end
    local found = {}
    local function add(slug, path)
        local key = lib.normSlug(slug)
        if not found[key] then found[key] = { path = path, size = lfs.attributes(path, "size") } end
    end
    local function walk(d, depth)
        for _, name in ipairs(listNames(d, function(n) return n:sub(1, 1) ~= "." end)) do
            local path = d .. "/" .. name
            local mode = lfs.attributes(path, "mode")
            if mode == "file" and name:lower():match("%.epub$") then
                local slug = Shelf.probe(path, series, { opf = true })
                if slug then add(slug, path) end
            elseif mode == "directory" and depth > 0 and not name:lower():match("%.sdr$") then
                walk(path, depth - 1)
            end
        end
    end
    if dir and lfs.attributes(dir, "mode") == "directory" then walk(dir, Shelf.SCAN_DEPTH) end
    local okh, ReadHistory = pcall(require, "readhistory")
    if okh and type(ReadHistory) == "table" and type(ReadHistory.hist) == "table" then
        for i, item in ipairs(ReadHistory.hist) do
            if i > Shelf.HISTORY_MAX then break end
            local path = type(item) == "table" and item.file or nil
            if type(path) == "string" and path:lower():match("%.epub$") and fileExists(path) then
                local slug = Shelf.probe(path, series)
                if slug then add(slug, path) end
            end
        end
    end
    -- Silinmiş dosyaların sonuçları birikmesin.
    for path in pairs(Shelf._probe) do
        if not fileExists(path) then Shelf._probe[path] = nil; Shelf._probe_dirty = true end
    end
    Shelf._local = { found = found, at = now, dir = dir, dir_mtime = dir_mtime }
    return found
end

--- Cihazda bulunup indirme kaydında olmayan ciltleri kayda katar (plugin: kaydı tutan eklenti
--- örneği; yoksa rafınki). Döner: kayıt değişti mi.
function Shelf.adopt(series, force, plugin)
    local p = plugin or Shelf.plugin
    series = series or Shelf.series
    if not (p and p.settings and series) then return false end
    local okl, found = pcall(Shelf.localFiles, series, force, p)
    if not okl then
        logger.warn("eptran: cihazdaki ciltler taranamadı:", found)
        return false
    end
    local books = p:books()
    local updates = lib.adoptLocal(series, books, found, p.release_map, fileExists)
    local changed = next(updates) ~= nil
    if changed then
        for slug, info in pairs(updates) do books[slug] = info end
        p.settings:saveSetting("books", books)
    end
    local probes = Shelf._probe_dirty
    if probes then
        p.settings:saveSetting("probe_cache", Shelf._probe)
        Shelf._probe_dirty = false
    end
    if changed or probes then pcall(p.settings.flush, p.settings) end
    return changed
end

--- Rafın bir düzeyi: üst düzeyde seri klasörleri, bir serinin içinde ciltleri; düz görünümde
--- (source.duz) bütün ciltler seri ve cilt sırasıyla.
function Shelf.level(source, drill)
    local recs = Shelf.records()
    if type(source) == "table" and source.duz then
        return lib.flatOrder(recs, Shelf.groups())
    end
    if type(drill) == "table" and drill.eptran_series then
        return lib.volumeRecords(lib.seriesMembers(recs, drill.eptran_series))
    end
    return lib.seriesFolders(recs, Shelf.groups())
end

--- Rafın serileri: katalogdakiler ve henüz yayımlanmış cildi olmayıp çevirisi bekleyenler
--- (lib.withPendingSeries). Yalnızca gruplama içindir; güncelleme, kapak ve tanıma katalogla yapılır.
function Shelf.groups()
    return lib.withPendingSeries(Shelf.series, Shelf.pending)
end

function Shelf.records()
    Shelf.loadCached()
    local p = Shelf.plugin
    if not p then return {} end
    local now = os.time()
    if not Shelf.refreshing and now - Shelf.last_refresh > Shelf.REFRESH_EVERY and not Shelf.isFresh(p) then
        Shelf.refresh()
    end
    if not Shelf.refreshing then Shelf.checkVersionSoon(p) end
    Shelf.adopt(Shelf.series)
    return lib.shelfRecords(Shelf.groups(), {
        books = p:books(),
        exists = fileExists,
        cover = Shelf.coverPath,
        update_cover = Shelf.updateCover,
        releases = p.release_map,
        pending = Shelf.pending,
        pending_cover = Shelf.pendingCoverPath,
    })
end

local function connected()
    local ok, c = pcall(NetworkMgr.isConnected, NetworkMgr)
    return not ok or (c and true or false)
end

--- Eklentinin yeni sürümüne, katalog taze olsa da, KOReader'ın her açılışında bir kez bakar.
--- (Yenileme kaydı kalıcı olunca sürüm denetimi de yarım saat bekliyordu.) Ağ yoksa sonra bakılır.
function Shelf.checkVersionSoon(p)
    if Shelf.version_checked or not connected() then return end
    Shelf.version_checked = true
    UIManager:scheduleIn(1, function()
        Bg.run{
            plugin = Shelf.plugin or p,
            fetch = function(q) return q:fetchVersion() end,
            done = function(data, _, q) q:offerVersion(data) end,
        }
    end)
end

--- Yenilemenin birinci turu: listeler. Katalog alınamıyorsa (ağ yok) ötekiler de denenmez.
--- Döner: { catalog, pending = "yeni"|"ayni"|nil, changed = raf değişti mi, version = tablo } ya da nil, hata.
function Shelf.fetchLists(p)
    Shelf.loadCached()
    local catalog, err = Shelf.fetchCatalog(p)
    if not catalog then return nil, err end
    local releases, pending = Shelf.fetchReleases(p), Shelf.fetchPending(p)
    return {
        catalog = catalog, pending = pending, version = p:fetchVersion(),
        changed = catalog == "yeni" or releases == "yeni" or pending == "yeni",
    }
end

--- İkinci tur: eksik kapaklar (ciltler küçük, ~30-60 KB; klasör galeriden gizli), "yeni sürüm" simgeleri,
--- özetler, önerilerin durumu. all: katalog değişti, özetlerin hepsine yeniden bakılsın.
--- Döner: { yarim = bağlantı koptuğu için eksik mi, merged, rejected = yeni sonuçlanan öneriler }.
function Shelf.fetchExtras(p, all)
    local dir = Shelf.ensureCoverDir(true)
    local function fetchCover(url, name)
        local target = dir .. "/" .. name
        local part = target .. ".part"
        if p:fetchFile(url, part) and (lfs.attributes(part, "size") or 0) > 0 then
            os.rename(part, target)
        else
            os.remove(part)
        end
    end
    for _, s in ipairs(Shelf.series or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            if v.kapak and not Shelf.coverPath(v.slug) then fetchCover(lib.coverUrl(v.kapak), v.slug .. ".jpg") end
        end
    end
    -- Bekleyen kitapların saatli kapakları (yayımlanmış olanlar zaten katalog kapağıyla görünür).
    for _, pb in ipairs(lib.visiblePending(Shelf.pending, Shelf.series)) do
        local url = lib.pendingCoverUrl(pb.kapak_saat)
        if url and not Shelf.pendingCoverPath(pb.slug) then
            fetchCover(url, Shelf.PENDING_COVER_PREFIX .. pb.slug .. ".jpg")
        end
    end
    -- Simge de burada çizilsin: rafı çizerken arayüzü bekletmesin.
    for _, v in ipairs(lib.updates(Shelf.series or {}, p:books(), p.release_map or {}, fileExists)) do
        Shelf.updateCover(v.slug)
    end
    Shelf.fetchSummaries(p, all)
    local out = { yarim = Bg.unreachable(lib.RAW_BASE) ~= nil }
    out.merged, out.rejected = p:refreshSuggestions()
    return out
end

--- Önbellekteki kapakların adları: ikinci tur bitince rafın değişip değişmediği buradan anlaşılır.
local function coverNames()
    local names = listNames(Shelf.coverDir(), function(n) return n:match("%.jpg$") ~= nil end)
    table.sort(names)
    return table.concat(names, "\n")
end

local function callEach(waiting, event, ...)
    for _, w in ipairs(waiting) do
        local f = w[event]
        w[event] = nil
        if f then
            local ok, err = pcall(f, ...)
            if not ok then logger.warn("eptran: yenileme sonucu işlenemedi:", err) end
        end
    end
end

--[[
Kataloğu, Release bilgisini, bekleyenleri; sonra eksik kapakları ve özetleri yeniler. Arayüzü bekletmez.
Ağ bağlı değilse sessizce vazgeçer (Wi-Fi sorulmaz: rafa bakmak ağ açtırmamalı). Bir yenileme sürüyorsa
yenisi başlamaz, ona katılınır. Raf yalnızca bir şey değiştiyse yeniden çizilir.
  o.on_lists(alındı, hata)  listeler işlendi: menü ve raf doldurulabilir
  o.quiet                   yeni cilt ve güncelleme haberi verme (kullanıcı zaten listeye bakıyor)
]]
function Shelf.refresh(o)
    o = o or {}
    if Shelf.refreshing == "ekler" then -- listeler bu yenilemede az önce alındı
        if o.on_lists then o.on_lists(true) end
        return
    end
    Shelf._waiting[#Shelf._waiting + 1] = o
    if Shelf.refreshing then return end
    Shelf.refreshing = "liste"
    Shelf.last_refresh = os.time()

    --- complete: hepsi alındı. Alınamadıysa yarım saat beklemeden yeniden denenir.
    local function finish(complete, err)
        local waiting = Shelf._waiting
        Shelf._waiting, Shelf.refreshing = {}, false
        if not complete then
            Shelf.last_refresh = os.time() - Shelf.REFRESH_EVERY + Shelf.RETRY_AFTER
        end
        callEach(waiting, "on_lists", false, err)
        if not Shelf.series then Shelf.changed() end -- "yükleniyor" yazısı kalksın
    end

    local function extras(lists)
        local before = coverNames()
        Bg.run{
            plugin = Shelf.plugin,
            max = 600,
            fetch = function(q) return Shelf.fetchExtras(q, lists.catalog == "yeni") end,
            done = function(r, _, q)
                -- Yalnızca sunucunun doğruladığı listeyle budanır (ağ yokken eski önbellekle değil).
                Shelf.pruneCovers(Shelf.series)
                if lists.pending then Shelf.prunePendingCovers(lib.visiblePending(Shelf.pending, Shelf.series)) end
                local complete = r ~= nil and not r.yarim
                if complete then Shelf.markPartial(q, false) end
                q.settings:flush()
                finish(complete)
                if coverNames() ~= before then Shelf.changed() end
                if r then q:announceSuggestions(r.merged, r.rejected) end
                q:sendQueued()
            end,
        }
    end

    UIManager:scheduleIn(0.3, function()
        local p = Shelf.plugin
        if not p or not connected() then return finish(false, "ağ bağlı değil") end
        Bg.run{
            plugin = p,
            fetch = Shelf.fetchLists,
            done = function(lists, err, q)
                if not lists then return finish(false, err) end
                Shelf.version_checked = true
                Shelf.markRefreshed(q)
                Shelf.markPartial(q, true)
                q.settings:flush()
                local waiting, quiet = Shelf._waiting, false
                Shelf._waiting, Shelf.refreshing = {}, "ekler"
                for _, w in ipairs(waiting) do quiet = quiet or w.quiet end
                UIManager:scheduleIn(0.2, function() extras(lists) end) -- önce raf ve menüler çizilsin
                if lists.changed then Shelf.changed() end
                callEach(waiting, "on_lists", true)
                if not quiet then
                    Shelf.announceNew(q)
                    Shelf.announceUpdates(q)
                end
                q:offerVersion(lists.version)
            end,
        }
    end)
end

--- Ciltlerin özeti ve karakter tanımları (ozet.json): "Bu kimdi?" ve "Önceki ciltte ne oldu?" ağ
--- yokken de çalışsın diye saklanır.
function Shelf.fetchSummaries(p, all)
    for _, s in ipairs(Shelf.series or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            local key = "ozet_" .. v.slug
            -- 1.7'nin anahtarı; aynı bilgi artık ozet_ altında.
            if p.settings.delSetting then p.settings:delSetting("karakter_" .. v.slug) end
            if s.klasor and s.klasor:match("^[%w%-_]+$") and (all or p.settings:readSetting(key) == nil) then
                Shelf.fetchCached(p, lib.RAW_BASE .. s.klasor .. "/" .. v.slug .. "/ozet.json", key,
                    lib.parseSummary)
            end
        end
    end
end

--- Kütüphaneye yeni giren ciltleri bir kez haber verir. İlk çalışmada yalnızca bilinenleri kaydeder.
function Shelf.announceNew(p)
    if not p.notifyNewVolumes then return end
    local known = p.settings:readSetting("bilinen_ciltler")
    local first = type(known) ~= "table"
    if first then known = {} end
    local fresh, changed = {}, first
    local books = p:books()
    for _, s in ipairs(Shelf.series or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            if not known[v.slug] then
                known[v.slug], changed = true, true
                local info = books[v.slug]
                if not first and not (info and fileExists(info.path)) then fresh[#fresh + 1] = v end
            end
        end
    end
    if changed then
        p.settings:saveSetting("bilinen_ciltler", known)
        p.settings:flush()
    end
    if #fresh > 0 then p:notifyNewVolumes(fresh) end
end

--- Cihazdaki ciltlerin yeni sürümünü, her sürüm için BİR KEZ, haber verir. silent: kullanıcı zaten
--- gördü, yalnızca söylenmiş say.
function Shelf.announceUpdates(p, silent)
    if not p.notifyUpdates then return end
    Shelf.adopt(Shelf.series, false, p)
    local told = p.settings:readSetting("bildirilen_guncelleme") or {}
    local fresh = {}
    for _, v in ipairs(lib.updates(Shelf.series, p:books(), p.release_map, fileExists)) do
        local at = p.release_map[v.slug].updated_at
        if told[v.slug] ~= at then
            told[v.slug] = at
            fresh[#fresh + 1] = v
        end
    end
    if #fresh == 0 then return end
    p.settings:saveSetting("bildirilen_guncelleme", told)
    p.settings:flush()
    if not silent then p:notifyUpdates(fresh) end
end

local function slugOf(book)
    if type(book) ~= "table" then return nil end
    return book.eptran_slug or lib.slugFromRemote(book.filepath) or lib.slugFromPath(book.filepath)
end

--- Bekleyen kitabın kaydı (raf kaydından ya da yolundan); değilse nil.
local function pendingOf(book)
    if type(book) ~= "table" then return nil end
    local slug = book.eptran_pending or lib.slugFromPending(book.filepath)
    if not slug then return nil end
    return Shelf.findPending(slug) or { slug = slug, baslik = book.title or slug, durum = "sirada", sira = 0 }
end

--- İndirir; bitince ctx.open ile açar (Bookshelf'in istediği yol).
local function downloadAndOpen(slug, ctx)
    local p = Shelf.plugin
    local vol = lib.findVolume(Shelf.series, slug)
    if not (p and vol) then return false end
    p:startDownload(vol, nil, {
        on_done = function(path)
            if ctx and ctx.open then ctx.open(path) else p:openBook(path) end
        end,
    })
    return true
end

function Shelf.spec()
    return {
        api = 1,
        label = function() return "eptran kütüphanesi" end,
        shelf_name = function() return "eptran" end,
        available = function() return Shelf.plugin ~= nil end,
        remote_prefix = lib.REMOTE_PREFIX,
        -- Seri klasörleri eklentinin; Bookshelf üst düzeydeki kitapları adlarına göre ayrıca kutulamasın.
        own_series = true,
        spines = true,
        fetch = function(source, drill, offset, limit)
            return lib.page(Shelf.level(source, drill), offset, limit)
        end,
        open_folder = function(rec) return rec.drill end,
        folder_info = function(rec)
            if Shelf.plugin then Shelf.plugin:seriesDialog(rec) end
        end,
        empty = function(source, drill)
            if Shelf.series then return "Burada kitap yok", "Rafı aşağı çekip yenileyebilirsin." end
            if Shelf.refreshing then return "eptran kütüphanesi", "Katalog yükleniyor…", { loading = true } end
            return "eptran kütüphanesi", "Katalog alınamadı. Ağa bağlanıp rafı aşağı çekerek yenile."
        end,
        editor_rows = function()
            return { { {
                text = function(d)
                    return (d.source and d.source.duz) and "Görünüm: bütün ciltler" or "Görünüm: seriler"
                end,
                callback = function(d, done)
                    d.source = d.source or {}
                    d.source.duz = (not d.source.duz) or nil
                    done()
                end,
            } } }
        end,
        refresh = function(_, _, done)
            Shelf._local = nil -- aşağı çekip yenileyince cihaz da yeniden taranır
            Shelf.plugin:toast("eptran yenileniyor…")
            -- Liste gelince biter; kapaklar arkada inmeye devam eder.
            Shelf.refresh{ on_lists = function(ok, err)
                Shelf.plugin:toast(ok and "eptran güncel ✓" or "eptran yenilenemedi: " .. (err or "?"))
                if done then done() end
            end }
        end,
        owns = function(book)
            return slugOf(book) ~= nil or pendingOf(book) ~= nil
        end,
        open = function(book, ctx)
            local pb = pendingOf(book)
            if pb then
                -- Henüz çevrilmedi: açılacak bir şey yok, durumunu söyle.
                if Shelf.plugin then Shelf.plugin:pendingDialog(pb) end
                return true
            end
            local slug = slugOf(book)
            if not slug then return false end
            local info = Shelf.plugin and Shelf.plugin:books()[slug]
            if info and fileExists(info.path) then return info.path end
            return downloadAndOpen(slug, ctx)
        end,
        info = function(book, ctx)
            local pb = pendingOf(book)
            if pb then
                if Shelf.plugin then Shelf.plugin:pendingDialog(pb) end
                return
            end
            local slug = slugOf(book)
            local vol = slug and lib.findVolume(Shelf.series, slug)
            if not (vol and Shelf.plugin) then return end
            Shelf.plugin:volumeDialog(vol, {
                on_download = function() downloadAndOpen(slug, ctx) end,
            })
        end,
        invalidate = function() end,
    }
end

--- Bookshelf varsa kaydeder. Döner: kaydedildi mi.
function Shelf.register(plugin)
    Shelf.plugin = plugin
    local bs = plugin.ui and plugin.ui.bookshelf
    if not (bs and bs.registerSource and (bs.SOURCE_API or 0) >= 1) then
        return false
    end
    local ok, res, why = pcall(bs.registerSource, bs, Shelf.ID, Shelf.spec())
    if not ok or not res then
        logger.warn("eptran: Bookshelf rafı kaydedilemedi:", ok and why or res)
        return false
    end
    return true
end

return Shelf
