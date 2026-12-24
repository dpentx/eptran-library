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
M.PLUGIN_VERSION = "1.4.1"
M.REMOTE_PREFIX = "eptran://"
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
    if #vols == 0 then return "boş" end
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
                series_num = num and tostring(tonumber(num)) or nil,
                cover_image_path = cover(v.slug),
                format = "EPUB",
                eptran_slug = v.slug,
                eptran_state = state,
            }
            if state == "guncelleme" then
                rec.display_title = v.baslik .. " (güncelleme var)"
            end
            if not here then
                rec.status, rec.read_status = "unread", "unread"
                rec.book_pct, rec.percent_finished = 0, 0
            end
            out[#out + 1] = rec
        end
    end
    return out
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

return M
