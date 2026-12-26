-- Birden çok cildin yeni sürümü çıkmış: tek dokunuşla sırayla hepsi güncellenir, araya soru girmez.
return function(S)
    local lib = require("eptranlib")
    S.gorunene("Fener Kulesi", 30) S.bekle(2)
    local out = {}
    require("socket.http").request{ url = lib.RELEASES_API, sink = require("ltn12").sink.table(out) }
    local yeni = table.concat(out):gsub('"updated_at": "[^"]+"', '"updated_at": "2027-02-02T00:00:00Z"')
    S.vekil("kur", { metin = { [lib.RELEASES_API] = yeni } })
    S.menu("Güncellemeleri denetle").callback()
    S.gorunene("Hepsini güncelle", 20)
    S.dogru(S.bul("2 cilt · ~6 MB") and S.bul("Lantern Tower: Volume 01") and S.bul("Lantern Tower: Volume 03"),
        "yalnızca cihazdaki iki cilt listede", (S.ust()))
    S.foto("13_guncellemeler")
    S.donmaSifirla()
    S.bas("Hepsini güncelle")
    S.dogru(S.gorunene("Güncelleniyor (1/2)", 10), "birinci iniyor")
    S.dogru(S.gorunene("Güncelleniyor (2/2)", 30), "bitince ikinciye soru sormadan geçti")
    S.dogru(S.gorunene("2 cilt güncellendi ✓", 30), "sonuç bir kez söylendi")
    local uzun = S.donma()
    S.yaz(("  ölçüm: en uzun donma %.2f sn"):format(uzun))
    S.dogru(uzun < 0.8, "güncellerken donma yok", uzun)
    for _, n in ipairs{ 1, 3 } do
        local r = S.eptran():books()["fnr-" .. n]
        S.dogru(r.updated_at == "2027-02-02T00:00:00Z", n .. ". cildin kaydı yenilendi", r.updated_at)
    end
    S.bekle(4.5)
    S.dogru(not S.bul("Hepsini güncelle") and not S.bul("yeni sürümü var"), "liste kapandı, haber yinelenmedi", (S.ust()))
end
