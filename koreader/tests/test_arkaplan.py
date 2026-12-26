#!/usr/bin/env python3
"""
eptranbg.lua'nın ve onu kullanan öneri kuyruğunun testleri. Alt süreçler GERÇEK (os.fork): çocuk kendi bellek
kopyasında çalışır, sonucu borudan yollar. KOReader modülleri taklittir; gerçek KOReader'daki hâli koreader/e2e.

    test_arkaplan.py <eptran.koplugin klasörü>
"""
import fcntl
import os
import signal
import struct
import sys
import tempfile
import termios
import time

from lupa.luajit21 import LuaRuntime

D = os.path.realpath(sys.argv[1])
KOK = tempfile.mkdtemp(prefix="eptran-arkaplan-")
ISTEKLER = os.path.join(KOK, "istekler")  # süreçler arası ortak günlük: "pid adres"
COCUKLAR = []


def calistir(func, with_pipe=None):
    """ffi/util.runInSubProcess'in aynısı."""
    r, w = os.pipe()
    pid = os.fork()
    if pid == 0:
        try:
            os.setpgid(0, 0)
            os.close(r)
            func(os.getpid(), w)
        except BaseException as e:  # noqa: BLE001 - çocuk hiçbir koşulda testin geri kalanını çalıştırmasın
            print("alt süreçte hata:", e, flush=True)
        os._exit(0)
    os.close(w)
    COCUKLAR.append(pid)
    return pid, r


def bitti(pid):
    try:
        return os.waitpid(pid, os.WNOHANG)[0] == pid
    except ChildProcessError:
        return True


def oldur(pid):
    if not bitti(pid):
        os.killpg(pid, signal.SIGKILL)


def yaz(fd, veri, kapat=None):
    while veri:
        veri = veri[os.write(fd, veri):]
    if kapat:
        os.close(fd)
    return True


def oku(fd):
    out = b""
    while parca := os.read(fd, 65536):
        out += parca
    os.close(fd)
    return out


def bekleyen(fd):
    return struct.unpack("i", fcntl.ioctl(fd, termios.FIONREAD, b"\0" * 4))[0]


def istek_yaz(adres):
    with open(ISTEKLER, "ab") as f:
        f.write(b"%d %s\n" % (os.getpid(), adres))


def istekler():
    """(arayüz sürecinin istekleri, alt süreçlerin istekleri); günlüğü temizler."""
    ben, cocuk = [], []
    if os.path.exists(ISTEKLER):
        with open(ISTEKLER) as f:
            for s in f:
                pid, adres = s.rstrip("\n").split(" ", 1)
                (ben if int(pid) == os.getpid() else cocuk).append(adres)
        os.remove(ISTEKLER)
    return ben, cocuk


# encoding=None: borudan geçen ikili veri bozulmasın; Lua ile metinler bayt olarak alınıp verilir.
L = LuaRuntime(encoding=None, unpack_returned_tuples=True)
for ad, f in {"py_run": calistir, "py_done": bitti, "py_kill": oldur, "py_write": yaz, "py_read": oku, "py_size": bekleyen,
              "py_sleep": time.sleep, "py_exit": os._exit, "py_req": istek_yaz, "py_last": lambda: COCUKLAR[-1]}.items():
    L.globals()[ad.encode()] = f


def lua(kod):
    try:
        return L.execute(kod.encode())
    except Exception as e:  # iletideki baytları okunur kıl
        raise SystemExit("KALDI: " + str(e).encode("latin-1", "replace").decode("utf-8", "replace")) from None


lua(f'package.path = "{D}/?.lua;" .. package.path')
lua(r"""
local P = package.loaded
SHOWN, WARNS, queue, clock, standby = {}, {}, {}, 0, 0
local sira = 0
UIM = {
  show = function(_, w) SHOWN[#SHOWN + 1] = w end, close = function() end, forceRePaint = function() end,
  setDirty = function() end, nextTick = function() end, unschedule = function() end,
  scheduleIn = function(_, d, f) sira = sira + 1; queue[#queue + 1] = { at = clock + d, n = sira, f = f } end,
  preventStandby = function() standby = standby + 1 end, allowStandby = function() standby = standby - 1 end,
}
P["ui/uimanager"] = UIM
P["logger"] = { info = function() end, dbg = function() end, warn = function(...)
  local t = {}; for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end; WARNS[#WARNS + 1] = table.concat(t, " ") end }
local function L_(f) return function(...) return f(...) end end -- Python işlevleri Lua'da "function" türünde değil
P["ffi/util"] = { runInSubProcess = L_(py_run), isSubProcessDone = L_(py_done), terminateSubProcess = L_(py_kill),
  writeToFD = L_(py_write), readAllFromFD = L_(py_read), getNonBlockingReadSize = L_(py_size),
  template = function(s, ...) local a = { ... }; return (s:gsub("%%(%d)", function(i) return tostring(a[tonumber(i)]) end)) end }

-- Zamanı ileri sarar: planlanmış işleri sırayla çalıştırır. Alt süreçler gerçek olduğundan her adımda azıcık bekler.
function pump(yeter, en_cok)
  for _ = 1, en_cok or 400 do
    if yeter and yeter() then return true end
    if #queue == 0 then return not yeter end
    table.sort(queue, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.n < b.n end)
    local t = table.remove(queue, 1)
    clock = math.max(clock, t.at)
    py_sleep(0.02)
    t.f()
  end
  return false
end

Bg = require("eptranbg")
NET = {}          -- adres -> yanıt; olmayan adres: sunucuya ulaşılamaz
request = Bg.wrap(function(o)
  local bitti = Bg.gaveUp(o.url)
  if bitti then return false, bitti end
  py_req(o.url)
  local r = NET[o.url]
  Bg.reached(o.url, not r and "bağlantı hatası" or nil)
  if not r then return false, "bağlantı hatası" end
  return true, r, "etiket"
end, function(o) return o.url end)
""")

# 1) İstek alt süreçte gider; sonuç arayüzde kayıttan işlenir. Çocuk ekrana ve ayar dosyasına dokunmaz.
lua(r"""
BUYUK = {} for i = 0, 255 do BUYUK[#BUYUK + 1] = string.char(i) end
BUYUK = table.concat(BUYUK):rep(1200) -- borunun belleğinden (64 KB) büyük, her bayt değeri var
NET["https://a/1"] = BUYUK
flush = 0
p1 = { settings = { flush = function() py_req("flush") end } }
Bg.run{ plugin = p1,
  fetch = function(p)
    local ok, body, etag = request{ url = "https://a/1" }
    p.got, p.runs, p.mode = body, (p.runs or 0) + 1, Bg.mode
    p.settings:flush()
    UIM:show("pencere")
    return ok, etag
  end,
  done = function(a, b, p) R = { a, b, p } end }
assert(standby == 1 and not R and Bg.mode == nil, "iş arkada")
assert(pump(function() return R end), "sonuç gelmedi")
assert(R[1] == true and R[2] == "etiket" and R[3] == p1)
assert(p1.got == BUYUK, "gövde bozulmadan geçti")
assert(p1.runs == 1 and p1.mode == "oynat", "çocuğun bellek değişikliği çocukta kalır")
assert(#SHOWN == 1 and Bg.mode == nil and Bg.tape == nil and #WARNS == 0)
pump()
assert(standby == 0, "uyku engeli kaldırıldı")
""")
ben, cocuk = istekler()
assert cocuk == ["https://a/1"] and ben == ["flush"], (ben, cocuk)
assert all(bitti(p) for p in COCUKLAR), "süreç toplanmadı"

# 2) İş sürerken kitap açıldı: sonuç o an açık olan ekranın örneğine işlenir. O arada değişen durum yüzünden
#    kayıtta olmayan bir şey istenirse ağa çıkılmaz.
lua(r"""
R = nil; NET["https://a/2"] = "iki"; NET["https://a/3"] = "üç"
local eski, yeni = {}, { fazla = true }
Bg.current = function() return CUR end
CUR = eski
Bg.run{ plugin = eski,
  fetch = function(p)
    local _, body = request{ url = "https://a/2" }
    p.got = body
    if p.fazla then p.ok3, p.err3 = request{ url = "https://a/3" } end
  end,
  done = function(_, _, p) R = p end }
CUR = yeni
assert(pump(function() return R end) and R == yeni and yeni.got == "iki" and eski.got == nil)
assert(yeni.ok3 == false and yeni.err3 == Bg.NOT_FETCHED)
Bg.current = nil
""")
assert istekler() == ([], ["https://a/2"])

# 3) Ulaşılamayan sunucuya iki denemeden sonra gidilmez, öbür sunucular denenir. Araya giren başarı sayacı sıfırlar.
lua(r"""
R = nil; NET["https://b/1"] = "b"; NET["https://c/var"] = "c"
Bg.run{ plugin = {},
  fetch = function()
    local hatalar = {}
    for i = 1, 5 do local _, e = request{ url = "https://yok/" .. i }; hatalar[i] = e end
    request{ url = "https://b/1" }
    request{ url = "https://c/yok1" } request{ url = "https://c/var" } request{ url = "https://c/yok2" }
    return hatalar, { Bg.unreachable("https://yok/9"), Bg.unreachable("https://b/9") or "ulaşıldı" }
  end,
  done = function(a, b) R = { a, b } end }
assert(pump(function() return R end))
for i = 1, 5 do assert(R[1][i] == "bağlantı hatası", i) end
assert(R[2][1] == "bağlantı hatası" and R[2][2] == "ulaşıldı")
-- iş dışında sayaç tutulmuş olsa da denemeyi engellemez
Bg.down = { yok = { n = 9, err = "x" } }; assert(Bg.gaveUp("https://yok/1") == nil)
""")
assert istekler() == ([], ["https://yok/1", "https://yok/2", "https://b/1", "https://c/yok1", "https://c/var", "https://c/yok2"])

# 4) İptal: sonuç işlenmez, süreç öldürülür. Zaman aşımı: süreç öldürülür, hata söylenir.
lua(r"""
R = nil; WARNS = {}
local job = Bg.run{ plugin = {}, fetch = function() py_sleep(60) end, done = function() R = "gelmemeliydi" end }
pump(nil, 5); job.cancel(); job.cancel(); py_sleep(0.1)
assert(py_done(py_last()), "iptal edilen süreç hemen öldürülür")
pump(); assert(R == nil and standby == 0)
local n = 0
Bg.run{ plugin = {}, max = 3, tick = function() n = n + 1 end, fetch = function() py_sleep(60) end,
        done = function(a, b) R = { a, b } end }
assert(pump(function() return R end) and R[1] == nil and R[2] == "zaman aşımı" and n >= 5)
pump(); assert(standby == 0)
""")
assert all(bitti(p) for p in COCUKLAR), "öldürülen süreç toplanmadı"

# 5) fetch'teki hata: arayüz çökmez, done hatayı alır.
lua(r"""
R = nil
Bg.run{ plugin = {}, fetch = function() error("bozuk") end, done = function(a, b) R = { a, b } end }
assert(pump(function() return R end) and R[1] == nil and R[2]:find("bozuk") and Bg.mode == nil)
R = nil
Bg.run{ plugin = {}, fetch = function() return 1 end, done = function() R = true; error("done bozuk") end }
assert(pump(function() return R end)); pump(); assert(WARNS[#WARNS]:find("done bozuk"))
""")

# 6) Bu cihazda alt süreç çalışmıyor: iki kez sonuçsuz kalınca iş doğrudan yapılır. Çalıştığı görülmüşse
#    (Android uygulamayı arkadayken öldürmüş olabilir) hep yeniden denenir.
lua(r"""
local function ol() if Bg.mode == "kayit" then py_exit(3) end return Bg.mode end
local function dene() R = nil; Bg.run{ plugin = {}, fetch = ol, done = function(a, b) R = { a, b } end }
  assert(pump(function() return R end)) return R[1], R[2] end
Bg.worked, Bg.lost = false, 0
for _ = 1, 2 do local a, b = dene(); assert(a == nil and b == "iş yarıda kaldı") end
assert(dene() == "dogrudan" and Bg.mode == nil)
Bg.worked = true; assert(select(2, dene()) == "iş yarıda kaldı")
local eski = package.loaded["ffi/util"].runInSubProcess
package.loaded["ffi/util"].runInSubProcess = function() return false, "yer yok" end
assert(dene() == "dogrudan"); package.loaded["ffi/util"].runInSubProcess = eski
pump()
""")
istekler()
print("eptranbg: testler geçti")

# --- Öneri kuyruğu, gerçek eklenti koduyla: gönderirken yeni öneri eklenirse hiçbiri kaybolmaz, iki kez gitmez. ---
lua(r"""
local P = package.loaded
local function W() return { new = function(_, o) return o or {} end,
  extend = function(self, o) return setmetatable(o or {}, { __index = self }) end } end
for _, n in ipairs{ "infomessage", "confirmbox", "inputdialog", "inputtext", "menu", "container/widgetcontainer" } do
  P["ui/widget/" .. n] = W() end
P["datastorage"] = { getDataDir = function() return "/veri" end, getSettingsDir = function() return "/veri" end }
P["luasettings"] = { open = function() return {} end }
P["ui/network/manager"] = { isConnected = function() return true end, runWhenConnected = function(_, f) f() end }
P["libs/libkoreader-lfs"] = { attributes = function() end, dir = function() return function() end end }
P["util"] = { makePath = function() end }
P["ltn12"] = { sink = { table = function(t) return function(c) if c then t[#t + 1] = c end return 1 end end },
               source = { string = function(s) return s end } }
P["socket"] = { skip = function(d, ...) return select(d + 1, ...) end }
P["socketutil"] = { set_timeout = function() end, reset_timeout = function() end }
-- JSON yerine Lua tablosu metni; alan sırası bilerek her çağrıda değişir (gerçek json.encode'da da belirsiz).
local n = 0
P["json"] = { decode = function(s) return assert(loadstring("return " .. s))() end,
  encode = function(t) n = n + 1; return n .. ":" .. t.selectedText end }
P["socket.http"] = { request = function(q)
  py_req((q.method or "GET") .. " " .. (q.source or q.url):gsub("^%d+:", ""))
  if YAVAS then py_sleep(YAVAS) end
  if q.method == "POST" then
    if KOD then q.sink("{}") return 1, KOD, {} end
    q.sink('{ok=true,id="k-' .. q.source:gsub("^%d+:", "") .. '"}') return 1, 201, {}
  end
  return 1, 404, {}
end }
Eptran = dofile(package.path:match("^(.-)/%?%.lua") .. "/main.lua")
Shelf = require("eptranshelf")
local function kopya(v) if type(v) ~= "table" then return v end
  local t = {} for k, x in pairs(v) do t[k] = kopya(x) end return t end
DISK = {}
--- Eklentinin yeni örneği (kitap açılınca olduğu gibi): ayarları diskten yeniden okur.
function ornek()
  local saved = kopya(DISK)
  local inst = setmetatable({ ui = {}, settings = { data = saved, readSetting = function(_, k) return saved[k] end,
    saveSetting = function(_, k, v) saved[k] = v end, flush = function() DISK = kopya(saved) end } }, { __index = Eptran })
  Shelf.plugin = inst
  return inst
end
function sug(a) return { sourceKey = "knh-1", chapterIndex = 0, selectedText = a, suggestedText = a .. "!" } end
function durumlar() local t = {} for i, o in ipairs(DISK.oneriler) do t[i] = o.once .. "=" .. o.durum .. (o.id and "/" .. o.id or "") end
  return table.concat(t, " ") end
function pos(pat) for i = #SHOWN, 1, -1 do if (SHOWN[i].text or ""):find(pat, 1, true) then return i end end end
""")
lua(r"""
SHOWN, WARNS, queue = {}, {}, {}
local e = ornek()
e:submitSuggestion(sug("a"), "Bölüm 1")
assert(durumlar() == "a=gonderilecek" and pos("gönderiliyor…"), "önce kaydedilir, arayüz beklemez")
-- ilk iş sürerken ikinci öneri yazılır ve kitap kapatılıp yeniden açılır (yeni örnek)
e:submitSuggestion(sug("b"), "Bölüm 1")
local e2 = ornek()
assert(pump(function() return durumlar() == "b=pending/k-b a=pending/k-a" end), durumlar())
pump()
assert(e2.settings.data.oneriler[1].istek == nil and #WARNS == 0, table.concat(WARNS, "\n"))
assert(pos("Gönderildi, teşekkürler ✓") and pos("Bekleyen 1 önerin gönderildi ✓") and e2:sendQueued() == false)
""")
ben, cocuk = istekler()
assert ben == [] and cocuk == ["POST a", "POST b"], (ben, cocuk)

# Sunucu meşgul: sırada kalır ve kendi kendine yeniden denenmez; tur sınırı (10) aşılınca kalanlar ikinci turda gider.
lua(r"""
KOD = 503; SHOWN = {}
Shelf.plugin:submitSuggestion(sug("c"), "B"); pump()
assert(durumlar():find("^c=gonderilecek") and pos("bağlantı gelince kendiliğinden gidecek"))
KOD = nil; DISK.oneriler = {}
for i = 1, 13 do DISK.oneriler[i] = { durum = "gonderilecek", istek = sug("s" .. i), zaman = i, once = "s" .. i, sonra = "x" } end
SHOWN = {}; assert(ornek():sendQueued() == true); pump()
assert(Shelf.plugin:countSuggestions("pending") == 13 and pos("Bekleyen 10 önerin") and pos("Bekleyen 3 önerin"))
""")
ben, cocuk = istekler()
assert ben == [] and cocuk == ["POST c"] + [f"POST s{i}" for i in range(1, 14)], cocuk

# Raf yenilemesi: katalog alınamıyorsa öbürleri denenmez; menü bekleyeni sonucu öğrenir, sonra yeniden denenebilir.
lua(r"""
R = nil
Shelf.refresh{ on_lists = function(ok, err) R = { ok, err } end }
Shelf.refresh{ on_lists = function(ok) R2 = ok end } -- sürene katılır
assert(pump(function() return R end) and R[1] == false and R[2]:find("HTTP 404") and R2 == false and Shelf.refreshing == false)
pump()
""")
ben, cocuk = istekler()
assert ben == [] and len(cocuk) == 1 and cocuk[0].endswith("catalog.json"), cocuk
assert all(bitti(p) for p in COCUKLAR)
print("öneri kuyruğu ve raf yenilemesi (gerçek alt süreçlerle): testler geçti")
