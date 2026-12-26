-- Yeniden açılınca öneri kendiliğinden gider; cildin sonunda sıradaki cilt arka planda iner.
return function(S)
    local e = S.eptran()
    S.dogru(e:countSuggestions("gonderilecek") == 1, "kapanıp açılınca öneri duruyor")
    S.bekleKadar("öneri gitsin", function() return e:countSuggestions("pending") == 1 end, 30)
    for _, r in ipairs(S.vekil("kayit")) do
        if r.m == "POST" then
            local g = require("json").decode(r.govde)
            S.dogru(g.sourceKey == "fnr-1" and g.chapterIndex == 0 and g.selectedText == "kelyme" and g.suggestedText == "kelime"
                and g.note == "typo", "gönderilen öneri doğru", r.govde)
            S.dogru(g.contextBefore:find("düzeltilecek bir $") and g.contextAfter:find("^ var; Selin"), "çevresi doğru", r.govde)
        end
    end
    S.vekil("kur", { oneri = { ["deneme-oneri-0001"] = "merged" } })
    e:showSuggestions()
    S.dogru(S.bul("kelyme → kelime"), "Önerilerim beklemeden açıldı", (S.ust()))
    S.dogru(S.gorunene("kütüphanede ✓", 10), "durum arkada soruldu, satır yerinde tazelendi")
    e:closeMenus() S.bekle(0.5)

    local yol = S.klasor() .. "/fnr-2_tr.epub"
    local n = S.ui().document:getPageCount()
    S.sayfayaGit(math.floor(n * 0.5)) S.bekle(4)
    S.dogru(not S.boyut(yol) and not S.istekler():find("fnr%-2_tr"), "yarıda indirme başlamaz")
    S.sayfayaGit(math.ceil(n * 0.92))
    local p = S.ui():getCurrentPage()
    S.cevir(1)
    S.dogru(S.ui():getCurrentPage() == p + 1, "indirirken sayfa çevriliyor")
    S.bekleKadar("2. cilt insin", function() return S.boyut(yol) end, 60)
    S.dogru(not S.boyut(yol .. ".hazir") and not S.boyut(yol .. ".arka"), "geçici dosya kalmadı")
    S.dogru(e:books()["fnr-2"] and e:books()["fnr-2"].updated_at, "indirme kaydı yazıldı")
    S.sayfayaGit(n) S.cevir(1)
    S.dogru(S.gorunene("Sıradaki cilt cihazda: Cilt 2", 10), "kitap bitince sıradaki cilt")
    S.foto("06_kitap_sonu")
    S.bas("Aç")
    S.bekleKadar("2. cilt açılsın", function() local ui = S.ui() return ui and ui.document and ui.document.file == yol end, 30)
    S.bekle(2.5)
    S.dogru(not S.bul("hatırlatılsın mı"), "önceki cilt daha yeni okundu: hatırlatma sorulmaz")
    -- ilerleme ve not bırak: güncelleme bunları korumalı
    S.sayfayaGit(7)
end
