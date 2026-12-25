return function(S)
    local b = S.eptran():books()["fnr-2"]
    S.dogru(b and b.updated_at == "ESKI", "bozuk dosyadaki indirme kaydı kurtarıldı")
    S.gorunene("Fener Kulesi", 60)
    S.bekleKadar("katalog insin", function() return S.eptran():summaryOf("fnr-1") end, 60)
    package.loaded.luasettings = nil
    local yeniden = require("luasettings"):open(require("datastorage"):getSettingsDir() .. "/eptran.lua")
    S.dogru(yeniden:readSetting("books")["fnr-2"], "dosya yeniden okunabiliyor")
end
