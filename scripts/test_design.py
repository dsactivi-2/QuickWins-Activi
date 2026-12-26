"""Prüft Farben, Kontraste und HTML-Vorlagen des Activi-Designs."""

import plistlib
import re
import unittest
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DASHBOARD = ROOT / "Sources/QuickWinsServer/Dashboard"
CSS = (DASHBOARD / "tagebuch.css").read_text(encoding="utf-8")
THEME = (ROOT / "Sources/QuickWinsApp/Theme.swift").read_text(encoding="utf-8")
PAGES = sorted(DASHBOARD.glob("*.html"))
# Übliche Wörter englischer Oberflächen, die im Deutschen nicht vorkommen.
ENGLISH = re.compile(
    r"(?i)\b(the|and|or|of|to|with|your|you|no|not|new|all|add|edit|save|cancel|delete|close|open"
    r"|search|find|filter|reset|submit|back|next|home|overview|settings|entry|entries|device|devices"
    r"|agents|source|project|date|today|yesterday|sync|error|failed|retry|loading|skip|content)\b"
)

SWIFT_COLORS = (
    r"\.(?:red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|white|black|gray"
    r"|primary|secondary|tertiary|quaternary|accentColor)\b"
)

# Verbindliche Farben aus Issue #40, hell und dunkel. Mehr gibt es nicht.
COLORS = {
    "page": ("#FFFFFF", "#1C1C1C"),
    "side": ("#F7F7F7", "#171717"),
    "selected": ("#E9E9E9", "#2B2B2B"),
    "title": ("#1B1B1B", "#F2F2F2"),
    "ink": ("#333333", "#D6D6D6"),
    "soft": ("#666666", "#A3A3A3"),
    "line": ("#E6E6E6", "#333333"),
    "field": ("#8A8A8A", "#777777"),
    "accent": ("#082959", "#C3D3EA"),
    "on-accent": ("#FFFFFF", "#141414"),
}
# Das Activi-Zeichen im Feld 218 × 200.
MARK = [
    [109, 0, 132.3, 42.8, 49.9, 193.9, 0, 200],
    [135.7, 49, 218, 200, 168.1, 193.9, 112.4, 91.7],
]

# Vordergrund, Hintergründe, Mindestkontrast nach WCAG 2.2 AA (Text 4,5, Bedienelemente 3).
PAIRS = [
    ("title", ("page", "side", "selected"), 4.5),
    ("ink", ("page", "side"), 4.5),
    ("soft", ("page", "side", "selected"), 4.5),
    ("accent", ("page", "side"), 4.5),
    ("on-accent", ("accent",), 4.5),
    ("field", ("page",), 3),
]


def css_colors():
    found = re.findall(r"--([\w-]+): light-dark\((#\w{6}), (#\w{6})\);", CSS)
    return {name: (light, dark) for name, light, dark in found}


def swift_colors():
    found = re.findall(r"let (\w+) = Color\(light: 0x(\w{6}), dark: 0x(\w{6})\)", THEME)
    return {
        re.sub("([A-Z])", r"-\1", name).lower(): (f"#{light}", f"#{dark}")
        for name, light, dark in found
    }


def cascade(selectors, name):
    """Farbvariable, die unter den genannten Selektoren gewinnt: erst Gewicht, dann Reihenfolge."""
    best, winner = 0, None
    for rule, body in re.findall(r"([^{}]+)\{([^{}]*)\}", re.sub(r"(?s)/\*.*?\*/", "", CSS)):
        found = re.search(rf"(?:^|\s){name}: var\(--([\w-]+)\);", body)
        for selector in map(str.strip, rule.split(",")):
            if found and selector in selectors:
                weight = 10 * len(re.findall(r"[.\[]", selector))
                weight += len(re.findall(r"(?:^| )[a-z]", selector))
                if weight >= best:
                    best, winner = weight, found[1]
    return winner


def contrast(first, second):
    def luminance(color):
        channels = [int(color[i : i + 2], 16) / 255 for i in (1, 3, 5)]
        linear = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in channels]
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]

    dark, light = sorted((luminance(first), luminance(second)))
    return (light + 0.05) / (dark + 0.05)


def contrasts():
    colors = css_colors()
    for front, backs, minimum in PAIRS:
        for back in backs:
            for index, mode in enumerate(("hell", "dunkel")):
                value = contrast(colors[front][index], colors[back][index])
                yield f"{front} auf {back}, {mode}", value, minimum


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.tags = []
        self.texts = []
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        self.tags.append((tag, dict(attrs)))
        self.texts += [
            value for name, value in attrs if name in ("aria-label", "title", "placeholder", "alt")
        ]

    def handle_data(self, data):
        self.texts.append(data)

    def all(self, name):
        return [attrs for tag, attrs in self.tags if tag == name]


class DesignTests(unittest.TestCase):
    def test_app_und_dashboard_haben_dieselben_farben(self):
        self.assertEqual(css_colors(), COLORS)
        self.assertEqual(swift_colors(), COLORS)

    def test_keine_weiteren_farben_und_keine_verlaeufe(self):
        rules = re.sub(r"--[\w-]+: light-dark\([^)]*\);", "", CSS)
        self.assertNotRegex(rules, r"#[0-9A-Fa-f]{3,8}\b|gradient|(?:rgb|hsl|oklch)a?\(|shadow")
        # Farben kommen nur über die Variablen. Jedes andere Wort wäre eine benannte Farbe.
        words = r"(?:^|[\s;{])[\w-]*(?:color|background|border|outline|fill|stroke)[\w-]*: ([^;}]+)"
        for value in re.findall(words, re.sub(r"(?s)/\*.*?\*/", "", rules)):
            names = re.findall(r"(?i)(?<![\w-])[a-z]+", re.sub(r"var\([^)]*\)", "", value))
            self.assertLessEqual(set(names), {"solid", "transparent", "none", "light", "dark"}, value)
        for path in (ROOT / "Sources/QuickWinsApp").glob("*.swift"):
            code = re.sub(r"static let \w+ = Color\(light:.*", "", path.read_text(encoding="utf-8"))
            self.assertNotRegex(code, r"Color\(light: 0x|Gradient|\.shadow|Color\.(?!clear)[a-z]", path.name)
            self.assertNotRegex(code, SWIFT_COLORS, path.name)

    def test_zeichen_ist_ueberall_dasselbe(self):
        def numbers(text):
            return [float(number) for number in re.findall(r"\d+(?:\.\d+)?", text)]

        bars = re.search(r"static let bars[^=]*= \[(.*?)\n    \]", THEME, re.S)[1]
        self.assertEqual(numbers(bars), sum(MARK, []))
        for path in PAGES:
            with self.subTest(path.name):
                page = Page(path)
                marks = page.all("svg")
                self.assertEqual(len(marks), 2 if path.name == "leer.html" else 1)
                for mark in marks:
                    self.assertEqual((mark["viewbox"], mark["aria-hidden"]), ("0 0 218 200", "true"))
                for shape in page.all("path"):
                    self.assertEqual(numbers(shape["d"]), sum(MARK, []))
                    self.assertEqual(shape["fill"], "currentColor")

    def test_kontrastformel(self):
        self.assertAlmostEqual(contrast("#000000", "#FFFFFF"), 21)
        self.assertAlmostEqual(contrast("#777777", "#FFFFFF"), 4.48, places=2)

    def test_kontraste_erfuellen_wcag_aa(self):
        for name, value, minimum in contrasts():
            with self.subTest(name):
                self.assertGreaterEqual(value, minimum)

    def test_dunkelmodus_und_fokusrahmen_im_dashboard(self):
        self.assertRegex(CSS, r":root \{[^}]*color-scheme: light dark;")
        self.assertRegex(CSS, r"\n:focus-visible \{[^}]*outline: 3px solid var\(--accent\);")
        # Nur das Sprungziel `main` darf ohne Rahmen bleiben.
        hidden = re.findall(r"([^{}]+)\{[^}]*outline(?:-style|-width)?: (?:none|0)", CSS)
        self.assertEqual([selector.strip() for selector in hidden], [".page:focus"])

    def test_oberflaeche_ist_deutsch(self):
        for path in PAGES:
            with self.subTest(path.name):
                self.assertEqual(ENGLISH.findall(" ".join(Page(path).texts)), [])
        info = plistlib.loads((ROOT / "Sources/QuickWinsApp/Info.plist").read_bytes())
        self.assertEqual(info["CFBundleDevelopmentRegion"], "de")
        self.assertEqual(info["CFBundleLocalizations"], ["de"])

    def test_app_paket_nennt_version_und_kleinstes_macos(self):
        info = plistlib.loads((ROOT / "Sources/QuickWinsApp/Info.plist").read_bytes())
        package = (ROOT / "Package.swift").read_text(encoding="utf-8")
        model = (ROOT / "Sources/QuickWinsCore/Model.swift").read_text(encoding="utf-8")
        minimum = re.search(r"\.macOS\(\.v(\d+)\)", package)[1]
        version = re.search(r'quickWinsVersion = "([^"]+)"', model)[1]
        self.assertEqual(info["LSMinimumSystemVersion"], f"{minimum}.0")
        self.assertEqual(info["CFBundleShortVersionString"], version)

    def test_links_und_nebentext_sind_lesbar(self):
        nav = ["a", ".bar a"]
        texts = {
            "Sprunglink": ([*nav, ".skip", ".bar .skip"], "side"),
            "Navigation": (nav, "side"),
            "aktuelle Seite": ([*nav, ".bar a[aria-current]"], "side"),
            "Nebentext": ([".soft"], "page"),
        }
        for name, (selectors, behind) in texts.items():
            front = cascade(selectors, "color")
            back = cascade(selectors, "background") or behind
            for index, mode in enumerate(("hell", "dunkel")):
                with self.subTest(f"{name}: {front} auf {back}, {mode}"):
                    value = contrast(css_colors()[front][index], css_colors()[back][index])
                    self.assertGreaterEqual(value, 4.5)

    def test_nur_figtree_liegt_bei(self):
        for folder, kind in (
            (DASHBOARD / "schriften", "woff2"),
            (ROOT / "Sources/QuickWinsApp/Fonts", "ttf"),
        ):
            with self.subTest(folder.name):
                # Ohne Punktdateien wie .DS_Store.
                self.assertEqual(
                    {path.name for path in folder.glob("[!.]*")},
                    {"Figtree-OFL.txt", f"Figtree-Regular.{kind}", f"Figtree-SemiBold.{kind}"},
                )

    def test_schriften_und_lizenzen_liegen_bei(self):
        for file in re.findall(r"""url\(\s*["']?([^"')\s]+)""", CSS):
            self.assertTrue((DASHBOARD / file).is_file(), file)
        for folder in (DASHBOARD / "schriften", ROOT / "Sources/QuickWinsApp/Fonts"):
            text = (folder / "Figtree-OFL.txt").read_text(encoding="utf-8")
            self.assertIn("SIL OPEN FONT LICENSE Version 1.1", text)
        self.assertEqual(set(re.findall(r'font-family: "([^"]+)"', CSS)), {"Figtree"})

    def test_nichts_kommt_von_fremden_servern(self):
        for path in [*PAGES, DASHBOARD / "tagebuch.css"]:
            with self.subTest(path.name):
                self.assertNotRegex(path.read_text(encoding="utf-8"), r"(?i)https?:|//\w|@import")

    def test_listenseiten_nutzen_breite_fenster(self):
        for path in PAGES:
            with self.subTest(path.name):
                page = Page(path)
                classes = [attrs.get("class", "").split() for _, attrs in page.tags]
                lists = any("ledger" in names for names in classes)
                self.assertEqual("columns" in page.all("main")[0]["class"].split(), lists)

    def test_seiten_sind_zugaenglich_aufgebaut(self):
        self.assertEqual(len(PAGES), 7)
        for path in PAGES:
            with self.subTest(path.name):
                page = Page(path)
                ids = [attrs["id"] for _, attrs in page.tags if "id" in attrs]
                self.assertEqual(page.all("html"), [{"lang": "de"}])
                self.assertEqual(len(ids), len(set(ids)))
                self.assertEqual(len(page.all("h1")), 1)
                self.assertEqual(len(page.all("main")), 1)
                self.assertEqual(sum("aria-current" in link for link in page.all("a")), 1)
                levels = [int(tag[1]) for tag, _ in page.tags if re.fullmatch("h[1-6]", tag)]
                for above, below in zip(levels, levels[1:]):
                    self.assertLessEqual(below, above + 1, "Überschriftenebene übersprungen")
                labels = {label["for"] for label in page.all("label")}
                fields = {field["id"] for field in page.all("input") + page.all("select")}
                self.assertEqual(labels, fields)
                for _, attrs in page.tags:
                    names = attrs.get("aria-labelledby", ids[0]).split(" ")
                    self.assertLessEqual(set(names), set(ids))
                    # Eine strenge Content Security Policy sperrt Stil und Skript im HTML.
                    self.assertFalse([name for name in attrs if name == "style" or name[:2] == "on"])
                self.assertFalse(page.all("script") + page.all("style"))
                for link in page.all("a") + page.all("link"):
                    target, _, fragment = link["href"].partition("#")
                    self.assertTrue(not target or (DASHBOARD / target).is_file(), link["href"])
                    self.assertTrue(not fragment or fragment in ids, link["href"])


if __name__ == "__main__":
    unittest.main()
