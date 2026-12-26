-- Rafa dönüş: hiçbir şey yeniden inmez. Sonra 2. cilt yenilenir, 4. cilt yayımlanır: bildirimler.
return function(S)
    local json, lib = require("json"), require("eptranlib")
    S.gorunene("Fener Kulesi", 30) S.bekle(3)
    S.dogru(S.istekler() == "200 main/koreader/version.json", "katalog ve kapaklar yeniden inmedi", S.istekler())
    local f = io.open(require("datastorage"):getSettingsDir() .. "/eptran.lua")
    S.dogru(not f:read("*a"):find("function:", 1, true), "ayar dosyası sağlam") f:close()

    local out = {}
    require("socket.http").request{ url = lib.RELEASES_API, sink = require("ltn12").sink.table(out) }
    local rel = table.concat(out):gsub('("name": "fnr%-2_tr%.epub".-"updated_at": ")[^"]+', "%12027-01-01T00:00:00Z")
    out = {}
    require("socket.http").request{ url = lib.CATALOG_URL, sink = require("ltn12").sink.table(out) }
    local kat = json.decode(table.concat(out))
    local v = {}
    for k, x in pairs(kat.seriler[1].ciltler[3]) do v[k] = x end
    v.slug, v.baslik = "fnr-4", "Lantern Tower: Volume 04"
    table.insert(kat.seriler[1].ciltler, v)
    S.vekil("kur", { metin = { [lib.RELEASES_API] = rel, [lib.CATALOG_URL] = json.encode(kat) } })
    S.vekil("sil")
    S.cek(450, 550, 450, 1050) -- rafı aşağı çek
    S.dogru(S.bul("eptran yenileniyor…"), "aşağı çekince yenilendiği görünüyor", (S.ust()))
    S.dogru(S.gorunene("Bir kitabının yeni sürümü var", 30) and S.bul("Lantern Tower: Volume 02"), "güncelleme bildirimi")
    S.foto("07_bildirim")
    S.dogru(S.istekler():find("304 bekleyenler/bekleyenler.json", 1, true), "değişmeyen dosya yeniden inmedi", S.istekler())
    S.bas("Sonra") S.bekle(0.5)
    S.dogru(S.bul("Yeni cilt yayımlandı") and S.bul("Lantern Tower: Volume 04"), "yeni cilt bildirimi", (S.ust()))
    S.bas("Sonra") S.bekle(0.5)
end
