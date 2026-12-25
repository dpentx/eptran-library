-- İnternet yok: Bu kimdi? çalışır, düzeltme önerisi cihazda bekler.
return function(S)
    S.bekle(1)
    -- tek kelime: sözlük penceresindeki düğme
    local sayfa = S.kelimeyeBas("Selin", 12)
    S.gorunene("Bu kimdi?", 10)
    S.bas("Bu kimdi?")
    S.gorunene("Fenerin genç bekçisi.", 10)
    S.foto("04_bu_kimdi")
    local m = S.ust()
    S.dogru(not m:find("s. 1\n", 1, true), "içindekiler sayfası sayılmadı", m)
    S.dogru(not m:find("Gün Selin", 1, true) and m:find("s. 2\n  Selin’in elindeki", 1, true), "alıntı bölüm başlığına taşmadı", m)
    local en_ileri = 0
    for s in m:gmatch("s%. (%d+)") do en_ileri = math.max(en_ileri, tonumber(s)) end
    S.dogru(en_ileri > 1 and en_ileri <= sayfa, "okunan yerden sonrası gösterilmedi", en_ileri .. " / " .. sayfa)
    S.dogru(not m:find("Selin ’", 1, true), "ekten önce fazladan boşluk yok")
    S.bas("Kapat") S.bekle(0.5)
    -- iki kelime: seçim menüsündeki düğme
    S.kelimeSec("Kaptan Rıza", 12)
    S.gorunene("Düzeltme öner", 10)
    S.bas("Bu kimdi?")
    S.dogru(S.gorunene("Limanın yaşlı kaptanı.", 10), "iki kelimelik ad")
    S.bas("Kapat") S.bekle(0.5)

    S.kelimeSec("kelyme", 1)
    S.bas("Düzeltme öner") S.bekle(0.8)
    local _, dlg = S.bul("Gönder: yazım")
    S.dogru(dlg:getInputText() == "kelyme", "seçilen metin kutuda", dlg:getInputText())
    S.foto("05_oneri")
    S.bas("Gönder: yazım") S.bekle(0.4)
    S.dogru(S.bul("henüz bir değişiklik yapmadın"), "değişmemiş öneri gönderilmez")
    S.dokun(5, 5) S.bekle(0.4)
    dlg:setInputText("kelime", nil, false)
    S.bas("Gönder: yazım")
    S.dogru(S.gorunene("bağlantı gelince", 20), "çevrimdışı öneri kaydedildi")
    S.dogru(S.eptran():countSuggestions("gonderilecek") == 1, "öneri sırada")
end
