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
local Bg = require("eptranbg")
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
    self.release_map = self.settings:readSetting("release_cache")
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
            self:startDownload(vol)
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
HTTP isteği; yönlendirmeleri (GitHub Release -> nesne deposu) elle izler. Yanıt gelene kadar bekletir:
arayüzde doğrudan değil, Bg.run içinde ve aşağıdaki "request" adıyla çağrılır.
opts: url, method, body (string), headers, file (indirme yolu), block, total, progress (inen bayt),
key (aynı adrese giden istekleri ayırmak için, bkz. Bg.wrap).
Döner: true, gövde (file yoksa) | false, hata metni, HTTP kodu (sunucuya ulaşıldıysa).
]]
local function httpRequest(opts)
    local url = opts.url
    local gave_up = Bg.gaveUp(url)
    if gave_up then return false, gave_up end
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
            local err = "bağlantı hatası: " .. tostring(code)
            Bg.reached(url, err)
            return false, err
        end
        Bg.reached(url)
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

local request = Bg.wrap(httpRequest, function(opts)
    return opts.key or ((opts.method or "GET") .. " " .. opts.url)
end)

--- etag verilirse yalnızca değişmişse indirir (değişmemişse nil, lib.NOT_MODIFIED).
--- Döner: veri, hata, yeni etag. (JSON ayrı süreçte çözülür, arayüze hazır tablo gelir.)
local getJson = Bg.wrap(function(url, etag)
    local ok, body, new_etag = httpRequest{ url = url,
        headers = { Accept = "application/json", ["If-None-Match"] = etag } }
    if not ok then return nil, body end
    local okd, data = pcall(json.decode, body)
    if not okd or type(data) ~= "table" then return nil, "geçersiz JSON" end
    return lib.cleanJson(data), nil, new_etag
end, function(url) return "JSON " .. url end)

--- Wi-Fi kapalıysa KOReader açmayı önerir, bağlanınca f çalışır. runWhenOnline'dan kaçınılır: o her
--- seferinde bir alan adı sorar ve yanıtını arayüzü dondurarak bekler. İnternet yoksa bunu iş söyler.
local function whenConnected(f)
    return (NetworkMgr.runWhenConnected or NetworkMgr.runWhenOnline)(NetworkMgr, f)
end

--- Uzun süren işi bilgi kutusu göstererek çalıştırır (arayüzü bekletir; internet işleri için değil).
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

--- Arka plandaki iş sürerken duran bilgi kutusu; dokununca kapanır, iş sürer. Döner: kutuyu kapatan
--- işlev. O da kullanıcı kutuyu kendisi kapatmışsa true döndürür: sonucu beklemiyor demektir.
local function busy(text)
    local dismissed = false
    local msg = InfoMessage:new{ text = text, dismiss_callback = function() dismissed = true end }
    UIManager:show(msg)
    UIManager:forceRePaint()
    return function()
        if dismissed then return true end
        msg.dismiss_callback = nil
        UIManager:close(msg)
        return false
    end
end

--[[
İndirme penceresi. Boyut biliniyorsa ilerleme çubuğu; bilinmiyorsa ya da KOReader'da çubuk penceresi yoksa
(eski sürüm) bilgi kutusu. Dokununca on_tap çağrılır. Döner: { report = function(inen_bayt), close }.
]]
local function progressWindow(title, size, on_tap)
    local function tappable(w)
        w.onTapClose = function() on_tap() return true end
        w.onAnyKeyPressed = w.onTapClose
        return w
    end
    size = tonumber(size)
    local has_bar, ProgressbarDialog = pcall(require, "ui/widget/progressbardialog")
    if has_bar and type(ProgressbarDialog) == "table" and size and size > 0 then
        -- E-mürekkepte her çizim ekranı yorar; LCD'de daha sık çizilir.
        local okd, Device = pcall(require, "device")
        local eink = not okd or type(Device) ~= "table" or not Device.hasEinkScreen or Device:hasEinkScreen()
        local okb, dlg = pcall(function()
            local d = tappable(ProgressbarDialog:new{
                title = title,
                subtitle = string.format("%.1f MB · seçenekler için dokun", size / 1024 / 1024),
                progress_max = size,
                refresh_time_seconds = eink and 2 or 0.3,
            })
            d:show()
            UIManager:forceRePaint()
            return d
        end)
        if okb then
            return {
                report = function(done) dlg:reportProgress(math.min(done, size)) end,
                close = function() pcall(dlg.close, dlg) end,
            }
        end
        logger.warn("eptran: ilerleme çubuğu açılamadı:", dlg)
    end
    local msg = tappable(InfoMessage:new{ text = title })
    UIManager:show(msg)
    UIManager:forceRePaint()
    return { report = function() end, close = function() UIManager:close(msg) end }
end

local function notify(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

--- Ekranın üstünde, dokunuşu engellemeyen kısa bildirim: okurken gelen haberler araya girmesin.
function Eptran:toast(text)
    local ok, Notification = pcall(require, "ui/widget/notification")
    if not ok or type(Notification) ~= "table" then return notify(text, 3) end
    UIManager:show(Notification:new{ text = text, timeout = 3 })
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
        ok_text = #vols == 1 and "Güncelle" or "Hepsini güncelle",
        cancel_text = "Sonra",
        ok_callback = function()
            if #vols > 1 then return self:updateAll(vols) end
            self:startDownload(vols[1])
        end,
        other_buttons = #vols > 1 and { { { text = "Listeyi göster",
            callback = function() self:checkUpdates() end } } } or nil,
    })
end

--- Eklentinin son sürümü (koreader/version.json): { surum, not } ya da nil.
function Eptran:fetchVersion()
    return getJson(lib.VERSION_URL) or nil
end

--- Yeni sürüm çıktıysa söyler; güncellenmezse aynı sürümü en çok günde bir kez hatırlatır.
--- manual: menüden soruldu, sonuç her durumda söylenir.
function Eptran:offerVersion(data, manual)
    local latest = type(data) == "table" and data.surum or nil
    if type(latest) ~= "string" then
        if manual then notify("Sürüm bilgisi alınamadı.") end
        return
    end
    if not lib.versionNewer(latest, lib.PLUGIN_VERSION) then
        if manual then notify(T("Eklenti güncel (%1).", lib.PLUGIN_VERSION), 3) end
        return
    end
    local since = os.time() - (tonumber(self.settings:readSetting("notified_at")) or 0)
    if not manual and self.settings:readSetting("notified_version") == latest
            and since >= 0 and since < 24 * 60 * 60 then
        return
    end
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
            whenConnected(function() self:selfUpdate(latest) end)
        end,
    })
end

--- Menüdeki "Eklenti sürümü".
function Eptran:checkPluginVersion()
    local close = busy("Eklentinin sürümü denetleniyor…")
    Bg.run{
        plugin = self,
        fetch = function(p) return p:fetchVersion() end,
        done = function(data, _, p)
            if not close() then p:offerVersion(data, true) end
        end,
    }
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

--- İnen zip'i açar, doğrular, eskisini yedekleyip kurar. Döner: kurulan sürüm | nil, hata.
local function installZip(plugin_dir, zip, expected)
    local files, err
    local has_arc, Archiver = pcall(require, "ffi/archiver")
    if has_arc and type(Archiver) == "table" and Archiver.Reader then
        files, err = Update.readZipArchiver(zip, Archiver)
    else
        local okd, Device = pcall(require, "device")
        if okd and Device and Device.unpackArchive then
            files, err = Update.readZipUnpack(zip, function(a, d) return Device:unpackArchive(a, d) end,
                plugin_dir:match("^(.*)/[^/]+$") .. "/" .. Update.STAGING)
        else
            err = "bu KOReader sürümünde zip açılamıyor"
        end
    end
    if not files then return nil, err end
    local version, verr = Update.validate(files, expected, loadstring or load)
    if not version then return nil, verr end
    local ok, ierr = Update.install(plugin_dir, files)
    if not ok then return nil, ierr end
    return version
end

--- Eklentiyi Release'teki son sürüme günceller (bkz. eptranupdate.lua). expected: beklenen sürüm.
function Eptran:selfUpdate(expected)
    local plugin_dir = self.path
    if type(plugin_dir) ~= "string" or not fileExists(plugin_dir .. "/main.lua") then
        UIManager:show(InfoMessage:new{ text = "Eklenti klasörü bulunamadı.\n\n" .. MANUAL_UPDATE })
        return
    end
    local cache = DataStorage:getDataDir() .. "/cache"
    if lfs.attributes(cache, "mode") ~= "directory" then util.makePath(cache) end
    local zip = cache .. "/eptran.koplugin.zip"
    os.remove(zip)
    local close = busy("eptran eklentisi güncelleniyor…")
    Bg.run{
        plugin = self,
        fetch = function()
            return request{ url = Update.ZIP_URL, file = zip, block = 15, total = 120 }
        end,
        done = function(ok, err)
            local version
            if ok then
                local okp, v, e = pcall(installZip, plugin_dir, zip, expected)
                if okp then version, err = v, e else err = v end
            else
                err = "indirilemedi: " .. tostring(err)
            end
            os.remove(zip)
            close()
            if not version then
                UIManager:show(InfoMessage:new{
                    text = T("Güncellenemedi: %1\n\n%2", tostring(err or "?"), MANUAL_UPDATE),
                })
                return
            end
            askRestart(T("eptran eklentisi %1 sürümüne güncellendi. Yeni sürüm KOReader yeniden "
                .. "başlatılınca (ya da kapatılıp açılınca) devreye girer.", version))
        end,
    }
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

-- Süren indirmeler: slug -> penceresini (yeniden) gösteren işlev.
local downloads = {}

--- Ağ yoksa açmayı önerir, sonra indirir (bkz. download).
function Eptran:startDownload(vol, after, opts)
    whenConnected(function() self:download(vol, after, opts) end)
end

--[[
Cildi arkada indirir. Penceresine dokununca indirme durdurulabilir ya da pencere kapatılıp okumaya devam
edilebilir. after(): kayıt güncellendikten sonra (menü yenileme vb.). opts:
  on_done(path)  "şimdi açılsın mı?" yerine çağrılır (Bookshelf rafı indirince kitabı kendisi açar).
                 Pencere kapatılmışsa yine sorulur: okunan kitabın yerine birden başkası açılmasın.
  on_end(sonuç, hidden)  hiç sorulmaz, nasıl bittiği bildirilir: "tamam", "hata", "durdu"
  title, hidden  pencerenin başlığı; pencere hiç açılmasın
]]
function Eptran:download(vol, after, opts)
    opts = opts or {}
    local slug = vol.slug
    if downloads[slug] then return downloads[slug]() end
    local dir = self:downloadDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        util.makePath(dir)
    end
    -- Cihazdaki cilt (başka adla ya da başka klasörde olsa da) yerinde güncellenir: KOReader'ın
    -- yan dosyası (ilerleme, notlar) dosya yoluna bağlı, yeni bir kopya onları kaybettirirdi.
    local known = self:books()[slug]
    local path = (known and fileExists(known.path)) and known.path or (dir .. "/" .. slug .. "_tr.epub")
    local part = path .. ".part"
    os.remove(part) -- yarım kalmış eski indirme: çubuk onun boyutundan başlamasın
    local expected = self.release_map and self.release_map[slug]

    local window, question, job
    local function hide()
        if question then UIManager:close(question) end
        if window then window.close() end
        window, question = nil, nil
    end
    local function ask()
        question = ConfirmBox:new{
            text = T("%1 iniyor.\n\nArkada inerken okumaya devam edebilirsin; inince haber verilir.", vol.baslik),
            ok_text = "Arkada insin",
            cancel_text = "Bekle",
            ok_callback = function() question = nil hide() end,
            cancel_callback = function() question = nil end,
            other_buttons = { { { text = "İndirmeyi durdur", callback = function()
                question = nil
                if job then job.cancel() end
                downloads[slug] = nil
                hide()
                os.remove(part)
                if opts.on_end then opts.on_end("durdu") end
            end } } },
        }
        UIManager:show(question)
    end
    downloads[slug] = function()
        if not window then
            window = progressWindow(opts.title or T("İndiriliyor: %1", vol.baslik), expected and expected.size, ask)
        end
    end
    if not opts.hidden then downloads[slug]() end

    local function finished(ok, err, p)
        local hidden = window == nil
        downloads[slug] = nil
        hide()
        local release = p.release_map and p.release_map[slug]
        local size = lfs.attributes(part, "size") or 0
        if ok and size == 0 then
            ok, err = false, "boş dosya"
        elseif ok and release and release.size and release.size ~= size then
            ok, err = false, T("eksik indirme (%1/%2 bayt)", size, release.size)
        end
        if not ok then
            os.remove(part)
            notify(T("İndirilemedi: %1\n\n%2", vol.baslik, tostring(err or "?")))
            if opts.on_end then opts.on_end("hata", hidden) end
            return
        end
        -- Açık dosyanın üzerine bile güvenle yazılır: yeni dosya atomik olarak yer değiştirir.
        os.remove(path)
        local renamed, rerr = os.rename(part, path)
        if not renamed then
            notify(T("Dosya taşınamadı: %1", tostring(rerr)))
            if opts.on_end then opts.on_end("hata", hidden) end
            return
        end
        p:saveBook(slug, {
            path = path,
            updated_at = release and release.updated_at or nil,
            size = lfs.attributes(path, "size"),
        })
        Shelf.changed()
        if after then after() end
        if opts.on_end then return opts.on_end("tamam", hidden) end
        if opts.on_done and not hidden then return opts.on_done(path) end
        UIManager:show(ConfirmBox:new{
            text = T("%1 indirildi.\n\n%2\n\nŞimdi açılsın mı?", vol.baslik, path),
            ok_text = "Aç",
            cancel_text = "Sonra",
            ok_callback = function()
                p:closeMenus()
                p:openBook(path)
            end,
        })
    end

    job = Bg.run{
        plugin = self,
        max = 1800,
        tick = function()
            if window then window.report(lfs.attributes(part, "size") or 0) end
        end,
        fetch = function(p)
            -- Eldeki Release bilgisi yarım saatlik olabilir; o arada epub yenilendiyse boyutu tutmaz ve
            -- indirme "eksik" sanılırdı. Değişmediyse sunucu 304 der, bir şey inmez.
            pcall(Shelf.fetchReleases, p)
            local release = p.release_map and p.release_map[slug]
            return request{
                key = "EPUB " .. slug,
                url = (release and release.url) or vol.epub, file = part, block = 30, total = 900,
                progress = Bg.mode == "dogrudan" and window and window.report or nil,
            }
        end,
        done = finished,
    }
end

--- Ciltleri sırayla yeniden indirir; biri inemezse ya da durdurulursa kalanlara geçilmez.
function Eptran:updateAll(vols)
    local count = 0
    local function step(hidden)
        local vol = vols[count + 1]
        -- Bu arada kitap açılmış ya da kapanmış olabilir: eklentinin o anki örneğiyle sürer.
        local p = Shelf.plugin or self
        if not vol then
            local text = T("%1 cilt güncellendi ✓", count)
            if hidden then p:toast(text) else notify(text, 4) end
            return
        end
        p:download(vol, function() p:updateMenus() end, {
            title = T("Güncelleniyor (%1/%2): %3", count + 1, #vols, vol.baslik),
            hidden = hidden,
            on_end = function(result, was_hidden)
                if result == "tamam" then
                    count = count + 1
                    return step(was_hidden)
                end
                if count > 0 then notify(T("%1 ciltten %2 tanesi güncellendi.", #vols, count)) end
            end,
        })
    end
    whenConnected(step)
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
            self:startDownload(vol)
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
            callback = function() self:onVolume(vol, state) end,
            cilt = tonumber(vol.slug:match("(%d+)$")),
        }
    end
    for _, p in ipairs(lib.pendingOfSeries(self:cachedPending(), series,
                                           lib.withPendingSeries(self:cachedSeries(), self:cachedPending()))) do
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
        text = lib.pendingLabel(p) .. " — " .. p.baslik,
        mandatory = lib.pendingShort(p),
        callback = function() self:pendingDialog(p) end,
    }
end

function Eptran:onVolume(vol, state)
    local info = self:books()[vol.slug]
    local refresh = function() self:updateMenus() end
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
                self:startDownload(vol, refresh)
            end,
        })
    elseif state == "guncelleme" then
        UIManager:show(ConfirmBox:new{
            text = detail .. "\n\nBu cildin daha yeni bir sürümü var (okuyucu düzeltmeleri). "
                .. "Okuma konumun ve notların korunur.",
            ok_text = "Güncelle",
            cancel_text = "Eskisini aç",
            ok_callback = function()
                self:startDownload(vol, refresh)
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
                self:startDownload(vol, refresh)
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
                self:startDownload(vol)
            end
        end,
    })
end

local function isShown(menu)
    return menu ~= nil and UIManager.isWidgetShown ~= nil and UIManager:isWidgetShown(menu)
end

--- Açık kütüphane menülerini, bulunulan sayfayı bozmadan, eldeki son bilgiyle tazeler.
function Eptran:updateMenus()
    local series = self:cachedSeries()
    if not series then return end
    if isShown(self.library_menu) then
        self.library_menu:switchItemTable(nil, self:libraryItems(series), -1)
    end
    if isShown(self.volume_menu) then
        for _, s in ipairs(lib.withPendingSeries(series, self:cachedPending())) do
            if s.klasor == self.volume_series then
                self.volume_menu:switchItemTable(nil, self:volumeItems(s), -1)
            end
        end
    end
    if isShown(self.update_menu) then
        local rows = self:updateRows()
        if #rows == 0 then UIManager:close(self.update_menu) -- hepsi güncellendi
        else self.update_menu:switchItemTable(nil, rows, -1) end
    end
end

--[[
Kütüphane menüsü. Eldeki liste hemen açılır; yarım saatten eskiyse arkada yenilenir, açık menü yerinde
tazelenir. Liste hiç alınmamışsa ya da kullanıcı yenilemesini istediyse (force) sonuç bir bilgi kutusuyla
beklenir; kutuya dokunan beklemekten vazgeçer.
]]
function Eptran:showLibrary(force)
    local series = self:cachedSeries()
    self.release_map = self.release_map or self.settings:readSetting("release_cache")
    if series and not force then
        if not Shelf.isFresh(self) then
            Shelf.refresh{ quiet = true, on_lists = function() self:updateMenus() end }
        end
        self:showSeriesList(series)
        return
    end
    whenConnected(function()
        local close = busy("eptran kütüphanesi yükleniyor…")
        Shelf.refresh{ quiet = true, on_lists = function(ok, err)
            local dismissed = close()
            if not ok then
                if not dismissed then notify(T("Kütüphane alınamadı: %1", err or "?")) end
            elseif isShown(self.library_menu) then
                self:updateMenus()
            elseif not dismissed then
                self:showSeriesList(self:cachedSeries())
            end
        end }
    end)
end

function Eptran:showSeriesList(series)
    if #series == 0 then
        notify("Kütüphanede henüz kitap yok.")
        return
    end
    -- Eklentiden önce ya da başka yoldan indirilmiş ciltler de "cihazda" görünsün.
    Shelf.adopt(series, false, self)
    self.library_menu = self:showList("eptran kütüphanesi", self:libraryItems(series))
end

--- Seriler tek çatı altında: önce seri listesi (cilt sayısı ve en son cilt), dokununca o serinin
--- ciltleri doğal sırayla açılır (sitedeki akordiyonla aynı düzen).
function Eptran:libraryItems(series)
    local books = self:books()
    local items = {}
    -- Henüz yayımlanmış cildi olmayan serilerin (ör. ilk cildi çevrilen Monogatari) bekleyen ciltleri de
    -- kendi serilerinin altında toplansın.
    series = lib.withPendingSeries(series, self:cachedPending())
    for _, s in ipairs(series) do
        local updates = #lib.updates({ s }, books, self.release_map, fileExists)
        items[#items + 1] = {
            text = s.ad,
            mandatory = updates > 0 and (lib.seriesSummary(s) .. " · " .. updates .. " güncelleme")
                or lib.seriesSummary(s),
            callback = function()
                self.volume_series = s.klasor
                self.volume_menu = self:showList(s.ad, self:volumeItems(s))
            end,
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
        mandatory = Shelf.refreshing == "liste" and "yenileniyor…"
            or lib.agoText(os.time() - Shelf.lastRefresh(self)),
        callback = function() self:showLibrary(true) end,
    }
    return items
end

--- Yeni sürümü olan indirilmiş ciltler (menü satırları); birden çoksa başında "Hepsini güncelle".
function Eptran:updateRows()
    local vols = lib.updates(self:cachedSeries(), self:books(), self.release_map, fileExists)
    local rows, total = {}, 0
    for _, vol in ipairs(vols) do
        total = total + (tonumber(self.release_map[vol.slug].size) or 0)
        rows[#rows + 1] = {
            text = vol.baslik,
            mandatory = "güncelle",
            callback = function() self:startDownload(vol, function() self:updateMenus() end) end,
        }
    end
    if #vols > 1 then
        table.insert(rows, 1, {
            text = "Hepsini güncelle",
            mandatory = T("%1 cilt · ~%2 MB", #vols, math.floor(total / 1048576 + 0.5)),
            callback = function() self:updateAll(vols) end,
        })
    end
    return rows
end

function Eptran:checkUpdates()
    Shelf.adopt(self:cachedSeries(), false, self)
    if next(self:books()) == nil then
        notify("Henüz eptran'dan indirilmiş kitap yok.")
        return
    end
    whenConnected(function()
        local close = busy("Güncellemeler denetleniyor…")
        Shelf.refresh{ quiet = true, on_lists = function(ok, err)
            if close() then return end
            if not ok then
                notify(T("Denetlenemedi: %1", err or "?"))
                return
            end
            if not self.release_map or next(self.release_map) == nil then
                notify("Release bilgisi alınamadı (GitHub kotası dolmuş olabilir), biraz sonra tekrar dene.")
                return
            end
            -- Taze katalog ve Release bilgisiyle bir kez daha: sürümü bilinmeyen dosya boyutundan tanınır.
            Shelf.adopt(self:cachedSeries(), false, self)
            local rows = self:updateRows()
            if #rows == 0 then
                notify("İndirdiğin bütün ciltler güncel.", 3)
                return
            end
            Shelf.announceUpdates(self, true) -- listede görüldü: ayrıca haber verilmez
            self.update_menu = self:showList("Güncellemeler", rows)
        end }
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
                    whenConnected(function() self:checkPluginVersion() end)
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
    request = request, json = json, notify = notify, withMessage = withMessage,
    fileExists = fileExists, isShown = isShown, ConfirmBox = ConfirmBox, Shelf = Shelf, makePath = util.makePath,
})

return Eptran
