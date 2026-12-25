-- Temiz cihaz: raf dolar, seri klasörü açılır, ilk cilt ilerleme çubuğuyla iner ve açılır.
return function(S)
    S.gorunene("Fener Kulesi", 60)
    S.bekleKadar("özetler insin", function() return S.eptran():summaryOf("fnr-3") end, 60)
    S.bekle(1)
    S.dogru(#S.pencereler() == 2, "ilk açılışta bildirim yağmuru yok", (S.ust()))
    S.foto("01_raf")
    S.kapak("Fener Kulesi")
    S.gorunene("Cilt 5", 10)
    S.foto("02_seri")
    for _, e in ipairs{ "Cilt 1", "Cilt 2", "Cilt 3", "Cilt 4 · çevriliyor", "Cilt 5 · sırada: 1." } do
        S.dogru(S.bul(e), "kapağın altında: " .. e)
    end
    local Mark, Shelf = require("lib/bookshelf_downloaded_mark"), require("eptranshelf")
    local bulut = {}
    for _, r in ipairs(Shelf.level({ kind = "eptran" }, { eptran_series = "kulesi" })) do
        if Mark.cloud(r) then bulut[#bulut + 1] = r.title end
    end
    S.dogru(table.concat(bulut, ",") == "Cilt 1,Cilt 2,Cilt 3", "indirme bulutu yalnızca yayımlanmışlarda", table.concat(bulut, ","))

    -- bekleyen kitap: indirme değil, durum penceresi
    S.kapak("Cilt 4 · çevriliyor") S.bekle(0.5) S.foto("02_bekleyen_onizleme")
    S.dogru(S.bul("Şu an çevriliyor. Yayımlanınca") and S.bul("Fener Kulesi / #4"), "üst panelde seri ve durum", (S.ust()))
    S.kapak("Cilt 4 · çevriliyor") S.bekle(0.5)
    S.dogru(S.bul("Şu an çevriliyor."), "bekleyen kitaba dokununca durumu", (S.ust()))
    S.dokun(5, 5) S.bekle(0.5)

    local PD = require("ui/widget/progressbardialog")
    local eski, cizim, en_cok = PD.reportProgress, 0, 0
    PD.reportProgress = function(self, p)
        eski(self, p)
        cizim, en_cok = cizim + 1, math.max(en_cok, p / self.progress_max)
        if cizim == 700 then S.foto("03_cubuk") end
    end
    S.kapak("Cilt 1") S.bekle(0.5) S.foto("02_onizleme")
    S.dogru(S.bul("9 bölüm · ~3 MB. İndirip açmak için bir kez daha dokun."), "önizlemede bölüm sayısı ve boyut", (S.ust()))
    S.kapak("Cilt 1")
    S.bekleKadar("kitap açılsın", function() local ui = S.ui() return ui and ui.document end, 60)
    PD.reportProgress = eski
    S.dogru(cizim > 100 and en_cok > 0.99 and en_cok <= 1, "ilerleme çubuğu sonuna kadar doldu", cizim .. " çizim, " .. en_cok)
    S.bekle(2.5)
    S.dogru(S.ui().document.file == S.klasor() .. "/fnr-1_tr.epub", "inen kitap açıldı")
    S.dogru(not S.bul("hatırlatılsın mı"), "ilk ciltte hatırlatma sorulmaz")
    S.dogru(S.eptran():books()["fnr-1"].updated_at == "2026-12-01T00:00:00Z", "indirme kaydı yazıldı")
end
