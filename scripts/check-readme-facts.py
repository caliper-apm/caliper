#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9"
# dependencies = ["markdown-it-py==3.0.0"]
# ///
"""Offline checks for the six onboarding pages. Run with uv run scripts/check-readme-facts.py."""
import argparse
import re
import sys
from pathlib import Path
from typing import NamedTuple
from urllib.parse import parse_qs, urlsplit

from markdown_it import MarkdownIt

ROOT = Path(__file__).resolve().parents[1]
MD = MarkdownIt("commonmark", {"html": True}).enable(["table", "strikethrough"])
STABLE = "1.12.1"
CANDIDATE = "1.12.2"
ARCHIVES = "docs/sdk-publishing.md#distribution-record-for-1121"
REVIEW = f"adapter-candidate-{CANDIDATE}.md"
DEMO = "https://caliper-apm.github.io/caliper/"
INSTALL_LINKS = {
    "en": "#install-an-sdk", "zh": "#安装-sdk", "ja": "#sdk-の導入",
    "ko": "#sdk-설치", "es": "#instalar-el-sdk", "de": "#sdk-installieren",
}


# Short reviewed phrases protect the meaning of translated status claims.
class Locale(NamedTuple):
    filename: str
    pending: str
    unreleased: str
    crash: str
    missing: str
    preview: str
    exceeded: str


LANGUAGES = {
    "en": Locale("README.md", "npm pending", "unreleased",
                 "crash", "omits", "source previews", "exceeding"),
    "zh": Locale("README.zh-CN.md", "npm 待发布", "尚未发布",
                 "崩溃", "缺少", "源码预览", "超过"),
    "ja": Locale("README.ja.md", "npm 公開待ち", "未公開",
                 "異常終了", "ありません", "ソース版", "超えました"),
    "ko": Locale("README.ko.md", "npm 게시 대기 중", "아직 배포되지 않았습니다",
                 "비정상 종료", "빠져", "소스에서", "초과"),
    "es": Locale("README.es.md", "pendiente en npm", "aún no se han publicado",
                 "cerrarse", "falta", "código fuente", "superó"),
    "de": Locale("README.de.md", "npm steht aus", "noch nicht veröffentlicht",
                 "abstürzen", "fehlt", "aus dem Quellcode", "überschritt"),
}


class Block(NamedTuple):
    line: int
    section: int
    text: str
    links: list
    kind: str
    subsection: int = 0


def blocks(source):
    """Keep link destinations separate from rendered text. Comments and code cannot supply warnings."""
    section = 0
    subsection = 0
    details = 0
    in_cell = False
    quoted = False
    for token in MD.parse(source):
        if token.type == "html_block":
            for closing in re.findall(r"<(/?)details\b", token.content, re.I):
                details += -1 if closing else 1
        if token.type in ("td_open", "td_close"):
            in_cell = token.type == "td_open"
        if token.type == "heading_open" and token.tag == "h2":
            section += 1
            subsection = 0
        elif token.type == "heading_open" and token.tag == "h3":
            subsection += 1
        if token.type in ("blockquote_open", "blockquote_close"):
            quoted = token.type == "blockquote_open"
        if token.type in ("code_block", "fence"):
            yield Block(token.map[0] + 1, section, token.content, [], "code")
        elif token.type == "inline":
            parts, links = [], []
            for child in token.children or []:
                if child.type in ("text", "code_inline"):
                    parts.append(child.content)
                elif child.type in ("softbreak", "hardbreak"):
                    parts.append(" ")
                elif child.type == "link_open":
                    links.append(child.attrGet("href"))
            kind = "quote" if quoted else "cell" if in_cell else "text"
            yield Block(token.map[0] + 1, section, "".join(parts), links,
                        "details" if details else kind, subsection)


def joined(items):
    return " ".join(" ".join(block.text.split()) for block in items)


def numbers(text):
    # The Spanish and German pages use decimal commas and optional spaces before %.
    return re.sub(r"(?<=\d),(?=\d)", ".", re.sub(r"\s+%", "%", text))


def check_page(lang, source):
    locale = LANGUAGES[lang]
    doc = list(blocks(source))
    prose = [b for b in doc if b.kind != "code"]
    links = [u for b in doc for u in b.links]
    errors = []

    def fail(line, reason):
        errors.append(f"{locale.filename}:{line}: {reason}")

    def require(area, label, *expected):
        text = numbers(joined(area))
        # A shorter release or threshold must not match part of a different number.
        missing = [s for s in expected if not re.search(r"(?<!\d)" + re.escape(s) + r"(?!\d)", text)]
        if missing:
            fail(area[0].line if area else 1, f"{label} missing {', '.join(missing)}")

    first = "docs/first-event.zh-CN.md" if lang == "zh" else "docs/first-event.md"
    demo = f"{DEMO}?lang={lang}&theme=dark"
    if links[:4] != [demo, MD.normalizeLink(INSTALL_LINKS[lang]), first, "docs/self-hosting.md"]:
        fail(1, "expected localized demo, SDK installation, first event and self-hosting links in that order")
    for url in (demo + "&tour=scroll&platform=ios", ARCHIVES, "docs/mcp.md", "benchmarks/REPORT.md",
                "https://github.com/caliper-apm/caliper/discussions/1",
                f"https://pub.dev/packages/caliper_flutter/versions/{STABLE}",
                f"https://repo.maven.apache.org/maven2/io/github/caliper-apm/caliper-android/{STABLE}/"):
        if url not in links:
            fail(1, f"missing link {url}")
    for platform in ("android", "ios"):
        expected = {"setup": ["dev.caliper.first"], "env": ["dev"], "platform": [platform], "lang": [lang]}
        if not any(u.startswith("http://127.0.0.1:8088/?") and parse_qs(urlsplit(u).query) == expected
                   for u in links):
            fail(1, f"missing {platform} setup link for dev.caliper.first / dev / {lang}")
    for b in doc:
        for url in b.links:
            localized = url.startswith((DEMO, "http://127.0.0.1:8088/?", "http://127.0.0.1:8080/?"))
            if localized and parse_qs(urlsplit(url).query).get("lang") != [lang]:
                fail(b.line, f"expected lang={lang} in {url}")

    overview = [b for b in prose if b.section == 1 and b.kind != "details"]
    require(overview, "demo period", "14")
    tours = ("crash", "scroll", "load", "refresh", "business", "memory", "cpu", "power", "release")
    expected_tours = {f"{demo}&tour={tour}" for tour in tours}
    expected_tours.add(demo + "&tab=waste&version=1.1.0&scene=home_feed")
    scenarios = [url for b in overview if b.kind == "cell" and b.text for url in b.links]
    for url in sorted(expected_tours):
        if scenarios.count(url) != 1:
            fail(overview[0].line if overview else 1, f"expected one link to {url} in the visible overview table")

    cases = [b for b in prose if b.section == 2 and b.kind != "details"]
    require(cases, "demo app", "Android", "1.0.0")
    case = [b for b in cases if b.subsection == 1]
    require(case, "scroll example", "home_feed", "android_frame_metrics_deadline", "FeedImageDecoder.kt:92")
    example = numbers(joined(case))
    if re.findall(r"\d+(?:\.\d+)?%", example) != ["3.73%", "1.55%"] or not re.search(r"1\.1\.0.*1\.2\.0", example):
        fail(case[0].line if case else 1, "expected 1.1.0 → 1.2.0 with 3.73% → 1.55% in the first example")
    require([b for b in cases if b.subsection == 2], "image cache", "145", "420", "112 MiB", "44 MiB",
            "FeedImagePipeline")
    require([b for b in cases if b.subsection == 3], "video prefetch", "open_media", "next_clip",
            "109.84 MiB", "95.5%", "33.0%", "98.7%", "8.5%", "44.9%", "8.1%")

    install = [b for b in prose if b.section == 3]
    targets = [u for b in install for u in b.links]
    for title, sdk in (("Android", "android"), ("iOS", "ios"), ("Flutter", "flutter"), ("React Native", "react-native")):
        target = f"docs/sdk-{sdk}.md"
        if not any(b.text == title and target in b.links for b in install):
            fail(install[0].line if install else 1, f"expected {title} link to {target}")
    if "docs/sdk-react-native.md#2-typescript-setup" not in targets:
        fail(1, "missing RN archive instructions")
    require(install, "SDK installation", f'implementation("io.github.caliper-apm:caliper-android:{STABLE}")',
            "API 26+", "iOS 15+", "SwiftPM", "https://github.com/caliper-apm/caliper.git",
            f'flutter pub add caliper_flutter:{STABLE}', locale.pending, "resolveNativeBridge(ReactNative)",
            "rn_smoke", "--adapter flutter")
    exact = {"en": f"exact {STABLE}", "zh": f"固定 {STABLE}"}.get(lang, f'exact: "{STABLE}"')
    require(install, "SwiftPM pin", exact)
    if set(re.findall(r"(?<![.\d])\d+\.\d+\.\d+(?![.\d])", joined(install))) != {STABLE, CANDIDATE}:
        fail(install[0].line if install else 1, f"expected only {STABLE} and {CANDIDATE} in the install section")
    warning = [b for b in install if b.kind == "quote" and f"docs/{REVIEW}" in b.links]
    require(warning, "iOS warning beside install table", STABLE, CANDIDATE, "iOS", "RN", "Objective-C",
            "init", "FlutterFramework", "SwiftPM", "CocoaPods", "CaliperSDK",
            locale.crash, locale.missing, locale.unreleased)
    for b in doc:
        if re.search(r"\b(?:npm\s+(?:i|install|add)|(?:yarn|pnpm)\s+add)\b[^\n]*@caliper-apm/react-native", b.text):
            fail(b.line, "unpublished RN registry install")
        for version in re.findall(r"\bflutter\s+pub\s+add\s+caliper_flutter([^\s]*)", b.text):
            if version != ":" + STABLE:
                fail(b.line, f"expected Flutter install pinned to {STABLE}")

    require(doc, "local verification", "./scripts/first-event.sh", "./scripts/dev-quickstart.sh")
    commands = [b for b in doc if b.kind == "code" and "caliper-gate" in b.text]
    require(commands[:1], "replay command", "--app-id dev.caliper.demo",
            "--platform android --env prod --adapter native --baseline 1.0.0 --candidate 1.1.0")
    if any("--allow-gated" in b.text for b in commands):
        fail(commands[0].line, "the replay must not bypass sample gates")
    gates = [b for b in prose if "GATED" in b.text and "--candidate 1.2.0" in b.text]
    if not any(re.search(r"BLOCK\D{0,40}2(?!\d).*PASS\D{0,20}0(?!\d).*GATED\D{0,20}3(?!\d)", b.text) for b in gates):
        fail(gates[0].line if gates else 1, "expected BLOCK 2, PASS 0 and GATED 3 for the replay")
    require([b for b in prose if "beginAction" in b.text], "source preview", "CaliperDownload", locale.preview)
    require([b for b in prose if "210" in b.text], "historical iOS startup", "18", "210.08", "227.92",
            "+8.49%", "15 ms", "1.5%", locale.exceeded)
    require(prose, "benchmark scope", "v1.8.1", "M4b-Bench", "vivo V2343A", "iPhone 13 Pro Max")
    require([b for b in prose if "PSS" in b.text], "Android measurements", "-1 ms", "+2.67 MiB", "0 / 26")
    require([b for b in prose if "P95" in b.text], "iOS measurements", "+17.84 ms", "0 / 20")
    return errors


def check_flutter(source):
    doc = list(blocks(source))
    command = next((b for b in doc if b.kind == "code" and "flutter pub add" in b.text), None)
    warning = next((b for b in doc if b.kind == "quote" and "FlutterFramework" in b.text), None)
    if not command or command.text.strip() != f"flutter pub add caliper_flutter:{STABLE}":
        return [f"docs/sdk-flutter.md:1: expected a published Flutter {STABLE} install command"]
    required = ("iOS", STABLE, "SwiftPM", "omits", "CocoaPods", "local", "CaliperSDK", CANDIDATE, "unreleased")
    if (not warning or warning.line >= command.line or REVIEW not in warning.links
            or not all(term in warning.text for term in required)):
        return [f"docs/sdk-flutter.md:{command.line}: missing iOS warning before the package install"]
    return []


def self_test(pages, guide):
    """Mutate only in-memory copies, covering each locale and both decimal formats."""
    count = 0
    for lang, source in pages.items():
        status = LANGUAGES[lang]
        mutations = [
            (status.unreleased, "available"),
            (status.pending, "npm"),
            ("FlutterFramework", "framework"),
            (f"flutter pub add caliper_flutter:{STABLE}", f"flutter pub add caliper_flutter:{CANDIDATE}"),
            (f"?lang={lang}&theme=dark&tour=scroll", "?lang=xx&theme=dark&tour=scroll"),
            ("&tour=crash", "&tour=memory"),
            ("109,84 MiB" if lang in ("es", "de") else "109.84 MiB", "110 MiB"),
            ("FeedImagePipeline", "OtherPipeline"),
            ("--adapter native --baseline", "--baseline"),
            ("--adapter native --baseline", "--allow-gated --adapter native --baseline"),
            ("GATED", "PASS"),
            ("210,08" if lang in ("es", "de") else "210.08", "200"),
            ("android_frame_metrics_deadline", "obsolete_algorithm"),
            ("--adapter flutter", "--adapter native"),
        ]
        for old, new in mutations:
            if old not in source or not check_page(lang, source.replace(old, new)):
                sys.exit(f"{status.filename}: negative test failed for {old!r}")
            count += 1
    en = pages["en"]
    warning = next(line for line in en.splitlines() if "FlutterFramework" in line)
    start, end = next(t.map for t in MD.parse(en) if t.type == "table_open")
    table = "".join(en.splitlines(keepends=True)[start:end]).rstrip()
    for changed in (en.replace(table, "<details>\n\n" + table + "\n\n</details>"),
                    en.replace(warning, "<!-- " + warning + " -->"),
                    en.replace(warning, "```\n" + warning + "\n```"),
                    en + "\n```sh\nnpm install @caliper-apm/react-native\n```\n",
                    en.replace("exit 2", "exit 20"), en.replace("3.73%", "1.55%")):
        if not check_page("en", changed):
            sys.exit("Negative test failed for the English page")
        count += 1
    warning = next(line for line in guide.splitlines() if "FlutterFramework" in line)
    if not check_flutter(guide.replace(warning, "") + "\n" + warning):
        sys.exit("Late Flutter warning was accepted")
    print(f"Self-test passed: {count + 1} incorrect variants rejected.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()
    pages = {}
    errors = []
    for lang, locale in LANGUAGES.items():
        path = ROOT / locale.filename
        if not path.is_file():
            errors.append(f"{locale.filename}:1: missing localized README")
            continue
        pages[lang] = path.read_text(encoding="utf-8")
        errors.extend(check_page(lang, pages[lang]))
    guide = (ROOT / "docs/sdk-flutter.md").read_text(encoding="utf-8")
    errors.extend(check_flutter(guide))
    for error in errors:
        print(error, file=sys.stderr)
    if errors:
        return 1
    print(f"Onboarding facts OK: {', '.join(pages)} and the Flutter guide.")
    if args.self_test:
        self_test(pages, guide)
    return 0


if __name__ == "__main__":
    sys.exit(main())
