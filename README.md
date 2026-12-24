# bekleyenler

Bu dal otomatik yazılır (eptran: `scripts/pending_books.py`); elle değiştirme.

Çevirisi bekleyen kitaplar: sıradakiler ve çevirisi süren ya da onay bekleyenler. `bekleyenler.json`
listeyi, `<slug>/kapak.jpg` kapağı, `<slug>/kapak-saat.jpg` üstünde saat simgesi olan kapağı tutar
(KOReader eklentisi bunu gösterir). Kitap yayımlanınca buradan düşer ve `main`'e girer.
