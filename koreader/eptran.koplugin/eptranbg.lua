--[[
İnternet işlerini ayrı bir süreçte yapar (eklenti 1.9.0).

KOReader ekranı çizen ve dokunuşları dinleyen tek bir iş parçacığıyla çalışır: orada beklenen her yanıt
arayüzü dondurur. 1.8.0'a kadar eklenti kataloğu, kapakları ve özetleri orada alıyordu; yavaş bağlantıda
açılış saniyelerce, Wi-Fi bağlı ama internet yokken 40 saniye donuyordu.

Bir iş (fetch) iki kez çalışır:
  1. Ayrı süreçte: istekler gerçekten gider, yanıtlar kayda alınır, dosyalar yerine iner. Bu süreç ekrana
     ve ayar dosyasına dokunmaz; belleğindeki değişiklikler onunla birlikte kaybolur.
  2. Arayüz sürecinde: aynı işlev bu kez kayıttan çalışır. Ağa çıkmaz, sonuçları işler ve saklar.
Böylece "ne istenecek" ile "gelenle ne yapılacak" tek yerde yazılır. fetch bu yüzden iki kez çalışmaya
uygun olmalı: pencere açmaz (pencereler done'da), inen dosyayı silmez, isteklerini M.wrap'ten geçirir.

KOReader süreç açamıyorsa iş eskisi gibi doğrudan, arayüzü bekleterek çalışır.
]]

local UIManager = require("ui/uimanager")
local logger = require("logger")

local M = {
    NOT_FETCHED = "arka planda alınmadı",
    MAX = 180,       -- saniye; uzun işler kendi sınırını verir (o.max)
    GIVE_UP = 2,     -- bir işte üst üste bu kadar kez ulaşılamayan sunucuya bir daha gidilmez
    mode = nil,      -- nil: iş yok, "kayit": ayrı süreçte, "oynat": kayıttan, "dogrudan": süreç açılamadı
    tape = nil,      -- istek -> yanıt
    down = {},       -- sunucu -> { n = üst üste kaç kez ulaşılamadı, err = son hata }
    current = nil,   -- function: eklentinin o anki örneği (iş sürerken kitap açılıp kapanmış olabilir)
    worked = false,  -- bu oturumda ayrı süreçten sonuç alındı mı
    lost = 0,        -- hiç sonuç alınamadan biten süreç sayısı
}

local NEEDED = { "runInSubProcess", "isSubProcessDone", "terminateSubProcess", "writeToFD", "readAllFromFD",
                 "getNonBlockingReadSize" }
-- Ayrı süreçte etkisizleştirilir: orada ekran yok, zamanlanmış işler hiç çalışmaz.
local SCREEN = { "show", "close", "setDirty", "forceRePaint", "scheduleIn", "nextTick", "tickAfterNext",
                 "sendEvent", "broadcastEvent" }

local function tools()
    -- Süreçler hep sonuçsuz kalıyorsa bu cihazda çalışmıyordur: eski yol hiç olmazsa işi görür.
    if not M.worked and M.lost >= 2 then return nil end
    local okf, ffiutil = pcall(require, "ffi/util")
    local okb, buffer = pcall(require, "string.buffer")
    if not (okf and okb and type(ffiutil) == "table") then return nil end
    for _, name in ipairs(NEEDED) do
        if type(ffiutil[name]) ~= "function" then return nil end
    end
    return ffiutil, buffer
end

--- Ağa çıkan bir işlevin kayda alınan ve kayıttan çalışabilen hâli; dönüşleri (en çok üç) aynıdır.
--- key(...): isteği tanıtan metin; iki süreçte de aynı çıkmalı.
function M.wrap(fn, key)
    return function(...)
        local k = key(...)
        if M.mode == "oynat" then
            local r = M.tape[k]
            if not r then return false, M.NOT_FETCHED end
            return r.a, r.b, r.c
        end
        local a, b, c = fn(...)
        if M.mode == "kayit" then M.tape[k] = { a = a, b = b, c = c } end
        return a, b, c
    end
end

local function host(url)
    return tostring(url):match("^%a+://([^/]+)") or tostring(url)
end

--- İstek işlevi her denemeden sonra bildirir. err: sunucuya ulaşılamadı (HTTP hatası ulaşmak sayılır).
function M.reached(url, err)
    local h = host(url)
    M.down[h] = err and { n = (M.down[h] and M.down[h].n or 0) + 1, err = err } or nil
end

--- Bu işte sunucuya son ulaşma denemesi başarısızsa hatası.
function M.unreachable(url)
    local d = M.down[host(url)]
    return d and d.err or nil
end

--- Artık denenmemeli mi: internet yokken onlarca istek tek tek zaman aşımını beklemesin.
function M.gaveUp(url)
    local d = M.mode and M.down[host(url)]
    return d and d.n >= M.GIVE_UP and d.err or nil
end

local function child(o, fd, ffiutil, buffer)
    local noop = function() end
    for _, name in ipairs(SCREEN) do UIManager[name] = noop end
    if o.plugin.settings then o.plugin.settings.flush = noop end
    M.mode, M.tape, M.down = "kayit", {}, {}
    local ok, err = pcall(o.fetch, o.plugin)
    local oke, raw = pcall(buffer.encode,
        { ok = ok, err = not ok and tostring(err) or nil, tape = M.tape, down = M.down })
    if not oke then logger.warn("eptran: arka plan sonucu yazılamadı:", raw) end
    ffiutil.writeToFD(fd, oke and raw or "", true)
end

--- fetch'i verilen kipte çağırır; hatayı (nil, metin) dönüşüne çevirir.
local function call(fetch, plugin, mode, tape, down)
    M.mode, M.tape, M.down = mode, tape, down or {}
    local ok, a, b = pcall(fetch, plugin)
    M.mode, M.tape = nil, nil
    if ok then return a, b end
    logger.warn("eptran: arka plan işi:", a)
    return nil, tostring(a)
end

--[[
o.plugin          eklenti örneği (ayarlar ve bellek ayrı sürece kopyalanır)
o.fetch(plugin)   iş; iki dönüş değeri done'a gider
o.done(a, b, plugin)  arayüz sürecinde, iş bitince (iptal edilirse hiç)
o.tick()          iş sürerken ara ara (ilerleme çubuğu)
o.max             saniye
Döner: { cancel = function } ya da iş doğrudan çalışıp bittiyse nil.
]]
function M.run(o)
    local function deliver(a, b, plugin)
        if not o.done then return end
        local ok, err = pcall(o.done, a, b, plugin)
        if not ok then logger.warn("eptran: arka plan işinin sonucu işlenemedi:", err) end
    end

    local ffiutil, buffer = tools()
    local pid, fd
    if ffiutil then
        pid, fd = ffiutil.runInSubProcess(function(_, wfd) child(o, wfd, ffiutil, buffer) end, true)
        if not pid then logger.warn("eptran: ayrı süreç açılamadı:", fd) end
    end
    if not pid then
        local a, b = call(o.fetch, o.plugin, "dogrudan")
        deliver(a, b, o.plugin)
        return nil
    end
    pcall(function() UIManager:preventStandby() end)

    local over = false
    --- Süreci toplar. Masaüstü KOReader 2026.03'te işi biten süreç kapanamayabiliyor, o zaman öldürülür.
    local function reap(kill)
        over = true
        pcall(function() UIManager:allowStandby() end)
        if kill then pcall(ffiutil.terminateSubProcess, pid) end
        local n = 0
        local function look()
            n = n + 1
            if ffiutil.isSubProcessDone(pid) then
                if fd then pcall(ffiutil.readAllFromFD, fd) fd = nil end -- borunun ucu kapanır
                return
            end
            if n == 3 then pcall(ffiutil.terminateSubProcess, pid) end
            if n < 30 then UIManager:scheduleIn(1, look) end
        end
        UIManager:scheduleIn(0.5, look)
    end

    local function finish(data, err)
        local plugin = M.current and M.current() or o.plugin
        if not data then
            M.lost = M.lost + 1
            logger.warn("eptran: arka plan işi sonuç vermedi:", err)
            return deliver(nil, err, plugin)
        end
        M.worked = true
        if not data.ok then logger.warn("eptran: arka plan işi:", data.err) end
        local a, b = call(o.fetch, plugin, "oynat", data.tape, data.down)
        deliver(a, b, plugin)
    end

    local delay, elapsed = 0.1, 0
    local function poll()
        if over then return end
        elapsed = elapsed + delay -- duvar saati değil: cihaz uyurken geçen süre sayılmaz
        if (ffiutil.getNonBlockingReadSize(fd) or 0) ~= 0 or ffiutil.isSubProcessDone(pid) then
            local raw = ffiutil.readAllFromFD(fd) -- tam bu arada yazıp bitmişse de buradan okunur
            fd = nil
            reap(false)
            if raw == "" then return finish(nil, "iş yarıda kaldı") end
            local ok, data = pcall(buffer.decode, raw)
            if ok and type(data) == "table" and type(data.tape) == "table" then return finish(data) end
            return finish(nil, "sonuç okunamadı")
        elseif elapsed > (o.max or M.MAX) then
            reap(true)
            return finish(nil, "zaman aşımı")
        end
        if o.tick then pcall(o.tick) end
        delay = math.min(delay * 1.3, o.tick and 0.4 or 1)
        UIManager:scheduleIn(delay, poll)
    end
    UIManager:scheduleIn(delay, poll)

    return {
        cancel = function()
            if not over then reap(true) end
        end,
    }
end

return M
