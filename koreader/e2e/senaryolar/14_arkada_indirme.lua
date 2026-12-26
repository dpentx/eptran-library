-- İnerken okumaya devam edilir; istenirse indirme durdurulur. Hiçbiri arayüzü dondurmaz.
return function(S)
    local function cubuk() return S.bul("İndiriliyor: ") end
    local function yol(n) return S.klasor() .. "/fnr-" .. n .. "_tr.epub" end
    S.gorunene("Fener Kulesi", 60)
    S.bekleKadar("özetler insin", function() return S.eptran():summaryOf("fnr-3") end, 60)
    S.kapak("Fener Kulesi") S.gorunene("Cilt 3", 10)
    S.donmaSifirla()

    -- durdurma: yarım dosya ve kayıt kalmaz
    S.kapak("Cilt 3") S.bekle(0.5) S.kapak("Cilt 3")
    S.bekleKadar("indirme başlasın", function() return cubuk() and (S.boyut(yol(3) .. ".part") or 0) > 200000 end, 20)
    S.dokun(450, 600)
    S.dogru(S.bul("Arkada insin") and S.bul("Bekle"), "çubuğa dokununca ne yapılacağı sorulur", (S.ust()))
    S.foto("12_inerken")
    S.bas("Bekle") S.bekle(0.5)
    S.dogru(cubuk() and not S.bul("Arkada insin"), "Bekle: çubuk kalır")
    S.dokun(450, 600) S.bas("İndirmeyi durdur") S.bekle(1.5)
    S.dogru(not cubuk() and not S.boyut(yol(3) .. ".part") and not S.boyut(yol(3)) and not S.eptran():books()["fnr-3"],
        "durdurunca iz kalmaz", (S.ust()))

    -- arkaya alma: başka kitap açılır, okunur; inince haber verilir
    S.kapak("Cilt 3") S.bekle(0.5) if not cubuk() then S.kapak("Cilt 3") end
    S.bekleKadar("yeniden başlasın", function() return cubuk() end, 20)
    S.dokun(450, 600) S.bas("Arkada insin") S.bekle(0.5)
    S.dogru(not cubuk(), "pencere kapandı, indirme sürüyor")
    S.kapak("Cilt 1") S.bekle(0.5) S.kapak("Cilt 1")
    S.bekleKadar("1. cilt açılsın", function() local ui = S.ui() return ui and ui.document end, 30)
    S.dogru(not S.boyut(yol(3)), "1. cilt açıldığında 3. cilt hâlâ iniyordu")
    local p = S.ui():getCurrentPage()
    S.cevir(1)
    S.dogru(S.ui():getCurrentPage() == p + 1, "indirirken sayfa çevriliyor")
    S.gorunene("Şimdi açılsın mı?", 60)
    S.dogru(S.bul("Lantern Tower: Volume 03 indirildi."), "inince haber verildi", (S.ust()))
    S.dogru(S.ui().document.file == yol(1), "okunan kitap değişmedi")
    S.bas("Sonra") S.bekle(0.5)
    local r = S.eptran():books()["fnr-3"] or {}
    S.dogru(r.path == yol(3) and r.updated_at == "2026-12-01T00:00:00Z" and r.size == S.boyut(yol(3)),
        "kayıt, o an açık olan ekranın eklentisine eksiksiz yazıldı", require("json").encode(r))
    S.dogru(not S.boyut(yol(3) .. ".part"), "geçici dosya kalmadı")
    local uzun = S.donma()
    S.yaz(("  ölçüm: en uzun donma %.2f sn"):format(uzun))
    S.dogru(uzun < 1.5, "kitap açılışı dışında donma yok", uzun)
end
