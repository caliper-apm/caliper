#!/usr/bin/env python3
# /// script
# requires-python = ">=3.9,<3.13"
# dependencies = ["markdown-it-py==3.0.0", "github-slugger==0.0.3"]
# ///
"""Check local Markdown links, images and heading IDs without making network calls.

Use uv run scripts/check-readme-links.py [--self-test | --external].
github-slugger 0.0.3 fails to import on Python 3.13 and 3.14. For manual
setup, install both dependencies in a Python 3.9–3.12 virtual environment and use
python3 scripts/check-readme-links.py. --external lists URLs for manual review.
Check links to this repository's GitHub main branch against the proposed tree
too, so that package README links can be verified before a merge.
"""
import argparse
import os
import re
import subprocess
import sys
from html.parser import HTMLParser
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import unquote, urlsplit

try:
    from github_slugger import GithubSlugger
    from markdown_it import MarkdownIt
except ImportError:
    sys.exit("Install markdown-it-py==3.0.0 and github-slugger==0.0.3 or use uv run.")

MD = MarkdownIt("commonmark", {"html": True}).enable(["table", "strikethrough"])


class HtmlLinks(HTMLParser):
    def __init__(self, anchors, links, first_line):
        super().__init__()
        self.anchors = anchors
        self.links = links
        self.first_line = first_line

    def handle_starttag(self, tag, attrs):
        line = self.first_line + self.getpos()[0] - 1
        for key, value in attrs:
            if not value:
                continue
            if key == "id" or (key == "name" and tag == "a"):
                self.anchors.add(value)
            elif key in ("href", "src"):
                self.links.append((line, value))
            elif key == "srcset":
                # Allow commas inside a data URI, and optional width/density hints.
                for match in re.finditer(r"(?:^|,)\s*(data:\S+|[^\s,]+)[^,]*", value):
                    self.links.append((line, match.group(1).rstrip(",")))


def parse(path):
    anchors, links = set(), []
    slugger = GithubSlugger()
    tokens = MD.parse(path.read_text(encoding="utf-8"))
    for index, token in enumerate(tokens):
        if token.type not in ("inline", "html_block"):
            continue
        line = token.map[0] + 1
        if token.type == "html_block":
            HtmlLinks(anchors, links, line).feed(token.content)
            continue
        children = token.children or []
        if index and tokens[index - 1].type == "heading_open":
            title = "".join(c.content for c in children if c.type in ("text", "code_inline"))
            anchors.add(slugger.slug(title))
        for child in children:
            if child.type == "link_open":
                links.append((line, child.attrGet("href")))
            elif child.type == "image":
                links.append((line, child.attrGet("src")))
            elif child.type == "html_inline":
                HtmlLinks(anchors, links, line).feed(child.content)
            if child.type in ("softbreak", "hardbreak"):
                line += 1
            else:
                line += child.content.count("\n")
    return anchors, links


def exact_path(root, path, listings):
    # macOS often accepts links whose capitalization will fail on GitHub.
    while path != root:
        directory = path.parent
        if directory not in listings:
            listings[directory] = set(os.listdir(directory))
        if path.name not in listings[directory]:
            return False
        path = directory
    return True


def check(root, sources):
    documents = {src.resolve(): parse(src) for src in sources}
    errors, external = [], []
    listings = {}
    count = 0
    for src, (_, links) in documents.items():
        for line, url in links:
            label = f"{src.relative_to(root)}:{line}: {url}"
            try:
                ref = urlsplit(url)
                folder = src.parent
                path = ref.path
                if ref.scheme or ref.netloc:
                    match = re.fullmatch(r"/caliper-apm/caliper/(?:blob|tree)/main/(.+)", path)
                    if ref.netloc != "github.com" or not match:
                        external.append(label)
                        continue
                    folder = root
                    path = match[1]
                count += 1
                path = unquote(path, errors="strict")
                fragment = unquote(ref.fragment, errors="strict")
                literal = Path(os.path.abspath(folder / path)) if path else src
                target = literal.resolve()
                if not literal.is_relative_to(root) or not target.is_relative_to(root):
                    errors.append(label + " (outside repository)")
                elif not target.exists():
                    errors.append(label + " (missing path)")
                elif not exact_path(root, literal, listings):
                    errors.append(label + " (incorrect capitalization)")
                elif fragment and target in documents and fragment not in documents[target][0]:
                    errors.append(label + " (missing anchor)")
            except (ValueError, OSError, RuntimeError) as error:
                errors.append(f"{label} ({error})")
    return count, external, errors


def self_test():
    with TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        nested = root / "docs" / "nested"
        nested.mkdir(parents=True)
        (nested / "image 1.png").touch()
        home, guide = root / "README.md", nested / "guide.md"
        home.write_text("""# 中文 标题
# A `Test`!
# A `Test`!
<a id="manual"></a>

[中文](#中文-标题) [second](#a-test-1) [guide][g] ![ok][img]
[package](https://github.com/caliper-apm/caliper/blob/main/docs/nested/guide.md#other)
`[ignore](ignored)`
~~~md
[ignore](ignored)
~~~

    ![ignore](ignored.png)

[g]: docs/nested/guide.md?q=1#other
[img]: docs/nested/image%201.png
""", encoding="utf-8")
        guide.write_text("""# Other
[back](../../README.md#%E4%B8%AD%E6%96%87-%E6%A0%87%E9%A2%98)
<a href="../../README.md#manual">home</a>
<img src="image%201.png" srcset="image%201.png 1x, image%201.png 2x">

[external](https://example.org/unknown)
""", encoding="utf-8")
        count, external, errors = check(root, [home, guide])
        if errors or count != 10 or len(external) != 1:
            sys.exit(f"Unexpected valid-case result: {count} {external} {errors}")
        with guide.open("a", encoding="utf-8") as output:
            output.write("""
[bad](#missing)
[broken][page]
![image](gone.png)
<img srcset="image%201.png 1x, gone2.png 2x">
<a href="../../README.md#a-test-2">bad duplicate</a>
[wrong case](../../readme.md)
[package](https://github.com/caliper-apm/caliper/blob/main/README.md#absent)
[escape](../../../outside.md)

[page]: absent.md
""")
        errors = check(root, [home, guide])[2]
        expected = [
            "#missing", "absent.md", "gone.png", "gone2.png", "../../README.md#a-test-2",
            "../../readme.md", "https://github.com/caliper-apm/caliper/blob/main/README.md#absent",
            "../../../outside.md",
        ]
        if len(errors) != len(expected) or any(
            f"docs/nested/guide.md:{i}: {url} " not in errors[i - 8]
            for i, url in enumerate(expected, 8)
        ):
            sys.exit(f"Unexpected negative-case result: {errors}")
        print("Self-test passed: 10 valid local links, 1 external, 8 failures detected.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--external", action="store_true")
    args = parser.parse_args()
    if args.self_test:
        self_test()
        return 0
    root = Path(__file__).resolve().parents[1]
    files = subprocess.check_output(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "*.md"],
        cwd=root,
    ).decode().split("\0")
    sources = [root / name for name in files if name and (root / name).is_file()]
    count, external, errors = check(root, sources)
    if args.external:
        print("\n".join(external))
    for error in errors:
        print(error, file=sys.stderr)
    print(f"{len(sources)} Markdown files, {count} local links, "
          f"{len(external)} external references (not fetched), {len(errors)} errors.")
    return int(bool(errors))


if __name__ == "__main__":
    sys.exit(main())
