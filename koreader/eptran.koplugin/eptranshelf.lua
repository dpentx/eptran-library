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
  - Yeni sürümü olan indirilmiş cildin başlığında "(güncelleme var)" yazar; kitaba uzun
    basınca (dosya menüsü / Bookshelf'in Eylemler sekmesi) "eptran: yeni sürümü indir" çıkar.
  - Çevirisi bekleyen ciltler (sıradakiler ve çevirisi sürenler) kapaklarının üstünde saatle,
    başlığın yanında durumuyla görünür; dokununca ya da uzun basınca durumu söyler.

Bookshelf kurulu değilse bu dosya hiçbir şey yapmaz; eklentinin kendi menüsü her zaman çalışır.

Ağ: Bookshelf kendisi hiçbir şey indirmez. Katalog, Release bilgisi ve kapaklar raf ilk
çizildiğinde (en çok 30 dakikada bir) ve rafı aşağı çekip yenileyince arka planda alınır;
ağ yoksa son bilinen hal (ayarlarda saklı) gösterilir.
]]

local DataStorage = require("datastorage")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local lib = require("eptranlib")

local Shelf = {
    ID = "eptran",
    REFRESH_EVERY = 30 * 60,
    -- Oturum boyunca yaşayan durum (FileManager ve okuyucu ayrı eklenti örnekleri açar).
    plugin = nil,
    series = nil,
    pending = nil,
    last_refresh = 0,
    refreshing = false,
}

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
        for _, v in ipairs(s.ciltler or {}) do keep[v.slug .. ".jpg"] = true end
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

function Shelf.changed()
    local p = Shelf.plugin
    local bs = p and p.ui and p.ui.bookshelf
    if bs and bs.sourceChanged then
        pcall(bs.sourceChanged, bs, Shelf.ID)
    end
end

--- Rafın bir düzeyi: üst düzeyde seri klasörleri, bir serinin içinde ciltleri; düz görünümde
--- (source.duz) bütün ciltler seri ve cilt sırasıyla.
function Shelf.level(source, drill)
    local recs = Shelf.records()
    if type(source) == "table" and source.duz then
        return lib.flatOrder(recs, Shelf.series)
    end
    if type(drill) == "table" and drill.eptran_series then
        return lib.seriesMembers(recs, drill.eptran_series)
    end
    return lib.seriesFolders(recs, Shelf.series)
end

function Shelf.records()
    Shelf.loadCached()
    local p = Shelf.plugin
    if not p then return {} end
    local now = os.time()
    if not Shelf.refreshing and now - Shelf.last_refresh > Shelf.REFRESH_EVERY then
        Shelf.refreshSoon()
    end
    return lib.shelfRecords(Shelf.series, {
        books = p:books(),
        exists = fileExists,
        cover = Shelf.coverPath,
        releases = p.release_map,
        pending = Shelf.pending,
        pending_cover = Shelf.pendingCoverPath,
    })
end

--- Kataloğu, Release bilgisini ve eksik kapakları arka planda yeniler. Ağ bağlı değilse
--- sessizce vazgeçer (kullanıcıya Wi-Fi sorulmaz; rafa bakmak ağ açtırmamalı).
function Shelf.refreshSoon(done)
    if Shelf.refreshing then return end
    Shelf.refreshing = true
    Shelf.last_refresh = os.time()
    UIManager:scheduleIn(0.3, function()
        local ok, err = pcall(Shelf.refreshNow)
        Shelf.refreshing = false
        if not ok then logger.warn("eptran rafı yenilenemedi:", err) end
        Shelf.changed()
        if done then pcall(done) end
    end)
end

function Shelf.refreshNow()
    local p = Shelf.plugin
    if not p then return end
    local connected = true
    local okc, c = pcall(NetworkMgr.isConnected, NetworkMgr)
    if okc then connected = c and true or false end
    if not connected then return end
    local raw = p:getJson(lib.CATALOG_URL)
    local fresh = nil
    if raw then
        local parsed = lib.parseCatalog(raw)
        if parsed then
            Shelf.series = parsed
            fresh = parsed
            p.settings:saveSetting("catalog_cache", raw)
        end
    end
    local releases = p:getJson(lib.RELEASES_API)
    if type(releases) == "table" and #releases > 0 then
        p.release_map = lib.releaseMap(releases)
        p.settings:saveSetting("release_cache", p.release_map)
    end
    -- Bekleyenler listesi alınamazsa (ağ, dal henüz yok) son bilinen liste kalır.
    local pending_fresh = nil
    local praw = p:getJson(lib.PENDING_URL)
    if praw then
        local parsed = lib.parsePending(praw)
        if parsed then
            Shelf.pending = parsed
            pending_fresh = parsed
            p.settings:saveSetting("pending_cache", praw)
        end
    end
    p.settings:flush()
    -- Eksik kapaklar (ciltler küçük, ~30-60 KB). Klasör galeriden gizli (.nomedia).
    local dir = Shelf.ensureCoverDir(true)
    -- Yalnızca ağdan yeni gelen katalogla budanır (eski önbellekle değil).
    if fresh then Shelf.pruneCovers(fresh) end
    if pending_fresh then Shelf.prunePendingCovers(lib.visiblePending(pending_fresh, Shelf.series)) end
    for _, s in ipairs(Shelf.series or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            if v.kapak and not Shelf.coverPath(v.slug) then
                local target = dir .. "/" .. v.slug .. ".jpg"
                local part = target .. ".part"
                local ok = p:fetchFile(lib.coverUrl(v.kapak), part)
                if ok and (lfs.attributes(part, "size") or 0) > 0 then
                    os.rename(part, target)
                else
                    os.remove(part)
                end
            end
        end
    end
    -- Bekleyen kitapların saatli kapakları (yayımlanmış olanlar zaten katalog kapağıyla görünür).
    for _, pb in ipairs(lib.visiblePending(Shelf.pending, Shelf.series)) do
        local url = lib.pendingCoverUrl(pb.kapak_saat)
        if url and not Shelf.pendingCoverPath(pb.slug) then
            local target = dir .. "/" .. Shelf.PENDING_COVER_PREFIX .. pb.slug .. ".jpg"
            local part = target .. ".part"
            local ok = p:fetchFile(url, part)
            if ok and (lfs.attributes(part, "size") or 0) > 0 then
                os.rename(part, target)
            else
                os.remove(part)
            end
        end
    end
    p:checkPluginVersion()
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
    NetworkMgr:runWhenOnline(function()
        p:download(vol, Shelf.changed, {
            on_done = function(path)
                if ctx and ctx.open then ctx.open(path) else p:openBook(path) end
            end,
        })
    end)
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
            Shelf.last_refresh = 0
            Shelf.refreshSoon(done)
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
