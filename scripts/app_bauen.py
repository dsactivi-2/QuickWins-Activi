#!/usr/bin/env python3
"""Baut `Tagebuch.app` für die Architektur dieses Macs. Mit `--pruefen` startet sie danach zur Probe.

Die App ist nicht signiert und nicht zur Weitergabe gedacht. Installiert wird nichts.
"""

import argparse
import os
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / "Sources/QuickWinsApp"
APP = ROOT / ".build/Tagebuch.app"
FONTS = "quickwins-activi_QuickWinsApp.bundle"


def build():
    command = ["swift", "build", "-c", "release", "--product", "QuickWinsApp", "--package-path", ROOT]
    subprocess.run(command, check=True)
    folder = subprocess.run(
        [*command, "--show-bin-path"], check=True, capture_output=True, text=True
    ).stdout.strip()
    name = plistlib.loads((SOURCES / "Info.plist").read_bytes())["CFBundleExecutable"]

    contents = APP / "Contents"
    (contents / "MacOS").mkdir(parents=True, exist_ok=True)
    (contents / "Resources").mkdir(exist_ok=True)
    shutil.copy(SOURCES / "Info.plist", contents)
    shutil.copytree(Path(folder, FONTS), contents / "Resources" / FONTS, dirs_exist_ok=True)
    # Tauschen statt überschreiben: Ein laufendes oder schon gestartetes Programm an derselben Stelle
    # zu ändern, beendet macOS beim nächsten Start wegen der alten Signatur.
    shutil.copy(Path(folder, name), contents / "MacOS/neu")
    os.replace(contents / "MacOS/neu", contents / "MacOS" / name)

    with tempfile.TemporaryDirectory() as temporary:
        icons = Path(temporary, "AppIcon.iconset")
        tool = Path(temporary, "icon")
        subprocess.run(
            ["swiftc", "-swift-version", "6", "-o", tool]
            + [SOURCES / "Theme.swift", ROOT / "scripts/icon/main.swift"],
            check=True,
        )
        subprocess.run([tool, icons], check=True)
        target = contents / "Resources/AppIcon.icns"
        subprocess.run(["iconutil", "-c", "icns", icons, "-o", target], check=True)
    # Finder und Dock merken sich das Icon, bis sich das Datum des Pakets ändert.
    os.utime(APP)


def check_start():
    """Startet eine Kopie außerhalb des Repos, das für sie gesperrt ist, mit einem eigenen Tagebuch."""
    with tempfile.TemporaryDirectory() as temporary:
        folder = Path(temporary).resolve()
        app = folder / APP.name
        shutil.copytree(APP, app)
        name = plistlib.loads((app / "Contents/Info.plist").read_bytes())["CFBundleExecutable"]
        diary = folder / "tagebuch/tagebuch.sqlite"
        profile = f'(version 1)(allow default)(deny file-read* (subpath "{ROOT}"))'
        process = subprocess.Popen(
            ["sandbox-exec", "-p", profile, app / "Contents/MacOS" / name],
            cwd=folder,
            env={**os.environ, "QUICKWINS_DB": str(diary)},
        )
        try:
            # Das Tagebuch entsteht erst, wenn das Fenster steht.
            deadline = time.monotonic() + 60
            while not is_ready(diary):
                if process.poll() is not None:
                    sys.exit(f"Die App hat sich beim Start beendet (Code {process.returncode}).")
                if time.monotonic() > deadline:
                    sys.exit("Nach 60 s ist kein Fenster da, das Tagebuch wurde nicht angelegt.")
                time.sleep(0.2)
            time.sleep(3)
            if process.poll() is not None:
                sys.exit(f"Die App lief weniger als 3 s (Code {process.returncode}).")
        finally:
            process.terminate()
            process.wait(timeout=30)
    print("Start geprüft: Fenster offen, Tagebuch angelegt, unabhängig vom Repo.")


def is_ready(diary):
    if not diary.exists():
        return False
    try:
        database = sqlite3.connect(f"{diary.as_uri()}?mode=ro", uri=True)
        try:
            return database.execute("PRAGMA user_version").fetchone()[0] > 0
        finally:
            database.close()
    except sqlite3.OperationalError:
        return False


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pruefen", action="store_true", help="die App danach zur Probe starten")
    arguments = parser.parse_args()
    build()
    print(f"Gebaut: {APP}")
    if arguments.pruefen:
        check_start()


if __name__ == "__main__":
    main()
