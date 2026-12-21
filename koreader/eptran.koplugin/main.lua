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

local USER_AGENT = "eptran-koreader/1.0"
local HIGHLIGHT_KEY = "13_eptran_suggest"

local Eptran = WidgetContainer:extend{
    name = "eptran",
    is_doc_only = false,
}

-- ---------------------------------------------------------------------------
-- Ayarlar
-- ---------------------------------------------------------------------------

function Eptran:init()
    self.settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/eptran.lua")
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
            if code < 200 or code >= 300 then
                local msg = body
                local ok, data = pcall(json.decode, body)
                if ok and type(data) == "table" and type(data.error) == "string" then msg = data.error end
                if type(msg) ~= "string" or #msg > 200 then msg = "" end
                return false, T("HTTP %1 %2", code, msg)
            end
            return true, body
        end
    end
    return false, "çok fazla yönlendirme"
end

local function getJson(url)
    local ok, body = request{ url = url, headers = { Accept = "application/json" } }
    if not ok then return nil, body end
    local okd, data = pcall(json.decode, body)
    if not okd or type(data) ~= "table" then return nil, "geçersiz JSON" end
    return data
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

local function notify(text, timeout)
    UIManager:show(InfoMessage:new{ text = text, timeout = timeout })
end

function Eptran:fetchCatalog()
    local data, err = getJson(lib.CATALOG_URL)
    if not data then return nil, err end
    local series, perr = lib.parseCatalog(data)
    if not series then return nil, perr end
    -- Release bilgisi (güncelleme kontrolü). Başarısızsa (ör. GitHub API kotası) katalog
    -- yine gösterilir, yalnızca "güncelleme var" işareti olmaz.
    local releases = getJson(lib.RELEASES_API)
    self.release_map = lib.releaseMap(releases)
    return series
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

function Eptran:download(vol, after)
    local dir = self:downloadDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        util.makePath(dir)
    end
    local path = dir .. "/" .. vol.slug .. "_tr.epub"
    local part = path .. ".part"
    local release = self.release_map and self.release_map[vol.slug]
    local ok, err = withMessage(T("İndiriliyor: %1…", vol.baslik), function()
        local okr, e = request{ url = (release and release.url) or vol.epub, file = part,
                                block = 30, total = 900 }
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
        }
    end
    return items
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

function Eptran:showLibrary()
    NetworkMgr:runWhenOnline(function()
        local series, err = withMessage("eptran kütüphanesi yükleniyor…", function()
            return self:fetchCatalog()
        end)
        if not series then
            notify(T("Kütüphane alınamadı: %1", err or "?"))
            return
        end
        if #series == 0 then
            notify("Kütüphanede henüz kitap yok.")
            return
        end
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
        self:showList("eptran kütüphanesi", items)
    end)
end

function Eptran:checkUpdates()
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
                text = "Ayarlar",
                sub_item_table = {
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
        NetworkMgr:runWhenOnline(function()
            local ok, res = withMessage("Gönderiliyor…", function()
                return request{
                    url = self:webBase() .. "/api/suggestions",
                    method = "POST",
                    body = json.encode(payload),
                    headers = { ["Content-Type"] = "application/json", Accept = "application/json" },
                }
            end)
            if ok then
                notify("Gönderildi, teşekkürler ✓", 3)
            else
                notify(T("Gönderilemedi: %1", res or "?"))
            end
        end)
    end

    dlg = InputDialog:new{
        title = "Düzeltme öner",
        description = T("%1\n\nSeçilen: %2", chapter_title or "", text),
        input = text,
        allow_newline = false,
        buttons = {
            {
                { text = "Vazgeç", id = "close", callback = function() UIManager:close(dlg) end },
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
    end
end

return Eptran
