"""Keeps a copy of the iPad pages in a folder on the PC.

notebook.json               page order, and the pages that the user deleted on the iPad
pages/<id>/                 page.json (notes), ink.pkdrawing, page.pdf
pages/<id>/versions/<time>/ older copies
pdf/Page 001.pdf            readable copies in page order

The files of a deleted page stay on the PC.
"""
import json
import os
import re
import shutil
import threading
from datetime import datetime, timedelta
from functools import wraps

PAGE_ID = re.compile(r"[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}")
PDF_NAME = re.compile(r"Page (\d{3,})\.pdf")
STAMP = "%Y-%m-%d %H-%M-%S"
FILES = ("page.json", "ink.pkdrawing", "page.pdf")
VERSION_GAP = timedelta(minutes=10)
MAX_VERSIONS = 30
ERASED = 0.7  # A page that becomes smaller than this part of its old size lost a lot of content.


class BackupError(Exception):
    """The message is shown on the iPad."""


class PageNotFound(BackupError):
    pass


def guarded(method):
    """One request at a time, and file problems become a readable error."""
    @wraps(method)
    def run(self, *args):
        with self.lock:
            try:
                return method(self, *args)
            except OSError as e:
                raise BackupError(f"The PC cannot use the backup folder: {e}") from None
    return run


def write(path, data):
    """A crash or a full disk must not leave a half-written page."""
    temp = path.with_name(path.name + ".tmp")
    temp.write_bytes(data)
    os.replace(temp, path)


class Backup:
    def __init__(self, root, clock=datetime.now):
        self.root, self.clock, self.lock = root, clock, threading.RLock()

    @guarded
    def pages(self):
        return self._index()["pages"]

    @guarded
    def load_page(self, page_id):
        folder = self._folder(page_id)
        if not (folder / "page.json").exists():
            raise PageNotFound("This page is not in the backup.")
        return json.loads((folder / "page.json").read_text("utf-8")), (folder / "ink.pkdrawing").read_bytes()

    @guarded
    def save_page(self, page_id, page, ink, pdf):
        folder = self._folder(page_id)
        # The parent must exist: if the drive is missing, do not make a folder in a wrong place.
        self.root.mkdir(exist_ok=True)
        folder.mkdir(parents=True, exist_ok=True)
        new = json.dumps(page, ensure_ascii=False, indent=1).encode(), ink, pdf
        self._keep_version(folder, new)
        for name, data in zip(FILES, new):
            write(folder / name, data)
        index = self._index()
        if page_id not in index["pages"]:
            index["pages"].append(page_id)
            index["deleted"] = [p for p in index["deleted"] if p != page_id]
            self._write_index(index)
        self._copy_pdf(index["pages"].index(page_id) + 1, page_id)

    @guarded
    def set_order(self, pages, deleted):
        """Pages that the iPad does not know stay at the end: it can be a new install."""
        for page_id in pages + deleted:
            self._folder(page_id)
        old = self._index()
        known = old["pages"] + old["deleted"]
        order = [p for p in dict.fromkeys(pages) if p in known]
        gone = [p for p in dict.fromkeys(old["deleted"] + deleted) if p in known and p not in order]
        order += [p for p in old["pages"] if p not in order and p not in gone]
        if order != old["pages"] or gone != old["deleted"]:
            self._write_index({"pages": order, "deleted": gone})
            for number, page_id in enumerate(order, 1):
                self._copy_pdf(number, page_id)
            self._remove_extra_pdfs(len(order))
        return order

    def _folder(self, page_id):
        # The id comes from the network and becomes a folder name.
        if not isinstance(page_id, str) or not PAGE_ID.fullmatch(page_id):
            raise BackupError("The page id is not correct.")
        return self.root / "pages" / page_id

    def _index(self):
        path = self.root / "notebook.json"
        if path.exists():
            try:
                data = json.loads(path.read_text("utf-8"))
                return {"pages": list(data["pages"]), "deleted": list(data["deleted"])}
            except (ValueError, KeyError, TypeError):
                path.rename(path.with_name(f"notebook.json.bad-{self.clock():%Y%m%d-%H%M%S}"))
        folder = self.root / "pages"
        found = [p.name for p in folder.iterdir() if (p / "page.json").exists()] if folder.exists() else []
        return {"pages": sorted(found), "deleted": []}

    def _write_index(self, index):
        write(self.root / "notebook.json", json.dumps(index, indent=1).encode())

    def _keep_version(self, folder, new):
        old = [(folder / n).read_bytes() if (folder / n).exists() else b"" for n in FILES]
        if not old[0] or old[:2] == list(new[:2]):
            return
        versions = folder / "versions"
        names = sorted(p.name for p in versions.iterdir()) if versions.exists() else []
        now = self.clock()
        recent = names and now - datetime.strptime(names[-1][:19], STAMP) < VERSION_GAP
        erased = len(new[0]) + len(new[1]) < ERASED * (len(old[0]) + len(old[1]))
        if recent and not erased:
            return
        name = now.strftime(STAMP)
        while name in names:
            name += "b"
        target = versions / name
        target.mkdir(parents=True)
        for file, data in zip(FILES, old):
            (target / file).write_bytes(data)
        for extra in (names + [name])[:-MAX_VERSIONS]:
            shutil.rmtree(versions / extra)

    # The readable copies are not the backup. If a PDF is open on the PC, the backup must still work.

    def _copy_pdf(self, number, page_id):
        try:
            (self.root / "pdf").mkdir(exist_ok=True)
            data = (self._folder(page_id) / "page.pdf").read_bytes()
            write(self.root / "pdf" / f"Page {number:03}.pdf", data)
        except OSError as e:
            print(f"PDF copy of page {number} failed: {e}")

    def _remove_extra_pdfs(self, count):
        for path in (self.root / "pdf").iterdir():
            match = PDF_NAME.fullmatch(path.name)
            if match and int(match[1]) > count:
                try:
                    path.unlink()
                except OSError as e:
                    print(f"{path.name} was not removed: {e}")
