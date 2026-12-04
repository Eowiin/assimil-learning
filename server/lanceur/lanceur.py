"""Le lanceur : démarre et arrête le serveur à la demande de l'app.

Il tourne dans WSL2 dès que Windows démarre (tâche planifiée, `installer-tache.ps1`),
mais ne charge rien : ni modèle, ni carte graphique. Le serveur, lui, ne démarre que
si l'app le demande. `tailscale serve --set-path /lanceur 8001` l'expose à côté du
serveur, sous la même adresse HTTPS.

Bibliothèque standard seulement : il doit marcher avant `uv sync`, et sans
l'environnement du serveur.

Routes (avec ou sans le préfixe `/lanceur`, que Tailscale peut retirer) :
- `GET  /etat`      → `{"serveur": "arrete" | "lance", "depuis": s, "erreur": str | null}`
- `POST /demarrer`  → démarre le serveur s'il ne tourne pas, rend l'état
- `POST /arreter`   → l'arrête (SIGTERM, puis SIGKILL après 15 s), rend l'état
- `POST /eteindre`  → arrête le serveur, puis éteint Windows dans 5 s
"""

from __future__ import annotations

import json
import os
import shutil
import signal
import subprocess
import threading
import time
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

DOSSIER_SERVEUR = Path(__file__).resolve().parent.parent
# Les secrets (MISTRAL_API_KEY) et réglages du serveur, hors du dépôt public.
FICHIER_ENV = Path(os.environ.get("ASSIMIL_LANCEUR_ENV", "~/.config/lalalang/serveur.env")).expanduser()
JOURNAL = Path(os.environ.get("ASSIMIL_LANCEUR_JOURNAL", "~/.cache/lalalang/serveur.log")).expanduser()
PORT = int(os.environ.get("ASSIMIL_LANCEUR_PORT", "8001"))
PORT_SERVEUR = int(os.environ.get("ASSIMIL_PORT", "8000"))
DELAI_ARRET = 15
# Le temps de répondre à l'app avant que Windows ne coupe le réseau.
DELAI_EXTINCTION = 5


def lire_env(chemin: Path) -> dict[str, str]:
    """Un fichier `CLE=valeur` par ligne. Les lignes vides et `#` sont ignorées,
    `export ` en tête est toléré, les guillemets autour de la valeur retirés."""
    if not chemin.is_file():
        return {}
    valeurs: dict[str, str] = {}
    for ligne in chemin.read_text(encoding="utf-8").splitlines():
        ligne = ligne.strip()
        if not ligne or ligne.startswith("#") or "=" not in ligne:
            continue
        cle, valeur = ligne.removeprefix("export ").split("=", 1)
        valeur = valeur.strip()
        if len(valeur) >= 2 and valeur[0] == valeur[-1] and valeur[0] in "\"'":
            valeur = valeur[1:-1]
        valeurs[cle.strip()] = valeur
    return valeurs


def trouver_uv() -> str:
    """`uv` s'installe dans `~/.local/bin`, absent du PATH d'une tâche planifiée."""
    trouve = shutil.which("uv")
    if trouve:
        return trouve
    for candidat in ("~/.local/bin/uv", "~/.cargo/bin/uv"):
        chemin = Path(candidat).expanduser()
        if chemin.is_file():
            return str(chemin)
    return "uv"


def commande_serveur(port: int = PORT_SERVEUR, dossier: Path = DOSSIER_SERVEUR) -> list[str]:
    """Le Python de l'environnement du projet, avec `-m uvicorn`. Pas `.venv/bin/uvicorn` :
    sa première ligne garde le chemin du dossier à la création de l'environnement, et ne
    marche plus après un renommage. Pas `uv run` non plus : sous la tâche planifiée, il a
    pris le uvicorn d'Ubuntu, sans FastAPI. `uv run` seulement sans environnement."""
    reglages = ["app.main:app", "--host", "127.0.0.1", "--port", str(port)]
    python = dossier / ".venv" / "bin" / "python"
    if python.exists():
        return [str(python), "-m", "uvicorn", *reglages]
    return [trouver_uv(), "run", "uvicorn", *reglages]


def eteindre_windows() -> None:
    """`shutdown.exe` de Windows, joint depuis WSL par l'interopérabilité."""
    commande = shutil.which("shutdown.exe") or "/mnt/c/Windows/System32/shutdown.exe"
    subprocess.run([commande, "/s", "/t", str(DELAI_EXTINCTION)], check=True, capture_output=True, timeout=15)


def port_serveur(env: dict[str, str]) -> int:
    """`ASSIMIL_PORT` du fichier de réglages l'emporte : le port est celui que
    `tailscale serve` attend."""
    try:
        return int(env.get("ASSIMIL_PORT", PORT_SERVEUR))
    except ValueError:
        return PORT_SERVEUR


class Lanceur:
    """Un seul serveur à la fois. `commande` et `dossier` se remplacent dans les tests."""

    def __init__(self, commande: list[str] | None = None, dossier: Path = DOSSIER_SERVEUR,
                 fichier_env: Path = FICHIER_ENV, journal: Path = JOURNAL) -> None:
        self.commande = commande
        self.dossier = dossier
        self.fichier_env = fichier_env
        self.journal = journal
        self.processus: subprocess.Popen[bytes] | None = None
        self.lance_a = 0.0
        self.erreur: str | None = None
        self.verrou = threading.Lock()

    def etat(self) -> dict[str, object]:
        with self.verrou:
            self._constater_fin()
            lance = self.processus is not None
            return {
                "serveur": "lance" if lance else "arrete",
                "depuis": round(time.monotonic() - self.lance_a) if lance else None,
                "erreur": self.erreur,
            }

    def demarrer(self) -> dict[str, object]:
        with self.verrou:
            self._constater_fin()
            if self.processus is None:
                env = os.environ.copy()
                env.update(lire_env(self.fichier_env))
                self.journal.parent.mkdir(parents=True, exist_ok=True)
                sortie = self.journal.open("wb")
                try:
                    self.processus = subprocess.Popen(
                        self.commande or commande_serveur(port_serveur(env), self.dossier), cwd=self.dossier, env=env,
                        stdout=sortie, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                        # Son propre groupe : l'arrêt atteint aussi uvicorn, sous `uv run`.
                        start_new_session=True,
                    )
                except OSError as erreur:
                    self.erreur = f"Lancement impossible : {erreur}"
                else:
                    self.lance_a = time.monotonic()
                    self.erreur = None
                finally:
                    sortie.close()
        return self.etat()

    def arreter(self) -> dict[str, object]:
        with self.verrou:
            processus = self.processus
            if processus is not None and processus.poll() is None:
                self._signaler(processus, signal.SIGTERM)
                try:
                    processus.wait(DELAI_ARRET)
                except subprocess.TimeoutExpired:
                    self._signaler(processus, signal.SIGKILL)
                    processus.wait()
            self.processus = None
            self.erreur = None
        return self.etat()

    @staticmethod
    def _signaler(processus: subprocess.Popen[bytes], signal_: signal.Signals) -> None:
        try:
            os.killpg(processus.pid, signal_)
        except ProcessLookupError:
            pass

    def _constater_fin(self) -> None:
        """Un serveur qui s'est arrêté seul laisse la fin de son journal comme erreur."""
        if self.processus is None or self.processus.poll() is None:
            return
        code = self.processus.returncode
        self.processus = None
        self.erreur = f"Le serveur s'est arrêté (code {code}) : {self._fin_du_journal()}"

    def _fin_du_journal(self, lignes: int = 3) -> str:
        try:
            with self.journal.open(encoding="utf-8", errors="replace") as fichier:
                fin = deque((ligne.strip() for ligne in fichier if ligne.strip()), maxlen=lignes)
        except OSError:
            return "journal illisible"
        return " / ".join(fin) or "journal vide"


def routeur(lanceur: Lanceur, eteindre=eteindre_windows) -> type[BaseHTTPRequestHandler]:
    class Gestionnaire(BaseHTTPRequestHandler):
        def _chemin(self) -> str:
            chemin = self.path.split("?", 1)[0].rstrip("/")
            return chemin.removeprefix("/lanceur") or "/"

        def _repondre(self, code: int, corps: dict[str, object]) -> None:
            donnees = json.dumps(corps, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(donnees)))
            self.end_headers()
            self.wfile.write(donnees)

        def do_GET(self) -> None:
            if self._chemin() == "/etat":
                self._repondre(200, lanceur.etat())
            else:
                self._repondre(404, {"detail": "Route inconnue"})

        def do_POST(self) -> None:
            longueur = int(self.headers.get("Content-Length") or 0)
            if longueur:
                self.rfile.read(longueur)
            match self._chemin():
                case "/demarrer":
                    self._repondre(200, lanceur.demarrer())
                case "/arreter":
                    self._repondre(200, lanceur.arreter())
                case "/eteindre":
                    lanceur.arreter()
                    try:
                        eteindre()
                    except (OSError, subprocess.SubprocessError) as erreur:
                        self._repondre(500, {"detail": f"Extinction impossible : {erreur}"})
                    else:
                        self._repondre(200, {"eteint": True})
                case _:
                    self._repondre(404, {"detail": "Route inconnue"})

        def log_message(self, format: str, *args: object) -> None:
            print(f"{self.address_string()} {format % args}", flush=True)

    return Gestionnaire


def main() -> None:
    lanceur = Lanceur()
    serveur = ThreadingHTTPServer(("127.0.0.1", PORT), routeur(lanceur))

    def fermer(*_: object) -> None:
        lanceur.arreter()
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, fermer)
    print(f"Lanceur prêt sur 127.0.0.1:{PORT} (serveur : {DOSSIER_SERVEUR})", flush=True)
    try:
        serveur.serve_forever()
    finally:
        lanceur.arreter()


if __name__ == "__main__":
    main()
