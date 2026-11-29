"""Le lanceur (`lanceur/lanceur.py`) et le réveil (`reveil/reveil.py`)."""

from __future__ import annotations

import json
import os
import sys
import threading
import time
import urllib.request
from contextlib import contextmanager
from http.server import ThreadingHTTPServer
from pathlib import Path

import pytest

from lanceur.lanceur import Lanceur, lire_env
from lanceur.lanceur import routeur as routeur_lanceur
from reveil.reveil import mac_en_octets, paquet_magique
from reveil.reveil import routeur as routeur_reveil

DORT = [sys.executable, "-c", "import time; time.sleep(60)"]


@contextmanager
def servi(gestionnaire):
    serveur = ThreadingHTTPServer(("127.0.0.1", 0), gestionnaire)
    fil = threading.Thread(target=serveur.serve_forever, daemon=True)
    fil.start()
    try:
        yield f"http://127.0.0.1:{serveur.server_address[1]}"
    finally:
        serveur.shutdown()
        serveur.server_close()


def appel(url: str, methode: str = "GET") -> tuple[int, dict]:
    requete = urllib.request.Request(url, method=methode, data=b"" if methode == "POST" else None)
    try:
        with urllib.request.urlopen(requete, timeout=20) as reponse:
            return reponse.status, json.loads(reponse.read())
    except urllib.error.HTTPError as erreur:
        return erreur.code, json.loads(erreur.read())


def lanceur(tmp_path: Path, commande: list[str]) -> Lanceur:
    return Lanceur(commande=commande, dossier=tmp_path, fichier_env=tmp_path / "serveur.env",
                   journal=tmp_path / "serveur.log")


# Le lanceur


def test_demarrer_puis_arreter(tmp_path):
    l = lanceur(tmp_path, DORT)
    assert l.etat()["serveur"] == "arrete"
    assert l.demarrer()["serveur"] == "lance"
    pid = l.processus.pid
    # Un second appui ne lance pas un second serveur.
    assert l.demarrer()["serveur"] == "lance"
    assert l.processus.pid == pid
    etat = l.arreter()
    assert etat == {"serveur": "arrete", "depuis": None, "erreur": None}


def test_un_serveur_qui_tombe_laisse_son_erreur(tmp_path):
    l = lanceur(tmp_path, [sys.executable, "-c", "print('MISTRAL_API_KEY manquante'); raise SystemExit(3)"])
    l.demarrer()
    l.processus.wait(10)
    etat = l.etat()
    assert etat["serveur"] == "arrete"
    assert "code 3" in etat["erreur"]
    assert "MISTRAL_API_KEY manquante" in etat["erreur"]
    # Relancer efface l'erreur.
    l.commande = DORT
    assert l.demarrer()["erreur"] is None
    l.arreter()


def test_le_fichier_env_arrive_au_serveur(tmp_path):
    (tmp_path / "serveur.env").write_text("# secret\nexport MISTRAL_API_KEY=\"abc\"\n\nASSIMIL_TTS=pocket\n")
    l = lanceur(tmp_path, [sys.executable, "-c",
                           "import os; print(os.environ['MISTRAL_API_KEY'], os.environ['ASSIMIL_TTS'])"])
    l.demarrer()
    l.processus.wait(10)
    assert "abc pocket" in (tmp_path / "serveur.log").read_text()


def test_lire_env_sans_fichier(tmp_path):
    assert lire_env(tmp_path / "absent.env") == {}


def test_commande_introuvable(tmp_path):
    etat = lanceur(tmp_path, [str(tmp_path / "rien")]).demarrer()
    assert etat["serveur"] == "arrete"
    assert etat["erreur"].startswith("Lancement impossible")


def test_routes_du_lanceur_avec_ou_sans_prefixe(tmp_path):
    l = lanceur(tmp_path, DORT)
    with servi(routeur_lanceur(l)) as base:
        assert appel(base + "/lanceur/etat") == (200, {"serveur": "arrete", "depuis": None, "erreur": None})
        code, etat = appel(base + "/demarrer", "POST")
        assert code == 200 and etat["serveur"] == "lance"
        assert appel(base + "/lanceur/etat")[1]["serveur"] == "lance"
        assert appel(base + "/lanceur/arreter", "POST")[1]["serveur"] == "arrete"
        assert appel(base + "/autre")[0] == 404


def test_arreter_atteint_les_enfants(tmp_path):
    """`uv run` lance uvicorn en enfant : l'arrêt vise tout le groupe."""
    marque = tmp_path / "enfant.pid"
    enfant_py = tmp_path / "enfant.py"
    enfant_py.write_text(f"import os, time\nPath = __import__('pathlib').Path\n"
                         f"Path({str(marque)!r}).write_text(str(os.getpid()))\ntime.sleep(60)\n")
    parent_py = tmp_path / "parent.py"
    parent_py.write_text(f"import subprocess, sys, time\n"
                         f"subprocess.Popen([sys.executable, {str(enfant_py)!r}])\ntime.sleep(60)\n")
    l = lanceur(tmp_path, [sys.executable, str(parent_py)])
    l.demarrer()
    for _ in range(200):
        if marque.exists() and marque.read_text():
            break
        time.sleep(0.05)
    enfant = int(marque.read_text())
    l.arreter()
    for _ in range(100):
        try:
            os.kill(enfant, 0)
        except ProcessLookupError:
            return
        time.sleep(0.05)
    pytest.fail("l'enfant tourne encore")


# Le réveil


def test_paquet_magique():
    paquet = paquet_magique("aa-bb-cc-dd-ee-ff")
    assert len(paquet) == 102
    assert paquet[:6] == b"\xff" * 6
    assert paquet[6:12] == bytes.fromhex("aabbccddeeff")
    assert paquet[-6:] == bytes.fromhex("aabbccddeeff")


def test_mac_invalide():
    with pytest.raises(ValueError):
        mac_en_octets("AA:BB:CC")


def test_routes_du_reveil():
    envois = []
    gestionnaire = routeur_reveil("AA:BB:CC:DD:EE:FF", "192.168.1.255", envoi=lambda m, d: envois.append((m, d)))
    with servi(gestionnaire) as base:
        assert appel(base + "/etat") == (200, {"pret": True, "mac": "AA:BB:CC:DD:EE:FF"})
        assert appel(base + "/reveiller", "POST") == (200, {"envoye": True})
        assert envois == [("AA:BB:CC:DD:EE:FF", "192.168.1.255")]
        assert appel(base + "/reveiller")[0] == 404


def test_reveil_qui_echoue():
    def panne(_m, _d):
        raise OSError("réseau injoignable")
    with servi(routeur_reveil("AA:BB:CC:DD:EE:FF", "255.255.255.255", envoi=panne)) as base:
        code, corps = appel(base + "/reveiller", "POST")
    assert code == 500 and "réseau injoignable" in corps["detail"]
