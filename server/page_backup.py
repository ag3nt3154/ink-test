"""Keeps a copy of the iPad pages in a folder on the PC.

notebook.json               lists of pages and documents, also of those that the user deleted
pages/<id>/                 page.json (notes), ink.pkdrawing, page.pdf
pages/<id>/pictures/        pictures that the user put on the page
pages/<id>/versions/<time>/ older copies
documents/<id>/             document.json (name, page order), source.pdf of an imported PDF
pdf/<name>/Page 001.pdf     readable copies

The files of a deleted page or document stay on the PC.
"""
import json
import os
import re
import shutil
import threading
import uuid
from datetime import datetime, timedelta
from functools import wraps

PAGE_ID = re.compile(r"[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}")
PDF_NAME = re.compile(r"Page \d{3,}\.pdf")
NOT_IN_NAMES = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
RESERVED = re.compile(r"(con|prn|aux|nul|com\d|lpt\d)(\..*)?", re.IGNORECASE)  # Not permitted by Windows.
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


def folder_name(name, used):
    """A document name comes from the network. The result is one safe and new folder name."""
    name = NOT_IN_NAMES.sub("_", name)[:80].strip(" .") or "Document"
    if RESERVED.fullmatch(name):
        name = "_" + name
    result, number = name, 2
    while result.lower() in used:
        result, number = f"{name} ({number})", number + 1
    used.add(result.lower())
    return result


def merge(new, old, deleted_now, deleted_before):
    """The new order. Items that the iPad does not know stay at the end: it can be a new install."""
    known = old + deleted_before
    order = [i for i in dict.fromkeys(new) if i in known]
    gone = [i for i in dict.fromkeys(deleted_before + deleted_now) if i in known and i not in order]
    return order + [i for i in old if i not in order and i not in gone], gone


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
        return json.loads((folder / "page.json").read_text("utf-8")), (folder / "ink.pkdrawing").read_bytes(), {
            path.stem: path.read_bytes() for path in sorted((folder / "pictures").glob("*.jpg"))}

    @guarded
    def save_page(self, page_id, page, ink, pdf, pictures=None):
        folder = self._folder(page_id)
        for name in pictures or {}:
            self._folder(name)  # The name becomes a file name.
        # The parent must exist: if the drive is missing, do not make a folder in a wrong place.
        self.root.mkdir(exist_ok=True)
        folder.mkdir(parents=True, exist_ok=True)
        new = json.dumps(page, ensure_ascii=False, indent=1).encode(), ink, pdf
        self._keep_version(folder, new)
        for name, data in zip(FILES, new):
            write(folder / name, data)
        # A picture never changes, and it stays after the user removes it, for the older versions.
        for name, data in (pictures or {}).items():
            (folder / "pictures").mkdir(exist_ok=True)
            write(folder / "pictures" / f"{name}.jpg", data)
        index = self._index()
        self._add(index, page_id, "pages", "deleted")
        for path, owner in self._pdf_paths(index).items():
            if owner == page_id:
                self._copy_pdf(path, page_id)

    @guarded
    def set_order(self, pages, deleted, documents=(), deleted_documents=()):
        documents, deleted_documents = list(documents), list(deleted_documents)
        for page_id in pages + deleted:
            self._folder(page_id)
        for doc_id in documents + deleted_documents:
            self._folder(doc_id, "documents")
        old = self._index()
        new = {}
        new["pages"], new["deleted"] = merge(pages, old["pages"], deleted, old["deleted"])
        new["documents"], new["deletedDocuments"] = merge(
            documents, old["documents"], deleted_documents, old["deletedDocuments"])
        if new != old or not self._has_index():
            self._write_index(new)
            self._sync_pdfs(new)
        return new["pages"]

    # Documents

    @guarded
    def documents(self):
        return self._index()["documents"]

    @guarded
    def pdfs(self):
        return [d for d in self._index()["documents"] if self.pdf_path(d).exists()]

    @guarded
    def load_document(self, doc_id):
        path = self._folder(doc_id, "documents") / "document.json"
        if not path.exists():
            raise PageNotFound("This document is not in the backup.")
        return json.loads(path.read_text("utf-8"))

    @guarded
    def save_document(self, doc_id, document):
        folder = self._folder(doc_id, "documents")
        if not isinstance(document.get("name"), str) or not isinstance(document.get("pages"), list):
            raise BackupError("The document is not correct.")
        for page in document["pages"]:
            self._folder(page.get("id") if isinstance(page, dict) else None)
        self.root.mkdir(exist_ok=True)
        folder.mkdir(parents=True, exist_ok=True)
        write(folder / "document.json", json.dumps(document, ensure_ascii=False, indent=1).encode())
        index = self._index()
        self._add(index, doc_id, "documents", "deletedDocuments")
        self._sync_pdfs(index)

    def pdf_path(self, doc_id):
        return self._folder(doc_id, "documents") / "source.pdf"

    def save_pdf(self, doc_id, chunks):
        """Gets a large file in parts. The lock is not used, so that Ask and other pages do not wait."""
        path = self.pdf_path(doc_id)
        if not (path.parent / "document.json").exists():
            raise PageNotFound("This document is not in the backup.")
        temp = path.with_name(f"{uuid.uuid4()}.tmp")
        try:
            with open(temp, "wb") as f:
                for chunk in chunks:
                    f.write(chunk)
            with open(temp, "rb") as f:
                if b"%PDF" not in f.read(1024):
                    raise ValueError("not a PDF")
            os.replace(temp, path)
        except OSError as e:
            raise BackupError(f"The PC cannot use the backup folder: {e}") from None
        finally:
            temp.unlink(missing_ok=True)

    def _folder(self, page_id, kind="pages"):
        # The id comes from the network and becomes a folder name.
        if not isinstance(page_id, str) or not PAGE_ID.fullmatch(page_id):
            raise BackupError("The page id is not correct.")
        return self.root / kind / page_id

    def _index(self):
        path = self.root / "notebook.json"
        if path.exists():
            try:
                data = json.loads(path.read_text("utf-8"))
                return {"pages": list(data["pages"]), "deleted": list(data["deleted"]),
                        "documents": list(data.get("documents", [])),
                        "deletedDocuments": list(data.get("deletedDocuments", []))}
            except (ValueError, KeyError, TypeError):
                path.rename(path.with_name(f"notebook.json.bad-{self.clock():%Y%m%d-%H%M%S}"))
        return {"pages": self._find("pages", "page.json"), "deleted": [],
                "documents": self._find("documents", "document.json"), "deletedDocuments": []}

    def _find(self, kind, file):
        folder = self.root / kind
        return sorted(p.name for p in folder.iterdir() if (p / file).exists()) if folder.exists() else []

    def _has_index(self):
        # Without the file, _index() makes the list from the folders, so the list alone does not show it.
        return (self.root / "notebook.json").exists()

    def _add(self, index, item, kind, deleted):
        if item in index[kind] and self._has_index():
            return
        if item not in index[kind]:
            index[kind].append(item)
        index[deleted] = [i for i in index[deleted] if i != item]
        self._write_index(index)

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

    def _pdf_paths(self, index):
        """The readable copy of each page, as {path in the pdf folder: page id}."""
        left = dict.fromkeys(index["pages"])
        paths, used = {}, set()
        for doc_id in index["documents"]:
            try:
                document = json.loads((self._folder(doc_id, "documents") / "document.json").read_text("utf-8"))
                ids = [page["id"] for page in document["pages"]]
                name = folder_name(document["name"], used)
            except (OSError, ValueError, KeyError, TypeError):
                continue  # The pages then get a copy with no document name.
            for number, page_id in enumerate(ids, 1):
                if page_id in left:
                    del left[page_id]
                    paths[f"{name}/Page {number:03}.pdf"] = page_id
        paths |= {f"Page {number:03}.pdf": page_id for number, page_id in enumerate(left, 1)}
        return paths

    def _copy_pdf(self, path, page_id):
        try:
            data = (self._folder(page_id) / "page.pdf").read_bytes()
            target = self.root / "pdf" / path
            target.parent.mkdir(parents=True, exist_ok=True)
            write(target, data)
        except OSError as e:
            print(f"PDF copy {path} failed: {e}")

    def _sync_pdfs(self, index):
        paths, root = self._pdf_paths(index), self.root / "pdf"
        for path, page_id in paths.items():
            self._copy_pdf(path, page_id)
        # Remove only files that this program made.
        for file in [*root.glob("*.pdf"), *root.glob("*/*.pdf")]:
            if PDF_NAME.fullmatch(file.name) and file.relative_to(root).as_posix() not in paths:
                try:
                    file.unlink()
                    if file.parent != root and not any(file.parent.iterdir()):
                        file.parent.rmdir()
                except OSError as e:
                    print(f"{file.name} was not removed: {e}")
