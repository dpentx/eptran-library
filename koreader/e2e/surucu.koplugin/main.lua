--[[
Uçtan uca test sürücüsü. KOReader'ın içinde çalışır: SURUCU_SENARYO'daki dosyayı bir coroutine
olarak yürütür. Senaryo ekrana gerçek dokunuşlar gönderir (dokun, bas), ekrandaki yazıları okur
(yazilar, bul), bekler ve ekran görüntüsü alır. İstekler SURUCU_VEKIL'e çevrilir (bkz. vekil.py).
Sonuç SURUCU_SONUC dosyasına satır satır yazılır; hata olursa süreç 1 ile çıkar.
Yalnızca testte kurulur (bkz. calistir.py); kullanıcıya giden zip'te yoktur.
]]
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local time = require("ui/time")
local Screen = Device.screen

local Surucu = WidgetContainer:extend{ name = "surucu", is_doc_only = false }

local S = {}
_G.EPTRAN_E2E = _G.EPTRAN_E2E or { basladi = false }
local G = _G.EPTRAN_E2E

local function yaz(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    local fh = io.open(os.getenv("SURUCU_SONUC") or "/tmp/surucu.txt", "a")
    fh:write(table.concat(t, " "), "\n")
    fh:close()
end
S.yaz = yaz

-- Süreç açamayan cihaz: eklenti işini eskisi gibi doğrudan yapmalı.
if os.getenv("SURUCU_SURECSIZ") then
    require("ffi/util").runInSubProcess = function() return false, "deneme: süreç yok" end
end

-- KOReader'ın ilk açılışa özgü bildirimi (kitap bilgisi önbelleği) ekranı örtmesin.
if not UIManager._e2e_show then
    UIManager._e2e_show = UIManager.show
    local sus = require("gettext")("Book info cache database updated.")
    UIManager.show = function(self, w, ...)
        if type(w) == "table" and w.text == sus then return end
        return UIManager._e2e_show(self, w, ...)
    end
end

-- İstekleri aracıya çevir --------------------------------------------------------------------
local http = require("socket.http")
if not http._e2e then
    http._e2e = http.request
    local base = os.getenv("SURUCU_VEKIL")
    http.request = function(req, body)
        local url = type(req) == "table" and req.url or req
        local sema, kalan = tostring(url):match("^(https?)://(.*)$")
        if base and sema and not kalan:find("^127%.0%.0%.1") then
            local yeni = base .. "/" .. sema .. "/" .. kalan
            if type(req) == "table" then
                local kopya = {}
                for k, v in pairs(req) do kopya[k] = v end
                kopya.url = yeni
                req = kopya
            else
                req = yeni
            end
        end
        return http._e2e(req, body)
    end
end

--- Aracıya komut: S.vekil("kur", {cevrimdisi=true}), S.vekil("kayit")
function S.vekil(komut, veri)
    local json, ltn12 = require("json"), require("ltn12")
    local out = {}
    local body = veri and json.encode(veri) or nil
    http._e2e{
        url = os.getenv("SURUCU_VEKIL") .. "/_/" .. komut,
        method = komut == "kayit" and "GET" or "POST",
        headers = { ["Content-Length"] = body and tostring(#body) or "0" },
        source = body and ltn12.source.string(body) or nil,
        sink = ltn12.sink.table(out),
    }
    local ok, d = pcall(json.decode, table.concat(out))
    return ok and d or nil
end

--- Sunucuya giden istekler, tek metin: "200 main/catalog.json | 304 releases | ..."
function S.istekler()
    local out = {}
    for _, r in ipairs(S.vekil("kayit") or {}) do
        local u = r.u:gsub("^https?://[^/]+/", ""):gsub("%?.*$", ""):gsub("^dpentx/eptran%-library/", "")
            :gsub("^repos/dpentx/eptran%-library/", "")
        out[#out + 1] = math.floor(r.kod) .. " " .. u
    end
    return table.concat(out, " | ")
end

-- Ekranı okuma -------------------------------------------------------------------------------

local function gez(w, f, derin)
    if type(w) ~= "table" or derin > 40 then return end
    f(w)
    for i = 1, #w do gez(w[i], f, derin + 1) end
end

--- En üstteki pencereler (alttan üste): { widget, ad }
function S.pencereler()
    local out = {}
    for _, w in ipairs(UIManager._window_stack or {}) do out[#out + 1] = w.widget end
    return out
end

--- Bir pencerenin (yoksa hepsinin) görünen yazıları: { { yazi, widget, dimen } }
function S.yazilar(pencere)
    local out, gorulen = {}, {}
    local function topla(w)
        gez(w, function(x)
            local s = x.text
            if type(s) == "string" and s ~= "" and not gorulen[x] then
                gorulen[x] = true
                out[#out + 1] = { yazi = s, widget = x, dimen = x.dimen }
            end
            if type(x.title) == "string" and x.title ~= "" and not gorulen[x] then
                gorulen[x] = true
                out[#out + 1] = { yazi = x.title, widget = x, dimen = x.dimen }
            end
        end, 0)
    end
    if pencere then topla(pencere) else for _, p in ipairs(S.pencereler()) do topla(p) end end
    return out
end

--- Üstteki pencereden başlayarak yazısı eşleşen ilk widget (tam eşleşen, içerenden önce gelir).
function S.bul(yazi)
    local ps = S.pencereler()
    for i = #ps, 1, -1 do
        local ys, iceren = S.yazilar(ps[i]), nil
        for _, y in ipairs(ys) do
            if y.yazi == yazi then return y, ps[i] end
            if not iceren and y.yazi:find(yazi, 1, true) then iceren = y end
        end
        if iceren then return iceren, ps[i] end
    end
end

--- Üst pencerenin bütün yazıları tek metin (rapor ve arama için).
function S.ust()
    local ps = S.pencereler()
    local t = {}
    for _, y in ipairs(S.yazilar(ps[#ps])) do t[#t + 1] = y.yazi end
    return table.concat(t, "\n"), ps[#ps]
end

-- Ekrana dokunma -----------------------------------------------------------------------------

local function hareket(ges, x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = ges, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = time.now(),
    }))
end
function S.dokun(x, y) hareket("tap", x, y) S.bekle(0.3) end
function S.basili(x, y) hareket("hold", x, y) S.bekle(0.2) hareket("hold_release", x, y) S.bekle(0.3) end
function S.cek(x1, y1, x2, y2)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "swipe", direction = y2 > y1 and "south" or (y2 < y1 and "north" or (x2 < x1 and "west" or "east")),
        pos = Geom:new{ x = x1, y = y1, w = 0, h = 0 }, end_pos = Geom:new{ x = x2, y = y2, w = 0, h = 0 },
        distance = math.sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2), time = time.now(),
    }))
    S.bekle(0.3)
end

--- Metin seçer: başta basılı tut, sona kadar kaydır, bırak.
function S.sec(x1, y1, x2, y2)
    hareket("hold", x1, y1) S.bekle(0.2)
    for i = 1, 4 do hareket("hold_pan", x1 + (x2 - x1) * i / 4, y1 + (y2 - y1) * i / 4) S.bekle(0.1) end
    hareket("hold_release", x2, y2) S.bekle(0.5)
end

--- Yazısı eşleşen düğmeye/satıra gerçekten dokunur (ortasına).
function S.bas(desen, uzun)
    UIManager:forceRePaint() -- yeni açılan pencerenin yeri ancak çizilince belli olur
    local y = S.bul(desen)
    assert(y, "ekranda yok: " .. desen .. "\n--- ekran:\n" .. (S.ust()))
    local d = y.dimen or (y.widget[1] and y.widget[1].dimen)
    assert(d and d.x and d.w and d.w > 0, "yeri bilinmiyor: " .. desen)
    local x, yy = math.floor(d.x + d.w / 2), math.floor(d.y + d.h / 2)
    if uzun then S.basili(x, yy) else S.dokun(x, yy) end
end

--- Raftaki kapağa dokunur; kapak altındaki yazıdan bulunur ("Cilt 2"). uzun: basılı tut.
function S.kapak(etiket, uzun)
    UIManager:forceRePaint()
    local hedef
    -- yazıyı saran, dokunmayı dinleyen en yakın kutu
    local function ara(w, kutu, derin)
        if hedef or type(w) ~= "table" or derin > 40 then return end
        if w.ges_events and w.dimen and w.dimen.x and w.dimen.w > 0 and next(w.ges_events) then kutu = w end
        if w.text == etiket and kutu and kutu.dimen.y > Screen:getHeight() * 0.35 then hedef = kutu.dimen return end
        for i = 1, #w do ara(w[i], kutu, derin + 1) end
    end
    local ps = S.pencereler()
    for i = #ps, 1, -1 do ara(ps[i], nil, 0) end
    assert(hedef, "rafta yok: " .. etiket .. "\n--- ekran:\n" .. (S.ust()))
    local x, y = math.floor(hedef.x + hedef.w / 2), math.floor(hedef.y + hedef.h * 0.4)
    if uzun then S.basili(x, y) else S.dokun(x, y) end
end

--- Kitapta kelimeyi bulur (en az min_sayfa'da), sayfasına gider, ekrandaki kutusunu döndürür.
function S.kelime(aranan, min_sayfa)
    local ui = S.ui()
    local doc = ui.document
    for _, it in ipairs(doc:findAllText(aranan, false, 3, 500, false) or {}) do
        local sayfa = doc:getPageFromXPointer(it.start)
        if sayfa >= (min_sayfa or 1) then
            ui.rolling:onGotoXPointer(it.start)
            S.bekle(0.6)
            local k = doc:getScreenBoxesFromPositions(it.start, it["end"], true)
            if k and k[1] and #k == 1 then return k[1], sayfa end
        end
    end
    error("kitapta yok: " .. aranan, 2)
end
function S.kelimeyeBas(aranan, min_sayfa)
    local k, sayfa = S.kelime(aranan, min_sayfa)
    S.basili(math.floor(k.x + k.w / 2), math.floor(k.y + k.h / 2))
    return sayfa
end
function S.kelimeSec(aranan, min_sayfa)
    local k = S.kelime(aranan, min_sayfa)
    local y = math.floor(k.y + k.h / 2)
    S.sec(k.x + 4, y, k.x + k.w - 4, y)
end
function S.sayfayaGit(n) S.ui():handleEvent(Event:new("GotoPage", n)) S.bekle(0.5) end
function S.cevir(n) S.ui():handleEvent(Event:new("GotoViewRel", n or 1)) S.bekle(0.5) end
function S.boyut(yol) return require("libs/libkoreader-lfs").attributes(yol, "size") end
function S.klasor() return G_reader_settings:readSetting("home_dir") .. "/eptran" end
--- eptran menüsünün öğesi (adı desene uyan); menüyü açmadan.
function S.menu(desen, liste)
    if not liste then
        local m = {}
        S.eptran():addToMainMenu(m)
        liste = m.eptran.sub_item_table
    end
    for _, x in ipairs(liste) do
        local ad = x.text_func and x.text_func() or x.text
        if ad:find(desen, 1, true) then return x, ad end
        local alt = x.sub_item_table and S.menu(desen, x.sub_item_table)
        if alt then return alt end
    end
end

-- Donma ölçer --------------------------------------------------------------------------------
-- KOReader tek iş parçacığıyla çalışır: uzun süren her iş ekranı ve dokunuşları dondurur. Saniyenin
-- yirmide birinde bir atan nabzın gecikmesi, arayüzün ne kadar donduğunu verir.

local nabiz = { en_uzun = 0, toplam = 0 }
local function at()
    local simdi = time.now()
    if nabiz.son then
        local ara = time.to_s(simdi - nabiz.son) - 0.05
        if ara > nabiz.en_uzun then nabiz.en_uzun = ara end
        if ara > 0.25 then nabiz.toplam = nabiz.toplam + ara end
    end
    nabiz.son = simdi
    UIManager:scheduleIn(0.05, at)
end
--- Son sıfırlamadan beri en uzun donma ve çeyrek saniyeyi aşan donmaların toplamı (saniye).
function S.donma() return nabiz.en_uzun, nabiz.toplam end
function S.donmaSifirla() nabiz.en_uzun, nabiz.toplam, nabiz.son = 0, 0, nil end

-- Akış ---------------------------------------------------------------------------------------

local devam
function S.bekle(sn)
    UIManager:scheduleIn(sn or 0.5, function() devam() end)
    coroutine.yield()
end

--- f doğru dönene kadar bekler; döndürdüğü değeri verir.
function S.bekleKadar(ad, f, en_cok)
    local bitis = os.time() + (en_cok or 30)
    while true do
        local v = f()
        if v then return v end
        if os.time() > bitis then
            error("süre doldu: " .. ad .. "\n--- istekler: " .. S.istekler() .. "\n--- ekran:\n" .. (S.ust()), 2)
        end
        S.bekle(0.3)
    end
end
function S.gorunene(desen, en_cok)
    return S.bekleKadar("görünmedi: " .. desen, function() return S.bul(desen) end, en_cok)
end

function S.foto(ad)
    local dir = os.getenv("SURUCU_FOTO")
    if not dir or dir == "" then return end
    UIManager:forceRePaint()
    Screen:shot(dir .. "/" .. ad .. ".png")
end

local sayac = { iyi = 0, kotu = 0 }
function S.dogru(kosul, ad, ayrinti)
    if kosul then
        sayac.iyi = sayac.iyi + 1
        yaz("  ✓ " .. ad)
    else
        sayac.kotu = sayac.kotu + 1
        yaz("  ✗ " .. ad .. (ayrinti ~= nil and ("\n      " .. tostring(ayrinti):gsub("\n", "\n      ")) or ""))
    end
    return kosul
end

--- O an açık olan ana arayüz (dosya yöneticisi ya da okuyucu) ve eptran eklentisinin örneği.
function S.ui()
    local ReaderUI = require("apps/reader/readerui")
    local FM = require("apps/filemanager/filemanager")
    return ReaderUI.instance or FM.instance
end
function S.eptran() local ui = S.ui() return ui and ui.eptran end

function S.kapat()
    -- Menüdeki "Çıkış" gibi: bütün eklentiler Exit olayını görür, ayarlar yazılır.
    -- Ekranda kalan bilgi pencereleri kullanıcı dokunmuş gibi kapanır (KOReader pencere kaldıkça çıkmaz).
    for _, w in ipairs(S.pencereler()) do
        if w.dismissable then UIManager:close(w) end
    end
    UIManager:broadcastEvent(Event:new("Exit"))
    UIManager:scheduleIn(5, function() -- çıkmadıysa zorla; test bunu hata sayar
        yaz("ÇIKAMADI, ekranda kalan: " .. S.ust():sub(1, 200))
        UIManager:quit(3)
    end)
end

function Surucu:init()
    if G.basladi then return end
    G.basladi = true
    at()
    local dosya = os.getenv("SURUCU_SENARYO")
    local co = coroutine.create(function() assert(loadfile(dosya))()(S) end)
    devam = function()
        local ok, err = coroutine.resume(co)
        if not ok then
            sayac.kotu = sayac.kotu + 1
            yaz("HATA " .. tostring(err))
            yaz(debug.traceback(co))
            pcall(S.foto, "hata")
            S.kapat()
        elseif coroutine.status(co) == "dead" then
            yaz(("SONUÇ %d geçti, %d kaldı"):format(sayac.iyi, sayac.kotu))
            S.kapat()
        end
    end
    UIManager:scheduleIn(tonumber(os.getenv("SURUCU_BASLA")) or 2, function() devam() end)
end

return Surucu
