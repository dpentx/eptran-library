--[[
eptran KOReader eklentisinin okurken yaptıkları (eklenti 1.7.0). main.lua'daki Eptran'a eklenir.

  Önerilerim          Gönderilen düzeltmeler ayarlarda ("oneriler") tutulur. Ağ yoksa öneri orada
                      bekler, bağlantı gelince gönderilir; sonra durumu siteden sorulur.
  Önceden indirme     Cildin sonuna yaklaşınca sıradaki yayımlanmış cilt Wi-Fi'de, ayrı bir süreçte
                      (okumayı kesmeden) iner.
  Önceki ciltte…      Bir cilde ilk kez başlarken önceki cildin özetini hatırlatmayı önerir; menüden de
                      açılır. Özetler kütüphanedeki ozet.json'dan gelir.
  Bu kimdi?           Seçilen ad için: bu cildin ve öncekinin özetindeki tanım (ozet.json, karakterler)
                      ve bu ciltte OKUNAN YERE KADAR geçtiği yerler. Sonraki ciltlere hiç bakılmaz.
]]

local UIManager = require("ui/uimanager")
local NetworkMgr = require("ui/network/manager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Bg = require("eptranbg")
local lib = require("eptranlib")

local M = {
    PREFETCH_AT = 0.9,
    POLL_EVERY = 10,
    POLL_MAX = 120,      -- 20 dakika
    WHO_KEY = "13_eptran_kim",
    START_AT = 0.03,     -- kitabın ilk %3'ü "başlangıç" sayılır
    RECENT_DAYS = 3,     -- önceki cilt bu kadar yakında okunduysa hatırlatma önerilmez
    CONTEXT = 12,        -- "Bu kimdi?" alıntısında adın iki yanındaki en çok kelime
    SEND_MAX = 10,       -- bir arka plan işinde en çok bu kadar öneri gönderilir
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

    --- Öneriyi tanıtan metin: aynı istek iki süreçte de aynı adla bulunsun (bkz. Bg.wrap).
    local function idOf(o)
        return table.concat({ "ONERI", tostring(o.zaman), tostring(o.slug), tostring(o.once), tostring(o.sonra) }, "\n")
    end

    --- Tek öneriyi gönderir ve kaydını günceller. Döner: "gonderildi", "sonra" (ağ/sunucu sorunu:
    --- sırada kalır), "hata" (kabul edilmedi: yeniden denenmez) ya da "yeni" (iş başladıktan sonra
    --- eklenmiş, bu turda gönderilmedi).
    function Eptran:postSuggestion(o)
        local ok, body, code = request{
            key = idOf(o),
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
        if body == Bg.NOT_FETCHED then return "yeni" end
        if not code or code == 408 or code == 429 or code >= 500 then return "sonra" end
        o.durum, o.istek, o.hata = "hata", nil, tostring(body)
        return "hata"
    end

    --- Bekleyen önerileri gönderir (Bg.run'ın içinde); ilk ağ sorununda durur. Bir turda en çok SEND_MAX:
    --- KOReader tam o sırada kapanırsa sonucu işlenemeyenler bir daha gönderilir, az olsunlar.
    --- Döner: { gonderildi, hata = kaç tane, durdu, results = { [idOf] = sonuç } }.
    function Eptran:postQueued()
        local list = self:suggestions()
        local r = { gonderildi = 0, hata = 0, durdu = false, results = {} }
        for _, o in ipairs(list) do
            if o.durum == "gonderilecek" then
                local id = idOf(o)
                local res = self:postSuggestion(o)
                r.results[id] = res
                if res == "sonra" then r.durdu = true break end
                if res ~= "yeni" then r[res] = r[res] + 1 end
                if r.gonderildi + r.hata >= M.SEND_MAX then break end
            end
        end
        if r.gonderildi + r.hata > 0 then self:saveSuggestions(list) end
        return r
    end

    --- Bekleyen önerileri arkada gönderir. after(sonuç): bitince (bkz. postQueued; iş hiç çalışamadıysa
    --- nil). Verilmezse sonuç kısaca söylenir, ağ sorunu söylenmez. Döner: iş başladı mı.
    function Eptran:sendQueued(after)
        if M.sending or not connected() or self:countSuggestions("gonderilecek") == 0 then return false end
        M.sending = true
        Bg.run{
            plugin = self,
            max = 400,
            fetch = function(p) return p:postQueued() end,
            done = function(r, _, p)
                M.sending = false
                if after then
                    after(r)
                elseif r then
                    if r.gonderildi > 0 then p:toast("Bekleyen " .. r.gonderildi .. " önerin gönderildi ✓") end
                    if r.hata > 0 then notify(r.hata .. " önerin gönderilemedi. Nedeni \"Önerilerim\"de.", 5) end
                end
                -- Bu arada eklenenler ya da bir tura sığmayanlar.
                if r and not r.durdu and r.gonderildi + r.hata > 0 then p:sendQueued() end
            end,
        }
        return true
    end

    function Eptran:submitSuggestion(payload, chapter_title)
        local o = {
            durum = "gonderilecek", istek = payload, zaman = os.time(), slug = payload.sourceKey,
            bolum = chapter_title, once = payload.selectedText, sonra = payload.suggestedText,
        }
        local id = idOf(o)
        local list = self:suggestions()
        table.insert(list, 1, o)
        -- Önce kaydet: gönderirken uygulama kapanırsa öneri kaybolmasın.
        self:saveSuggestions(list)
        local later = "Şu an gönderilemiyor. Önerin kaydedildi, bağlantı gelince kendiliğinden gidecek."
        if not connected() then return notify(later) end
        self:toast("Önerin kaydedildi, gönderiliyor…")
        -- O sırada başka bir gönderme sürüyorsa bu öneri onun ardından gider.
        self:sendQueued(function(r)
            local res = r and r.results[id]
            if res == "gonderildi" then
                self:toast("Gönderildi, teşekkürler ✓")
            elseif res == "hata" then
                local why
                for _, x in ipairs(self:suggestions()) do if idOf(x) == id then why = x.hata break end end
                notify("Gönderilemedi: " .. (why or "nedeni \"Önerilerim\"de."))
            else
                notify(later)
            end
        end)
    end

    --- Gönderilmiş önerilerin durumunu siteden sorar (Bg.run'ın içinde). Döner: yeni birleşen, yeni
    --- reddedilen sayısı.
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

    --- Raf yenilenirken sonuçlanan öneriler bir kez söylenir.
    function Eptran:announceSuggestions(merged, rejected)
        local parts = {}
        if (merged or 0) > 0 then parts[#parts + 1] = merged .. " önerin kütüphaneye girdi ✓" end
        if (rejected or 0) > 0 then parts[#parts + 1] = rejected .. " önerin kabul edilmedi." end
        if #parts > 0 then notify(table.concat(parts, "\n"), 4) end
    end

    function Eptran:suggestionRows()
        local rows = {}
        for _, o in ipairs(self:suggestions()) do
            rows[#rows + 1] = {
                text = lib.diffText(o.once, o.sonra),
                mandatory = lib.SUGGESTION_LABEL[o.durum] or o.durum,
                callback = function() self:suggestionDialog(o) end,
            }
        end
        return rows
    end

    --- Liste hemen açılır; durumlar arkada sorulur, değişen satır yerinde tazelenir.
    function Eptran:showSuggestions()
        if #self:suggestions() == 0 then
            notify("Bu cihazdan henüz öneri göndermedin.\n\nEklentinin 1.7.0'dan önceki sürümleriyle ya da "
                .. "siteden gönderdiklerin burada görünmez.")
            return
        end
        local menu = self:showList("Önerilerim", self:suggestionRows())
        if not connected() then return end
        local function update()
            if h.isShown(menu) then menu:switchItemTable(nil, self:suggestionRows(), -1) end
        end
        local function askStatus()
            Bg.run{ plugin = self, fetch = function(p) return p:refreshSuggestions() end, done = update }
        end
        if not self:sendQueued(function() update() askStatus() end) then askStatus() end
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

    function Eptran:onNetworkConnected()
        self:sendQueuedSoon(2)
        -- Cildin sonuna gelindiğinde Wi-Fi kapalıysa (e-mürekkepli cihazlarda çoğu zaman öyle) şimdi iner.
        if self._prefetch_due then self:prefetchSoon(5) end
    end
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
                self:startDownload(vols[1])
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
        self._prefetch_done, self._prefetch_due = true, true
        self:prefetchSoon(3)
    end

    function Eptran:prefetchSoon(delay)
        UIManager:scheduleIn(delay, function()
            local ok, err = pcall(self.prefetchNext, self, self._prefetch_slug)
            if not ok then logger.warn("eptran: önceden indirilemedi:", err) end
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
            local ok, err = request{ url = (release and release.url) or vol.epub, file = part, block = 30, total = 900 }
            if ok and (lfs.attributes(part, "size") or 0) > 0 then os.rename(part, ready) return end
            os.remove(part)
            logger.info("eptran: sıradaki cilt önceden inemedi:", err)
        end)
        if not pid then return false end
        M.job = { pid = pid, slug = vol.slug }
        local polls = 0
        local function poll()
            polls = polls + 1
            local done = ffiutil.isSubProcessDone(pid)
            -- Dosya hazır ama süreç kapanamıyor (masaüstü KOReader 2026.03'te oluyor) ya da çok uzadı.
            if not done and (fileExists(ready) or polls >= M.POLL_MAX) then
                pcall(ffiutil.terminateSubProcess, pid)
                UIManager:scheduleIn(1, function() pcall(ffiutil.isSubProcessDone, pid) end) -- artığı toplanır
                done = true
            end
            if done then finish() return end
            UIManager:scheduleIn(M.POLL_EVERY, poll)
        end
        UIManager:scheduleIn(M.POLL_EVERY, poll)
        return true
    end

    -- -----------------------------------------------------------------------
    -- Bu kimdi?
    -- -----------------------------------------------------------------------

    --- Bu metin için "Bu kimdi?" gösterilsin mi (yalnızca eptran kitabında).
    function Eptran:whoUsable(text)
        return self:currentSlug() ~= nil and self.ui.document.findAllText ~= nil
            and lib.cleanName(text) ~= nil
    end

    --- Seçim menüsüne ve (tek kelime seçilince açılan) sözlük penceresine düğme ekler.
    function Eptran:registerWho()
        if self.ui.highlight and self.ui.highlight.addToHighlightDialog then
            self.ui.highlight:addToHighlightDialog(M.WHO_KEY, function(this)
                return {
                    text = "Bu kimdi? (eptran)",
                    show_in_highlight_dialog_func = function()
                        return this.selected_text ~= nil and self:whoUsable(this.selected_text.text)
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
                show_func = function(popup) return not popup.is_wiki and self:whoUsable(popup.word) end,
                callback = function(popup) self:whoFromDict(popup) end,
            }
        end
    end

    function Eptran:whoFromDict(popup)
        local text = popup.word
        popup:onClose()
        self:whoIs(text)
    end

    --- KOReader'ın addToDictButtons'tan önceki sürümleri (2026.03 gibi) sözlük penceresinin
    --- düğmelerini bu olayla gönderir.
    function Eptran:onDictButtonsReady(popup, buttons)
        local dict = self.ui.dictionary
        if (dict and dict.addToDictButtons) or popup.is_wiki or not self:whoUsable(popup.word) then return end
        table.insert(buttons, {
            { id = "eptran_kim", text = "Bu kimdi? (eptran)", callback = function() self:whoFromDict(popup) end },
        })
    end

    --- Bulunan yerin çevresi (iki yanda en çok CONTEXT kelime). Bölümün dışına (başlık, önceki bölümün
    --- sonu, içindekiler) ve okunan sayfanın (here) ötesine taşmaz.
    function Eptran:around(item, here)
        local doc = self.ui.document
        local bolum = item.start:match("DocFragment%[%d+%]")
        local function yuru(at, adim)
            for _ = 1, M.CONTEXT do
                local yeni = doc[adim](doc, at)
                if not yeni or yeni == at or yeni:match("DocFragment%[%d+%]") ~= bolum or not lib.isBodyText(yeni)
                        or doc:getPageFromXPointer(yeni) > here then
                    return at, false
                end
                at = yeni
            end
            return at, true
        end
        local bas, kesik = yuru(item.start, "getPrevVisibleWordStart")
        -- Kelimenin hemen önündeki açılış tırnağı da alınır.
        local once = doc:getPrevVisibleChar(bas)
        if once and lib.OPENING[doc:getTextFromXPointers(once, bas) or ""] then bas = once end
        local metin = doc:getTextFromXPointers(bas, (yuru(item["end"], "getNextVisibleWordEnd"))) or ""
        return (kesik and "…" or "") .. lib.trim((metin:gsub("%s+", " "))) .. "…"
    end

    --- Bu ciltte, okunan sayfaya kadar geçtiği yerler: { { sayfa, bolum, metin }, ... }. Bölüm adı ve
    --- çevresi yalnızca gösterilecekler için doldurulur (sık geçen adda yüzlerce kez aranmasın).
    function Eptran:mentionsSoFar(name)
        local doc = self.ui.document
        local here = doc:getCurrentPage()
        local out = {}
        for _, item in ipairs(doc:findAllText(name, false, 0, 5000, false) or {}) do
            if lib.isWholeName(item.matched_word_prefix, item.matched_word_suffix)
                    and lib.isBodyText(item.start) then
                local page = doc:getPageFromXPointer(item.start)
                -- Sonuçlar kitap sırasıyla gelir: okunan yer geçilince kalanına bakmak gerekmez.
                if page and page > here then break end
                if page then out[#out + 1] = { sayfa = page, item = item } end
            end
        end
        local shown, last = lib.pickMentions(out, 3)
        if last then shown[#shown + 1] = last end
        for _, m in ipairs(shown) do
            m.metin = self:around(m.item, here)
            local bolum = self.ui.toc and self.ui.toc:getTocTitleByPage(m.item.start)
            m.bolum = bolum ~= "" and bolum or nil
        end
        return out
    end

    function Eptran:summaryOf(slug)
        local o = self.settings:readSetting("ozet_" .. tostring(slug))
        return type(o) == "table" and o or nil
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
                local o = self:summaryOf(s)
                return o and o.karakterler
            end, self:whoUsesCurrent())
            local seen = self:mentionsSoFar(name)
            local first = name:match("^%S+")
            if #seen == 0 and first ~= name and not lib.isTitle(first) then seen = self:mentionsSoFar(first) end
            local doc = self.ui.document
            local pages = doc.getPageCount and doc:getPageCount() or 0
            return lib.whoText(prior, seen, pages > 0 and doc:getCurrentPage() / pages < 0.5)
        end)
        if not text then notify("Bakılamadı.") return end
        UIManager:show(require("ui/widget/textviewer"):new{ title = name, text = text })
    end

    -- -----------------------------------------------------------------------
    -- Önceki ciltte ne oldu?
    -- -----------------------------------------------------------------------

    function Eptran:previousSummary()
        local slug = self:currentSlug()
        if not slug then return nil end
        return lib.previousSummary(self:cachedSeries(), slug, function(s) return self:summaryOf(s) end)
    end

    function Eptran:showPreviousSummary()
        local prev = self:previousSummary()
        if not prev then notify("Bu ciltten önceki bir cildin özeti yok.") return end
        UIManager:show(require("ui/widget/textviewer"):new{
            title = "Cilt " .. prev.cilt .. ": ne olmuştu?", text = lib.summaryText(prev),
        })
    end

    function Eptran:remindEnabled()
        return self.settings:readSetting("hatirlat") ~= false
    end

    --- Kitabın yan dosyası (ilerlemesi) son RECENT_DAYS günde değişmiş mi: önceki cilt daha yeni okundu.
    local function readRecently(path)
        if not path then return false end
        local ok, at = pcall(function()
            local DocSettings = require("docsettings")
            local f = DocSettings:findSidecarFile(path)
            return f and lfs.attributes(f, "modification")
        end)
        return ok and at and os.time() - at < M.RECENT_DAYS * 24 * 60 * 60 or false
    end

    --- Bir cilde ilk kez başlarken, cilt başına bir kez.
    function Eptran:offerReminder()
        local slug = self:currentSlug()
        if not slug or not self:remindEnabled() then return end
        local told = self.settings:readSetting("hatirlatilan")
        if type(told) ~= "table" then told = {} end
        if told[slug] then return end
        local doc = self.ui.document
        local page, pages = doc:getCurrentPage(), doc:getPageCount()
        -- Ortasından açılan (önceden başlanmış) kitapta sorulmaz, bir daha da sorulmaz.
        local starting = pages and pages > 0 and page / pages <= M.START_AT
        local prev = starting and self:previousSummary() or nil
        if starting and not prev then return end -- özetler henüz inmemiş olabilir: sonra yeniden bakılır
        told[slug] = true
        self.settings:saveSetting("hatirlatilan", told)
        self.settings:flush()
        if not prev then return end
        local info = self:books()[prev.slug]
        if readRecently(info and info.path) then return end
        UIManager:show(h.ConfirmBox:new{
            text = lib.volumeLabel(slug) .. " başlıyor. Önce Cilt " .. prev.cilt
                .. " kısaca hatırlatılsın mı?\n\nSonra da açabilirsin: eptran menüsünde \"Önceki ciltte ne oldu?\".",
            ok_text = "Hatırlat",
            cancel_text = "Gerek yok",
            ok_callback = function() self:showPreviousSummary() end,
        })
    end

    function Eptran:onReaderReady()
        UIManager:scheduleIn(1.5, function()
            if not (self.ui and self.ui.document) then return end -- bu arada kapatılmış
            local ok, err = pcall(self.offerReminder, self)
            if not ok then logger.warn("eptran: hatırlatma açılamadı:", err) end
        end)
    end
end

return M
