--[[
eptran eklentisinin kendini güncellemesi (tek dokunuşla, kullanıcı onayıyla; sessiz değil).

Akış (bkz. main.lua Eptran:selfUpdate):
  1. Release'teki zip indirilir (koreader etiketi; adres sabit).
  2. Zip açılır: önce KOReader'ın güncel arşiv kütüphanesi (ffi/archiver, libarchive), yoksa eski
     sürümlerdeki Device:unpackArchive. İkisi de yoksa güncelleme yapılmaz, elle kurulum tarifi
     gösterilir.
  3. Doğrulama: gerekli dosyalar var mı, sürüm beklenen sürüm mü (Release henüz yenilenmediyse
     eski zip kurulmasın), her .lua dosyası derleniyor mu (bozuk indirme kurulmasın).
  4. Kurulum: mevcut dosyalar önce yedek klasörüne KOPYALANIR, sonra yeni dosyalar eklenti
     klasörüne yazılır. Yazmada hata olursa yedekten geri yüklenir. Klasör taşınmaz/yeniden
     adlandırılmaz; yalnızca dosya yazılır (her cihazda en güvenli yol).
  5. KOReader yeniden başlatılınca yeni sürüm yüklenir. Menüdeki "Önceki sürüme dön" yedeği
     geri koyar.

Yedek ve geçici klasörler plugins klasörünün içinde, adları ".koplugin" ile bitmediği için
KOReader onları eklenti sanmaz.
]]

local lfs = require("libs/libkoreader-lfs")

local M = {}

M.ZIP_URL = "https://github.com/dpentx/eptran-library/releases/download/koreader/eptran.koplugin.zip"
M.PREFIX = "eptran.koplugin/"
M.STAGING = ".eptran-guncelleme"
M.BACKUP = ".eptran.koplugin.yedek"
M.REQUIRED = { "main.lua", "_meta.lua", "eptranlib.lua", "eptranbg.lua", "eptranshelf.lua", "eptranreader.lua",
    "eptranupdate.lua" }
M.MAX_FILE = 2 * 1024 * 1024

local function mode(path)
    return lfs.attributes(path, "mode")
end

local function parentOf(path)
    return (path:gsub("/+$", "")):match("^(.*)/[^/]+$")
end

function M.makePath(path)
    if mode(path) == "directory" then return true end
    local parent = parentOf(path)
    if parent and parent ~= "" and mode(parent) ~= "directory" then
        local ok, err = M.makePath(parent)
        if not ok then return nil, err end
    end
    if mode(path) == "directory" then return true end
    return lfs.mkdir(path)
end

--- Klasörü içiyle siler (yalnızca bu modülün kendi geçici/yedek klasörleri için kullanılır).
function M.removeTree(path)
    local m = mode(path)
    if m == nil then return true end
    if m ~= "directory" then return os.remove(path) end
    for name in lfs.dir(path) do
        if name ~= "." and name ~= ".." then
            local ok, err = M.removeTree(path .. "/" .. name)
            if not ok then return nil, err end
        end
    end
    return lfs.rmdir(path)
end

local function readFile(path)
    local fh = io.open(path, "rb")
    if not fh then return nil end
    local data = fh:read("*a")
    fh:close()
    return data
end

local function writeFile(path, data)
    local fh, err = io.open(path, "wb")
    if not fh then return nil, err end
    local ok, werr = fh:write(data)
    fh:close()
    if not ok then return nil, werr end
    return true
end

--- Arşivdeki yolu eklenti klasörüne göre güvenli göreli yola çevirir; değilse nil.
--- Yalnızca "eptran.koplugin/" altındaki, ".." içermeyen, sade karakterli dosyalar kabul edilir.
function M.safeEntry(path)
    if type(path) ~= "string" or path:sub(1, #M.PREFIX) ~= M.PREFIX then return nil end
    local rel = path:sub(#M.PREFIX + 1)
    if rel == "" or rel:find("%.%.") or rel:find("//") or rel:sub(1, 1) == "/"
            or not rel:match("^[%w%._%-/]+$") then
        return nil
    end
    return rel
end

--- Zip tam inmiş mi: tam bir zip, dosyanın tam sonunda biten "merkez dizin sonu" kaydı (PK\5\6
--- + yorum) taşır; yarım inen dosyada bu kayıt olmaz. (libarchive, dosya sınırında kesilmiş
--- bir zip'i hata vermeden "bitti" sayabiliyor; bu denetim o durumu yakalar.)
function M.zipComplete(path)
    local fh = io.open(path, "rb")
    if not fh then return false end
    local size = fh:seek("end")
    if not size or size < 22 then fh:close(); return false end
    local n = math.min(size, 22 + 65535)
    fh:seek("set", size - n)
    local tail = fh:read(n) or ""
    fh:close()
    local init = 1
    while true do
        local s = tail:find("PK\5\6", init, true)
        if not s then return false end
        local lo, hi = tail:byte(s + 20, s + 21)
        if lo and hi and s + 21 + lo + hi * 256 == #tail then return true end
        init = s + 1
    end
end

local INCOMPLETE = "zip yarım inmiş ya da bozuk (bağlantını kontrol edip yeniden dene)"

--- Zip içeriği belleğe: { [göreli_yol] = içerik }. archiver = require("ffi/archiver").
function M.readZipArchiver(zip_path, archiver)
    if not M.zipComplete(zip_path) then return nil, INCOMPLETE end
    local arc = archiver.Reader:new()
    if not arc:open(zip_path) then
        return nil, "zip açılamadı: " .. tostring(arc.err or "?")
    end
    local paths = {}
    for entry in arc:iterate() do
        if entry.mode == "file" and M.safeEntry(entry.path) then
            if (tonumber(entry.size) or 0) > M.MAX_FILE then
                arc:close()
                return nil, "beklenmedik büyüklükte dosya: " .. entry.path
            end
            paths[#paths + 1] = entry.path
        end
    end
    if arc.err then
        -- Yarım inen zip'te listeleme hata vermeden erken biter; hata bilgisi arc.err'de kalır
        -- (close() onu sildiği için önce alınır).
        local err = arc.err
        arc:close()
        return nil, "zip bozuk ya da yarım inmiş: " .. tostring(err)
    end
    local files = {}
    for _, p in ipairs(paths) do
        local content = arc:extractToMemory(p)
        if not content then
            local err = arc.err
            arc:close()
            return nil, "okunamadı: " .. p .. (err and (" (" .. tostring(err) .. ")") or "")
        end
        files[M.safeEntry(p)] = content
    end
    arc:close()
    return files
end

--- Eski KOReader: Device:unpackArchive ile geçici klasöre açıp dosyaları oku (düz klasör).
function M.readZipUnpack(zip_path, unpack, staging)
    if not M.zipComplete(zip_path) then return nil, INCOMPLETE end
    M.removeTree(staging)
    local okp, perr = M.makePath(staging)
    if not okp then return nil, "geçici klasör açılamadı: " .. tostring(perr) end
    local ok, err = unpack(zip_path, staging)
    if not ok then
        M.removeTree(staging)
        return nil, "zip açılamadı: " .. tostring(err or "?")
    end
    local dir = staging .. "/" .. M.PREFIX:sub(1, -2)
    if mode(dir) ~= "directory" then
        M.removeTree(staging)
        return nil, "zip beklenen biçimde değil"
    end
    local files = {}
    for name in lfs.dir(dir) do
        local rel = M.safeEntry(M.PREFIX .. name)
        if rel and mode(dir .. "/" .. name) == "file" then
            files[rel] = readFile(dir .. "/" .. name)
        end
    end
    M.removeTree(staging)
    return files
end

--- Doğrular; döner: sürüm | nil, sebep. compile: loadstring/load.
function M.validate(files, expected_version, compile)
    if type(files) ~= "table" then return nil, "boş arşiv" end
    for _, req in ipairs(M.REQUIRED) do
        if type(files[req]) ~= "string" or files[req] == "" then
            return nil, "eksik dosya: " .. req
        end
    end
    local version = files["eptranlib.lua"]:match('PLUGIN_VERSION%s*=%s*"([%d%.]+)"')
    if not version then return nil, "sürüm bilgisi bulunamadı" end
    if expected_version and version ~= expected_version then
        return nil, "indirilen sürüm " .. version .. ", beklenen " .. expected_version
            .. " (yeni sürüm henüz hazırlanıyor olabilir, birkaç dakika sonra tekrar dene)"
    end
    for rel, content in pairs(files) do
        if rel:match("%.lua$") then
            local fn = compile(content, "=" .. rel)
            if not fn then return nil, "bozuk dosya: " .. rel end
        end
    end
    return version
end

local function listFiles(dir)
    local out = {}
    if mode(dir) ~= "directory" then return out end
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." and mode(dir .. "/" .. name) == "file" then
            out[#out + 1] = name
        end
    end
    table.sort(out)
    return out
end

--- Klasördeki düz dosyaları başka klasöre kopyalar (yedek almak / yedekten dönmek için).
local function copyFlat(from, to)
    M.removeTree(to)
    local ok, err = M.makePath(to)
    if not ok then return nil, err end
    for _, name in ipairs(listFiles(from)) do
        local data = readFile(from .. "/" .. name)
        if not data then return nil, "okunamadı: " .. name end
        local w, werr = writeFile(to .. "/" .. name, data)
        if not w then return nil, werr end
    end
    return true
end

--- Kurulum: yedek al; yeni dosyaları önce geçici adla (".yeni") yaz, hepsi yazılınca yerlerine
--- taşı. Yer yoksa ya da yazılamazsa eski dosyalara hiç dokunulmaz; taşıma sırasında bir sorun
--- olursa yedekten geri yüklenir. (Eski ve yeni dosyaların karıştığı an böylece çok kısa kalır.)
function M.install(plugin_dir, files)
    local parent = parentOf(plugin_dir)
    if not parent then return nil, "eklenti klasörü bulunamadı" end
    local backup = parent .. "/" .. M.BACKUP
    local okb, berr = copyFlat(plugin_dir, backup)
    if not okb then return nil, "eski sürüm yedeklenemedi: " .. tostring(berr) end
    local names = {}
    for rel in pairs(files) do names[#names + 1] = rel end
    table.sort(names)
    local staged = {}
    local function cleanup()
        for _, tmp in ipairs(staged) do os.remove(tmp) end
    end
    for _, rel in ipairs(names) do
        local target = plugin_dir .. "/" .. rel
        local dir = parentOf(target)
        if dir ~= plugin_dir and not M.makePath(dir) then
            cleanup()
            return nil, "klasör açılamadı (" .. rel .. "); eski sürüme dokunulmadı"
        end
        local tmp = target .. ".yeni"
        local okw, werr = writeFile(tmp, files[rel])
        if not okw then
            os.remove(tmp)
            cleanup()
            return nil, "yazılamadı (" .. rel .. "): " .. tostring(werr) .. "; eski sürüme dokunulmadı"
        end
        staged[#staged + 1] = tmp
    end
    for _, rel in ipairs(names) do
        local target = plugin_dir .. "/" .. rel
        local tmp = target .. ".yeni"
        if not os.rename(tmp, target) then
            -- Bazı dosya sistemleri var olan dosyanın üzerine taşımaz: doğrudan yaz.
            local okw = writeFile(target, files[rel])
            os.remove(tmp)
            if not okw then
                cleanup()
                local okr = M.restore(plugin_dir)
                return nil, "yerine konamadı (" .. rel .. "); "
                    .. (okr and "eski sürüm geri yüklendi" or "eski sürüm geri yüklenemedi, elle kur")
            end
        end
    end
    return true
end

function M.hasBackup(plugin_dir)
    local parent = parentOf(plugin_dir or "")
    return parent ~= nil and mode(parent .. "/" .. M.BACKUP .. "/main.lua") == "file"
end

--- Yedekteki dosyaları eklenti klasörüne geri yazar.
function M.restore(plugin_dir)
    local parent = parentOf(plugin_dir or "")
    if not parent then return nil, "eklenti klasörü bulunamadı" end
    local backup = parent .. "/" .. M.BACKUP
    if mode(backup .. "/main.lua") ~= "file" then return nil, "yedek yok" end
    for _, name in ipairs(listFiles(backup)) do
        local data = readFile(backup .. "/" .. name)
        local ok, err = data and writeFile(plugin_dir .. "/" .. name, data)
        if not ok then return nil, "geri yüklenemedi (" .. name .. "): " .. tostring(err) end
    end
    return true
end

return M
