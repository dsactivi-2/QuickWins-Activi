#!/usr/bin/env python3
"""Richtet das GitHub-Repo ein: Code, Labels, Issues, Verknüpfungen, Main-Schutz, Triage-Skill.

Lässt sich gefahrlos wiederholen: Vorhandenes bleibt, Fehlendes kommt dazu.
Läuft mit dem Python, das macOS mitbringt (ab 3.9). Braucht git und gh.
"""

import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLUGIN = "mattpocock-skills@claude-plugins-official"
HARMLOS = {"README.md", "LICENSE", ".gitignore"}
LABELS = {
    "needs-triage": ("D4C5F9", "Muss noch bewertet werden"),
    "needs-info": ("FBCA04", "Wartet auf Angaben"),
    "ready-for-agent": ("0E8A16", "Fertig beschrieben, ein Agent kann starten"),
    "ready-for-human": ("1D76DB", "Braucht Denis"),
    "wontfix": ("FFFFFF", "Wird nicht umgesetzt"),
    "bug": ("D73A4A", "Etwas funktioniert nicht"),
    "enhancement": ("A2EEEF", "Neue Funktion oder Verbesserung"),
}
SCHUTZ = {
    "name": "main-schutz",
    "target": "branch",
    "enforcement": "active",
    "conditions": {"ref_name": {"include": ["~DEFAULT_BRANCH"], "exclude": []}},
    "rules": [
        {"type": "deletion"},
        {"type": "non_fast_forward"},
        {
            "type": "pull_request",
            "parameters": {
                # Man kann eigene PRs nicht genehmigen. Der Merge durch Denis ist die Freigabe.
                "required_approving_review_count": 0,
                "dismiss_stale_reviews_on_push": True,
                "require_code_owner_review": False,
                "require_last_push_approval": False,
                "required_review_thread_resolution": True,
            },
        },
        {
            "type": "required_status_checks",
            "parameters": {
                "strict_required_status_checks_policy": True,
                "required_status_checks": [{"context": "ci-ok"}],
            },
        },
    ],
}


class Fehler(Exception):
    pass


def run(*cmd, stdin=None):
    r = subprocess.run(cmd, cwd=ROOT, input=stdin, capture_output=True, text=True)
    if r.returncode:
        raise Fehler(f"{' '.join(cmd[:4])}: {(r.stderr or r.stdout).strip()}")
    return r.stdout.strip()


def api(method, path, body=None):
    cmd = ["gh", "api", "--method", method, path]
    if body is not None:
        time.sleep(1)  # GitHub bremst schnelles Anlegen
        return json.loads(run(*cmd, "--input", "-", stdin=json.dumps(body)) or "null")
    return json.loads(run(*cmd) or "null")


def alle(path):
    seite, ergebnis = 1, []
    while True:
        teil = api("GET", f"{path}{'&' if '?' in path else '?'}per_page=100&page={seite}")
        ergebnis += teil
        if len(teil) < 100:
            return ergebnis
        seite += 1


def lade_issues():
    """Liest die Issues und berechnet den Backlog: 1 ohne Blocker, sonst einer mehr als der späteste."""
    issues = json.loads((ROOT / "backlog/issues.json").read_text(encoding="utf-8"))
    nach_key = {i["key"]: i for i in issues}
    if len(nach_key) != len(issues) or len({i["titel"] for i in issues}) != len(issues):
        raise Fehler("backlog/issues.json: key und titel müssen eindeutig sein")
    for i in issues:
        for b in i["blocker"]:
            if b not in nach_key:
                raise Fehler(f"backlog/issues.json: unbekannter Blocker {b} bei {i['key']}")

    def tiefe(key, pfad=()):
        if key in pfad:
            raise Fehler(f"backlog/issues.json: Kreis bei {key}")
        return 1 + max((tiefe(b, pfad + (key,)) for b in nach_key[key]["blocker"]), default=0)

    for i in issues:
        i["backlog"] = tiefe(i["key"])
    return sorted(issues, key=lambda i: i["backlog"])


def text(issue):
    def liste(punkte, zeichen="-"):
        return "\n".join(f"{zeichen} {p}" for p in punkte)

    teile = [f"**Rolle:** {issue['rolle']}", f"## Ziel\n\n{issue['ziel']}"]
    if issue["vertrag"]:
        teile.append(f"## Vorgaben\n\n{liste(issue['vertrag'])}")
    teile.append(f"## Fertig, wenn\n\n{liste(issue['kriterien'], '- [ ]')}")
    if issue["nicht_enthalten"]:
        teile.append(f"## Gehört nicht dazu\n\n{liste(issue['nicht_enthalten'])}")
    return "\n\n".join(teile) + "\n"


def code_hochladen(repo, sichtbarkeit):
    if not (ROOT / ".git").exists():
        run("git", "init", "-b", "main")
    try:
        run("gh", "repo", "view", repo, "--json", "name")
    except Fehler as e:
        if "Could not resolve" not in str(e):
            raise
        run("gh", "repo", "create", repo, f"--{sichtbarkeit}")
        print(f"Repo {repo} angelegt ({sichtbarkeit})")
    if "origin" not in run("git", "remote").split():
        run("git", "remote", "add", "origin", f"https://github.com/{repo}.git")
    elif not re.search(rf"github\.com[:/]{re.escape(repo)}(\.git)?$", run("git", "config", "remote.origin.url")):
        raise Fehler("origin zeigt auf ein anderes Repo")
    run("gh", "auth", "setup-git")
    if run("git", "ls-remote", "--heads", "origin", "main"):
        run("git", "fetch", "origin", "main")
        try:
            run("git", "rev-parse", "--verify", "HEAD")
        except Fehler:
            fremd = set(run("git", "ls-tree", "-r", "--name-only", "origin/main").split("\n")) - HARMLOS
            if fremd:
                raise Fehler(f"Das Repo enthält schon andere Dateien: {', '.join(sorted(fremd)[:5])}")
            run("git", "reset", "origin/main")
        else:
            print("Code ist schon hochgeladen, bleibt unverändert")
            return
    run("git", "add", "--ignore-removal", ".")
    if run("git", "status", "--porcelain", "--untracked-files=no"):
        run("git", "commit", "-m", "Projektgerüst, Regeln, Prüfungen und Backlog")
    try:
        run("git", "push", "-u", "origin", "main")
    except Fehler as e:
        if "workflow" in str(e):
            raise Fehler("Bitte zuerst ausführen: gh auth refresh -s workflow") from e
        raise
    print("Code hochgeladen")


def issues_anlegen(repo, issues):
    basis = f"repos/{repo}"
    labels = dict(LABELS)
    backlogs = sorted({i["backlog"] for i in issues})
    for n in backlogs:
        labels[f"backlog-{n}"] = ("5319E7", f"Backlog {n}, alles darin läuft parallel")
    da = {x["name"].lower() for x in alle(f"{basis}/labels")}
    for name, (farbe, info) in labels.items():
        if name not in da:
            api("POST", f"{basis}/labels", {"name": name, "color": farbe, "description": info})

    vorhanden = {x["title"]: x for x in alle(f"{basis}/issues?state=all") if "pull_request" not in x}

    def hole(titel, body, labels):
        if titel not in vorhanden:
            vorhanden[titel] = api(
                "POST", f"{basis}/issues", {"title": titel, "body": body, "labels": labels}
            )
            print(f"#{vorhanden[titel]['number']} {titel}")
        return vorhanden[titel]

    eltern = {}
    for n in backlogs:
        body = f"Alle Teilaufgaben laufen parallel, ein Agent je Aufgabe.\n\nStart in Claude Code: `/backlog {n}`\n"
        eltern[n] = hole(f"Backlog {n}", body, [])
    echte = {}
    for i in issues:
        status = "ready-for-human" if i["rolle"] == "denis" else "ready-for-agent"
        echte[i["key"]] = hole(i["titel"], text(i), ["enhancement", status, f"backlog-{i['backlog']}"])
    for n in backlogs:
        pfad = f"{basis}/issues/{eltern[n]['number']}/sub_issues"
        schon = {x["id"] for x in alle(pfad)}
        for i in issues:
            if i["backlog"] == n and echte[i["key"]]["id"] not in schon:
                api("POST", pfad, {"sub_issue_id": echte[i["key"]]["id"]})
    for i in issues:
        if i["blocker"]:
            pfad = f"{basis}/issues/{echte[i['key']]['number']}/dependencies/blocked_by"
            schon = {x["id"] for x in alle(pfad)}
            for b in i["blocker"]:
                if echte[b]["id"] not in schon:
                    api("POST", pfad, {"issue_id": echte[b]["id"]})


def main_schuetzen(repo):
    pfad = f"repos/{repo}/rulesets"
    if any(r["name"] == SCHUTZ["name"] for r in alle(pfad)):
        return
    api("POST", pfad, SCHUTZ)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--repo", default="dsactivi-2/QuickWins-Activi")
    p.add_argument("--public", action="store_true", help="neues Repo öffentlich anlegen")
    p.add_argument("--nur-pruefen", action="store_true", help="nur den Backlog prüfen und anzeigen")
    args = p.parse_args()
    offen = []
    try:
        issues = lade_issues()
        if args.nur_pruefen:
            for i in issues:
                print(f"Backlog {i['backlog']}  {i['rolle']:<9} {i['titel']}")
            return 0
        for tool in ("git", "gh"):
            if not shutil.which(tool):
                raise Fehler(f"{tool} fehlt. Installieren mit: brew install {tool}")
        run("gh", "auth", "status", "--hostname", "github.com")
        code_hochladen(args.repo, "public" if args.public else "private")
        issues_anlegen(args.repo, issues)
    except Fehler as e:
        print(f"Abgebrochen: {e}\nNach dem Beheben einfach noch einmal starten.", file=sys.stderr)
        return 1
    try:
        main_schuetzen(args.repo)
        print("Main-Schutz ist aktiv")
    except Fehler as e:
        offen.append(f"Main-Schutz fehlt. Private Repos brauchen dafür GitHub Pro oder Team. ({e})")
    if shutil.which("claude"):
        try:
            run("claude", "plugin", "install", PLUGIN, "--scope", "project")
            print("Triage-Skill installiert")
        except Fehler as e:
            offen.append(f"Triage-Skill fehlt: {e}")
    else:
        offen.append(f"Triage-Skill fehlt, Claude Code nicht gefunden: claude plugin install {PLUGIN}")
    for punkt in offen:
        print(f"OFFEN: {punkt}", file=sys.stderr)
    print(f"Issues: https://github.com/{args.repo}/issues")
    return 1 if offen else 0


if __name__ == "__main__":
    sys.exit(main())
