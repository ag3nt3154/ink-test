"""Files a clean notebook from the iPad in a Markdown wiki, for example an Obsidian vault.

<vault>/data/sources/<topic>/<name>.pdf     the notebook as a PDF
<vault>/wiki/knowledge/<topic>/<name>.md    the wiki entry, with a link to the PDF

Claude has no tools here. It only suggests the topic, the title, the tags and the links, and this
file checks each of them. The place of the notebook in the entry has marks, so a second summary
replaces only that part. Text that the user adds outside the marks stays.
"""
import json
import os
import re
import threading
import xml.etree.ElementTree as ET
from datetime import date
from functools import wraps
from urllib.parse import quote

from page_backup import PAGE_ID, RESERVED, write

SLUG = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*")
KNOWLEDGE = "wiki/knowledge"
SOURCES = "data/sources"
MAX_INDEX = 80_000
FENCE = re.compile(r"^([ \t]*)```(?:sketch|svg)[ \t]*\n(.*?)^[ \t]*```[ \t]*$", re.MULTILINE | re.DOTALL)
SKETCH_TAGS = {"svg", "g", "line", "polyline", "polygon", "rect", "circle", "ellipse", "path", "text", "tspan"}
SKETCH_NAMES = re.compile(r"[a-z][a-zA-Z0-9-]*")
ARROW = ('<defs><marker id="arrow" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" '
         'orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="context-stroke"/></marker></defs>')


class WikiError(Exception):
    """The message is shown on the iPad."""


def guarded(method):
    @wraps(method)
    def run(self, *args):
        with self.lock:
            try:
                return method(self, *args)
            except OSError as e:
                raise WikiError(f"The PC cannot use the wiki folder: {e}") from None
    return run


def slug(text, most=50):
    result = re.sub(r"[^a-z0-9]+", "-", str(text).lower()).strip("-")[:most].strip("-")
    return f"{result}-notes" if RESERVED.fullmatch(result) else result


def one_line(text, most):
    text = " ".join(str(text or "").split())
    return text if len(text) <= most else text[:most - 1].rsplit(" ", 1)[0] + "…"


def frontmatter(text):
    """The simple keys at the top of an entry. Entries have one line for each key."""
    match = re.match(r"---\r?\n(.*?)\r?\n---\r?\n", text, re.DOTALL)
    lines = match[1].splitlines() if match else []
    return {k.strip(): v.strip().strip("'\"") for k, _, v in (line.partition(":") for line in lines)}


def picture(match):
    """A sketch becomes a picture that a Markdown program can show. Only simple shapes go through."""
    try:
        if "<!" in match[2] or "<?" in match[2]:
            raise ValueError("not a simple picture")
        root = ET.fromstring(re.sub(r'\sxmlns(:\w+)?="[^"]*"', "", match[2].strip()))
        arrow = False
        for item in root.iter():
            if item.tag not in SKETCH_TAGS:
                raise ValueError("not a simple picture")
            for name, value in list(item.attrib.items()):
                if name in ("marker-end", "marker-start") and value != "none":
                    item.set(name, "url(#arrow)")
                    arrow = True
                elif not SKETCH_NAMES.fullmatch(name) or name.startswith("on") or name in ("href", "style", "class", "id") \
                        or "url(" in value or ":" in value:
                    del item.attrib[name]
        root.set("xmlns", "http://www.w3.org/2000/svg")
        width = float(root.get("viewBox", "0 0 360 240").replace(",", " ").split()[2])
        root.set("width", f"{width:.0f}")
        svg = ET.tostring(root, encoding="unicode")
        if arrow:
            svg = svg.replace(">", ">" + ARROW, 1)
        # An empty line ends the picture in Markdown.
        return "\n".join(line for line in svg.splitlines() if line.strip())
    except (ET.ParseError, ValueError, IndexError):
        return match[0]


def read_suggestion(text):
    """Claude writes one JSON object. Anything else is no suggestion."""
    match = re.search(r"\{.*\}", text or "", re.DOTALL)
    try:
        data = json.loads(match[0]) if match else {}
    except ValueError:
        data = {}
    return data if isinstance(data, dict) else {}


class Wiki:
    def __init__(self, root, today=date.today):
        self.root, self.today, self.lock = root, today, threading.RLock()

    @guarded
    def entries(self):
        """{path from the knowledge folder: text}"""
        self._check()
        folder = self.root / KNOWLEDGE
        return {p.relative_to(folder).as_posix(): p.read_text("utf-8", "replace") for p in sorted(folder.rglob("*.md"))}

    @guarded
    def index(self):
        """What the wiki has, for Claude."""
        lines, size = [], 0
        for path, text in self.entries().items():
            top = frontmatter(text)
            line = f"{path}: {one_line(top.get('title'), 100)}. {one_line(top.get('description'), 160)}"
            size += len(line)
            if size > MAX_INDEX:
                break
            lines.append(line)
        return "\n".join(lines)

    @guarded
    def save(self, notebook, name, text, pdf, suggestion):
        """Returns the paths of the entry and of the PDF, from the vault folder."""
        if not isinstance(notebook, str) or not PAGE_ID.fullmatch(notebook) or not text.strip() or not pdf.startswith(b"%PDF"):
            raise ValueError("not a notebook")
        entries = self.entries()
        start, end = f"<!-- ink-notebook {notebook} -->", f"<!-- /ink-notebook {notebook} -->"
        # A later summary of the same notebook goes into the same entry, also if the user moved it.
        old = next((path for path, body in entries.items() if start in body and end in body), None)
        title = one_line(suggestion.get("title"), 100) or one_line(name, 100) or "Notebook"
        if old:
            path = old
        else:
            # A new folder is permitted, because a new subject needs one.
            topic = slug(suggestion.get("topic")) or "notebooks"
            base = slug(title) or "notebook"
            path, number = f"{topic}/{base}.md", 2
            while (self.root / KNOWLEDGE / path).exists() or (self.root / SOURCES / path).with_suffix(".pdf").exists():
                path, number = f"{topic}/{base}-{number}.md", number + 1
        entry = self.root / KNOWLEDGE / path
        document = (self.root / SOURCES / path).with_suffix(".pdf")

        def link(target):
            return quote(os.path.relpath(target, entry.parent).replace(os.sep, "/"), safe="/.-_~")
        related = suggestion.get("related")
        related = [p for p in dict.fromkeys(related if isinstance(related, list) else []) if isinstance(p, str) and p in entries and p != path]
        body = [start, f"> Source: [PDF of the notebook]({link(document)}) | {one_line(name, 100)}, written by hand on the iPad "
                       f"| Updated: {self.today():%Y-%m-%d}", "",
                # The text must not be able to end its own place.
                FENCE.sub(picture, text.strip()).replace("<!-- ink-notebook", "<!- ink-notebook").replace("<!-- /ink-notebook", "<!- /ink-notebook")]
        if related:
            body += ["", "## Related", ""]
            body += [f"- [{one_line(frontmatter(entries[p]).get('title') or p, 100).replace('[', '(').replace(']', ')')}]"
                     f"({link(self.root / KNOWLEDGE / p)})" for p in related[:6]]
        block = "\n".join(body + [end])
        if old:
            before, rest = entries[old].split(start, 1)
            after = rest.split(end, 1)[1]
            before = re.sub(r"(?m)^updated:.*$", f"updated: {self.today():%Y-%m-%d}", before, count=1)
            new = before + block + after
        else:
            new = self._top(title, suggestion, text, path) + f"# {title}\n\n{block}\n"
        for folder in (document.parent, entry.parent):
            folder.mkdir(parents=True, exist_ok=True)
        # The PDF is first, so that an entry never has a link to nothing.
        write(document, pdf)
        write(entry, new.encode())
        return f"{KNOWLEDGE}/{path}", document.relative_to(self.root).as_posix()

    def _top(self, title, suggestion, text, path):
        words = " ".join(line for line in text.splitlines() if line.strip() and not line.lstrip().startswith(("#", "```", "$$", "|", "<")))
        description = one_line(suggestion.get("description") or words, 200) or title
        tags = suggestion.get("tags")
        tags = [one_line(re.sub(r"[\[\]{},:#\"'\\]", " ", str(t)), 40) for t in (tags if isinstance(tags, list) else [])]
        tags = [t for t in dict.fromkeys(tags) if t]
        tags = (tags + [t for t in (path.split("/")[0], "ink-notebook", "study notes") if t not in tags][:max(0, 3 - len(tags))])[:10]
        # JSON texts are also correct YAML.
        quoted = [json.dumps(v, ensure_ascii=False) for v in (title, description)]
        return (f"---\ntitle: {quoted[0]}\ndescription: {quoted[1]}\ntags: [{', '.join(json.dumps(t, ensure_ascii=False) for t in tags)}]\n"
                f"updated: {self.today():%Y-%m-%d}\n---\n")

    def _check(self):
        # If the drive is missing, do not make folders in a wrong place.
        if not (self.root / KNOWLEDGE).is_dir():
            raise WikiError("The wiki folder is not there now. Is Google Drive on?")
