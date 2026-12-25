#!/usr/bin/env python3
"""
Uçtan uca test için küçük, UYDURMA bir kütüphane üretir (telifli hiçbir metin yok). Dosyalar, eklentinin
gideceği adreslerle aynı yola konur: <kök>/<sunucu>/<yol>. vekil.py bu klasörden sunar.

Seri: "Fener Kulesi" (kulesi). Ciltler: fnr-1, fnr-2, fnr-3 yayımlanmış; fnr-4 çevriliyor, fnr-5 sırada.
Epub'ların yapısı hattın ürettiğiyle aynı: içindekiler (nav) spine'da, her bölümde h1 + paragraflar,
kimlik eptran-<slug>-tr. Kullanım: kitaplik.py <kök>
"""
import io
import json
import os
import random
import sys
import zipfile

from PIL import Image, ImageDraw

DEPO = "dpentx/eptran-library"
RAW = f"raw.githubusercontent.com/{DEPO}"
API = f"api.github.com/repos/{DEPO}"
SERI = {"klasor": "kulesi", "ad": "Fener Kulesi (Deneme Serisi)", "kisa_ad": "Fener Kulesi"}
YAZAR = "Deneme Yazarı"

# Kişiler: 3. cildin tanımı bilerek "sürpriz" söyler (Bu kimdi? onu ilk yarıda en alta koymalı).
KARAKTER = {
    1: {"Selin": "Fenerin genç bekçisi.", "Kaptan Rıza": "Limanın yaşlı kaptanı."},
    2: {"Selin": "Fenerin bekçisi; kayıp haritayı arıyor.", "Mina": "Adaya yeni gelen saatçi."},
    3: {"Selin": "SÜRPRİZ: haritayı kendisi saklamış.", "Mina": "Saatçi; Selin’in kardeşi çıkar."},
}
CUMLE = [
    "{a} sabah erkenden fenerin merdivenlerini çıktı ve denize baktı.",
    "“Bugün rüzgâr sert,” dedi {a}, pencereyi kapatırken.",
    "Martılar iskelenin üstünde dönüp duruyor, balıkçılar ağlarını topluyordu.",
    "{a}’in elindeki defter yağmurdan ıslanmıştı ama yazılar okunuyordu.",
    "Kimse cevap vermedi; yalnızca dalgaların sesi duyuldu.",
    "{b} çantasını masaya bıraktı, sonra {a}’e dönüp gülümsedi.",
    "Kasabanın saati üç kez çaldı, sokaklar yavaş yavaş boşaldı.",
    "Eski harita rafın en altında, tozlu bir kutunun içindeydi.",
]


def bolum_metni(cilt, no):
    r = random.Random(cilt * 100 + no)
    a = "Selin"
    b = "Kaptan Rıza" if cilt == 1 else "Mina"
    out = []
    for i in range(26):
        out.append(" ".join(r.choice(CUMLE).format(a=a, b=b) for _ in range(5)))
    out[3] = f"Bu paragrafta düzeltilecek bir kelyme var; {a} onu fark etti."
    return out


def epub(cilt, bolum=9):
    slug = f"fnr-{cilt}"
    baslik = f"Lantern Tower: Volume {cilt:02d}"
    kapak = kapak_jpg(cilt)
    bolumler = [(f"Bölüm {n}: " + ("Selin" if n == 2 else f"{n}. Gün"), bolum_metni(cilt, n)) for n in range(1, bolum + 1)]
    x = ('<?xml version="1.0" encoding="utf-8"?>\n<html xmlns="http://www.w3.org/1999/xhtml" '
         'xmlns:epub="http://www.idpf.org/2007/ops" lang="tr" xml:lang="tr"><head><title>{t}</title></head><body>{g}</body></html>')
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("mimetype", "application/epub+zip", zipfile.ZIP_STORED)
        z.writestr("META-INF/container.xml",
                   '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                   '<rootfiles><rootfile full-path="EPUB/content.opf" media-type="application/oebps-package+xml"/>'
                   '</rootfiles></container>')
        man = "".join(f'<item id="b{i}" href="Text/b{i}.xhtml" media-type="application/xhtml+xml"/>' for i in range(1, bolum + 1))
        spine = "".join(f'<itemref idref="b{i}"/>' for i in range(1, bolum + 1))
        z.writestr("EPUB/content.opf",
                   '<?xml version="1.0" encoding="utf-8"?><package xmlns="http://www.idpf.org/2007/opf" unique-identifier="id" '
                   'version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
                   f'<dc:identifier id="id">eptran-{slug}-tr</dc:identifier><dc:language>tr</dc:language>'
                   f'<dc:title>{baslik}</dc:title><dc:creator>{YAZAR}</dc:creator>'
                   f'<meta name="calibre:series" content="{SERI["kisa_ad"]}"/><meta name="calibre:series_index" content="{cilt}"/>'
                   '<meta name="cover" content="kapak"/></metadata><manifest>'
                   '<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
                   '<item id="kapak" href="Images/Cover.jpg" media-type="image/jpeg" properties="cover-image"/>'
                   f'{man}</manifest><spine><itemref idref="nav"/>{spine}</spine></package>')
        z.writestr("EPUB/nav.xhtml", x.format(t=baslik, g=f'<nav epub:type="toc"><h2>{baslik}</h2><ol>' + "".join(
            f'<li><a href="Text/b{i}.xhtml">{t}</a></li>' for i, (t, _) in enumerate(bolumler, 1)) + "</ol></nav>"))
        for i, (t, ps) in enumerate(bolumler, 1):
            z.writestr(f"EPUB/Text/b{i}.xhtml", x.format(t=t, g=f"<h1>{t}</h1>\n" + "\n".join(f"<p>{p}</p>" for p in ps)))
        z.writestr("EPUB/Images/Cover.jpg", kapak, zipfile.ZIP_STORED)
        # Sıkışmayan dolgu: indirme bir anda bitmesin, ilerleme çubuğu görünsün (~3 MB).
        z.writestr("EPUB/Images/dolgu.bin", random.Random(cilt).randbytes(3_000_000), zipfile.ZIP_STORED)
    return buf.getvalue()


def kapak_jpg(cilt, saat=False):
    im = Image.new("RGB", (400, 580), ((60 * cilt) % 256, 120, 200 - 25 * cilt))
    d = ImageDraw.Draw(im)
    d.rectangle((150, 200, 250, 480), fill="white")
    d.text((190, 90), str(cilt), fill="white", font_size=60)
    if saat:
        d.ellipse((130, 220, 270, 360), fill="white", outline="black", width=8)
    b = io.BytesIO()
    im.save(b, "JPEG", quality=85)
    return b.getvalue()


def yaz(kok, yol, veri):
    p = os.path.join(kok, yol)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    if not isinstance(veri, (bytes, str)):
        veri = json.dumps(veri, ensure_ascii=False, indent=1)
    with open(p, "wb") as f:
        f.write(veri if isinstance(veri, bytes) else veri.encode())


def main(kok):
    ciltler, releases = [], []
    for c in (1, 2, 3):
        slug = f"fnr-{c}"
        dosya = epub(c)
        adres = f"github.com/{DEPO}/releases/download/{slug}/{slug}_tr.epub"
        yaz(kok, adres, dosya)
        yaz(kok, f"{RAW}/main/kulesi/{slug}/cover.jpg", kapak_jpg(c))
        yaz(kok, f"{RAW}/main/kulesi/{slug}/ozet.json", {
            "slug": slug, "kisa": f"{c}. cildin kısa özeti.", "uzun": f"{c}. cildin uzun özeti. Selin fenerde kalır.",
            "karakterler": KARAKTER[c], "acik_uclar": [f"{c}. ciltten kalan soru."]})
        ciltler.append({"slug": slug, "baslik": f"Lantern Tower: Volume {c:02d}", "yazar": YAZAR, "bolum_sayisi": 9,
                        "epub": "https://" + adres, "kapak": f"kulesi/{slug}/cover.jpg", "ozet": f"{c}. cildin kısa özeti."})
        releases.append({"tag_name": slug, "draft": False, "assets": [{
            "name": f"{slug}_tr.epub", "size": len(dosya), "updated_at": "2026-12-01T00:00:00Z",
            "browser_download_url": "https://" + adres}]})
    yaz(kok, f"{RAW}/main/catalog.json", {"surum": 1, "repo": DEPO, "seriler": [{**SERI, "seri": "kulesi", "ciltler": ciltler}]})
    yaz(kok, f"{API}/releases", releases)
    yaz(kok, f"{RAW}/main/koreader/version.json", {"surum": "0.0.1", "not": "eski"})
    bek = []
    for c, durum, sira in ((4, "cevriliyor", 0), (5, "sirada", 1)):
        slug = f"fnr-{c}"
        yaz(kok, f"{RAW}/bekleyenler/{slug}/kapak-saat.jpg", kapak_jpg(c, saat=True))
        # "seri": null bilerek: KOReader'ın JSON okuyucusu null'u fonksiyona çevirir (1.6.3'te düzelen hata).
        bek.append({"slug": slug, "durum": durum, "sira": sira, "baslik": f"Lantern Tower: Volume {c:02d}", "yazar": YAZAR,
                    "seri": "kulesi" if c == 4 else None, "cilt": c, "eklendi": "2026-12-02T00:00:00Z",
                    "kapak": f"{slug}/kapak.jpg", "kapak_saat": f"{slug}/kapak-saat.jpg"})
    yaz(kok, f"{RAW}/bekleyenler/bekleyenler.json", {"surum": 1, "guncellendi": "2026-12-02T00:00:00Z", "kitaplar": bek})
    print(f"deneme kütüphanesi: {kok}")


if __name__ == "__main__":
    main(sys.argv[1])
