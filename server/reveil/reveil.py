"""Le réveil : envoie le paquet Wake-on-LAN au PC quand l'app le demande.

Il tourne sur le NAS (Docker, réseau de l'hôte), toujours allumé et sur le réseau
de la maison. L'iPhone ne peut pas réveiller le PC lui-même : le paquet magique est
une diffusion sur le réseau local, qui ne traverse pas Tailscale, et iOS la bloque.

Bibliothèque standard seulement. Réglages par variables d'environnement :
- `REVEIL_MAC`        l'adresse MAC de la carte réseau du PC (obligatoire)
- `REVEIL_DIFFUSION`  l'adresse de diffusion (défaut 255.255.255.255 ; ex. 192.168.1.255)
- `REVEIL_PORT`       le port HTTP du service (défaut 8765)

Routes :
- `GET  /etat`       → `{"pret": true, "mac": "AA:BB:…"}`
- `POST /reveiller`  → envoie le paquet (trois fois, l'UDP peut se perdre)
"""

from __future__ import annotations

import json
import os
import re
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT_WOL = 9


def mac_en_octets(mac: str) -> bytes:
    """`AA:BB:CC:DD:EE:FF`, `aa-bb-…` ou `aabbccddeeff`."""
    chiffres = re.sub(r"[^0-9a-fA-F]", "", mac)
    if len(chiffres) != 12:
        raise ValueError(f"Adresse MAC invalide : {mac!r}")
    return bytes.fromhex(chiffres)


def paquet_magique(mac: str) -> bytes:
    """Six octets 0xFF, puis la MAC seize fois."""
    return b"\xff" * 6 + mac_en_octets(mac) * 16


def envoyer(mac: str, diffusion: str = "255.255.255.255", fois: int = 3) -> None:
    paquet = paquet_magique(mac)
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as prise:
        prise.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        for _ in range(fois):
            prise.sendto(paquet, (diffusion, PORT_WOL))


def routeur(mac: str, diffusion: str, envoi=envoyer) -> type[BaseHTTPRequestHandler]:
    class Gestionnaire(BaseHTTPRequestHandler):
        def _repondre(self, code: int, corps: dict[str, object]) -> None:
            donnees = json.dumps(corps, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(donnees)))
            self.end_headers()
            self.wfile.write(donnees)

        def _chemin(self) -> str:
            return self.path.split("?", 1)[0].rstrip("/") or "/"

        def do_GET(self) -> None:
            if self._chemin() == "/etat":
                self._repondre(200, {"pret": True, "mac": mac})
            else:
                self._repondre(404, {"detail": "Route inconnue"})

        def do_POST(self) -> None:
            longueur = int(self.headers.get("Content-Length") or 0)
            if longueur:
                self.rfile.read(longueur)
            if self._chemin() != "/reveiller":
                self._repondre(404, {"detail": "Route inconnue"})
                return
            try:
                envoi(mac, diffusion)
            except OSError as erreur:
                self._repondre(500, {"detail": f"Envoi impossible : {erreur}"})
                return
            self._repondre(200, {"envoye": True})

        def log_message(self, format: str, *args: object) -> None:
            print(f"{self.address_string()} {format % args}", flush=True)

    return Gestionnaire


def main() -> None:
    mac = os.environ.get("REVEIL_MAC", "")
    mac_en_octets(mac)  # échoue tout de suite si elle est fausse
    diffusion = os.environ.get("REVEIL_DIFFUSION", "255.255.255.255")
    port = int(os.environ.get("REVEIL_PORT", "8765"))
    serveur = ThreadingHTTPServer(("0.0.0.0", port), routeur(mac, diffusion))
    print(f"Réveil prêt sur le port {port} pour {mac} (diffusion {diffusion})", flush=True)
    serveur.serve_forever()


if __name__ == "__main__":
    main()
