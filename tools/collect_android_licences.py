#!/usr/bin/env python3
"""EN: Collect the licence notices inside Google's Android libraries for the licences page.

Google Play's age-signals library and the three it needs are not Dart packages, so
Flutter does not list them. Run this again whenever their versions change (build the
Android app once first, so that Gradle has downloaded them):
    python3 tools/collect_android_licences.py

FR : Rassembler les avis de licence contenus dans les bibliothèques Android de Google pour
la page des licences. La bibliothèque age-signals de Google Play et les trois dont elle a
besoin ne sont pas des paquets Dart ; Flutter ne les liste donc pas. À relancer dès que
leurs versions changent (construire d'abord l'appli Android une fois, pour que Gradle les
ait téléchargées).
"""
import json
import zipfile
from pathlib import Path

LIBRARIES = [
    "com.google.android.play/age-signals/0.0.6",
    "com.google.android.play/core-common/2.0.4",
    "com.google.android.gms/play-services-basement/18.9.0",
    "com.google.android.gms/play-services-tasks/18.2.0",
]
CACHE = Path.home() / ".gradle/caches/modules-2/files-2.1"
OUTPUT = Path(__file__).parent.parent / "assets/licences/google_play.json"

# EN: The same text often covers several components: keep it once, with all their names.
# FR: Un même texte couvre souvent plusieurs composants : le garder une fois, avec tous
#     leurs noms.
names_by_text: dict[str, set[str]] = {}
for library in LIBRARIES:
    found = sorted((CACHE / library).glob("*/*.aar"))
    if not found:
        raise SystemExit(f"{library} is not in the Gradle cache: build the Android app first.")
    with zipfile.ZipFile(found[0]) as aar:
        text = aar.read("third_party_licenses.txt")
        for name, part in json.loads(aar.read("third_party_licenses.json")).items():
            piece = text[part["start"] : part["start"] + part["length"]]
            names_by_text.setdefault(piece.decode("utf-8").strip(), set()).add(name)

entries = [{"packages": sorted(names), "text": text} for text, names in names_by_text.items()]
entries.sort(key=lambda entry: (entry["packages"], entry["text"]))
OUTPUT.write_text(json.dumps(entries, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{len(entries)} licence texts written to {OUTPUT.name}")
