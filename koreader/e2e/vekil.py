#!/usr/bin/env python3
"""
Uçtan uca test için yerel sunucu. Sürücü eklenti, KOReader'ın https isteklerini buraya çevirir:
http://127.0.0.1:PORT/<şema>/<sunucu>/<yol>. Yanıtlar deneme kütüphanesinden (kitaplik.py) gelir; ETag,
304 ve Release indirmelerindeki 302 gerçek sunucular gibi davranır. İnternete hiç çıkılmaz. Okuma
sitesinin öneri adresleri burada taklit edilir: canlı siteye deneme verisi gitmez.

Denetim (testten): POST /_/kur {...}
  cevrimdisi: true        her istek bağlantı kopmasıyla biter
  yavas: BAYT             saniyede bu kadar bayt (ilerleme çubuğu görünsün)
  gecikme: SN             her yanıttan önce bu kadar beklenir (telefondaki TLS el sıkışması gibi)
  takil: true             bağlantı kurulur ama hiç yanıt gelmez (Wi-Fi var, internet yok)
  metin: {adres: metin}   bu adresin yanıtı
  dosya: {adres: yol}     bu adresin yanıtı yerel bir dosya
  durum: {adres: kod}     bu adres bu HTTP koduyla döner
  oneri: {kimlik: durum}  öneri durumlarını değiştirir ("merged", ...)
GET /_/kayit -> [{m, u, kod, bayt, govde}]; POST /_/sil kaydı temizler.
"""
import hashlib
import json
import os
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

KOK = os.path.realpath(sys.argv[2]) if len(sys.argv) > 2 else "."
BOS = {"cevrimdisi": False, "yavas": 0, "gecikme": 0, "takil": False, "metin": {}, "dosya": {}, "durum": {}}
DURUM = dict(BOS)
ONERI = {}
KAYIT = []
KILIT = threading.Lock()


class Vekil(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def yanit(self, kod, govde=b"", adres=None, **baslik):
        if not isinstance(govde, bytes):
            govde = json.dumps(govde, ensure_ascii=False).encode()
        if adres:
            with KILIT:
                KAYIT.append({"m": self.command, "u": adres, "kod": kod, "bayt": len(govde), "govde": self.gelen})
        self.send_response(kod)
        for k, v in baslik.items():
            self.send_header(k.replace("_", "-"), v)
        self.send_header("Content-Length", str(len(govde)))
        self.end_headers()
        hiz = DURUM["yavas"]
        try:
            if hiz and len(govde) > hiz:
                adim = max(1, hiz // 10)
                for i in range(0, len(govde), adim):
                    self.wfile.write(govde[i:i + adim])
                    time.sleep(0.1)
            else:
                self.wfile.write(govde)
        except (BrokenPipeError, ConnectionResetError):  # indirme yarıda durduruldu
            self.close_connection = True

    def do_GET(self):
        self.gelen = self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode("utf-8", "replace")
        if self.path == "/_/kayit":
            with KILIT:
                return self.yanit(200, list(KAYIT))
        if self.path == "/_/sil":
            with KILIT:
                KAYIT.clear()
            return self.yanit(200, {})
        if self.path == "/_/kur":
            veri = json.loads(self.gelen)
            ONERI.update(veri.pop("oneri", {}))
            if veri.pop("sifirla", False):
                DURUM.clear()
                DURUM.update(json.loads(json.dumps(BOS)))
            DURUM.update(veri)
            return self.yanit(200, {})
        m = re.match(r"^/(https?)/([^/]+)(/.*)?$", self.path)
        if not m:
            return self.yanit(404, {"error": "adres anlaşılmadı"})
        return self.sun(f"{m[1]}://{m[2]}{m[3] or '/'}")

    do_POST = do_GET

    def sun(self, adres):
        if DURUM["cevrimdisi"]:
            with KILIT:
                KAYIT.append({"m": self.command, "u": adres, "kod": 0, "bayt": 0, "govde": self.gelen})
            self.close_connection = True
            self.connection.close()
            return
        if DURUM["takil"]:
            with KILIT:
                KAYIT.append({"m": self.command, "u": adres, "kod": 0, "bayt": 0, "govde": self.gelen})
            while DURUM["takil"]:
                time.sleep(0.2)
            self.close_connection = True
            self.connection.close()
            return
        if DURUM["gecikme"]:
            time.sleep(DURUM["gecikme"])
        if adres in DURUM["durum"]:
            return self.yanit(DURUM["durum"][adres], {"error": "deneme hatası"}, adres)
        u = urlsplit(adres)
        if u.path.startswith("/api/suggestions"):
            return self.oneri(adres, u)
        if self.command != "GET":
            return self.yanit(405, {"error": "yalnızca GET"}, adres)
        if adres in DURUM["metin"]:
            govde = DURUM["metin"][adres].encode()
        elif adres in DURUM["dosya"]:
            with open(DURUM["dosya"][adres], "rb") as f:
                govde = f.read()
        else:
            # Release dosyası: GitHub önce imzalı bir adrese yönlendirir.
            yol = u.netloc + u.path
            if u.netloc == "github.com" and "/releases/download/" in u.path:
                if not os.path.isfile(os.path.join(KOK, yol)):
                    return self.yanit(404, b"Not Found", adres)
                return self.yanit(302, b"", adres, Location="https://release-assets.githubusercontent.com" + u.path + "?imza=1")
            if u.netloc == "release-assets.githubusercontent.com":
                yol = "github.com" + u.path
            tam = os.path.realpath(os.path.join(KOK, yol))
            if not tam.startswith(KOK + os.sep) or not os.path.isfile(tam):
                return self.yanit(404, b"404: Not Found", adres)
            with open(tam, "rb") as f:
                govde = f.read()
        etag = 'W/"' + hashlib.sha256(govde).hexdigest()[:32] + '"'
        if self.headers.get("If-None-Match") == etag:
            return self.yanit(304, b"", adres, ETag=etag)
        return self.yanit(200, govde, adres, ETag=etag)

    def oneri(self, adres, u):
        if self.command == "POST" and u.path == "/api/suggestions":
            kimlik = f"deneme-oneri-{len(ONERI) + 1:04d}"
            ONERI[kimlik] = "pending"
            return self.yanit(201, {"ok": True, "id": kimlik}, adres)
        ids = (parse_qs(u.query).get("ids") or [""])[0].split(",")
        return self.yanit(200, [{"id": i, "status": ONERI[i], "prUrl": None} for i in ids if i in ONERI], adres)


if __name__ == "__main__":
    ThreadingHTTPServer.daemon_threads = True
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Vekil).serve_forever()
