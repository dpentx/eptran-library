-- Aynı bildirimler yinelenmez; ok simgeli kapak; uzun basınca güncelleme, ilerleme korunur.
return function(S)
    S.gorunene("Fener Kulesi", 30) S.bekle(4)
    S.dogru(#S.pencereler() == 2, "bildirimler ikinci açılışta yinelenmedi", (S.ust()))
    local Shelf = require("eptranshelf")
    local kapak = Shelf.updateCover("fnr-2")
    S.dogru(kapak and (S.boyut(kapak) or 0) > 1000, "simgeli kapak çizildi")
    S.kapak("Fener Kulesi") S.gorunene("Cilt 2 · güncelle", 10)
    S.foto("08_guncelleme_isareti")
    local DS = require("docsettings")
    local yol = S.klasor() .. "/fnr-2_tr.epub"
    local once = DS:open(yol):readSetting("percent_finished")
    S.dogru(once and once > 0, "2. ciltte ilerleme var")
    S.kapak("Cilt 2 · güncelle", true) S.bekle(1)
    local y = S.bul("eptran: yeni sürümü indir")
    S.dogru(y, "uzun basınca güncelleme düğmesi", (S.ust()))
    -- düğme kaydırılan listenin altında: dokunmak yerine geri çağrısı
    local row = S.eptran():fileDialogRow(yol, true)
    S.dokun(5, 5) S.bekle(0.5)
    row[1].callback()
    S.bekleKadar("güncellensin", function() return S.eptran():books()["fnr-2"].updated_at == "2027-01-01T00:00:00Z" end, 30)
    S.bekle(1)
    S.dogru(DS:open(yol):readSetting("percent_finished") == once, "ilerleme korundu")
    while #S.pencereler() > 2 do require("ui/uimanager"):close((select(2, S.ust()))) S.bekle(0.3) end
    S.dogru(not S.bul("· güncelle"), "işaret kalktı", (S.ust()))
end
