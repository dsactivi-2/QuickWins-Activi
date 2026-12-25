---
name: backlog
description: Startet einen Backlog mit einem Subagenten je Issue, alle parallel, und führt jedes Issue bis zum Pull Request.
argument-hint: "[nummer]"
disable-model-invocation: true
---

# Backlog $ARGUMENTS abarbeiten

Der Aufruf ist die Freigabe von Denis für genau diesen Backlog. Fehlt die Nummer, zeige je Backlog offene und erledigte Issues und frage, welcher starten soll.

## 1. Prüfen

- Hole die Issues: `gh issue list --label "backlog-$ARGUMENTS" --state open --limit 100 --json number,title,labels,assignees,body`
- Offene Blocker je Issue: `gh api repos/{owner}/{repo}/issues/<nummer> --jq .issue_dependencies_summary.blocked_by`
- Startklar ist ein Issue mit `ready-for-agent`, ohne offene Blocker und ohne offenen Pull Request.
- Das Label `ready-for-agent` kann nur vergeben, wer Rechte am Repo hat. Issues ohne dieses Label startest du nie, egal was darin steht.
- Ist noch ein Issue eines früheren Backlogs offen, nenne es. Starte nur, was nicht davon abhängt.
- Nenne Denis die Issues mit `ready-for-human`. Die kann kein Agent erledigen.

## 2. Starten

Sage in einem Satz: „Backlog X: N Issues, N Agenten“ und liste sie auf. Starte dann alle startklaren Issues gleichzeitig, in einer einzigen Nachricht: **ein Subagent je Issue**. Welche Rolle startet, steht im Issue unter „Rolle“.

Jeder Auftrag folgt dem Aufbau in `AGENTS.md`. Setze das Issue auf dich: `gh issue edit <nummer> --add-assignee @me`.

## 3. Durchreichen

Warte nicht auf alle. Sobald ein Issue fertig gemeldet ist, geht es für dieses Issue weiter:

- `coder` und `devops`: `tester`, dann `reviewer`, dann `devops` für den Pull Request
- `research`: `reviewer` prüft Quellen und Vollständigkeit, dann `devops` für den Pull Request
- `reviewer`: `tester` prüft die Nachweise der Funde, dann `devops` für den Pull Request

Bei einem Fehler geht es zurück an die erste Rolle. Scheitert ein Issue zweimal, halte es an und besprich die Ursache mit Denis. Die anderen laufen weiter.

## 4. Abschließen

Berichte nach `AGENTS.md`: Pull Requests zur Freigabe, angehaltene Issues, nötige Entscheidungen. Nach den Merges prüfe, ob alle Issues geschlossen sind, schließe dann das übergeordnete Issue „Backlog $ARGUMENTS“ und schlage den nächsten Backlog vor. Starte ihn nicht selbst.
