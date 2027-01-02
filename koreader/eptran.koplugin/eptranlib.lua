--[[
eptran KOReader eklentisinin KOReader'a bağımlı olmayan saf mantığı.
Arayüz ve ağ main.lua'da; burası ayrıca test edilebilsin diye ayrı tutuldu.
]]

local M = {}

M.LIBRARY_REPO = "dpentx/eptran-library"
M.CATALOG_URL = "https://raw.githubusercontent.com/" .. M.LIBRARY_REPO .. "/main/catalog.json"
M.RELEASES_API = "https://api.github.com/repos/" .. M.LIBRARY_REPO .. "/releases?per_page=100"
M.RAW_BASE = "https://raw.githubusercontent.com/" .. M.LIBRARY_REPO .. "/main/"
M.VERSION_URL = M.RAW_BASE .. "koreader/version.json"
M.DEFAULT_WEB_BASE = "https://eptran-web-virid.vercel.app"
-- Eklentinin sürümü. koreader/version.json'daki "surum" bundan büyükse kullanıcıya bir kez
-- "yeni sürüm var" denir. Eklentiyi değiştiren her değişiklikte İKİSİ DE artırılır.
M.PLUGIN_VERSION = "1.10.0"
M.REMOTE_PREFIX = "eptran://"
-- Çevirisi bekleyen kitaplar (sıradakiler ve çevirisi sürenler): library'nin "bekleyenler" dalı.
-- eptran'daki scripts/pending_books.py yazar; kapakların üstünde saat simgesi orada çizilir.
M.PENDING_BASE = "https://raw.githubusercontent.com/" .. M.LIBRARY_REPO .. "/bekleyenler/"
M.PENDING_URL = M.PENDING_BASE .. "bekleyenler.json"
M.PENDING_PREFIX = M.REMOTE_PREFIX .. "bekleyen/"
-- getJson'ın ikinci dönüşü: sunucu "değişmedi" dedi (HTTP 304), eldeki kopya geçerli.
M.NOT_MODIFIED = "degismedi"
M.MAX_SELECTED = 2000
M.MAX_SUGGESTED = 4000
M.CONTEXT_CHARS = 40

--- "…/knh-13_tr.epub" -> "knh-13". eptran epub'ı değilse nil.
function M.slugFromPath(path)
    if type(path) ~= "string" then return nil end
    local name = path:match("([^/\\]+)$") or path
    local slug = name:match("^([%l%d][%l%d%-]*)_tr%.epub$")
    return slug
end

--- Doğal sıralama anahtarı karşılaştırması (knh-2 < knh-11).
function M.naturalLess(a, b)
    local function parts(s)
        local t = {}
        for txt, num in tostring(s):gmatch("(%D*)(%d*)") do
            if txt ~= "" then t[#t + 1] = txt end
            if num ~= "" then t[#t + 1] = tonumber(num) end
        end
        return t
    end
    local pa, pb = parts(a), parts(b)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i], pb[i]
        if x == nil then return true end
        if y == nil then return false end
        if type(x) ~= type(y) then x, y = tostring(x), tostring(y) end
        if x ~= y then return x < y end
    end
    return false
end

--- UTF-8 karakterlerine böler (bayt ortasından kesip bozuk metin göndermemek için).
function M.utf8Chars(s)
    local t = {}
    for ch in tostring(s or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        t[#t + 1] = ch
    end
    return t
end

function M.utf8Len(s)
    return #M.utf8Chars(s)
end

function M.utf8Tail(s, n)
    local c = M.utf8Chars(s)
    if #c <= n then return table.concat(c) end
    return table.concat(c, "", #c - n + 1, #c)
end

function M.utf8Head(s, n)
    local c = M.utf8Chars(s)
    if #c <= n then return table.concat(c) end
    return table.concat(c, "", 1, n)
end

function M.trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

--[[
İçindekiler listesindeki bir girişten (toc[idx]) bölüm sırasını bulur.

eptran epub'larında üst düzey içindekiler girişleri, kütüphanedeki bölüm dosyalarıyla
birebir aynı sıradadır (001.txt = ilk giriş). Alt düzey bir girişteysek üst düzey
atasına çıkılır. Döner: 0 tabanlı sıra ve başlık; bulunamazsa nil.
]]
function M.chapterIndexFromToc(toc, idx)
    if type(toc) ~= "table" or type(idx) ~= "number" or not toc[idx] then return nil end
    while idx > 1 and (toc[idx].depth or 1) > 1 do idx = idx - 1 end
    local n = 0
    for i = 1, idx do
        if (toc[i].depth or 1) == 1 then n = n + 1 end
    end
    if n == 0 then return nil end
    return n - 1, toc[idx].title
end

--- Üst düzey içindekiler girişi sayısı (katalogdaki bölüm sayısıyla karşılaştırmak için).
function M.topLevelCount(toc)
    local n = 0
    for _, e in ipairs(toc or {}) do
        if (e.depth or 1) == 1 then n = n + 1 end
    end
    return n
end

--- GitHub releases API yanıtından etiket -> {updated_at, size, url} haritası.
function M.releaseMap(releases)
    local map = {}
    if type(releases) ~= "table" then return map end
    for _, r in ipairs(releases) do
        if type(r) == "table" and type(r.tag_name) == "string" and r.draft ~= true
                and type(r.assets) == "table" then
            for _, a in ipairs(r.assets) do
                if type(a) == "table" and a.name == r.tag_name .. "_tr.epub" then
                    map[r.tag_name] = {
                        updated_at = a.updated_at,
                        size = tonumber(a.size),
                        url = a.browser_download_url,
                    }
                end
            end
        end
    end
    return map
end

--[[
Bir cildin durumu: "yok" (indirilmedi), "guncel", "guncelleme" (Release'teki epub
indirdiğimizden yeni) ya da "bilinmiyor" (indirildi ama Release bilgisi alınamadı).
local_info: ayarlardaki kayıt {path=…, updated_at=…, size=…}; file_exists: bool.
]]
function M.volumeState(local_info, release, file_exists)
    if not local_info or not file_exists then return "yok" end
    if not release or not release.updated_at then return "bilinmiyor" end
    if local_info.updated_at ~= release.updated_at then return "guncelleme" end
    return "guncel"
end

--- Cihazda olup Release'te daha yeni sürümü bulunan ciltler (katalog sırasıyla).
function M.updates(series_list, books, releases, exists)
    local out = {}
    for _, s in ipairs(series_list or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            local info = (books or {})[v.slug]
            if M.volumeState(info, releases and releases[v.slug], info and exists(info.path)) == "guncelleme" then
                out[#out + 1] = v
            end
        end
    end
    return out
end

M.STATE_LABEL = {
    yok = "",
    guncel = "✓",
    guncelleme = "güncelleme var",
    bilinmiyor = "indirildi",
}

--- "knh-15" -> "Cilt 15"; sonu sayı değilse slug'ın kendisi.
function M.volumeLabel(slug)
    local n = tostring(slug or ""):match("(%d+)$")
    return n and ("Cilt " .. tonumber(n)) or tostring(slug or "")
end

--- Seri satırının sağ yanı: "4 cilt · son: Cilt 15" (ciltler doğal sırada olmalı).
function M.seriesSummary(series)
    local vols = series and series.ciltler or {}
    if #vols == 0 then return series and series.bekleyen and "çevirisi bekliyor" or "boş" end
    return #vols .. " cilt · son: " .. M.volumeLabel(vols[#vols].slug)
end

--- Katalog doğrulama: beklenen biçimde değilse nil + hata.
function M.parseCatalog(data)
    if type(data) ~= "table" or type(data.seriler) ~= "table" then
        return nil, "katalog beklenen biçimde değil"
    end
    local out = {}
    for _, s in ipairs(data.seriler) do
        if type(s) == "table" and type(s.ciltler) == "table" then
            local vols = {}
            for _, v in ipairs(s.ciltler) do
                if type(v) == "table" and type(v.slug) == "string" and type(v.epub) == "string"
                        and v.slug:match("^[%l%d][%l%d%-]*$") then
                    vols[#vols + 1] = {
                        slug = v.slug,
                        baslik = type(v.baslik) == "string" and v.baslik or v.slug,
                        yazar = type(v.yazar) == "string" and v.yazar or nil,
                        bolum_sayisi = tonumber(v.bolum_sayisi),
                        epub = v.epub,
                        ozet = type(v.ozet) == "string" and v.ozet ~= "" and v.ozet or nil,
                        -- library köküne göre kapak yolu; yalnızca güvenli karakterler
                        kapak = type(v.kapak) == "string" and v.kapak:match("^[%w%-_/%.]+%.[jp][pn]e?g$")
                            and not v.kapak:find("%.%.") and v.kapak or nil,
                    }
                end
            end
            table.sort(vols, function(a, b) return M.naturalLess(a.slug, b.slug) end)
            out[#out + 1] = {
                ad = type(s.ad) == "string" and s.ad or tostring(s.klasor or "?"),
                klasor = type(s.klasor) == "string" and s.klasor or nil,
                -- epub'lardaki seri adı (Bookshelf seri gruplaması bununla eşleşsin)
                kisa_ad = type(s.kisa_ad) == "string" and s.kisa_ad ~= "" and s.kisa_ad or nil,
                ciltler = vols,
            }
        end
    end
    return out
end

--- "1.10.2" > "1.9.0" gibi sürüm karşılaştırması (sayısal parçalar).
function M.versionNewer(a, b)
    local function parts(v)
        local t = {}
        for n in tostring(v or ""):gmatch("%d+") do t[#t + 1] = tonumber(n) end
        return t
    end
    local pa, pb = parts(a), parts(b)
    for i = 1, math.max(#pa, #pb) do
        local x, y = pa[i] or 0, pb[i] or 0
        if x ~= y then return x > y end
    end
    return false
end

--- "eptran://knh-11" -> "knh-11"
function M.slugFromRemote(path)
    if type(path) ~= "string" then return nil end
    return path:match("^eptran://([%l%d][%l%d%-]*)$")
end

--- Kapak dosyasının ham GitHub adresi (kapak yolu katalogdaki "kapak").
function M.coverUrl(kapak)
    if type(kapak) ~= "string" then return nil end
    return M.RAW_BASE .. kapak
end

--- Rafın üst panelinde (kapağa bir kez dokununca) cildin altında duran yazı. Özet bilerek yok:
--- cildin sonunu anlatır; uzun basınca açılan pencerede durur.
function M.panelText(vol, release, state)
    if state == "guncelleme" then return "Yeni sürümü var. Güncellemek için kapağına uzun bas." end
    if state ~= "yok" then return nil end
    local t = {}
    if vol.bolum_sayisi then t[#t + 1] = vol.bolum_sayisi .. " bölüm" end
    if release and release.size then t[#t + 1] = "~" .. math.max(1, math.floor(release.size / 1048576 + 0.5)) .. " MB" end
    return (#t > 0 and table.concat(t, " · ") .. ". " or "") .. "İndirip açmak için bir kez daha dokun."
end

--[[
Bookshelf rafı kayıtları (bkz. eptranshelf.lua). Saf: dosya sistemi ve önbellek bilgisi
dışarıdan verilir.
  series_list  parseCatalog çıktısı
  opts.books   indirme kaydı { slug = { path, updated_at } }
  opts.exists  function(path) -> bool
  opts.cover   function(slug) -> yerel kapak yolu ya da nil
  opts.releases releaseMap çıktısı (nil olabilir)
İndirilmiş cildin filepath'i gerçek dosya yoludur (Bookshelf ilerlemeyi kendisi okur);
indirilmemiş cilt "eptran://<slug>" olur.
]]
function M.shelfRecords(series_list, opts)
    opts = opts or {}
    local books = opts.books or {}
    local exists = opts.exists or function() return false end
    local cover = opts.cover or function() return nil end
    local releases = opts.releases
    local out = {}
    for _, s in ipairs(series_list or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            local info = books[v.slug]
            local here = info and exists(info.path) or false
            local state = M.volumeState(info, releases and releases[v.slug], here)
            local num = tostring(v.slug):match("(%d+)$")
            local rec = {
                filepath = here and info.path or (M.REMOTE_PREFIX .. v.slug),
                pose_key = "eptran:" .. v.slug,
                title = v.baslik,
                author = v.yazar,
                authors = v.yazar and { v.yazar } or nil,
                series_name = s.kisa_ad or s.ad,
                series = s.kisa_ad or s.ad, -- üst paneldeki seri satırı buna bakar
                series_num = num and tostring(tonumber(num)) or nil,
                description = M.panelText(v, releases and releases[v.slug], state),
                cover_image_path = cover(v.slug),
                format = "EPUB",
                eptran_slug = v.slug,
                eptran_series = M.seriesKey(s),
                eptran_state = state,
            }
            if state == "guncelleme" then
                -- Kapaklı görünümde başlık çizilmez: işaret kapağın üstünde de durur.
                rec.display_title = v.baslik .. " (güncelleme var)"
                rec.cover_image_path = opts.update_cover and opts.update_cover(v.slug) or rec.cover_image_path
            end
            if not here then
                rec.status, rec.read_status = "unread", "unread"
                rec.book_pct, rec.percent_finished = 0, 0
            end
            out[#out + 1] = rec
        end
    end
    -- Çevirisi bekleyenler: kapağın üstündeki saati sunucu çizer (kapak-saat.jpg). Başlığın yanında
    -- durum yazar (kapaksız görünümler için). Seri bulunursa yayımlanmış ciltlerle aynı seride durur.
    local pending_cover = opts.pending_cover or function() return nil end
    for _, p in ipairs(M.visiblePending(opts.pending, series_list)) do
        local s = M.pendingSeries(p, series_list)
        local num = M.pendingVolume(p)
        out[#out + 1] = {
            filepath = M.PENDING_PREFIX .. p.slug,
            pose_key = "eptran-bekleyen:" .. p.slug,
            title = p.baslik,
            display_title = p.baslik .. " (" .. M.pendingShort(p) .. ")",
            author = p.yazar,
            authors = p.yazar and { p.yazar } or nil,
            series_name = s and (s.kisa_ad or s.ad) or nil,
            series = s and (s.kisa_ad or s.ad) or nil,
            series_num = num and tostring(num) or nil,
            description = M.pendingText(p) .. " Yayımlanınca buradan indirilebilir.",
            cover_image_path = pending_cover(p.slug),
            format = "EPUB",
            eptran_pending = p.slug,
            eptran_durum = M.pendingShort(p),
            -- Bookshelf indirilmemiş kitaba bulut (indir) simgesi koyar; bekleyen kitap indirilemez,
            -- üstünde zaten saat var. Dokununca yine bizim penceremiz açılır (yol remote_prefix'li).
            downloaded = true,
            is_remote = true, -- cihazda değil: üst panelde boş ilerleme çubuğu ve puan görünmesin
            eptran_series = s and M.seriesKey(s) or nil,
            status = "unread", read_status = "unread",
            book_pct = 0, percent_finished = 0,
        }
    end
    return out
end

--[[
Çevirisi bekleyen kitaplar.

Liste (bekleyenler.json) dalların o anki hâlinden kurulur: "sirada" (yüklendi, sırasını bekliyor),
"cevriliyor", "hazirlaniyor" (çeviri bitti, epub hazırlanıyor) ve "onay-bekliyor" (yayına onay
bekliyor). Kitap yayımlanınca katalogda görünür, buradan düşer.
]]
M.PENDING_SHORT = {
    sirada = "sırada",
    cevriliyor = "çevriliyor",
    hazirlaniyor = "hazırlanıyor",
    ["onay-bekliyor"] = "onay bekliyor",
}

local PENDING_SLUG = "^[%l%d][%l%d%-_%.]*$"

--- "knh-04" -> "knh-4": sondaki sayının baştaki sıfırları atılır. Yüklenen dosyanın adı ile
--- kütüphanedeki kısa ad farklı olabiliyor; aynı cilt hem bekleyen hem yayımlanmış görünmesin.
function M.normSlug(slug)
    local s = tostring(slug or ""):lower()
    local head, num = s:match("^(.-)(%d+)$")
    if not num then return s end
    return head .. tostring(tonumber(num))
end

local function safeAsset(p)
    if type(p) ~= "string" or p:find("%.%.") then return nil end
    return p:match("^[%l%d][%l%d%-_%.]*/[%l%d][%l%d%-_%.]*%.jpe?g$") and p or nil
end

--- bekleyenler.json doğrulama: beklenen biçimde değilse nil + hata.
--- Liste dizi olarak döner; "seriler" (seri klasörü -> { ad, kisa_ad }) yanında durur: katalogda henüz
--- olmayan bir serinin (ilk cildi yayımlanmamış) rafta görünecek adı (bkz. withPendingSeries).
function M.parsePending(data)
    if type(data) ~= "table" or type(data.kitaplar) ~= "table" then
        return nil, "bekleyenler listesi beklenen biçimde değil"
    end
    local out = {}
    local names = {}
    -- KOReader'ın JSON okuyucusu null'u fonksiyona çevirir: her alanın türüne bakılır.
    if type(data.seriler) == "table" then
        for key, v in pairs(data.seriler) do
            if type(key) == "string" and key:match(PENDING_SLUG) and type(v) == "table" then
                names[key] = {
                    ad = type(v.ad) == "string" and v.ad ~= "" and v.ad or nil,
                    kisa_ad = type(v.kisa_ad) == "string" and v.kisa_ad ~= "" and v.kisa_ad or nil,
                }
            end
        end
    end
    out.seriler = names
    for _, k in ipairs(data.kitaplar) do
        if type(k) == "table" and type(k.slug) == "string" and k.slug:match(PENDING_SLUG) then
            out[#out + 1] = {
                slug = k.slug,
                baslik = type(k.baslik) == "string" and k.baslik ~= "" and k.baslik or k.slug,
                yazar = type(k.yazar) == "string" and k.yazar ~= "" and k.yazar or nil,
                durum = M.PENDING_SHORT[k.durum] and k.durum or "sirada",
                sira = math.floor(tonumber(k.sira) or 0),
                seri = type(k.seri) == "string" and k.seri or nil,
                cilt = tonumber(k.cilt),
                kapak_saat = safeAsset(k.kapak_saat),
            }
        end
    end
    return out
end

--[[
Katalogdaki serilere, yalnızca çevirisi bekleyen kitabı olan serileri (ilk cildi henüz yayımlanmamış yeni
bir seri, ör. Monogatari) boş ciltli olarak ekler: rafta ve kütüphane listesinde kendi klasörleri olur,
bekleyen ciltleri orada cilt sırasıyla toplanır. Eskiden bu kitaplar seri katalogda olmadığı için üst
düzeyde tek tek, serisiz duruyordu. Katalogdaki seriler ve sıraları aynen kalır, yeniler sona eklenir;
girdi değişmez. Ad bekleyenler listesindeki "seriler"den (eptran'daki seri dosyası), yoksa klasör adı.
]]
function M.withPendingSeries(series_list, pending)
    local out, known = {}, {}
    for i, s in ipairs(series_list or {}) do
        out[i] = s
        local key = M.seriesKey(s)
        if key then known[key] = true end
    end
    local names = type(pending) == "table" and type(pending.seriler) == "table" and pending.seriler or {}
    for _, p in ipairs(M.visiblePending(pending, series_list)) do
        local key = p.seri
        if key and not known[key] then
            known[key] = true
            local info = names[key] or {}
            out[#out + 1] = { klasor = key, ad = info.ad or info.kisa_ad or key, kisa_ad = info.kisa_ad,
                              ciltler = {}, bekleyen = true }
        end
    end
    return out
end

--- Kütüphanede (katalogda) zaten olan ciltler çıkarılır.
function M.visiblePending(pending, series_list)
    local have = {}
    for _, s in ipairs(series_list or {}) do
        for _, v in ipairs(s.ciltler or {}) do have[M.normSlug(v.slug)] = true end
    end
    local out = {}
    for _, p in ipairs(pending or {}) do
        if not have[M.normSlug(p.slug)] then out[#out + 1] = p end
    end
    return out
end

--- Kısa durum: "sırada: 2." / "çevriliyor" / "hazırlanıyor" / "onay bekliyor".
function M.pendingShort(p)
    if p.durum == "sirada" and (p.sira or 0) > 0 then return "sırada: " .. p.sira .. "." end
    return M.PENDING_SHORT[p.durum] or "sırada"
end

--- Uzun durum cümlesi (ayrıntı penceresi).
function M.pendingText(p)
    if p.durum == "sirada" then
        if (p.sira or 0) > 0 then return "Çeviri sırasında: " .. p.sira .. ". kitap." end
        return "Çeviri sırasında."
    elseif p.durum == "cevriliyor" then
        return "Şu an çevriliyor."
    elseif p.durum == "hazirlaniyor" then
        return "Çevirisi bitti, epub hazırlanıyor."
    end
    return "Çevirisi bitti, yayımlanmak için onay bekliyor."
end

function M.pendingCoverUrl(path)
    return safeAsset(path) and (M.PENDING_BASE .. path) or nil
end

--- "eptran://bekleyen/knh-04" -> "knh-04"
function M.slugFromPending(path)
    if type(path) ~= "string" then return nil end
    local slug = path:match("^eptran://bekleyen/(.+)$")
    return slug and slug:match(PENDING_SLUG) and slug or nil
end

local function trailingNumber(slug)
    return tonumber(tostring(slug or ""):match("(%d+)$"))
end

function M.pendingVolume(p)
    return p.cilt or trailingNumber(p.slug)
end

--- Listede bekleyen cildin etiketi: "Cilt 8"; numarası bilinmiyorsa kısa adı. Sıradaki kitabın kısa adı
--- yüklenen dosyanın adından gelebilir ("monogatari_series_v08_-_…"), numara listedeki "cilt"ten.
function M.pendingLabel(p)
    local n = M.pendingVolume(p)
    return n and ("Cilt " .. n) or tostring(p.slug)
end

--- Bekleyen kitabın serisi: listede seri yazıyorsa o; yoksa kısa adın öneki ("knh-04" -> "knh")
--- katalogdaki bir serinin ciltleriyle aynıysa o seri. Bulunamazsa nil.
function M.pendingSeries(p, series_list)
    if p.seri then
        for _, s in ipairs(series_list or {}) do
            if s.klasor == p.seri then return s end
        end
    end
    local prefix = tostring(p.slug):match("^(.-)%-?%d+$")
    if not prefix or prefix == "" then return nil end
    for _, s in ipairs(series_list or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            if tostring(v.slug):match("^(.-)%-?%d+$") == prefix then return s end
        end
    end
    return nil
end

-- Aynı seri mi: katalog her okunuşta yeni tablolar üretir, kimlik yerine klasör adıyla karşılaştırılır.
local function sameSeries(a, b)
    if a == nil or b == nil then return false end
    return a == b or (a.klasor or a.ad) == (b.klasor or b.ad)
end

--- Bir serinin bekleyen ciltleri, cilt numarasına göre.
function M.pendingOfSeries(pending, series, series_list)
    local out = {}
    for _, p in ipairs(M.visiblePending(pending, series_list)) do
        if sameSeries(M.pendingSeries(p, series_list), series) then out[#out + 1] = p end
    end
    table.sort(out, function(a, b)
        local x, y = M.pendingVolume(a) or math.huge, M.pendingVolume(b) or math.huge
        if x ~= y then return x < y end
        return M.naturalLess(a.slug, b.slug)
    end)
    return out
end

--- Kitabı bitirince: sıradaki cilt (numarası bir fazlası) katalogda yoksa ama bekliyorsa o.
function M.nextPending(series_list, pending, slug)
    local vol, s = M.findVolume(series_list, slug)
    local n = trailingNumber(slug)
    if not (vol and n) then return nil end
    for _, p in ipairs(M.pendingOfSeries(pending, s, series_list)) do
        if M.pendingVolume(p) == n + 1 then return p end
    end
    return nil
end

--- Katalogdaki cilt (slug ile); yoksa nil, seri.
function M.findVolume(series_list, slug)
    for _, s in ipairs(series_list or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            if v.slug == slug then return v, s end
        end
    end
    return nil
end

--- Aynı serinin sıradaki cildi; yoksa nil. Ciltler numaralıysa yalnızca bir sonraki numara
--- sayılır: library'de 2-10 yokken 1. cildi bitirene "Cilt 11" önermek yanıltıcı olurdu.
function M.nextVolume(series_list, slug)
    local function num(s) local n = tostring(s or ""):match("(%d+)$"); return n and tonumber(n) end
    for _, s in ipairs(series_list or {}) do
        local vols = s.ciltler or {}
        for i, v in ipairs(vols) do
            if v.slug == slug then
                local nxt = vols[i + 1]
                if not nxt then return nil end
                local a, b = num(v.slug), num(nxt.slug)
                if a and b and b ~= a + 1 then return nil end
                return nxt, s
            end
        end
    end
    return nil
end

--- Öneri gövdesi (eptran-web POST /api/suggestions); geçersizse nil + sebep.
function M.buildSuggestion(args)
    local selected = M.trim(args.selected)
    local suggested = M.trim(args.suggested)
    if selected == "" then return nil, "Seçili metin boş." end
    if suggested == "" then return nil, "Önerilen metin boş olamaz." end
    if selected == suggested then return nil, "Metinde henüz bir değişiklik yapmadın." end
    if M.utf8Len(selected) > M.MAX_SELECTED then return nil, "Seçim çok uzun, daha kısa bir kısım seç." end
    if M.utf8Len(suggested) > M.MAX_SUGGESTED then return nil, "Öneri çok uzun." end
    if type(args.slug) ~= "string" or type(args.chapterIndex) ~= "number" then
        return nil, "Bu metnin hangi bölümde olduğu bulunamadı."
    end
    return {
        sourceKey = args.slug,
        chapterIndex = args.chapterIndex,
        selectedText = selected,
        contextBefore = M.utf8Tail(args.before or "", M.CONTEXT_CHARS),
        contextAfter = M.utf8Head(args.after or "", M.CONTEXT_CHARS),
        suggestedText = suggested,
        note = args.note or "typo",
    }
end

--[[
Bookshelf rafı seri seri (eklenti 1.6.0). Raf "fetch" kipinde: üst düzeyde her seri bir klasör
(Bookshelf'te seri kutusu), dokununca o serinin ciltleri (yayımlanmış ve bekleyen) cilt sırasıyla
açılır. Tek cildi olan seri klasör değil, o cildin kendisi olarak durur (MangaDex rafındaki gibi).
Serisi bilinmeyen bekleyen kitaplar üst düzeyde, klasörlerden sonra durur. Raf düzenleyicideki
"Görünüm: bütün ciltler" eski düz listeyi verir.
]]

--- Serinin kalıcı anahtarı (klasör adı; yoksa görünen adı).
function M.seriesKey(s)
    return s and (s.klasor or s.ad) or nil
end

local function recordNumber(r)
    return tonumber(r.series_num) or math.huge
end

local function byNumber(a, b)
    local x, y = recordNumber(a), recordNumber(b)
    if x ~= y then return x < y end
    return M.naturalLess(a.title or "", b.title or "")
end

local function byTitle(a, b)
    return M.naturalLess((a.title or ""):lower(), (b.title or ""):lower())
end

--- Bir serinin ciltleri (yayımlanmış ve bekleyen), cilt sırasıyla.
function M.seriesMembers(records, key)
    local out = {}
    for _, r in ipairs(records or {}) do
        if r.eptran_series ~= nil and r.eptran_series == key then out[#out + 1] = r end
    end
    table.sort(out, byNumber)
    return out
end

--- Seri klasörünün içindeki kayıtlar: başlık "Cilt 5 · çevriliyor". Kapağın altına sığan tek satırda
--- bütün ciltler "The Apothecary…" diye aynı görünüyordu; seri adı zaten üstte yazıyor.
function M.volumeRecords(records)
    local out = {}
    for i, r in ipairs(records or {}) do
        local c = {}
        for k, v in pairs(r) do c[k] = v end
        if r.series_num then
            local durum = r.eptran_durum or (r.eptran_state == "guncelleme" and "güncelle") or nil
            c.title = "Cilt " .. r.series_num .. (durum and (" · " .. durum) or "")
            c.display_title = c.title
        end
        out[i] = c
    end
    return out
end

--- Üst düzey: seri klasörleri (ada göre), ardından serisiz kitaplar (başlığa göre).
function M.seriesFolders(records, series_list)
    local folders, loose, seen = {}, {}, {}
    for _, s in ipairs(series_list or {}) do
        local key = M.seriesKey(s)
        if key and not seen[key] then
            seen[key] = true
            local books = M.seriesMembers(records, key)
            if #books == 1 then
                loose[#loose + 1] = books[1]
            elseif #books > 1 then
                local name = s.kisa_ad or s.ad or key
                local cover
                for _, b in ipairs(books) do
                    -- Güncellemesi olan cilt varsa klasörün kapağında da işaret görünsün.
                    if b.cover_image_path and b.eptran_state == "guncelleme" then cover = b.cover_image_path; break end
                    cover = cover or b.cover_image_path
                end
                folders[#folders + 1] = {
                    is_folder = true, series = true,
                    id = "eptran-seri:" .. key,
                    filepath = M.REMOTE_PREFIX .. "seri/" .. key,
                    title = name, display_title = name, label = name,
                    author = books[1].author, authors = books[1].authors,
                    series_name = name,
                    cover_image_path = cover,
                    books = books, book_count = #books,
                    eptran_series = key,
                    drill = { label = name, eptran_series = key },
                }
            end
        end
    end
    for _, r in ipairs(records or {}) do
        if r.eptran_series == nil or not seen[r.eptran_series] then loose[#loose + 1] = r end
    end
    table.sort(folders, byTitle)
    table.sort(loose, byTitle)
    for _, r in ipairs(loose) do folders[#folders + 1] = r end
    return folders
end

--- Düz görünüm: seri sırası (katalogdaki), seri içinde cilt sırası; serisizler sonda.
function M.flatOrder(records, series_list)
    local rank = {}
    for i, s in ipairs(series_list or {}) do
        local key = M.seriesKey(s)
        if key and not rank[key] then rank[key] = i end
    end
    local out = {}
    for i, r in ipairs(records or {}) do out[i] = r end
    table.sort(out, function(a, b)
        local x = a.eptran_series and rank[a.eptran_series] or math.huge
        local y = b.eptran_series and rank[b.eptran_series] or math.huge
        if x ~= y then return x < y end
        if x == math.huge then return byTitle(a, b) end
        return byNumber(a, b)
    end)
    return out
end

--- Sayfalama: items[offset+1 .. offset+limit] ve toplam.
function M.page(items, offset, limit)
    offset = math.max(0, math.floor(tonumber(offset) or 0))
    local last = #items
    if tonumber(limit) then last = math.min(last, offset + math.floor(limit)) end
    local out = {}
    for i = offset + 1, last do out[#out + 1] = items[i] end
    return out, #items
end

--[[
Cihazdaki ciltleri tanıma (eklenti 1.6.1). İndirme kaydı yalnızca eklentinin indirdiklerini
bilir; eklentiden önce, tarayıcıyla ya da OPDS ile indirilmiş, yeri ya da adı değişmiş bir cilt
rafta indirilmemiş (bulut simgeli) görünüyordu. Bir epub'ın hangi cilt olduğu şunlardan anlaşılır:
  - dosya adı: <slug>_tr.epub (eklentinin ve Release'in verdiği ad; slugFromPath)
  - kimlik: eptran-<slug>-tr (epub'ın dc:identifier'ı; KOReader açılmış kitabın bilgisinde tutar)
  - seri + sıra: Türkçe bir kitabın seri adı katalogdaki bir seriyle, sıra numarası o serinin tek
    bir cildiyle uyuyorsa (kimliği okunamayan eski KOReader sürümleri için). Dil şartı İngilizce
    aslın Türkçe cilt sanılmasını önler.
]]

--[[
KOReader'ın JSON okuyucusu null'u bir FONKSİYONA çevirir; ayar yazıcısı (dump) da onu dosyaya
"function: 0x..." diye yazar ve dosya bir daha okunamaz: bütün ayarlar (indirme kaydı dahil)
sıfırlanır. 1.5.0-1.6.2 arasında bekleyenler listesindeki "seri": null yüzünden her açılışta
böyle oluyordu. Bu yüzden ağdan gelen her JSON buradan geçer: null alanlar atılır.
]]
function M.cleanJson(v)
    local t = type(v)
    if t == "table" then
        for k, x in pairs(v) do v[k] = M.cleanJson(x) end
        return v
    end
    if t == "string" or t == "number" or t == "boolean" then return v end
    return nil
end

--- Yukarıdaki hatayla bozulmuş ayar dosyasının onarılmış metni; onarılacak bir şey yoksa nil.
function M.repairSettings(text)
    if type(text) ~= "string" then return nil end
    local compile = loadstring or load
    if compile(text) then return nil end
    local fixed, n = text:gsub("(%] = )function: %w+,", "%1nil,")
    if n > 0 and compile(fixed) then return fixed end
    return nil
end

--- "az önce", "12 dk önce", "3 saat önce", "2 gün önce"
function M.agoText(seconds)
    local m = math.floor((tonumber(seconds) or 0) / 60)
    if m < 1 then return "az önce" end
    if m < 60 then return m .. " dk önce" end
    if m < 48 * 60 then return math.floor(m / 60) .. " saat önce" end
    return math.floor(m / (24 * 60)) .. " gün önce"
end

--- "eptran-knh-1-tr" -> "knh-1". Alanda birden çok kimlik olabilir (satır satır).
function M.slugFromIdentifier(ids)
    if type(ids) ~= "string" then return nil end
    return ids:lower():match("eptran%-([%l%d][%l%d%-]-)%-tr%f[^%w%-]")
end

--- OPF metnindeki dc:identifier'lardan cilt adı; yoksa nil.
function M.slugFromOpf(text)
    if type(text) ~= "string" then return nil end
    for id in text:gmatch("<%w*:?identifier[^>]*>([^<]*)<") do
        local slug = M.slugFromIdentifier(id)
        if slug then return slug end
    end
    return nil
end

local function normName(s)
    if type(s) ~= "string" then return nil end
    s = s:lower():gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return s ~= "" and s or nil
end

--- KOReader'ın kitap bilgisinden (doc_props: identifiers, language, series, series_index) cilt adı.
function M.slugFromProps(props, series_list)
    if type(props) ~= "table" then return nil end
    local slug = M.slugFromIdentifier(props.identifiers)
    if slug then return slug end
    local lang = type(props.language) == "string" and props.language:lower() or ""
    if not lang:match("^tr") then return nil end
    local name, idx = normName(props.series), tonumber(props.series_index)
    if not (name and idx) then return nil end
    local hit
    for _, s in ipairs(series_list or {}) do
        if normName(s.kisa_ad) == name or normName(s.ad) == name then
            for _, v in ipairs(s.ciltler or {}) do
                if trailingNumber(v.slug) == idx then
                    if hit and hit ~= v.slug then return nil end -- iki cilde uyuyor: tahmin etme
                    hit = v.slug
                end
            end
        end
    end
    return hit
end

local function copyTable(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

--[[
Cihazda bulunup indirme kaydında olmayan (ya da kayıttaki yolu artık bulunmayan) ciltleri kayda
katar. Saf: found normSlug -> { path, size }, exists function(path) -> bool.
Dönüş: slug -> yeni kayıt, yalnızca değişenler (boşsa kayda yazılacak bir şey yok).
  - Yeri değişmiş dosyanın boyutu kayıttakiyle aynıysa sürüm bilgisi (updated_at) korunur.
  - Sürümü bilinmeyen dosya, boyutu Release'tekiyle aynıysa güncel sayılır; değilse rafta
    "güncelleme var" görünür (eklentiden önce indirilmiş eski bir baskı olabilir).
]]
function M.adoptLocal(series_list, books, found, releases, exists)
    books, found = books or {}, found or {}
    exists = exists or function() return false end
    local out = {}
    for _, s in ipairs(series_list or {}) do
        for _, v in ipairs(s.ciltler or {}) do
            local info = books[v.slug]
            local here = type(info) == "table" and info.path ~= nil and exists(info.path) or false
            local f = found[M.normSlug(v.slug)]
            local new
            if not here and type(f) == "table" and f.path then
                new = { path = f.path, size = f.size, bulundu = true }
                if type(info) == "table" and info.size and f.size and info.size == f.size then
                    new.updated_at = info.updated_at
                end
                info, here = new, true
            end
            local rel = releases and releases[v.slug]
            if here and info.updated_at == nil and type(rel) == "table" and rel.updated_at
                    and rel.size and info.size and tonumber(info.size) == tonumber(rel.size) then
                new = new or copyTable(info)
                new.updated_at = rel.updated_at
            end
            if new then out[v.slug] = new end
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Önerilerim ve "Bu kimdi?" (bkz. eptranreader.lua)
-- ---------------------------------------------------------------------------

M.SUGGESTION_LABEL = {
    gonderilecek = "gönderilecek",
    pending = "gönderildi",
    pr_open = "onay bekliyor",
    merged = "kütüphanede ✓",
    rejected = "kabul edilmedi",
    hata = "gönderilemedi",
}
M.SUGGESTIONS_KEEP = 100

--- En yeni SUGGESTIONS_KEEP öneri kalır; henüz gönderilmemiş olan hiç atılmaz.
function M.trimSuggestions(list)
    local out = {}
    for i, o in ipairs(list) do
        if i <= M.SUGGESTIONS_KEEP or o.durum == "gonderilecek" then out[#out + 1] = o end
    end
    return out
end

local TITLES = {}
for _, w in ipairs{ "Hanım", "Bey", "Efendi", "Prens", "Prenses", "İmparator", "İmparatoriçe", "Doktor",
                    "Usta", "Eş", "Leydi", "Lord" } do TITLES[w] = true end
function M.isTitle(word) return TITLES[word] == true end

--- Seçimden ad: "“Maomao’nun" -> "Maomao". Ad olamayacak kadar uzunsa ya da harf yoksa nil.
function M.cleanName(text)
    if type(text) ~= "string" then return nil end
    -- Çok baytlı işaretler karakter sınıfına konamaz: önce düz karşılığına çevrilir.
    local s = text:gsub("’", "'"):gsub("‘", "'"):gsub("“", '"'):gsub("”", '"'):gsub("…", ".")
        :gsub("\194\160", " "):gsub("%s+", " ")
    s = s:gsub("^[%s%p]+", "")
    s = s:gsub("'.*$", ""):gsub("[%s%p]+$", "")
    local _, spaces = s:gsub(" ", "")
    local n = M.utf8Len(s)
    if n < 2 or n > 40 or spaces > 3 or not s:find("[%a\128-\255]") then return nil end
    if M.isTitle(s) then return nil end
    return s
end

--- Eşleşme adın tamamı mı: "Lin" araması "Lindsay"ı değil "Lin’in"i bulsun.
function M.isWholeName(prefix, suffix)
    prefix, suffix = prefix or "", suffix or ""
    if prefix:find("[%a\128-\255]$") then
        local tail = prefix:sub(-3)
        if tail ~= "“" and tail ~= "‘" and tail ~= "’" and tail ~= "—" then return false end
    end
    if suffix == "" or suffix:find("^[%s%p]") then return true end
    local head = suffix:sub(1, 3)
    return head == "’" or head == "‘" or head == "”" or head == "…" or head == "—"
end

--- Kelimenin önünde duruyorsa alıntıya katılan işaretler.
M.OPENING = { ["“"] = true, ["‘"] = true, ["("] = true, ["«"] = true, ["\""] = true, ["'"] = true }

--- Karakter tablosunda { ad = tanım } adı bulur: önce tam ad, sonra adı bir kelimesi olarak taşıyan
--- (en çok 3). "Gyokuyou Hanım" seçilince "Gyokuyou" da denenir. Döner: { { ad, tanim } }.
function M.findCharacter(map, name)
    if type(map) ~= "table" then return {} end
    if type(map[name]) == "string" then return { { ad = name, tanim = map[name] } } end
    local out = {}
    for ad, tanim in pairs(map) do
        if type(ad) == "string" and type(tanim) == "string"
                and (" " .. ad .. " "):find(" " .. name .. " ", 1, true) then
            out[#out + 1] = { ad = ad, tanim = tanim }
        end
    end
    table.sort(out, function(a, b) return a.ad < b.ad end)
    while #out > 3 do table.remove(out) end
    if #out == 0 then
        local first = name:match("^(%S+) ")
        if first and not M.isTitle(first) then return M.findCharacter(map, first) end
    end
    return out
end

--- Aynı serinin ciltlerindeki tanımlar, yeniden eskiye en çok 2 cilt; sonraki ciltlere bakılmaz.
--- with_current: okunan cildin kendi tanımı da (en başta). O tanım cildin tamamını özetlediği için
--- sonunu ele verebilir; ayarlardan kapatılır. get(slug) -> { ad = tanım } ya da nil.
function M.priorCharacters(series_list, slug, name, get, with_current)
    local _, s = M.findVolume(series_list, slug)
    local n = trailingNumber(slug)
    if not (s and n) then return {} end
    local vols = {}
    for _, v in ipairs(s.ciltler) do
        local k = trailingNumber(v.slug)
        if k and (k < n or (with_current and k == n)) then vols[#vols + 1] = { slug = v.slug, n = k } end
    end
    table.sort(vols, function(a, b) return a.n > b.n end)
    local out = {}
    for _, v in ipairs(vols) do
        local hits = M.findCharacter(get(v.slug), name)
        if #hits > 0 then out[#out + 1] = { cilt = v.n, bu = v.n == n, kisiler = hits } end
        if #out == 2 then break end
    end
    return out
end

--- ozet.json'dan { karakterler = { ad = tanım }, kisa, uzun, uclar = { … } }; dosya beklenen
--- biçimde değilse nil.
function M.parseSummary(data)
    if type(data) ~= "table" then return nil end
    local out = { karakterler = {}, uclar = {} }
    for ad, tanim in pairs(type(data.karakterler) == "table" and data.karakterler or {}) do
        if type(ad) == "string" and type(tanim) == "string" then out.karakterler[ad] = tanim end
    end
    for _, k in ipairs{ "kisa", "uzun" } do
        if type(data[k]) == "string" and M.trim(data[k]) ~= "" then out[k] = M.trim(data[k]) end
    end
    for _, u in ipairs(type(data.acik_uclar) == "table" and data.acik_uclar or {}) do
        if type(u) == "string" and M.trim(u) ~= "" then out.uclar[#out.uclar + 1] = M.trim(u) end
    end
    return out
end

--- Okunan ciltten ÖNCEKİ, özeti olan en yakın yayımlı cilt: { cilt, slug, arada, ozet } ya da nil.
--- arada: iki cilt arasında yayımlanmamış (özeti olmayan) cilt var mı. get(slug) -> parseSummary sonucu.
function M.previousSummary(series_list, slug, get)
    local _, s = M.findVolume(series_list, slug)
    local n = trailingNumber(slug)
    if not (s and n) then return nil end
    local best
    for _, v in ipairs(s.ciltler) do
        local k = trailingNumber(v.slug)
        if k and k < n and (not best or k > best.cilt) then
            local o = get(v.slug)
            if type(o) == "table" and (o.uzun or o.kisa) then
                best = { cilt = k, slug = v.slug, arada = k < n - 1, ozet = o }
            end
        end
    end
    return best
end

function M.summaryText(prev)
    local o = prev.ozet
    local t = { o.uzun or o.kisa }
    if #(o.uclar or {}) > 0 then
        t[#t + 1] = "\nAklında kalsın:"
        for _, u in ipairs(o.uclar) do t[#t + 1] = "• " .. u end
    end
    if prev.arada then
        t[#t + 1] = "\nBu cilt ile okuduğun cilt arasındaki ciltler henüz kütüphanede yok."
    end
    return table.concat(t, "\n")
end

--- Kitap metninde mi: içindekiler sayfası (nav) ve bölüm başlıkları sayılmaz.
function M.isBodyText(xpointer)
    if type(xpointer) ~= "string" then return true end
    return not (xpointer:find("/nav[/%[]") or xpointer:find("/h[1-6][/%[]") or xpointer:find("/h[1-6]$"))
end

--- Gösterilecek yerler: farklı sayfalardan ilk n tanesi ve (onlardan ilerideyse) en sonuncusu.
function M.pickMentions(seen, n)
    local first, pages = {}, {}
    for _, m in ipairs(seen) do
        if #first == n then break end
        if not pages[m.sayfa] then pages[m.sayfa] = true; first[#first + 1] = m end
    end
    local last = seen[#seen]
    if not last or pages[last.sayfa] then last = nil end
    return first, last
end

--- "a b c" -> "a b d" değişikliğinin yalnızca farklı kısmı ("c → d"). Bir taraf boş kalıyorsa ya da
--- fark tek başına anlaşılmıyorsa yanındaki bir kelime de alınır.
function M.diffText(before, after)
    local function words(s)
        local out = {}
        for w in tostring(s or ""):gmatch("%S+") do out[#out + 1] = w end
        return out
    end
    local a, b = words(before), words(after)
    local i = 0
    while i < #a and i < #b and a[i + 1] == b[i + 1] do i = i + 1 end
    local j = 0
    while j < #a - i and j < #b - i and a[#a - j] == b[#b - j] do j = j + 1 end
    if #a - i - j == 0 or #b - i - j == 0 then
        if i > 0 then i = i - 1 elseif j > 0 then j = j - 1 end
    end
    local function part(t)
        local s = table.concat(t, " ", i + 1, #t - j)
        return (i > 0 and "…" or "") .. s .. (j > 0 and "…" or "")
    end
    return part(a) .. " → " .. part(b)
end

--- early: okuyucu cildin ilk yarısında. Bu cildin tanımı cildin TAMAMINI özetler (4. cildin başında
--- Shisui'ye bakan, sonundaki sürprizi ilk satırda okuyordu): önceki bir ciltte de tanım varsa önce o
--- gösterilir, bu cildinki uyarısıyla en alta iner. Başka tanım yoksa üstte kalır.
function M.whoText(prior, seen, early)
    local t, late = {}, {}
    local has_older = false
    for _, c in ipairs(prior) do has_older = has_older or not c.bu end
    for _, c in ipairs(prior) do
        local out, baslik = t, c.bu and "Bu ciltte:" or ("Cilt " .. c.cilt .. ":")
        if c.bu and early and has_older then
            out, baslik = late, "Bu cildin tamamına göre (ilerisini söyleyebilir):"
        end
        out[#out + 1] = baslik
        for _, k in ipairs(c.kisiler) do out[#out + 1] = k.ad .. ": " .. k.tanim end
        out[#out + 1] = ""
    end
    local function line(m)
        return "• " .. (m.bolum and (m.bolum .. ", ") or "") .. "s. " .. m.sayfa .. "\n  " .. m.metin
    end
    if #seen == 0 then
        t[#t + 1] = "Bu ciltte buraya kadar geçmiyor."
    else
        local first, last = M.pickMentions(seen, 3)
        t[#t + 1] = "Bu ciltte buraya kadar " .. #seen .. " kez geçiyor. İlk geçtiği "
            .. (#first > 1 and "yerler:" or "yer:")
        for _, m in ipairs(first) do t[#t + 1] = line(m) end
        if last then
            t[#t + 1] = ""
            t[#t + 1] = "En son:"
            t[#t + 1] = line(last)
        end
    end
    t[#t + 1] = ""
    for _, l in ipairs(late) do t[#t + 1] = l end
    t[#t + 1] = "Geçtiği yerlerde okuduğun sayfadan sonrası gösterilmez."
    return table.concat(t, "\n")
end

return M
