"""Le lanceur (`lanceur/lanceur.py`)."""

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

from lanceur.lanceur import Lanceur, commande_serveur, lire_env, port_serveur
from lanceur.lanceur import routeur as routeur_lanceur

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


def test_port_du_fichier_de_reglages():
    assert port_serveur({"ASSIMIL_PORT": "6157"}) == 6157
    assert port_serveur({}) == 8000
    assert port_serveur({"ASSIMIL_PORT": "abc"}) == 8000
    assert commande_serveur(6157)[-2:] == ["--port", "6157"]


def test_python_du_projet_d_abord(tmp_path):
    assert commande_serveur(8000, tmp_path)[1:3] == ["run", "uvicorn"]
    bin_ = tmp_path / ".venv" / "bin"
    bin_.mkdir(parents=True)
    (bin_ / "python").write_text("")
    assert commande_serveur(8000, tmp_path)[:4] == [str(bin_ / "python"), "-m", "uvicorn", "app.main:app"]


def test_eteindre_arrete_le_serveur_puis_windows(tmp_path):
    l = lanceur(tmp_path, DORT)
    appels = []
    with servi(routeur_lanceur(l, eteindre=lambda: appels.append("windows"))) as base:
        appel(base + "/demarrer", "POST")
        assert appel(base + "/lanceur/eteindre", "POST") == (200, {"eteint": True})
        assert appels == ["windows"]
        assert appel(base + "/etat")[1]["serveur"] == "arrete"


def test_eteindre_qui_echoue(tmp_path):
    def panne():
        raise OSError("shutdown.exe introuvable")
    with servi(routeur_lanceur(lanceur(tmp_path, DORT), eteindre=panne)) as base:
        code, corps = appel(base + "/eteindre", "POST")
    assert code == 500 and "shutdown.exe introuvable" in corps["detail"]
