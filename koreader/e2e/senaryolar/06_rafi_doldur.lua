-- Kitap cihazda, eklenti yeni: raf bir kez açılınca katalog ve özetler iner, cilt tanınır.
return function(S)
    S.gorunene("Fener Kulesi", 60)
    S.bekleKadar("özetler insin", function() return S.eptran():summaryOf("fnr-3") end, 60)
    S.dogru(S.eptran():books()["fnr-3"], "eklentinin indirmediği cilt tanındı")
end
