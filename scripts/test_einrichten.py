"""Testet einrichten.py mit echtem git und einem nachgebauten gh."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FAKE_GH = r'''#!{python}
import json, os, re, subprocess, sys
pfad = os.environ["FAKE_STATE"]
s = json.load(open(pfad))
a = sys.argv[1:]
def ende(x="", code=0):
    json.dump(s, open(pfad, "w"))
    print(x, file=sys.stderr if code else sys.stdout)
    sys.exit(code)
if a[0] == "auth":
    ende()
if a[:2] == ["repo", "view"]:
    ende("{{}}") if s["repo"] else ende("GraphQL: Could not resolve to a Repository", 1)
if a[:2] == ["repo", "create"]:
    s["repo"] = a[3]
    ende()
methode, url = a[2], a[3]
body = json.loads(sys.stdin.read()) if "--input" in a else None
weg, _, query = url.partition("?")
weg = weg.split("/", 3)[3]
if weg == "rulesets" and s["ohne_pro"]:
    ende("gh: Upgrade to GitHub Pro or make this repository public (HTTP 403)", 1)
liste = s["daten"].setdefault(weg, [])
if methode == "GET":
    seite = int(re.search(r"[?&]page=(\d+)", "?" + query).group(1))
    ende(json.dumps(liste[(seite - 1) * 100 : seite * 100]))
if weg == "issues":
    n = len(liste) + 1
    body.update(number=n, id=9000 + n)
elif weg.endswith("sub_issues"):
    body = {{"id": body["sub_issue_id"]}}
elif weg.endswith("blocked_by"):
    body = {{"id": body["issue_id"]}}
assert body not in liste, "doppelt angelegt"
liste.append(body)
ende(json.dumps(body))
'''


class Einrichten(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.projekt = self.tmp / "projekt"
        shutil.copytree(ROOT, self.projekt, ignore=shutil.ignore_patterns(".git", ".build", "__pycache__"))
        skript = self.projekt / "scripts/einrichten.py"
        skript.write_text(skript.read_text(encoding="utf-8").replace("time.sleep(1)", "pass"), encoding="utf-8")
        self.remote = self.tmp / "remote/dsactivi-2/QuickWins-Activi.git"
        subprocess.run(["git", "init", "-q", "--bare", "-b", "main", self.remote], check=True)
        bin_ = self.tmp / "bin"
        bin_.mkdir()
        for name, inhalt in {
            "gh": FAKE_GH.format(python=sys.executable),
            "claude": "#!/bin/sh\nexit 0\n",
        }.items():
            (bin_ / name).write_text(inhalt)
            (bin_ / name).chmod(0o755)
        self.state = self.tmp / "state.json"
        self.setze(repo=None, ohne_pro=False, daten={})
        self.env = {
            **os.environ,
            "PATH": f"{bin_}:{os.environ['PATH']}",
            "FAKE_STATE": str(self.state),
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_COUNT": "3",
            "GIT_CONFIG_KEY_0": f"url.file://{self.tmp}/remote/.insteadOf",
            "GIT_CONFIG_VALUE_0": "https://github.com/",
            "GIT_CONFIG_KEY_1": "user.name",
            "GIT_CONFIG_VALUE_1": "Test",
            "GIT_CONFIG_KEY_2": "user.email",
            "GIT_CONFIG_VALUE_2": "test@example.com",
        }

    def setze(self, **werte):
        self.state.write_text(json.dumps(werte))

    def daten(self):
        return json.loads(self.state.read_text())["daten"]

    def starte(self):
        return subprocess.run(
            [sys.executable, "scripts/einrichten.py"],
            cwd=self.projekt, env=self.env, capture_output=True, text=True,
        )

    def fremder_stand(self, name):
        quelle = self.tmp / "fremd"
        quelle.mkdir()
        (quelle / name).write_text("fremd")
        for cmd in (
            ["init", "-q", "-b", "main"], ["add", "."], ["commit", "-qm", "x"],
            ["push", "-q", str(self.remote), "main"],
        ):
            subprocess.run(["git", *cmd], cwd=quelle, env=self.env, check=True)

    def dateien(self):
        cmd = ["git", "-C", self.remote, "ls-tree", "-r", "--name-only", "main"]
        return subprocess.run(cmd, capture_output=True, text=True, check=True).stdout.split("\n")

    def test_neu_und_wiederholt(self):
        r = self.starte()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("AGENTS.md", self.dateien())
        self.assertEqual(json.loads(self.state.read_text())["repo"], "--private")
        daten = self.daten()
        quelle = json.loads((ROOT / "backlog/issues.json").read_text(encoding="utf-8"))
        issues = {i["title"]: i for i in daten["issues"]}
        eltern = [t for t in issues if t.startswith("Backlog ")]
        self.assertEqual(len(issues), len(quelle) + len(eltern))
        self.assertEqual(sum(len(daten[f"issues/{issues[t]['number']}/sub_issues"]) for t in eltern), len(quelle))
        nummer = {i["key"]: issues[i["titel"]] for i in quelle}
        for i in quelle:
            blocker = daten.get(f"issues/{nummer[i['key']]['number']}/dependencies/blocked_by", [])
            self.assertEqual({b["id"] for b in blocker}, {nummer[b]["id"] for b in i["blocker"]})
        self.assertEqual(len(daten["rulesets"]), 1)

        r = self.starte()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.daten(), daten)

    def test_abbruch_wird_fortgesetzt(self):
        self.assertEqual(self.starte().returncode, 0)
        vorher = self.daten()
        halb = json.loads(self.state.read_text())
        halb["daten"]["issues"] = halb["daten"]["issues"][:9]
        halb["daten"] = {k: v for k, v in halb["daten"].items() if k in ("issues", "labels")}
        self.state.write_text(json.dumps(halb))
        self.assertEqual(self.starte().returncode, 0)
        self.assertEqual(self.daten(), vorher)

    def test_repo_mit_readme_vorhanden(self):
        self.setze(repo="--private", ohne_pro=False, daten={})
        self.fremder_stand("README.md")
        r = self.starte()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Package.swift", self.dateien())

    def test_fremder_code_bleibt_unberuehrt(self):
        self.setze(repo="--private", ohne_pro=False, daten={})
        self.fremder_stand("app.py")
        r = self.starte()
        self.assertEqual(r.returncode, 1)
        self.assertIn("app.py", r.stderr)
        self.assertEqual(self.dateien(), ["app.py", ""])
        self.assertEqual(self.daten(), {})

    def test_ohne_github_pro_kommen_issues_trotzdem(self):
        self.setze(repo=None, ohne_pro=True, daten={})
        r = self.starte()
        self.assertEqual(r.returncode, 1)
        self.assertIn("Main-Schutz fehlt", r.stderr)
        self.assertTrue(self.daten()["issues"])


if __name__ == "__main__":
    unittest.main()
