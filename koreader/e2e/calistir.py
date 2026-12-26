#!/usr/bin/env python3
"""
eptran eklentisini GERÇEK KOReader'ın (ve Bookshelf'in) içinde uçtan uca dener.

    calistir.py --koreader <KOReader klasörü> --bookshelf <bookshelf.koplugin> [--foto KLASÖR] [senaryo ...]

Her adım KOReader'ı bir kez açar, senaryolar/<ad>.lua'yı içinde çalıştırır ve kapatır (kapat-aç
davranışı da böylece denenir). Ekran sanaldır (xvfb). İnternete çıkılmaz: bkz. vekil.py, kitaplik.py.
"""
import argparse
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile

BURASI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BURASI)
import kitaplik  # noqa: E402

GEN, YUK = 900, 1200
VERSION_URL = f"https://{kitaplik.RAW}/main/koreader/version.json"
ZIP_URL = f"https://github.com/{kitaplik.DEPO}/releases/download/koreader/eptran.koplugin.zip"


class Ortam:
    def __init__(self, a, kok):
        self.a, self.kok = a, kok
        self.kitaplik = os.path.join(kok, "kitaplik")
        kitaplik.main(self.kitaplik)
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.vekil = subprocess.Popen([sys.executable, os.path.join(BURASI, "vekil.py"), str(self.port), self.kitaplik])
        for _ in range(50):
            try:
                self.kur(sifirla=True)
                break
            except OSError:
                time.sleep(0.1)
        self.ev = None

    def istek(self, yol, veri=None):
        r = urllib.request.Request(f"http://127.0.0.1:{self.port}/_/{yol}", data=json.dumps(veri or {}).encode())
        urllib.request.build_opener(urllib.request.ProxyHandler({})).open(r, timeout=10).read()

    def kur(self, **veri):
        self.istek("kur", veri)

    def epub(self, cilt):
        return os.path.join(self.kitaplik, f"github.com/{kitaplik.DEPO}/releases/download/fnr-{cilt}/fnr-{cilt}_tr.epub")

    def yeni_ev(self, cihazda=(), bookshelf=True):
        """Temiz bir KOReader evi: Bookshelf + eptran + sürücü, Türkçe, EPTRAN rafı ana ekranda."""
        self.ev = tempfile.mkdtemp(prefix="ev-", dir=self.kok)
        v = self.veri = os.path.join(self.ev, ".config", "koreader")
        for d in ("plugins", "settings/bookshelf"):
            os.makedirs(os.path.join(v, d))
        self.kitaplar = os.path.join(self.ev, "kitaplar")
        os.makedirs(os.path.join(self.kitaplar, "eptran"))
        for c in cihazda:
            shutil.copy(self.epub(c), os.path.join(self.kitaplar, "eptran"))
        yoksay = shutil.ignore_patterns(".git", "tests")
        if bookshelf:
            shutil.copytree(self.a.bookshelf, f"{v}/plugins/bookshelf.koplugin", ignore=yoksay)
        shutil.copytree(self.a.eklenti, f"{v}/plugins/eptran.koplugin")
        shutil.copytree(f"{BURASI}/surucu.koplugin", f"{v}/plugins/surucu.koplugin")
        with open(f"{v}/settings.reader.lua", "w") as f:
            f.write('return { ["language"] = "tr", ["home_dir"] = "%s", ["lastdir"] = "%s", ["start_with"] = "%s",\n'
                    '["quickstart_shown_version"] = 999999999999, ["color_rendering"] = true }\n'
                    % (self.kitaplar, self.kitaplar, "bookshelf" if bookshelf else "filemanager"))
        with open(f"{v}/settings/bookshelf/settings.lua", "w") as f:
            f.write('return { ["migrated"] = true, ["check_updates"] = false, ["active_chip"] = "eptran", ["tabs"] = {\n'
                    '{ ["id"] = "eptran", ["label"] = "EPTRAN", ["source"] = { ["kind"] = "eptran" }, ["enabled"] = true },\n'
                    '} }\n')

    def ayar(self, ad="eptran.lua"):
        return os.path.join(self.veri, "settings", ad)

    def ac(self, senaryo, kitap=None, **ortam):
        """KOReader'ı aç, senaryoyu çalıştır. Döner: geçti mi."""
        sonuc = os.path.join(self.ev, "sonuc.txt")
        open(sonuc, "w").close()
        self.istek("sil")
        env = {k: v for k, v in os.environ.items() if not k.lower().endswith("_proxy")}
        env.update(HOME=self.ev, XDG_CONFIG_HOME=os.path.join(self.ev, ".config"), KO_MULTIUSER="1", LC_ALL="C.UTF-8",
                   EMULATE_READER_W=str(GEN), EMULATE_READER_H=str(YUK), SURUCU_SONUC=sonuc, SURUCU_FOTO=self.a.foto or "",
                   SURUCU_SENARYO=os.path.join(BURASI, "senaryolar", senaryo + ".lua"), SURUCU_VEKIL=f"http://127.0.0.1:{self.port}",
                   **ortam)
        komut = ["xvfb-run", "-a", "-s", f"-screen 0 {GEN}x{YUK}x24", "./luajit", "reader.lua"]
        if kitap:
            komut.append(os.path.join(self.kitaplar, "eptran", kitap))
        print(f"\n== {senaryo}" + "".join(f" ({x})" for x in (kitap, *ortam) if x), flush=True)
        t0 = time.time()
        with open(os.path.join(self.ev, "log.txt"), "w") as log:
            try:
                kod = subprocess.run(komut, cwd=self.a.koreader, env=env, stdout=log, stderr=log, timeout=240).returncode
            except subprocess.TimeoutExpired:
                kod = -1
        with open(sonuc, encoding="utf-8") as f:
            metin = f.read()
        print(metin.rstrip())
        iyi = kod == 0 and re.search(r"^SONUÇ \d+ geçti, 0 kaldı$", metin, re.M) is not None
        with open(os.path.join(self.ev, "log.txt"), encoding="utf-8", errors="replace") as f:
            log = f.read()
        # Eklentinin kendi hataları senaryo geçse de testi düşürür.
        bizim = [s for s in log.splitlines() if re.search(r"(WARN|ERROR) .*(\beptran:|eptran\.koplugin/)", s)
                 and not any(b in s for b in self.beklenen)]
        if bizim:
            iyi = False
            print("eklenti uyarıları:\n  " + "\n  ".join(bizim[:10]))
        if not iyi:
            print(f"KALDI (çıkış {kod}). Günlüğün sonu:\n" + "\n".join(log.splitlines()[-25:]))
        print(f"   {time.time() - t0:.0f} sn", flush=True)
        self.beklenen = []
        return iyi

    beklenen = []


# --- Adımlar: her biri (ad, işlev). İşlev Ortam alır, geçtiyse True döner. ------------------------------

def ilk_kullanim(o):
    """İlk açılış, seri klasörü, indirme, okuma, çevrimdışı öneri, bağlantı gelince gönderme, önceden indirme."""
    o.yeni_ev()
    o.kur(sifirla=True, yavas=1_500_000)
    if not o.ac("01_ilk_acilis"):
        return False
    o.kur(sifirla=True, cevrimdisi=True)
    if not o.ac("02_cevrimdisi_okuma", "fnr-1_tr.epub"):
        return False
    o.kur(sifirla=True)
    if not o.ac("03_baglanti_ve_kitap_sonu", "fnr-1_tr.epub"):
        return False
    return o.ac("04_raf_ve_guncelleme") and o.ac("05_isaret_ve_yerinde_guncelleme")


def arkada_indirme(o):
    """İndirirken okumaya devam etme, indirmeyi durdurma, yeniden başlatma, hepsini birden güncelleme."""
    o.yeni_ev(cihazda=(1,))
    o.kur(sifirla=True, yavas=500_000)
    if not o.ac("14_arkada_indirme"):
        return False
    o.kur(sifirla=True, yavas=2_000_000)
    return o.ac("15_hepsini_guncelle")


def hatirlatma(o):
    """Yeni cilde başlarken önceki cildi hatırlatma ve sürprizi geciktiren Bu kimdi?."""
    o.yeni_ev(cihazda=(3,))
    o.kur(sifirla=True)
    return o.ac("06_rafi_doldur") and o.ac("07_hatirlatma", "fnr-3_tr.epub")


def kendini_guncelleme(o):
    """Eklentinin yeni sürümünü kurma, yeniden açma, geri dönme."""
    o.yeni_ev(cihazda=(1,))
    z = os.path.join(o.kok, "yeni.zip")
    with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as f:
        for ad in sorted(os.listdir(o.a.eklenti)):
            with open(os.path.join(o.a.eklenti, ad), encoding="utf-8") as g:
                m = g.read()
            if ad == "eptranlib.lua":
                m, n = re.subn(r'PLUGIN_VERSION = "[^"]+"', 'PLUGIN_VERSION = "99.0.0"', m)
                assert n == 1
            f.writestr("eptran.koplugin/" + ad, m)
    o.kur(sifirla=True, metin={VERSION_URL: json.dumps({"surum": "99.0.0", "not": "Deneme sürümü."})}, dosya={ZIP_URL: z})
    return o.ac("08_eklenti_guncelleme") and o.ac("09_yeni_surum_ve_geri_donus")


def bozuk_ayar(o):
    """1.6.2 ve öncesinin bozduğu ayar dosyası (JSON null) açılışta onarılır, kayıtlar korunur."""
    o.yeni_ev(cihazda=(2,))
    yol = os.path.join(o.kitaplar, "eptran", "fnr-2_tr.epub")
    with open(o.ayar(), "w") as f:
        f.write('-- eptran.lua\nreturn {\n    ["books"] = {\n        ["fnr-2"] = {\n            ["path"] = "%s",\n'
                '            ["updated_at"] = "ESKI",\n        },\n    },\n    ["download_dir"] = "%s",\n'
                '    ["pending_cache"] = {\n        ["kitaplar"] = {\n            [1] = {\n                ["seri"] = function: 0x7f12ab34,\n'
                '                ["slug"] = "fnr-5",\n            },\n        },\n    },\n}\n' % (yol, os.path.dirname(yol)))
    o.kur(sifirla=True)
    o.beklenen = ["bozuk ayar dosyası onarıldı"]
    return o.ac("10_bozuk_ayar")


def bookshelfsiz(o):
    """Bookshelf kurulu değilken eptran menüsünden kütüphane ve indirme. Sonra bir de süreç açamayan cihazda."""
    for ortam in ({}, {"SURUCU_SURECSIZ": "1"}):
        o.yeni_ev(bookshelf=False)
        o.kur(sifirla=True)
        o.beklenen = ["ayrı süreç açılamadı"] if ortam else []
        if not o.ac("11_bookshelfsiz", **ortam):
            return False
    return True


def donma(o):
    """Yavaş internet ve "Wi-Fi var, internet yok": KOReader açılırken ve kullanılırken donmamalı."""
    o.yeni_ev(cihazda=(1,))
    o.kur(sifirla=True, gecikme=0.4)
    iyi = o.ac("12_yavas_ag")
    o.kur(sifirla=True, takil=True)
    iyi = o.ac("13_internetsiz_wifi") and iyi
    o.kur(sifirla=True)
    return iyi


ADIMLAR = [ilk_kullanim, arkada_indirme, hatirlatma, kendini_guncelleme, bozuk_ayar, bookshelfsiz, donma]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--koreader", required=True)
    ap.add_argument("--bookshelf", required=True)
    ap.add_argument("--eklenti", default=os.path.join(BURASI, "..", "eptran.koplugin"))
    ap.add_argument("--foto", help="ekran görüntüleri bu klasöre")
    ap.add_argument("adim", nargs="*", help="yalnızca bu adımlar: " + ", ".join(a.__name__ for a in ADIMLAR))
    a = ap.parse_args()
    a.koreader, a.bookshelf, a.eklenti = map(os.path.realpath, (a.koreader, a.bookshelf, a.eklenti))
    if a.foto:
        a.foto = os.path.realpath(a.foto)
        os.makedirs(a.foto, exist_ok=True)
    with open(os.path.join(a.koreader, "git-rev")) as f:
        print("KOReader", f.read().strip())
    kalan = []
    with tempfile.TemporaryDirectory(prefix="koreader-e2e-") as kok:
        o = Ortam(a, kok)
        try:
            for adim in ADIMLAR:
                if a.adim and adim.__name__ not in a.adim:
                    continue
                print(f"\n######## {adim.__name__}: {adim.__doc__}", flush=True)
                if not adim(o):
                    kalan.append(adim.__name__)
        finally:
            o.vekil.terminate()
    print("\n" + ("KALAN: " + ", ".join(kalan) if kalan else "Uçtan uca testlerin tamamı geçti."))
    return 1 if kalan else 0


if __name__ == "__main__":
    sys.exit(main())
