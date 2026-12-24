--[[
eptran KOReader eklentisinin okurken yaptıkları (eklenti 1.7.0). main.lua'daki Eptran'a eklenir.

  Önerilerim          Gönderilen düzeltmeler ayarlarda ("oneriler") tutulur. Ağ yoksa öneri orada
                      bekler, bağlantı gelince gönderilir; sonra durumu siteden sorulur.
  Önceden indirme     Cildin sonuna yaklaşınca sıradaki yayımlanmış cilt Wi-Fi'de, ayrı bir süreçte
                      (okumayı kesmeden) iner.
  Bu kimdi?           Seçilen ad için: bu cildin ve öncekinin özetindeki tanım (ozet.json, karakterler)
                      ve bu ciltte OKUNAN YERE KADAR geçtiği yerler. Sonraki ciltlere hiç bakılmaz.
]]

local UIManager = require("ui/uimanager")
local NetworkMgr = require("ui/network/manager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local lib = require("eptranlib")

local M = {
    PREFETCH_AT = 0.9,
    POLL_EVERY = 10,
    POLL_MAX = 120,      -- 20 dakika
    WHO_KEY = "13_eptran_kim",
    sending = false,     -- eklentinin birden çok örneği olabilir: kuyruğu aynı anda biri gönderir
    job = nil,           -- süren önceden indirme
}

local function connected()
    local ok, c = pcall(NetworkMgr.isConnected, NetworkMgr)
    return ok and c and true or false
end

--- Wi-Fi'de miyiz. Android'de KOReader mobil veriyi de "bağlı" sayar; türü ayrıca sorulur.
local function onWifi()
    if not connected() then return false end
    local okd, Device = pcall(require, "device")
    if okd and type(Device) == "table" and Device.isAndroid and Device:isAndroid() then
        local ok, wifi = pcall(function()
            local _, kind = require("android").getNetworkInfo()
            return tonumber(kind) == tonumber(require("ffi").C.ANETWORK_WIFI)
        end)
        return ok and wifi or false
    end
    return true
end
M.onWifi = onWifi

function M.attach(Eptran, h)
    local request, json, notify, withMessage, fileExists =
        h.request, h.json, h.notify, h.withMessage, h.fileExists

    -- -----------------------------------------------------------------------
    -- Önerilerim
    -- -----------------------------------------------------------------------

    function Eptran:suggestions()
        local list = self.settings:readSetting("oneriler")
        return type(list) == "table" and list or {}
    end

    function Eptran:saveSuggestions(list)
        self.settings:saveSetting("oneriler", lib.trimSuggestions(list))
        self.settings:flush()
    end

    function Eptran:countSuggestions(status)
        local n = 0
        for _, o in ipairs(self:suggestions()) do if o.durum == status then n = n + 1 end end
        return n
    end

    --- Tek öneriyi gönderir ve kaydını günceller. Döner: "gonderildi", "sonra" (ağ/sunucu
    --- sorunu: sırada kalır) ya da "hata" (kabul edilmedi: yeniden denenmez).
    function Eptran:postSuggestion(o)
        local ok, body, code = request{
            url = self:webBase() .. "/api/suggestions",
            method = "POST",
            body = json.encode(o.istek),
            headers = { ["Content-Type"] = "application/json", Accept = "application/json" },
            block = 10, total = 30,
        }
        if ok then
            local okd, data = pcall(json.decode, body)
            o.id = okd and type(data) == "table" and type(data.id) == "string" and data.id or nil
            o.durum, o.istek, o.hata = "pending", nil, nil
            return "gonderildi"
        end
        if not code or code == 408 or code == 429 or code >= 500 then return "sonra" end
        o.durum, o.istek, o.hata = "hata", nil, tostring(body)
        return "hata"
    end

    --- Bekleyen önerileri sırayla gönderir; ilk ağ sorununda durur.
    function Eptran:sendQueued()
        if M.sending or not connected() or self:countSuggestions("gonderilecek") == 0 then return 0 end
        M.sending = true
        local sent, failed = 0, 0
        local ok, err = pcall(function()
            local list = self:suggestions()
            for _, o in ipairs(list) do
                if o.durum == "gonderilecek" then
                    local res = self:postSuggestion(o)
                    if res == "sonra" then break end
                    if res == "hata" then failed = failed + 1 else sent = sent + 1 end
                    self:saveSuggestions(list)
                end
            end
        end)
        M.sending = false
        if not ok then logger.warn("eptran: öneriler gönderilemedi:", err) end
        if sent > 0 then notify("Bekleyen " .. sent .. " önerin gönderildi ✓", 3) end
        if failed > 0 then notify(failed .. " önerin gönderilemedi. Nedeni \"Önerilerim\"de.", 5) end
        return sent
    end

    function Eptran:submitSuggestion(payload, chapter_title)
        local o = {
            durum = "gonderilecek", istek = payload, zaman = os.time(), slug = payload.sourceKey,
            bolum = chapter_title, once = payload.selectedText, sonra = payload.suggestedText,
        }
        local list = self:suggestions()
        table.insert(list, 1, o)
        -- Önce kaydet: gönderirken uygulama kapanırsa öneri kaybolmasın.
        self:saveSuggestions(list)
        local res = "sonra"
        if connected() then
            res = withMessage("Gönderiliyor…", function() return self:postSuggestion(o) end) or "sonra"
            self:saveSuggestions(list)
        end
        if res == "gonderildi" then
            notify("Gönderildi, teşekkürler ✓", 3)
            self:sendQueued()
        elseif res == "hata" then
            notify("Gönderilemedi: " .. (o.hata or "?"))
        else
            notify("Şu an gönderilemiyor. Önerin kaydedildi, bağlantı gelince kendiliğinden gidecek.")
        end
    end

    --- Gönderilmiş önerilerin durumunu siteden sorar. Döner: yeni birleşen, yeni reddedilen sayısı.
    function Eptran:refreshSuggestions()
        local list, ids = self:suggestions(), {}
        for _, o in ipairs(list) do
            if o.id and (o.durum == "pending" or o.durum == "pr_open") and #ids < 50 then ids[#ids + 1] = o.id end
        end
        if #ids == 0 then return 0, 0 end
        local rows = self:getJson(self:webBase() .. "/api/suggestions/status?ids=" .. table.concat(ids, ","))
        if type(rows) ~= "table" then return nil end
        local by_id = {}
        for _, r in ipairs(rows) do if type(r) == "table" and r.id then by_id[r.id] = r.status end end
        local merged, rejected, changed = 0, 0, false
        for _, o in ipairs(list) do
            local s = o.id and by_id[o.id]
            if s and s ~= o.durum and lib.SUGGESTION_LABEL[s] then
                o.durum, changed = s, true
                if s == "merged" then merged = merged + 1 elseif s == "rejected" then rejected = rejected + 1 end
            end
        end
        if changed then self:saveSuggestions(list) end
        return merged, rejected
    end

    --- Raf yenilenirken arka planda: bekleyenleri gönder, durumları sor, sonuçlananı bir kez söyle.
    function Eptran:backgroundSync()
        self:sendQueued()
        local merged, rejected = self:refreshSuggestions()
        local parts = {}
        if (merged or 0) > 0 then parts[#parts + 1] = merged .. " önerin kütüphaneye girdi ✓" end
        if (rejected or 0) > 0 then parts[#parts + 1] = rejected .. " önerin kabul edilmedi." end
        if #parts > 0 then notify(table.concat(parts, "\n"), 4) end
    end

    function Eptran:showSuggestions()
        if connected() and #self:suggestions() > 0 then
            withMessage("Öneriler denetleniyor…", function()
                self:sendQueued()
                self:refreshSuggestions()
            end)
        end
        local list = self:suggestions()
        if #list == 0 then
            notify("Bu cihazdan henüz öneri göndermedin.\n\nEklentinin 1.7.0'dan önceki sürümleriyle ya da "
                .. "siteden gönderdiklerin burada görünmez.")
            return
        end
        local rows = {}
        for _, o in ipairs(list) do
            rows[#rows + 1] = {
                text = (o.once or "") .. " → " .. (o.sonra or ""),
                mandatory = lib.SUGGESTION_LABEL[o.durum] or o.durum,
                callback = function() self:suggestionDialog(o) end,
            }
        end
        self:showList("Önerilerim", rows)
    end

    function Eptran:suggestionDialog(o)
        local text = lib.volumeLabel(o.slug) .. (o.bolum and (" · " .. o.bolum) or "")
            .. "\n" .. os.date("%d.%m.%Y %H:%M", o.zaman or 0)
            .. "\n\nÖnce: " .. (o.once or "") .. "\nSonra: " .. (o.sonra or "")
            .. "\n\nDurum: " .. (lib.SUGGESTION_LABEL[o.durum] or tostring(o.durum))
            .. (o.hata and ("\n" .. o.hata) or "")
        if o.durum ~= "gonderilecek" and o.durum ~= "hata" then
            notify(text)
            return
        end
        UIManager:show(h.ConfirmBox:new{
            text = text, ok_text = "Sil", cancel_text = "Kapat",
            ok_callback = function()
                local list = self:suggestions()
                for i, x in ipairs(list) do if x == o then table.remove(list, i) break end end
                self:saveSuggestions(list)
                self:closeMenus()
            end,
        })
    end

    function Eptran:onNetworkConnected() self:sendQueuedSoon(2) end
    function Eptran:onResume() self:sendQueuedSoon(5) end

    function Eptran:sendQueuedSoon(delay)
        if self:countSuggestions("gonderilecek") == 0 then return end
        UIManager:scheduleIn(delay, function() self:sendQueued() end)
    end

    -- -----------------------------------------------------------------------
    -- Yeni cilt bildirimi
    -- -----------------------------------------------------------------------

    function Eptran:notifyNewVolumes(vols)
        local lines = {}
        for i, v in ipairs(vols) do
            if i > 8 then lines[#lines + 1] = "…" break end
            lines[#lines + 1] = "• " .. v.baslik
        end
        UIManager:show(h.ConfirmBox:new{
            text = (#vols == 1 and "Yeni cilt yayımlandı:" or #vols .. " yeni cilt yayımlandı:")
                .. "\n\n" .. table.concat(lines, "\n"),
            ok_text = #vols == 1 and "İndir" or "Göster",
            cancel_text = "Sonra",
            ok_callback = function()
                if #vols > 1 then return self:showLibrary() end
                NetworkMgr:runWhenOnline(function() self:download(vols[1], h.Shelf.changed) end)
            end,
        })
    end

    -- -----------------------------------------------------------------------
    -- Sıradaki cildi önceden indirme
    -- -----------------------------------------------------------------------

    function Eptran:prefetchEnabled()
        return self.settings:readSetting("onceden_indir") ~= false
    end

    function Eptran:onPageUpdate(pageno)
        if self._prefetch_done or type(pageno) ~= "number" then return end
        local doc = self.ui and self.ui.document
        if not doc then return end
        if self._prefetch_slug == nil then self._prefetch_slug = self:currentSlug() or false end
        if not self._prefetch_slug then self._prefetch_done = true return end
        local ok, pages = pcall(doc.getPageCount, doc)
        if not ok or not pages or pages < 1 or pageno / pages < M.PREFETCH_AT then return end
        self._prefetch_done = true
        UIManager:scheduleIn(3, function()
            local okp, err = pcall(self.prefetchNext, self, self._prefetch_slug)
            if not okp then logger.warn("eptran: önceden indirilemedi:", err) end
        end)
    end

    --- Döner: indirme başladı mı.
    function Eptran:prefetchNext(slug)
        if M.job or not self:prefetchEnabled() or not onWifi() then return false end
        local vol = lib.nextVolume(self:cachedSeries(), slug)
        if not vol then return false end
        local info = self:books()[vol.slug]
        local dir = self:downloadDir()
        local path = dir .. "/" .. vol.slug .. "_tr.epub"
        if (info and fileExists(info.path)) or fileExists(path) then return false end
        local release = (self.release_map or self.settings:readSetting("release_cache") or {})[vol.slug]
        local part, ready = path .. ".arka", path .. ".hazir"

        local function finish()
            M.job = nil
            if not fileExists(ready) then os.remove(part) return end
            -- Bu arada elle indirilmişse o kalır.
            if fileExists(path) then os.remove(ready) return end
            if not os.rename(ready, path) then return end
            local size = lfs.attributes(path, "size")
            -- Kitap kapanmış olabilir: kaydı eklentinin o anki örneği yazar.
            local p = h.Shelf.plugin or self
            p:saveBook(vol.slug, {
                path = path, size = size,
                updated_at = release and release.size == size and release.updated_at or nil,
            })
            h.Shelf.changed()
        end
        -- Önceki denemede inmiş ama uygulama kapandığı için yerine konmamış dosya.
        if fileExists(ready) then finish() return true end

        local okf, ffiutil = pcall(require, "ffi/util")
        if not (okf and type(ffiutil) == "table" and ffiutil.runInSubProcess and ffiutil.isSubProcessDone) then
            return false
        end
        if lfs.attributes(dir, "mode") ~= "directory" then h.makePath(dir) end
        local pid = ffiutil.runInSubProcess(function()
            os.remove(part)
            local ok = request{ url = (release and release.url) or vol.epub, file = part, block = 30, total = 900 }
            if ok and (lfs.attributes(part, "size") or 0) > 0 then os.rename(part, ready) else os.remove(part) end
        end)
        if not pid then return false end
        M.job = { pid = pid, slug = vol.slug }
        local polls = 0
        local function poll()
            polls = polls + 1
            if ffiutil.isSubProcessDone(pid) then finish() return end
            if polls >= M.POLL_MAX then
                pcall(ffiutil.terminateSubProcess, pid)
                M.job = nil
                return
            end
            UIManager:scheduleIn(M.POLL_EVERY, poll)
        end
        UIManager:scheduleIn(M.POLL_EVERY, poll)
        return true
    end

    -- -----------------------------------------------------------------------
    -- Bu kimdi?
    -- -----------------------------------------------------------------------

    --- Seçim menüsüne ve (tek kelime seçilince açılan) sözlük penceresine düğme ekler.
    function Eptran:registerWho()
        local function usable(text)
            return self:currentSlug() ~= nil and self.ui.document.findAllText ~= nil
                and lib.cleanName(text) ~= nil
        end
        if self.ui.highlight and self.ui.highlight.addToHighlightDialog then
            self.ui.highlight:addToHighlightDialog(M.WHO_KEY, function(this)
                return {
                    text = "Bu kimdi? (eptran)",
                    show_in_highlight_dialog_func = function()
                        return this.selected_text ~= nil and usable(this.selected_text.text)
                    end,
                    callback = function()
                        local text = this.selected_text.text
                        this:onClose()
                        pcall(function() this:clear() end)
                        self:whoIs(text)
                    end,
                }
            end)
        end
        local dict = self.ui.dictionary
        if dict and dict.addToDictButtons then
            dict:addToDictButtons{
                id = "eptran_kim",
                text = "Bu kimdi? (eptran)",
                conditional = true,
                show_func = function(popup) return not popup.is_wiki and usable(popup.word) end,
                callback = function(popup)
                    local text = popup.word
                    popup:onClose()
                    self:whoIs(text)
                end,
            }
        end
    end

    --- Bu ciltte, okunan sayfaya kadar geçtiği yerler: { { sayfa, bolum, metin }, ... }
    function Eptran:mentionsSoFar(name)
        local doc = self.ui.document
        local here = doc:getCurrentPage()
        local out = {}
        for _, item in ipairs(doc:findAllText(name, false, 12, 5000, false) or {}) do
            if lib.isWholeName(item.matched_word_prefix, item.matched_word_suffix) then
                local page = doc:getPageFromXPointer(item.start)
                if page and page <= here then
                    local bolum
                    if self.ui.toc then bolum = self.ui.toc:getTocTitleByPage(item.start) end
                    out[#out + 1] = {
                        sayfa = page, bolum = bolum ~= "" and bolum or nil,
                        metin = lib.joinContext(item),
                    }
                end
            end
        end
        return out
    end

    function Eptran:whoUsesCurrent()
        return self.settings:readSetting("kim_bu_cilt") ~= false
    end

    function Eptran:whoIs(raw)
        local name = lib.cleanName(raw)
        local slug = self:currentSlug()
        if not (name and slug) then return end
        local text = withMessage("Bakılıyor…", function()
            local series = self:cachedSeries()
            local prior = lib.priorCharacters(series, slug, name, function(s)
                return self.settings:readSetting("karakter_" .. s)
            end, self:whoUsesCurrent())
            local seen = self:mentionsSoFar(name)
            local first = name:match("^%S+")
            if #seen == 0 and first ~= name and not lib.isTitle(first) then seen = self:mentionsSoFar(first) end
            return lib.whoText(prior, seen)
        end)
        if not text then notify("Bakılamadı.") return end
        UIManager:show(require("ui/widget/textviewer"):new{ title = name, text = text })
    end
end

return M
