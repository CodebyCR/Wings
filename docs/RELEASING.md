# Release herausgeben

`wings new` trägt die Version aus `Sources/WingsCLI/WingsVersion.swift` in neue Projekte ein. Der Git-Tag muss deshalb gleich
heißen und direkt nach dem Merge gesetzt werden: Vorher findet ein neues Projekt Wings nicht (`--wings-path` geht immer).

1. PR: `WingsVersion.current` erhöhen, im `CHANGELOG.md` einen Abschnitt mit dieser Version und dem Datum schreiben.
2. Nach dem Merge auf `main` warten, bis macOS, Linux und Windows grün sind.
3. Tag setzen: `git tag 0.1.0 && git push origin 0.1.0`.
4. Der Workflow „Release“ baut dann die CLI für macOS, Linux und Windows und legt einen **Entwurf** mit den Programmen,
   `SHA256SUMS` und dem Abschnitt aus dem Changelog an. Entwurf prüfen und veröffentlichen: `gh release edit 0.1.0 --draft=false`.
5. Prüfen: `wings new Probe` ohne `--wings-path`, darin `wings build --debug`.
6. Homebrew: in einem Checkout von `CodebyCR/homebrew-tap` die Formel auf das neue Release stellen, committen und pushen:
   `Scripts/update-homebrew.sh 0.1.2 ../homebrew-tap`. Danach `brew update && brew upgrade wings` und `brew test wings`.
7. winget: `Scripts/update-winget.sh 0.1.2`, unter Windows testen (unten), dann die drei Dateien aus `Packaging/winget` als
   `manifests/c/CodebyCR/Wings/0.1.2/` per Pull Request an `microsoft/winget-pkgs` geben.
8. apt: in `CodebyCR/apt` die Version in `VERSION` eintragen und auf `main` pushen. Der Workflow dort baut die Pakete,
   signiert, probiert die Installation und veröffentlicht.
9. Doku-Seite veröffentlichen: Actions → „Docs“ → „Run workflow“ (GitHub Pages muss dafür an sein, Quelle „GitHub Actions“).

Die Programme baut `Scripts/package-cli.sh` (auch lokal, Ergebnis in `dist/cli/`). Ohne Tag baut der Workflow sie nur als
Artefakte: bei Pull Requests, die das Paketieren ändern, und von Hand über „Run workflow“.

Der apt-Schlüssel ist das Secret `APT_SIGNING_KEY` in `CodebyCR/apt` (Umgebung `github-pages`); eine Kopie braucht einen
sicheren Ort, denn ein neuer Schlüssel müsste auf jedem System neu eingerichtet werden.

winget-Eintrag testen, in einer PowerShell im Wings-Checkout (die erste Zeile einmalig, als Administrator):

```powershell
winget settings --enable LocalManifestFiles
winget validate --manifest Packaging\winget
winget install --manifest Packaging\winget
wings --version                                     # in einem neuen Terminal
winget uninstall --manifest Packaging\winget
```
