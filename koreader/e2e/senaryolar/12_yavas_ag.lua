-- Her istek 0,4 sn gecikmeli (telefondaki mobil bağlantı gibi). Raf dolarken arayüz donmamalı.
return function(S)
    S.gorunene("Fener Kulesi", 90)
    S.bekleKadar("özetler insin", function() return S.eptran():summaryOf("fnr-3") end, 90)
    S.bekle(2)
    local uzun, toplam = S.donma()
    S.yaz(("  ölçüm: en uzun donma %.2f sn, toplam %.2f sn, istek %d"):format(uzun, toplam, #(S.vekil("kayit") or {})))
    S.dogru(uzun < 0.8, "ilk açılışta arayüz donmadı", uzun)
    -- Bir sonraki açılış yenilemeyi yeniden denesin.
    local Shelf, p = require("eptranshelf"), S.eptran()
    local rec = Shelf.record(p)
    rec.zaman = os.time() - 3600
    p.settings:saveSetting("yenileme_kaydi", rec)
    p.settings:flush()
end
