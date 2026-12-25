--[[
eptran — KOReader eklentisi

  * Kütüphane: eptran-library'deki ciltleri (catalog.json) listeler, epub'ı Release'ten
    indirir ve açar.
  * Güncellemeler: okuyucu düzeltmeleri birleşince Release'teki epub yerinde güncellenir;
    eklenti bunu fark edip yenisini indirmeyi önerir (okuma konumu korunur).
  * Düzeltme öner: eptran epub'ında metin seçince vurgulama menüsüne "Düzeltme öner
    (eptran)" düğmesi eklenir; öneri sitedeki öneri kuyruğuna gider, oradan kütüphaneye
    PR olarak açılır (insan onayıyla birleşir).

Kurulum: eptran.koplugin klasörünü KOReader'ın plugins/ klasörüne kopyala, KOReader'ı
yeniden başlat. Menü: Araçlar (Tools) > eptran.
]]

local DataStorage = require("datastorage")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local InputDialog = require("ui/widget/inputdialog")
local InputText = require("ui/widget/inputtext")
local LuaSettings = require("luasettings")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local http = require("socket.http")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local socket = require("socket")
local socketutil = require("socketutil")
local util = require("util")
local T = require("ffi/util").template

local lib = require("eptranlib")
local Shelf = require("eptranshelf")
local Reader = require("eptranreader")
local Update = require("eptranupdate")
local has_dispatcher, Dispatcher = pcall(require, "dispatcher")

local USER_AGENT = "eptran-koreader/" .. lib.PLUGIN_VERSION
local HIGHLIGHT_KEY = "13_eptran_suggest"
local FILE_BUTTON_KEY = "eptran_update"

local Eptran = WidgetContainer:extend{
    name = "eptran",
    is_doc_only = false,
}

-- ---------------------------------------------------------------------------
-- Ayarlar
-- ---------------------------------------------------------------------------

--- Hareket/tuş atamaları ve Bookshelf'in başlat menüsü için eylemler (KOReader Dispatcher).
function Eptran:onDispatcherRegisterActions()
    if not has_dispatcher then return end
    Dispatcher:registerAction("eptran_library", {
        category = "none", event = "EptranLibrary", title = "eptran: kütüphane", general = true,
    })
    Dispatcher:registerAction("eptran_updates", {
        category = "none", event = "EptranUpdates", title = "eptran: güncellemeleri denetle", general = true,
    })
end

function Eptran:onEptranLibrary()
    self:showLibrary()
    return true
end

function Eptran:onEptranUpdates()
    self:checkUpdates()
    return true
end

--- 1.6.2 ve öncesinin bozduğu ayar dosyasını (ve yedeğini) açmadan önce onarır.
local function repairSettingsFile(path)
    local fh = io.open(path, "rb")
    if not fh then return end
    local text = fh:read("*a")
    fh:close()
    local fixed = lib.repairSettings(text)
    if not fixed then return end
    fh = io.open(path, "wb")
    if not fh then return end
    fh:write(fixed)
    fh:close()
    logger.warn("eptran: bozuk ayar dosyası onarıldı:", path)
end

function Eptran:init()
    self:onDispatcherRegisterActions()
    local settings_file = DataStorage:getSettingsDir() .. "/eptran.lua"
    pcall(repairSettingsFile, settings_file)
    pcall(repairSettingsFile, settings_file .. ".old")
    self.settings = LuaSettings:open(settings_file)
    self.ui.menu:registerToMainMenu(self)
    if self.ui.highlight and self.ui.highlight.addToHighlightDialog then
        self.ui.highlight:addToHighlightDialog(HIGHLIGHT_KEY, function(this)
            return {
                text = "Düzeltme öner (eptran)",
                show_in_highlight_dialog_func = function()
                    return self:currentSlug() ~= nil
                end,
                callback = function()
                    self:startSuggestion(this)
                end,
            }
        end)
    end
    if self.ui.document then self:registerWho() end
    self:sendQueuedSoon(5) -- ağ yokken yazılmış öneriler
    -- Eski sürümden kalan kapak önbelleği galeride görünmesin (bkz. Shelf.ensureCoverDir).
    pcall(Shelf.ensureCoverDir, false)
    -- Bookshelf rafı (Bookshelf yoksa hiçbir şey olmaz). Eklentiler ad sırasıyla yüklendiği
    -- için Bookshelf henüz hazır olmayabilir: olmazsa bir sonraki turda tekrar denenir.
    if not Shelf.register(self) then
        UIManager:nextTick(function() Shelf.register(self) end)
    end
    -- Dosya menüsü (dosya yöneticisi ve Bookshelf'in Eylemler sekmesi): yeni sürümü olan
    -- eptran cildi için "yeni sürümü indir".
    if self.ui.addFileDialogButtons then
        self.ui:addFileDialogButtons(FILE_BUTTON_KEY, function(file, is_file)
            return self:fileDialogRow(file, is_file)
        end)
    end
end

--- Dosya menüsü satırı: yalnızca güncellemesi bilinen bir eptran cildinde görünür.
function Eptran:fileDialogRow(file, is_file)
    if not is_file or type(file) ~= "string" then return nil end
    local slug = lib.slugFromPath(file)
    if not slug then
        for s, info in pairs(self:books()) do
            if info.path == file then slug = s break end
        end
    end
    if not slug then return nil end
    Shelf.plugin = Shelf.plugin or self
    Shelf.loadCached()
    self.release_map = self.release_map or self.settings:readSetting("release_cache")
    local vol = lib.findVolume(Shelf.series, slug)
    local info = self:books()[slug]
    if not (vol and info) then return nil end
    local release = self.release_map and self.release_map[slug]
    if lib.volumeState(info, release, true) ~= "guncelleme" then return nil end
    return {{
        text = "eptran: yeni sürümü indir",
        callback = function()
            local fm = self.ui
            if fm and fm.file_dialog then UIManager:close(fm.file_dialog) end
            NetworkMgr:runWhenOnline(function() self:download(vol, Shelf.changed) end)
        end,
    }}
end

function Eptran:books()
    return self.settings:readSetting("books") or {}
end

function Eptran:saveBook(slug, info)
    local books = self:books()
    books[slug] = info
    self.settings:saveSetting("books", books)
    self.settings:flush()
end

function Eptran:downloadDir()
    local dir = self.settings:readSetting("download_dir")
    if dir and dir ~= "" then return dir end
    local home = G_reader_settings:readSetting("home_dir")
    if not home or lfs.attributes(home, "mode") ~= "directory" then
        home = require("apps/filemanager/filemanagerutil").getDefaultDir()
    end
    return home .. "/eptran"
end

function Eptran:webBase()
    local base = self.settings:readSetting("web_base")
    if not base or base == "" then base = lib.DEFAULT_WEB_BASE end
    return (base:gsub("/+$", ""))
end

local function fileExists(path)
    return path and lfs.attributes(path, "mode") == "file"
end

--- Açık belgenin eptran slug'ı (eptran epub'ı değilse nil).
function Eptran:currentSlug()
    local doc = self.ui and self.ui.document
    if not doc or not doc.file then return nil end
    local slug = lib.slugFromPath(doc.file)
    if slug then return slug end
    -- Yeniden adlandırılmış dosya: indirme kaydından bul.
    for s, info in pairs(self:books()) do
        if info.path == doc.file then return s end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Ağ
-- ---------------------------------------------------------------------------

--[[
HTTP isteği; yönlendirmeleri (GitHub Release -> nesne deposu) elle izler.
opts: url, method, body (string), headers, file (indirme yolu), block, total.
Döner: true, gövde (file yoksa) | false, hata metni.
]]
local function request(opts)
    local url = opts.url
    for _ = 1, 6 do
        local chunks = {}
        local fh
        local sink
        if opts.file then
            fh = io.open(opts.file, "wb")
            if not fh then return false, "dosya yazılamadı: " .. opts.file end
            sink = ltn12.sink.file(fh)
            if opts.progress then
                -- Sayaç her yönlendirmede sıfırdan başlar. Çubuktaki bir hata indirmeyi bozmaz.
                local inner, got = sink, 0
                sink = function(chunk, err)
                    if chunk and #chunk > 0 then
                        got = got + #chunk
                        pcall(opts.progress, got)
                    end
                    return inner(chunk, err)
                end
            end
        else
            sink = ltn12.sink.table(chunks)
        end
        local headers = { ["User-Agent"] = USER_AGENT }
        for k, v in pairs(opts.headers or {}) do headers[k] = v end
        local source
        if opts.body then
            headers["Content-Length"] = tostring(#opts.body)
            source = ltn12.source.string(opts.body)
        end
        socketutil:set_timeout(opts.block or socketutil.LARGE_BLOCK_TIMEOUT,
                               opts.total or socketutil.LARGE_TOTAL_TIMEOUT)
        local code, resp_headers = socket.skip(1, http.request{
            url = url,
            method = opts.method or "GET",
            headers = headers,
            source = source,
            sink = sink,
            redirect = false,
        })
        socketutil:reset_timeout()
        -- ltn12.sink.file dosyayı kendisi kapatır; hata yolunda yine de güvenceye al.
        if fh then pcall(function() fh:close() end) end

        if type(code) ~= "number" then
            return false, "bağlantı hatası: " .. tostring(code)
        end
        local location = resp_headers and (resp_headers.location or resp_headers.Location)
        if (code == 301 or code == 302 or code == 303 or code == 307 or code == 308) and location then
            url = location
            if code == 303 then opts.method, opts.body = "GET", nil end
        else
            local body = table.concat(chunks)
            if code == 304 then return false, lib.NOT_MODIFIED end
            if code < 200 or code >= 300 then
                local msg = body
                local ok, data = pcall(json.decode, body)
                if ok and type(data) == "table" and type(data.error) == "string" then msg = data.error end
                if type(msg) ~= "string" or #msg > 200 then msg = "" end
                return false, T("HTTP %1 %2", code, msg), code
            end
            return true, body, resp_headers and (resp_headers.etag or resp_headers.ETag)
        end
    end
    return false, "çok fazla yönlendirme"
end

--- etag verilirse yalnızca değişmişse indirir (değişmemişse nil, lib.NOT_MODIFIED).
--- Döner: veri, hata, yeni etag.
local function getJson(url, etag)
    local ok, body, new_etag = request{ url = url,
        headers = { Accept = "application/json", ["If-None-Match"] = etag } }
    if not ok then return nil, body end
    local okd, data = pcall(json.decode, body)
    if not okd or type(data) ~= "table" then return nil, "geçersiz JSON" end
    return lib.cleanJson(data), nil, new_etag
end

--- Uzun süren işi bilgi kutusu göstererek çalıştırır.
local function withMessage(text, fn)
    local msg = InfoMessage:new{ text = text }
    UIManager:show(msg)
    UIManager:forceRePaint()
    local ok, a, b = pcall(fn)
    UIManager:close(msg)
    if not ok then
        logger.warn("eptran:", a)
        return nil, tostring(a)
    end
    return a, b
end

--[[
withMessage gibi, ama ilerleme çubuğuyla: fn(report) çağrılır, report(inen_bayt) çubuğu ilerletir.
Boyut bilinmiyorsa ya da KOReader'da çubuk penceresi yoksa (eski sürüm) düz bilgi kutusu gösterilir.
]]
local function withProgress(title, size, fn)
    size = tonumber(size)
    local has_bar, ProgressbarDialog = pcall(require, "ui/widget/progressbardialog")
    if not (has_bar and type(ProgressbarDialog) == "table" and size and size > 0) then
        return withMessage(title, fn)
    end
    -- E-mürekkepte her çizim ekranı yorar ve indirmeyi bekletir; LCD'de daha sık çizilir.
    local okd, Device = pcall(require, "device")
    local eink = not okd or type(Device) ~= "table" or not Device.hasEinkScreen or Device:hasEinkScreen()
    local okb, dlg = pcall(function()
        local d = ProgressbarDialog:new{
            title = title,
            subtitle = string.format("%.1f MB", size / 1024 / 1024),
            progress_max = size,
            refresh_time_seconds = eink and 2 or 0.3,
            dismissable = false,
        }
        d:show()
        UIManager:forceRePaint()
        return d
    end)
    if not okb then
        logger.warn("eptran: ilerleme çubuğu açılamadı:", dlg)
        return withMessage(title, fn)
    end
    local ok, a, b = pcall(fn, function(done) dlg:reportProgress(math.min(done, size)) end)
    pcall(dlg.close, dlg)
    if not ok then
        logger.warn("eptran:", a)
        return nil, tostring(a)
    end
    return a, b
end

local function notify(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

function Eptran:getJson(url, etag)
    return getJson(url, etag)
end

--- Dosya indirir (kısa zaman aşımı; kapak gibi küçük dosyalar için). Döner: başarılı mı.
function Eptran:fetchFile(url, path)
    if not url then return false end
    local ok = request{ url = url, file = path, block = 10, total = 60 }
    return ok
end

--- Kataloğu, Release bilgisini ve bekleyenleri yeniler; değişmemiş olanlar yeniden inmez.
function Eptran:fetchCatalog()
    self:cachedSeries()
    local ok, err = Shelf.fetchCatalog(self)
    if not ok then return nil, err end
    -- Release bilgisi (güncelleme kontrolü). Başarısızsa (ör. GitHub API kotası) katalog
    -- yine gösterilir, yalnızca "güncelleme var" işareti olmaz.
    Shelf.fetchReleases(self)
    self.release_map = self.release_map or self.settings:readSetting("release_cache") or {}
    Shelf.fetchPending(self)
    Shelf.markRefreshed(self)
    self.settings:flush()
    self:checkPluginVersion()
    return Shelf.series
end

function Eptran:cachedPending()
    if Shelf.pending then return Shelf.pending end
    local cache = self.settings:readSetting("pending_cache")
    Shelf.pending = cache and lib.parsePending(cache) or nil
    return Shelf.pending
end

--- Bookshelf rafında seri klasörüne uzun basınca: kaç cilt yayımlandı, kaçı cihazda, kaçı bekliyor.
function Eptran:seriesDialog(rec)
    local published, here, waiting, updates = 0, 0, 0, 0
    for _, b in ipairs(rec.books or {}) do
        if b.eptran_pending then
            waiting = waiting + 1
        else
            published = published + 1
            if b.eptran_state == "guncelleme" then updates = updates + 1 end
            if type(b.filepath) == "string" and not b.filepath:find("^eptran://") then here = here + 1 end
        end
    end
    local text = (rec.title or "") .. "\n\n" .. T("%1 cilt yayımlandı, %2 tanesi cihazda.", published, here)
    if updates > 0 then text = text .. "\n" .. T("%1 cildin yeni sürümü var.", updates) end
    if waiting > 0 then text = text .. "\n" .. T("%1 cildin çevirisi bekliyor.", waiting) end
    UIManager:show(InfoMessage:new{ text = text .. "\n\nDokununca ciltler açılır." })
end

--- Bekleyen bir kitaba dokununca: başlık, yazar ve durum.
function Eptran:pendingDialog(p)
    local text = p.baslik
    if p.yazar then text = text .. "\n" .. p.yazar end
    text = text .. "\n\n" .. lib.pendingText(p)
        .. "\nÇevrilip yayımlanınca kütüphanede görünür ve indirilebilir."
    UIManager:show(InfoMessage:new{ text = text })
end

--- İndirilmiş kitapların yeni sürümü çıktı (bkz. Shelf.announceUpdates).
function Eptran:notifyUpdates(vols)
    local lines = {}
    for i, v in ipairs(vols) do
        if i > 8 then lines[#lines + 1] = "…" break end
        lines[#lines + 1] = "• " .. v.baslik
    end
    UIManager:show(ConfirmBox:new{
        text = (#vols == 1 and "Bir kitabının yeni sürümü var:" or #vols .. " kitabının yeni sürümü var:")
            .. "\n\n" .. table.concat(lines, "\n")
            .. "\n\nİlerlemen ve notların korunur. Sonra yapmak istersen: kapağında ok simgesi olan "
            .. "kitaba uzun bas, \"eptran: yeni sürümü indir\".",
        ok_text = #vols == 1 and "Güncelle" or "Göster",
        cancel_text = "Sonra",
        ok_callback = function()
            if #vols > 1 then return self:checkUpdates() end
            NetworkMgr:runWhenOnline(function() self:download(vols[1], Shelf.changed) end)
        end,
    })
end

--- Eklentinin yeni sürümü çıktıysa (koreader/version.json) söyler; güncellenmezse aynı sürümü
--- en çok günde bir kez hatırlatır.
function Eptran:checkPluginVersion(manual)
    local data = getJson(lib.VERSION_URL)
    local latest = type(data) == "table" and data.surum or nil
    if type(latest) ~= "string" then
        if manual then notify("Sürüm bilgisi alınamadı.") end
        return
    end
    if lib.versionNewer(latest, lib.PLUGIN_VERSION) then
        local since = os.time() - (tonumber(self.settings:readSetting("notified_at")) or 0)
        if manual or self.settings:readSetting("notified_version") ~= latest
                or since < 0 or since >= 24 * 60 * 60 then
            self.settings:saveSetting("notified_version", latest)
            self.settings:saveSetting("notified_at", os.time())
            self.settings:flush()
            local note = type(data["not"]) == "string" and ("\n\n" .. data["not"]) or ""
            UIManager:show(ConfirmBox:new{
                text = T("eptran eklentisinin yeni sürümü çıktı: %1 (sende %2).%3\n\n"
                    .. "Şimdi güncellensin mi? Mevcut sürüm yedeklenir; sorun olursa menüden geri "
                    .. "dönebilirsin.", latest, lib.PLUGIN_VERSION, note),
                ok_text = "Güncelle",
                cancel_text = "Sonra",
                ok_callback = function()
                    NetworkMgr:runWhenOnline(function() self:selfUpdate(latest) end)
                end,
            })
        end
    elseif manual then
        notify(T("Eklenti güncel (%1).", lib.PLUGIN_VERSION), 3)
    end
end

local MANUAL_UPDATE = "Elle güncelleme: sitedeki KOReader bölümünden yeni zip'i indirip eski "
    .. "eptran.koplugin klasörünün üzerine kopyala, KOReader'ı yeniden başlat."

local function askRestart(text)
    if UIManager.askForRestart then
        UIManager:askForRestart(text)
    else
        UIManager:show(InfoMessage:new{ text = text .. "\n\nKOReader'ı kapatıp yeniden aç." })
    end
end

--- Eklentiyi Release'teki son sürüme günceller (bkz. eptranupdate.lua). expected: beklenen sürüm.
function Eptran:selfUpdate(expected)
    local plugin_dir = self.path
    if type(plugin_dir) ~= "string" or not fileExists(plugin_dir .. "/main.lua") then
        UIManager:show(InfoMessage:new{ text = "Eklenti klasörü bulunamadı.\n\n" .. MANUAL_UPDATE })
        return
    end
    local parent = plugin_dir:match("^(.*)/[^/]+$")
    local cache = DataStorage:getDataDir() .. "/cache"
    if lfs.attributes(cache, "mode") ~= "directory" then util.makePath(cache) end
    local zip = cache .. "/eptran.koplugin.zip"
    local version, err = withMessage("eptran eklentisi güncelleniyor…", function()
        os.remove(zip)
        local ok, e = request{ url = Update.ZIP_URL, file = zip, block = 15, total = 120 }
        if not ok then return nil, "indirilemedi: " .. tostring(e) end
        local files, ferr
        local has_arc, Archiver = pcall(require, "ffi/archiver")
        if has_arc and type(Archiver) == "table" and Archiver.Reader then
            files, ferr = Update.readZipArchiver(zip, Archiver)
        else
            local okd, Device = pcall(require, "device")
            if okd and Device and Device.unpackArchive then
                files, ferr = Update.readZipUnpack(zip, function(a, d) return Device:unpackArchive(a, d) end,
                    parent .. "/" .. Update.STAGING)
            else
                ferr = "bu KOReader sürümünde zip açılamıyor"
            end
        end
        os.remove(zip)
        if not files then return nil, ferr end
        local v, verr = Update.validate(files, expected, loadstring or load)
        if not v then return nil, verr end
        local oki, ierr = Update.install(plugin_dir, files)
        if not oki then return nil, ierr end
        return v
    end)
    if not version then
        UIManager:show(InfoMessage:new{
            text = T("Güncellenemedi: %1\n\n%2", err or "?", MANUAL_UPDATE),
        })
        return
    end
    askRestart(T("eptran eklentisi %1 sürümüne güncellendi. Yeni sürüm KOReader yeniden "
        .. "başlatılınca (ya da kapatılıp açılınca) devreye girer.", version))
end

--- Yedekteki önceki sürüme döner.
function Eptran:rollbackPlugin()
    UIManager:show(ConfirmBox:new{
        text = "eptran eklentisinin bir önceki sürümüne dönülsün mü?",
        ok_text = "Geri dön",
        ok_callback = function()
            local ok, err = Update.restore(self.path)
            if not ok then
                notify(T("Geri dönülemedi: %1", err or "?"))
                return
            end
            askRestart("Önceki sürüm geri yüklendi. KOReader yeniden başlatılınca (ya da kapatılıp "
                .. "açılınca) devreye girer.")
        end,
    })
end

-- ---------------------------------------------------------------------------
-- İndirme ve açma
-- ---------------------------------------------------------------------------

function Eptran:openBook(path)
    if self.ui.document then
        if self.ui.document.file == path then
            self.ui:reloadDocument()
        else
            self.ui:switchDocument(path)
        end
    else
        require("apps/reader/readerui"):showReader(path)
    end
end

--[[
Cildi indirir. after(): kayıt güncellendikten sonra (menü yenileme vb.).
opts.on_done(path): verilirse "şimdi açılsın mı?" sorulmaz, doğrudan bu çağrılır
(Bookshelf rafı indirince kitabı kendisi açar).
]]
function Eptran:download(vol, after, opts)
    local dir = self:downloadDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        util.makePath(dir)
    end
    -- Cihazdaki cilt (başka adla ya da başka klasörde olsa da) yerinde güncellenir: KOReader'ın
    -- yan dosyası (ilerleme, notlar) dosya yoluna bağlı, yeni bir kopya onları kaybettirirdi.
    local known = self:books()[vol.slug]
    local path = (known and fileExists(known.path)) and known.path
        or (dir .. "/" .. vol.slug .. "_tr.epub")
    local part = path .. ".part"
    -- Eldeki Release bilgisi yarım saatlik olabilir; o arada epub yenilendiyse boyutu tutmaz ve
    -- indirme "eksik" sanılırdı. Değişmediyse sunucu 304 der, bir şey inmez.
    if Shelf.fetchReleases then pcall(Shelf.fetchReleases, self) end
    local release = self.release_map and self.release_map[vol.slug]
    local ok, err = withProgress(T("İndiriliyor: %1", vol.baslik), release and release.size, function(report)
        local okr, e = request{ url = (release and release.url) or vol.epub, file = part,
                                block = 30, total = 900, progress = report }
        if not okr then return false, e end
        local size = lfs.attributes(part, "size")
        if not size or size == 0 then return false, "boş dosya" end
        if release and release.size and release.size ~= size then
            return false, T("eksik indirme (%1/%2 bayt)", size, release.size)
        end
        return true
    end)
    if not ok then
        os.remove(part)
        notify(T("İndirilemedi: %1", err or "?"))
        return
    end
    -- Açık dosyanın üzerine bile güvenle yazılır: yeni dosya atomik olarak yer değiştirir.
    os.remove(path)
    local renamed, rerr = os.rename(part, path)
    if not renamed then
        notify(T("Dosya taşınamadı: %1", tostring(rerr)))
        return
    end
    self:saveBook(vol.slug, {
        path = path,
        updated_at = release and release.updated_at or nil,
        size = lfs.attributes(path, "size"),
    })
    if after then after() end
    if opts and opts.on_done then
        opts.on_done(path)
        return
    end
    UIManager:show(ConfirmBox:new{
        text = T("%1 indirildi.\n\n%2\n\nŞimdi açılsın mı?", vol.baslik, path),
        ok_text = "Aç",
        cancel_text = "Sonra",
        ok_callback = function()
            self:closeMenus()
            self:openBook(path)
        end,
    })
end

-- ---------------------------------------------------------------------------
-- Menüler
-- ---------------------------------------------------------------------------

--- Katalog: önce bu oturumda yüklenen, yoksa önbellekteki (ağa çıkmadan).
function Eptran:cachedSeries()
    if Shelf.series then return Shelf.series end
    local cache = self.settings:readSetting("catalog_cache")
    Shelf.series = cache and lib.parseCatalog(cache) or nil
    return Shelf.series
end

--[[
Kitabın sonuna gelince (KOReader'ın "EndOfBook" olayı) aynı serinin sıradaki cildini önerir:
cihazdaysa açmayı, değilse indirmeyi. Her cilt için yalnızca BİR KEZ sorar (son sayfada ileri
basmak olayı tekrar tekrar gönderir). Olayı tüketmez: KOReader'ın kendi kitap sonu davranışı
(durum penceresi, sonraki dosya...) aynen sürer, öneri onun ardından gelir.
]]
function Eptran:onEndOfBook()
    local slug = self:currentSlug()
    if not slug then return end
    local asked = self.settings:readSetting("next_asked") or {}
    if asked[slug] then return end
    local series = self:cachedSeries()
    local vol = lib.nextVolume(series, slug)
    -- Sıradaki cilt henüz yayımlanmadıysa ama çevirisi bekliyorsa durumunu söyle (bir kez).
    local waiting = not vol and lib.nextPending(series, self:cachedPending(), slug)
    if not vol and not waiting then return end
    asked[slug] = true
    self.settings:saveSetting("next_asked", asked)
    self.settings:flush()
    if waiting then
        UIManager:scheduleIn(0.5, function()
            UIManager:show(InfoMessage:new{
                text = T("Bu cildi bitirdin. Sıradaki cilt (%1) henüz yayımlanmadı.\n\n%2",
                         lib.volumeLabel(waiting.slug), lib.pendingText(waiting)),
            })
        end)
        return
    end
    UIManager:scheduleIn(0.5, function() self:offerVolume(vol, true) end)
end

--- Sıradaki cildi aç ya da indir (kitap sonu önerisi ve menüdeki "Sıradaki cilt").
function Eptran:offerVolume(vol, finished)
    local label = lib.volumeLabel(vol.slug) .. " — " .. vol.baslik
    local lead = finished and "Bu cildi bitirdin. " or ""
    local info = self:books()[vol.slug]
    if info and fileExists(info.path) then
        UIManager:show(ConfirmBox:new{
            text = T("%1Sıradaki cilt cihazda: %2\n\nAçılsın mı?", lead, label),
            ok_text = "Aç",
            cancel_text = "Sonra",
            ok_callback = function() self:openBook(info.path) end,
        })
        return
    end
    local release = self.release_map and self.release_map[vol.slug]
    local size = release and release.size and T(" (~%1 MB)", math.floor(release.size / 1048576 + 0.5)) or ""
    UIManager:show(ConfirmBox:new{
        text = T("%1Sıradaki cilt: %2%3\n\nİndirilsin mi?", lead, label, size),
        ok_text = "İndir",
        cancel_text = "Sonra",
        ok_callback = function()
            NetworkMgr:runWhenOnline(function() self:download(vol, Shelf.changed) end)
        end,
    })
end

function Eptran:closeMenus()
    for _, m in ipairs(self.open_menus or {}) do UIManager:close(m) end
    self.open_menus = {}
end

function Eptran:showList(title, items)
    local menu
    menu = Menu:new{
        title = title,
        item_table = items,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuChoice = function(_, item)
            if item.callback then item.callback() end
        end,
        close_callback = function()
            UIManager:close(menu)
        end,
    }
    self.open_menus = self.open_menus or {}
    table.insert(self.open_menus, menu)
    UIManager:show(menu)
    return menu
end

function Eptran:volumeItems(series)
    local books = self:books()
    local items = {}
    for _, vol in ipairs(series.ciltler) do
        local info = books[vol.slug]
        local state = lib.volumeState(info, self.release_map and self.release_map[vol.slug],
                                      info and fileExists(info.path))
        items[#items + 1] = {
            text = lib.volumeLabel(vol.slug) .. " — " .. vol.baslik,
            mandatory = lib.STATE_LABEL[state],
            callback = function() self:onVolume(vol, state, series) end,
            cilt = tonumber(vol.slug:match("(%d+)$")),
        }
    end
    for _, p in ipairs(lib.pendingOfSeries(self:cachedPending(), series, self:cachedSeries())) do
        items[#items + 1] = self:pendingItem(p)
        items[#items].cilt = lib.pendingVolume(p)
    end
    -- Bekleyenler sona yığılmasın, raftaki gibi kendi sırasında dursun (table.sort kararlı değil).
    for i, it in ipairs(items) do it.sira = i end
    table.sort(items, function(a, b)
        local x, y = a.cilt or math.huge, b.cilt or math.huge
        if x ~= y then return x < y end
        return a.sira < b.sira
    end)
    return items
end

function Eptran:pendingItem(p)
    return {
        text = lib.volumeLabel(p.slug) .. " — " .. p.baslik,
        mandatory = lib.pendingShort(p),
        callback = function() self:pendingDialog(p) end,
    }
end

function Eptran:onVolume(vol, state, series)
    local info = self:books()[vol.slug]
    local refresh = function()
        if self.volume_menu then
            self.volume_menu:switchItemTable(nil, self:volumeItems(series))
        end
    end
    local detail = vol.baslik
    if vol.bolum_sayisi then detail = detail .. T("\n%1 bölüm", vol.bolum_sayisi) end
    if vol.ozet then detail = detail .. "\n\n" .. vol.ozet end
    if state == "guncel" or state == "bilinmiyor" then
        UIManager:show(ConfirmBox:new{
            text = detail .. "\n\nCihazda var.",
            ok_text = "Aç",
            cancel_text = "Yeniden indir",
            ok_callback = function()
                self:closeMenus()
                self:openBook(info.path)
            end,
            cancel_callback = function()
                NetworkMgr:runWhenOnline(function() self:download(vol, refresh) end)
            end,
        })
    elseif state == "guncelleme" then
        UIManager:show(ConfirmBox:new{
            text = detail .. "\n\nBu cildin daha yeni bir sürümü var (okuyucu düzeltmeleri). "
                .. "Okuma konumun ve notların korunur.",
            ok_text = "Güncelle",
            cancel_text = "Eskisini aç",
            ok_callback = function()
                NetworkMgr:runWhenOnline(function() self:download(vol, refresh) end)
            end,
            cancel_callback = function()
                self:closeMenus()
                self:openBook(info.path)
            end,
        })
    else
        local release = self.release_map and self.release_map[vol.slug]
        local size = release and release.size and T("\n~%1 MB", math.floor(release.size / 1048576 + 0.5)) or ""
        UIManager:show(ConfirmBox:new{
            text = detail .. size .. "\n\nİndirilsin mi?",
            ok_text = "İndir",
            ok_callback = function()
                NetworkMgr:runWhenOnline(function() self:download(vol, refresh) end)
            end,
        })
    end
end

--- Bookshelf rafında uzun basınca: ayrıntı (bölüm sayısı, özet, durum) ve indirme.
function Eptran:volumeDialog(vol, opts)
    local info = self:books()[vol.slug]
    local here = info and fileExists(info.path)
    local state = lib.volumeState(info, self.release_map and self.release_map[vol.slug], here)
    local detail = vol.baslik
    if vol.bolum_sayisi then detail = detail .. T("\n%1 bölüm", vol.bolum_sayisi) end
    if vol.ozet then detail = detail .. "\n\n" .. vol.ozet end
    local release = self.release_map and self.release_map[vol.slug]
    local size = release and release.size and T(" (~%1 MB)", math.floor(release.size / 1048576 + 0.5)) or ""
    local ok_text, question
    if state == "yok" then
        ok_text, question = "İndir", "Cihazda yok. İndirilsin mi?" .. size
    elseif state == "guncelleme" then
        ok_text, question = "Güncelle", "Daha yeni bir sürümü var (okur düzeltmeleri). Okuma konumun korunur."
    else
        ok_text, question = "Yeniden indir", "Cihazda var."
    end
    UIManager:show(ConfirmBox:new{
        text = detail .. "\n\n" .. question,
        ok_text = ok_text,
        cancel_text = "Kapat",
        ok_callback = function()
            if opts and opts.on_download and state == "yok" then
                opts.on_download()
            else
                NetworkMgr:runWhenOnline(function() self:download(vol, Shelf.changed) end)
            end
        end,
    })
end

--- Son yarım saatte yenilenmişse liste ağa çıkmadan, eldeki kopyayla açılır (force: yine de yenile).
function Eptran:showLibrary(force)
    local series = self:cachedSeries()
    if not force and Shelf.isFresh(self) then
        self.release_map = self.release_map or self.settings:readSetting("release_cache") or {}
        self:showSeriesList(series)
        return
    end
    NetworkMgr:runWhenOnline(function()
        local fresh, err = withMessage("eptran kütüphanesi yükleniyor…", function()
            return self:fetchCatalog()
        end)
        if not fresh then
            notify(T("Kütüphane alınamadı: %1", err or "?"))
            return
        end
        self:showSeriesList(fresh)
    end)
end

function Eptran:showSeriesList(series)
    if #series == 0 then
        notify("Kütüphanede henüz kitap yok.")
        return
    end
    -- Eklentiden önce ya da başka yoldan indirilmiş ciltler de "cihazda" görünsün.
    Shelf.adopt(series, false, self)
    -- Seriler tek çatı altında: önce seri listesi (cilt sayısı ve en son cilt), dokununca
    -- o serinin ciltleri doğal sırayla açılır (sitedeki akordiyonla aynı düzen).
    local function showSeries(s)
        self.volume_menu = self:showList(s.ad, self:volumeItems(s))
    end
    local books = self:books()
    local items = {}
    for _, s in ipairs(series) do
        local updates = 0
        for _, vol in ipairs(s.ciltler) do
            local info = books[vol.slug]
            if info and fileExists(info.path) and lib.volumeState(info,
                    self.release_map and self.release_map[vol.slug], true) == "guncelleme" then
                updates = updates + 1
            end
        end
        items[#items + 1] = {
            text = s.ad,
            mandatory = updates > 0 and (lib.seriesSummary(s) .. " · " .. updates .. " güncelleme")
                or lib.seriesSummary(s),
            callback = function() showSeries(s) end,
        }
    end
    -- Çevirisi bekleyenler (sıradakiler ve çevirisi sürenler), sıra numarasıyla.
    local pending = lib.visiblePending(self:cachedPending(), series)
    if #pending > 0 then
        items[#items + 1] = {
            text = "Çevirisi bekleyenler",
            mandatory = #pending .. " kitap",
            callback = function()
                local rows = {}
                for _, p in ipairs(pending) do
                    rows[#rows + 1] = {
                        text = p.baslik,
                        mandatory = lib.pendingShort(p),
                        callback = function() self:pendingDialog(p) end,
                    }
                end
                self:showList("Çevirisi bekleyenler", rows)
            end,
        }
    end
    items[#items + 1] = {
        text = "Listeyi yenile",
        mandatory = lib.agoText(os.time() - Shelf.lastRefresh(self)),
        callback = function()
            self:closeMenus()
            self:showLibrary(true)
        end,
    }
    self:showList("eptran kütüphanesi", items)
end

function Eptran:checkUpdates()
    Shelf.adopt(self:cachedSeries(), false, self)
    local books = self:books()
    if next(books) == nil then
        notify("Henüz eptran'dan indirilmiş kitap yok.")
        return
    end
    NetworkMgr:runWhenOnline(function()
        local series, err = withMessage("Güncellemeler denetleniyor…", function()
            return self:fetchCatalog()
        end)
        if not series then
            notify(T("Denetlenemedi: %1", err or "?"))
            return
        end
        if not self.release_map or next(self.release_map) == nil then
            notify("Release bilgisi alınamadı (GitHub kotası dolmuş olabilir), biraz sonra tekrar dene.")
            return
        end
        -- Taze katalog ve Release bilgisiyle bir kez daha: sürümü bilinmeyen dosya boyutundan tanınır.
        if Shelf.adopt(series, false, self) then books = self:books() end
        local items = {}
        for _, s in ipairs(series) do
            for _, vol in ipairs(s.ciltler) do
                local info = books[vol.slug]
                if info and fileExists(info.path)
                        and lib.volumeState(info, self.release_map[vol.slug], true) == "guncelleme" then
                    items[#items + 1] = {
                        text = vol.baslik,
                        mandatory = "güncelle",
                        callback = function()
                            self:download(vol, function()
                                if self.update_menu then
                                    self.update_menu:switchItemTable(nil, {})
                                end
                            end)
                        end,
                    }
                end
            end
        end
        if #items == 0 then
            notify("İndirdiğin bütün ciltler güncel.", 3)
            return
        end
        self.update_menu = self:showList(T("Güncellemeler (%1)", #items), items)
    end)
end

function Eptran:addToMainMenu(menu_items)
    menu_items.eptran = {
        text = "eptran",
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = "Kütüphane",
                keep_menu_open = false,
                callback = function() self:showLibrary() end,
            },
            {
                text = "Güncellemeleri denetle",
                callback = function() self:checkUpdates() end,
            },
            {
                text = "Sıradaki cilt",
                enabled_func = function()
                    return lib.nextVolume(self:cachedSeries(), self:currentSlug()) ~= nil
                end,
                callback = function()
                    local vol = lib.nextVolume(self:cachedSeries(), self:currentSlug())
                    if vol then self:offerVolume(vol, false) end
                end,
            },
            {
                text = "Önceki ciltte ne oldu?",
                enabled_func = function() return self:previousSummary() ~= nil end,
                callback = function() self:showPreviousSummary() end,
            },
            {
                text_func = function()
                    local n = self:countSuggestions("gonderilecek")
                    return n > 0 and T("Önerilerim (%1 gönderilecek)", n) or "Önerilerim"
                end,
                callback = function() self:showSuggestions() end,
            },
            {
                text = "Düzeltme önermek için",
                keep_menu_open = true,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = "eptran'dan indirdiğin bir kitapta düzeltmek istediğin kelimeyi ya da "
                            .. "cümleyi seç (tek paragraf içinde), açılan menüde \"Düzeltme öner "
                            .. "(eptran)\"e dokun.\n\nÖneriler incelendikten sonra kütüphaneye girer "
                            .. "ve güncellenen epub \"Güncellemeleri denetle\"de görünür.",
                    })
                end,
            },
            {
                text_func = function() return T("Eklenti sürümü: %1 (güncellemeyi denetle)", lib.PLUGIN_VERSION) end,
                keep_menu_open = true,
                callback = function()
                    NetworkMgr:runWhenOnline(function() self:checkPluginVersion(true) end)
                end,
            },
            {
                text = "Eklentinin önceki sürümüne dön",
                enabled_func = function() return Update.hasBackup(self.path) end,
                callback = function() self:rollbackPlugin() end,
            },
            {
                text = "Ayarlar",
                sub_item_table = {
                    {
                        text = "\"Bu kimdi?\" okuduğum cildin tanımını da göstersin",
                        checked_func = function() return self:whoUsesCurrent() end,
                        callback = function()
                            self.settings:saveSetting("kim_bu_cilt", not self:whoUsesCurrent())
                            self.settings:flush()
                        end,
                    },
                    {
                        text = "Yeni cilde başlarken öncekini hatırlatmayı öner",
                        checked_func = function() return self:remindEnabled() end,
                        callback = function()
                            self.settings:saveSetting("hatirlat", not self:remindEnabled())
                            self.settings:flush()
                        end,
                    },
                    {
                        text = "Sıradaki cildi önceden indir (Wi-Fi'de)",
                        checked_func = function() return self:prefetchEnabled() end,
                        callback = function()
                            self.settings:saveSetting("onceden_indir", not self:prefetchEnabled())
                            self.settings:flush()
                        end,
                    },
                    {
                        text_func = function() return T("İndirme klasörü: %1", self:downloadDir()) end,
                        keep_menu_open = true,
                        callback = function(touchmenu)
                            require("ui/downloadmgr"):new{
                                onConfirm = function(path)
                                    self.settings:saveSetting("download_dir", path)
                                    self.settings:flush()
                                    if touchmenu then touchmenu:updateItems() end
                                end,
                            }:chooseDir(self:downloadDir())
                        end,
                    },
                    {
                        text_func = function() return T("Site: %1", self:webBase()) end,
                        keep_menu_open = true,
                        callback = function(touchmenu)
                            local dlg
                            dlg = InputDialog:new{
                                title = "eptran site adresi",
                                input = self:webBase(),
                                buttons = {{
                                    { text = "Vazgeç", id = "close",
                                      callback = function() UIManager:close(dlg) end },
                                    { text = "Varsayılan", callback = function()
                                        self.settings:delSetting("web_base")
                                        self.settings:flush()
                                        UIManager:close(dlg)
                                        if touchmenu then touchmenu:updateItems() end
                                    end },
                                    { text = "Kaydet", is_enter_default = true, callback = function()
                                        local v = lib.trim(dlg:getInputText())
                                        if v:match("^https://[%w%.%-]+") then
                                            self.settings:saveSetting("web_base", v)
                                            self.settings:flush()
                                        end
                                        UIManager:close(dlg)
                                        if touchmenu then touchmenu:updateItems() end
                                    end },
                                }},
                            }
                            UIManager:show(dlg)
                            dlg:onShowKeyboard()
                        end,
                    },
                },
            },
        },
    }
end

-- ---------------------------------------------------------------------------
-- Düzeltme önerisi
-- ---------------------------------------------------------------------------

--[[
Öneri kutusu. KOReader'da sil tuşuna basılı tutmak imleçten satır başına kadar siler
(virtualkeyboard.lua: basılı tutma -> delToStartOfLine). Öneri kutusu tek satır olduğu için bu,
seçilen metnin tamamı demekti; burada basılı tutmak yalnızca imlecin solundaki kelimeyi siler.
Dokunmak bir harf, sola kaydırmak bir kelime siler; ikisi KOReader'daki gibi kalır.
]]
local SuggestInputText = InputText:extend{}

function SuggestInputText:delToStartOfLine()
    if self.delWord then
        return self:delWord(true)
    end
    return self:delChar() -- delWord'ü olmayan eski KOReader
end

function Eptran:chapterOf(pos)
    local toc = self.ui.toc
    if not toc or pos == nil then return nil end
    toc:fillToc()
    local idx = toc:getTocIndexByPage(pos)
    if not idx then return nil end
    return lib.chapterIndexFromToc(toc.toc, idx)
end

function Eptran:contextOf(text, sel)
    local ok, before, after = pcall(function()
        return self.ui.document:getSelectedWordContext(text, 8, sel.pos0, sel.pos1)
    end)
    if not ok then return "", "" end
    return before or "", after or ""
end

function Eptran:startSuggestion(hl)
    local sel = hl.selected_text
    local slug = self:currentSlug()
    if not sel or not sel.text or not slug then return end
    local text = util.cleanupSelectedText(sel.text)
    local chapter_index, chapter_title = self:chapterOf(sel.pos0)
    local before, after = self:contextOf(text, sel)
    hl:onClose()
    pcall(function() hl:clear() end)

    if lib.utf8Len(text) > lib.MAX_SELECTED then
        notify("Seçim çok uzun, daha kısa bir kısım seç.")
        return
    end
    if not chapter_index then
        notify("Bu metnin hangi bölümde olduğu bulunamadı.")
        return
    end

    local dlg
    local function send(note)
        local payload, err = lib.buildSuggestion{
            slug = slug, chapterIndex = chapter_index, selected = text,
            suggested = dlg:getInputText(), before = before, after = after, note = note,
        }
        if not payload then
            notify(err)
            return
        end
        UIManager:close(dlg)
        self:submitSuggestion(payload, chapter_title)
    end

    dlg = InputDialog:new{
        title = "Düzeltme öner",
        description = T("%1\n\nSeçilen: %2", chapter_title or "", text),
        input = text,
        allow_newline = false,
        inputtext_class = SuggestInputText,
        buttons = {
            {
                { text = "Vazgeç", id = "close", callback = function() UIManager:close(dlg) end },
                -- Kutuyu seçilen metne geri döndürür (yanlışlıkla silinirse).
                { text = "Sıfırla", callback = function() dlg:setInputText(text, nil, false) end },
            },
            {
                { text = "Gönder: yazım", callback = function() send("typo") end },
                { text = "Gönder: bağlam", callback = function() send("baglam") end },
                { text = "Gönder: diğer", callback = function() send("diger") end },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function Eptran:onCloseWidget()
    if self.ui.highlight and self.ui.highlight.removeFromHighlightDialog then
        self.ui.highlight:removeFromHighlightDialog(HIGHLIGHT_KEY)
        self.ui.highlight:removeFromHighlightDialog(Reader.WHO_KEY)
    end
    if self.ui.removeFileDialogButtons then
        self.ui:removeFileDialogButtons(FILE_BUTTON_KEY)
    end
end

Reader.attach(Eptran, {
    request = request, json = json, notify = notify, withMessage = withMessage, fileExists = fileExists,
    ConfirmBox = ConfirmBox, Shelf = Shelf, makePath = util.makePath,
})

return Eptran
