-- Wi-Fi bağlı ama internet yok: bağlantı kurulur, yanıt gelmez. Raf ve menü eldeki kopyayla hemen açılmalı,
-- bekleyen işler dokunuşları engellememeli.
return function(S)
    S.gorunene("Fener Kulesi", 60)
    S.bekle(2)
    S.menu("Kütüphane").callback() S.bekle(0.5)
    S.dogru(S.bul("Fener Kulesi (Deneme Serisi)"), "menüdeki liste beklemeden açıldı", (S.ust()))
    S.bas("Listeyi yenile") S.bekle(0.5)
    S.dogru(S.bul("eptran kütüphanesi yükleniyor…"), "yenilerken bilgi kutusu duruyor", (S.ust()))
    S.dokun(5, 5) S.bekle(0.5)
    S.dogru(not S.bul("eptran kütüphanesi yükleniyor…"), "dokununca beklemeden kapanıyor", (S.ust()))
    S.eptran():closeMenus() S.bekle(0.5)
    S.menu("Güncellemeleri denetle").callback() S.bekle(0.5)
    S.dogru(S.gorunene("Denetlenemedi: bağlantı hatası", 40), "sonunda ne olduğu söyleniyor", (S.ust()))
    S.dokun(5, 5) S.bekle(0.5)
    local uzun, toplam = S.donma()
    S.yaz(("  ölçüm: en uzun donma %.2f sn, toplam %.2f sn, istek %d"):format(uzun, toplam, #(S.vekil("kayit") or {})))
    S.dogru(uzun < 0.8, "internet yokken arayüz donmadı", uzun)
end
