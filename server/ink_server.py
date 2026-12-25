"""Receives a notebook page from the iPad and returns typed notes from Claude Code.

Run:   python ink_server.py          (real answers, needs `claude auth login` once)
       python ink_server.py --demo   (sample answers, to test the connection)
"""
import argparse
import base64
import binascii
import contextlib
import hmac
import json
import math
import os
import secrets
import shutil
import socket
import struct
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from advisor import BACKGROUND, MODES, STYLES, AIError, ClaudeCode, NoteReader, Question, demo_ai
from page_backup import Backup, BackupError, PageNotFound
from wiki import Wiki, WikiError, read_suggestion

MAX_BODY = 40 * 1024 * 1024
MAX_PDF = 1024 * 1024 * 1024
CHUNK = 1024 * 1024
MAX_TEXT = 20_000 * 4  # The app counts letters, and one letter can have more than one code point.
MAX_PAGES = 600_000  # The text of other pages, in one request.
VERSION = 3  # The app needs at least this version.
CODE_FILE = Path.home() / ".ink-server" / "code.txt"
BACKUP_SETTING = CODE_FILE.with_name("backup.txt")
WIKI_SETTING = CODE_FILE.with_name("wiki.txt")
LOG_FILE = CODE_FILE.with_name("server.log")
CODE_LETTERS = "abcdefghjkmnpqrstuvwxyz23456789"  # No letters that look the same.

# The short names always select the newest version that this Claude Code knows.
MODELS = [("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku")]
EFFORTS = [("low", "Low"), ("medium", "Medium"), ("high", "High"),
           ("xhigh", "Extra high"), ("max", "Maximum")]


def make_options(model="opus", effort="medium"):
    """The choices that the app shows, and the defaults."""
    models = [{"id": i, "name": n} for i, n in MODELS]
    if model not in [m["id"] for m in models]:
        models.insert(0, {"id": model, "name": model})
    return {"models": models, "efforts": [{"id": i, "name": n} for i, n in EFFORTS],
            "model": model, "effort": effort}


def read_boxes(value):
    """Boxes come from the network and go into the text for Claude, so only numbers are permitted."""
    if value is None:
        return None
    if not isinstance(value, list) or len(value) > 100:
        raise ValueError("not a list of boxes")
    for box in value:
        if not isinstance(box, list) or len(box) != 4 or any(
                type(v) not in (int, float) or not math.isfinite(v) for v in box):
            raise ValueError("not a box")
    return value


def read_text(request, name, limit):
    value = request.get(name)
    if value is not None and (not isinstance(value, str) or len(value) > limit):
        raise ValueError(f"not a text: {name}")
    return value or None


def read_list(request, name, limit):
    value = request.get(name) or []
    if not isinstance(value, list) or len(value) > limit:
        raise ValueError(f"not a list: {name}")
    return value


def read_picture(request, name):
    value = request.get(name)
    if value is None:
        return None
    data = base64.b64decode(value, validate=True)
    png_size(data)
    return data


class UnknownMode(ValueError):
    """An app of another version asks for something that this server does not have."""


def read_question(request):
    mode, style = request.get("mode", "ask"), request.get("style", "balanced")
    if mode not in list(MODES):
        raise UnknownMode("unknown mode")
    if style not in list(STYLES):
        raise ValueError("unknown style")
    png = read_picture(request, "image")
    if png is None and mode != "summary":
        raise ValueError("no picture")
    area, book_area = request.get("area"), request.get("bookArea")
    read_boxes([a for a in (area, book_area) if a is not None])
    pages = [{"name": read_text(p, "name", 500), "number": int(p["number"]), "text": read_text(p, "text", MAX_PAGES) or "",
              "kind": "textbook" if p.get("kind") == "textbook" else "notebook"}
             for p in read_list(request, "pages", 2000)]
    for page, sent in zip(pages, read_list(request, "pages", 2000)):
        if sent.get("image") is not None:
            page["image"] = read_picture(sent, "image")
    history = [{"role": "user" if h["role"] == "user" else "advisor", "text": read_text(h, "text", MAX_TEXT) or ""}
               for h in read_list(request, "history", 100)]
    if sum(len(p["text"]) for p in pages) > MAX_PAGES:
        raise ValueError("too much text")
    facts = [read_text({"fact": f}, "fact", 2000) for f in read_list(request, "facts", 100)]
    width, height = png_size(png) if png else (0, 0)
    return Question(
        mode=mode, png=png, width=width, height=height, page=read_picture(request, "page"), area=area,
        new_ink=read_boxes(request.get("newInk")), book=read_picture(request, "book"), book_area=book_area,
        text=read_text(request, "text", MAX_TEXT), prompt=read_text(request, "prompt", MAX_TEXT), style=style,
        learner=read_text(request, "learner", MAX_TEXT), facts=[f for f in facts if f],
        document=read_text(request, "document", 2000), contents=read_text(request, "contents", MAX_TEXT),
        pages=pages, history=history)


def png_size(data):
    if len(data) < 24 or data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("not a PNG picture")
    return struct.unpack(">II", data[16:24])


def describe(q):
    parts = [f"{q.width} x {q.height} picture" if q.png else "no picture"]
    parts += ["the page"] if q.page else []
    parts += ["the book"] if q.book else []
    parts += ["selected text"] if q.text else []
    parts += [f"{len(q.pages)} pages of text"] if q.pages else []
    pictures = sum("image" in p for p in q.pages)
    parts += [f"{pictures} page pictures"] if pictures else []
    parts += [f"{len(q.history)} messages"] if q.history else []
    new = "" if q.new_ink is None else f", {len(q.new_ink)} places with new ink"
    return " and ".join(parts) + new


class Handler(BaseHTTPRequestHandler):
    timeout = 30  # A connection that sends nothing must not stay open.

    def do_GET(self):
        if self.authorized():
            if self.path == "/health":
                self.reply(200, {"ok": True, "version": VERSION, "backup": self.server.backup is not None,
                                 "wiki": self.server.wiki is not None,
                                 **self.server.options})
            elif self.is_backup():
                self.answer_backup(None)
            else:
                self.reply(404, {"error": "Unknown address."})

    def do_POST(self):
        # Read the body first, also for errors: a reply before that can break the connection.
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            length = -1
        if length < 0:
            return self.reply(400, {"error": "The request has no length."})
        if self.path.startswith("/backup/pdf/"):
            return self.receive_pdf(length)
        if length > MAX_BODY:
            return self.reply(413, {"error": "The picture is too large."})
        body = self.rfile.read(length)
        if not self.authorized():
            return
        if self.is_backup():
            return self.answer_backup(body)
        if self.path == "/wiki":
            return self.file_notebook(body)
        if self.path != "/ask":
            return self.reply(404, {"error": "Unknown address."})
        try:
            request = json.loads(body)
            question = read_question(request)
        except UnknownMode:
            print("Refused: the app and the ink server do not have the same version.")
            return self.reply(400, {"error": "The app on the iPad and the ink server do not have the same version. "
                                             "Get the newest version of the app, and start the server again."})
        except (ValueError, KeyError, TypeError, AttributeError, binascii.Error) as e:
            print(f"Refused: {type(e).__name__}: {str(e)[:100]}")
            return self.reply(400, {"error": "The request is not correct."})
        # These go into a command line, so only the names in our own lists are permitted.
        options = self.server.options
        model = request.get("model", options["model"])
        effort = request.get("effort", options["effort"])
        if model not in [m["id"] for m in options["models"]]:
            return self.reply(400, {"error": "This model is not available on the PC."})
        if effort not in [e["id"] for e in options["efforts"]]:
            return self.reply(400, {"error": "This effort is not available on the PC."})
        self.answer(question, *BACKGROUND.get(question.mode, (model, effort)))

    def answer(self, question, model, effort):
        """Sends one JSON object in each line while Claude writes. The last one is "done" or "error"."""
        self.close_connection = True
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        lock = self.server.background_lock if question.mode in BACKGROUND else self.server.ai_lock
        reader, started, first, notes = NoteReader(), time.monotonic(), None, 0
        pieces = None
        try:
            # A write fails if the user stopped the answer. That also stops a request that waits.
            while not lock.acquire(timeout=1):
                self.event({"type": "wait"})
            try:
                pieces = self.server.ai(question, model, effort)
                for piece in pieces:
                    if "wait" in piece:
                        self.event({"type": "wait"})
                    elif "text" in piece:
                        first = first or time.monotonic() - started
                        for event in reader.feed(piece["text"]):
                            notes += event["type"] == "note"
                            self.event(event)
                    else:
                        model = piece["model"]
                for event in reader.finish():
                    notes += event["type"] == "note"
                    self.event(event)
            finally:
                if pieces is not None:
                    pieces.close()  # Stops Claude Code.
                lock.release()
            self.event({"type": "done", "model": model, "effort": effort})
        except AIError as e:
            print(f"{question.mode} failed: {e}")
            with contextlib.suppress(OSError):
                self.event({"type": "error", "error": str(e)})
            return None
        except OSError:
            print(f"{question.mode}: stopped by the iPad")
            return None
        print(f"{question.mode}: {describe(question)}, {notes} notes ({model}, {effort} effort, "
              f"first word {first or 0:.1f} s, all {time.monotonic() - started:.1f} s)")

    def file_notebook(self, body):
        """A clean notebook goes into the wiki: its text, and its PDF beside the other sources."""
        wiki = self.server.wiki
        if wiki is None:
            return self.reply(404, {"error": "The PC has no wiki folder. Start the server with --wiki."})
        try:
            data = json.loads(body)
            text, name = read_text(data, "text", MAX_PAGES) or "", read_text(data, "name", 500) or "Notebook"
            pdf = base64.b64decode(data["pdf"], validate=True)
            index = wiki.index()
            entry, document = wiki.save(data["id"], name, text, pdf, self.suggest(name, text, index))
        except (ValueError, KeyError, TypeError, AttributeError):
            return self.reply(400, {"error": "The notebook did not arrive correctly."})
        except WikiError as e:
            print(f"Wiki failed: {e}")
            return self.reply(500, {"error": str(e)})
        print("wiki: saved one notebook")
        self.reply(200, {"entry": entry, "pdf": document})

    def suggest(self, name, text, index):
        """The place in the wiki. A notebook must not get lost because Claude gave no answer."""
        question = Question(mode="catalog", contents=index or None,
                            pages=[{"name": name, "number": 1, "text": text, "kind": "notebook"}])
        try:
            with self.server.background_lock:
                pieces = self.server.ai(question, *BACKGROUND["catalog"])
                return read_suggestion("".join(piece.get("text", "") for piece in pieces))
        except AIError as e:
            print(f"catalog failed: {e}")
            return {}

    def event(self, data):
        self.wfile.write(json.dumps(data).encode() + b"\n")
        self.wfile.flush()

    def is_backup(self):
        return self.path == "/backup" or self.path.startswith("/backup/")

    def answer_backup(self, body):
        """/backup is the order, /backup/<id> is one page, /backup/document/<id> is one document,
        and /backup/pdf/<id> is its PDF file. No body means read."""
        backup = self.server.backup
        page_id = self.path.removeprefix("/backup").removeprefix("/")
        kind, _, doc_id = page_id.partition("/")
        if backup is None:
            return self.reply(404, {"error": "The PC has no backup folder. Start the server with --backup."})
        try:
            if body is None and kind == "pdf":
                return self.send_pdf(backup.pdf_path(doc_id))
            if body is None and kind == "document":
                return self.reply(200, backup.load_document(doc_id))
            if body is None and page_id:
                page, ink, pictures = backup.load_page(page_id)
                return self.reply(200, {"page": page, "ink": base64.b64encode(ink).decode(), "pictures": {
                    name: base64.b64encode(data).decode() for name, data in pictures.items()}})
            if body is None:
                return self.reply(200, {"pages": backup.pages(), "documents": backup.documents(),
                                        "pdfs": backup.pdfs()})
            data = json.loads(body)
            if kind == "document":
                if data["id"] != doc_id:
                    raise ValueError("wrong document")
                backup.save_document(doc_id, data)
                return self.reply(200, {"ok": True})
            if not page_id:
                lists = [data["pages"], data["deleted"],
                         data.get("documents", []), data.get("deletedDocuments", [])]
                if not all(isinstance(x, list) for x in lists):
                    raise ValueError("not lists")
                return self.reply(200, {"pages": backup.set_order(*lists)})
            page = data["page"]
            ink, pdf = (base64.b64decode(data[k], validate=True) for k in ("ink", "pdf"))
            if page["id"] != page_id or not pdf.startswith(b"%PDF"):
                raise ValueError("wrong page")
            pictures = data.get("pictures") or {}
            pictures = {name: base64.b64decode(value, validate=True) for name, value in pictures.items()}
            backup.save_page(page_id, page, ink, pdf, pictures)
            self.reply(200, {"ok": True})
        except (ValueError, KeyError, TypeError, AttributeError):
            self.reply(400, {"error": "The backup request is not correct."})
        except PageNotFound as e:
            self.reply(404, {"error": str(e)})
        except BackupError as e:
            print(f"Backup failed: {e}")
            self.reply(400 if "not correct" in str(e) else 500, {"error": str(e)})

    def receive_pdf(self, length):
        """A textbook can be larger than the memory that we want to use, so it goes to the disk in parts."""
        self.close_connection = True
        if not self.authorized():
            return
        if length > MAX_PDF:
            return self.reply(413, {"error": "The PDF is too large."})
        backup = self.server.backup
        if backup is None:
            return self.reply(404, {"error": "The PC has no backup folder. Start the server with --backup."})

        def chunks(left=length):
            while left:
                chunk = self.rfile.read(min(CHUNK, left))
                if not chunk:
                    raise ValueError("the upload stopped")
                left -= len(chunk)
                yield chunk
        try:
            backup.save_pdf(self.path.removeprefix("/backup/pdf/"), chunks())
            self.reply(200, {"ok": True})
        except ValueError:
            self.reply(400, {"error": "The PDF did not arrive correctly."})
        except PageNotFound as e:
            self.reply(404, {"error": str(e)})
        except BackupError as e:
            print(f"Backup failed: {e}")
            self.reply(400 if "not correct" in str(e) else 500, {"error": str(e)})

    def send_pdf(self, path):
        if not path.exists():
            return self.reply(404, {"error": "This PDF is not in the backup."})
        with open(path, "rb") as f:
            self.send_response(200)
            self.send_header("Content-Type", "application/pdf")
            self.send_header("Content-Length", str(os.fstat(f.fileno()).st_size))
            self.end_headers()
            shutil.copyfileobj(f, self.wfile, CHUNK)

    def authorized(self):
        sent = self.headers.get("Authorization", "").encode("utf-8", "replace")
        if hmac.compare_digest(sent, f"Bearer {self.server.code}".encode()):
            return True
        self.reply(401, {"error": "The pairing code is wrong."})
        return False

    def reply(self, status, data):
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Server(ThreadingHTTPServer):
    daemon_threads = True
    # On Windows, this option lets two servers use the same port, and a request goes to only one of them.
    allow_reuse_address = os.name != "nt"


def make_server(host, port, code, ai, options=None, backup=None, wiki=None):
    httpd = Server((host, port), Handler)
    httpd.options, httpd.backup, httpd.wiki = options or make_options(), backup, wiki
    httpd.code, httpd.ai = code, ai
    # An answer that the user waits for never waits for work in the background.
    httpd.ai_lock, httpd.background_lock = threading.Semaphore(2), threading.Semaphore(1)
    return httpd


def load_code(path=CODE_FILE):
    if path.exists():
        code = path.read_text().strip()
        if code:
            return code
    code = "-".join("".join(secrets.choice(CODE_LETTERS) for _ in range(4)) for _ in range(3))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(code)
    return code


def saved_folder(path, setting):
    """Remembers the folder, so that the user gives it only once."""
    if path:
        setting.parent.mkdir(parents=True, exist_ok=True)
        setting.write_text(str(path), "utf-8")
        return Path(path)
    return Path(setting.read_text("utf-8").strip()) if setting.exists() else None


def open_log(path, limit=1_000_000):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and path.stat().st_size > limit:
        path.replace(path.with_suffix(".old.log"))
    return open(path, "a", encoding="utf-8", errors="replace", buffering=1)


def local_address():
    # This sends no data. It only asks the system which network address it would use.
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))
            return s.getsockname()[0]
        except OSError:
            return "127.0.0.1"


def main():
    p = argparse.ArgumentParser(description="Answers notebook pages from the iPad with Claude Code.")
    p.add_argument("--port", type=int, default=8765)
    p.add_argument("--host", default="0.0.0.0", help="network address to listen on")
    p.add_argument("--model", default="opus", help="default Claude Code model")
    p.add_argument("--effort", default="medium", choices=[i for i, _ in EFFORTS], help="default effort")
    p.add_argument("--code", help="use this pairing code, not the saved one")
    p.add_argument("--demo", action="store_true", help="return sample notes and do not use Claude Code")
    p.add_argument("--backup", help="folder for copies of the pages (the server remembers it)")
    p.add_argument("--wiki", help="folder of the vault for the clean notebooks (the server remembers it)")
    p.add_argument("--log", action="store_true", help=f"write the messages to {LOG_FILE.name} beside the pairing code")
    args = p.parse_args()
    code = args.code or load_code()
    ai = demo_ai if args.demo else ClaudeCode()
    if args.wiki and not (Path(args.wiki) / "wiki" / "knowledge").is_dir():
        p.error("this vault has no folder wiki/knowledge")
    folder, vault = saved_folder(args.backup, BACKUP_SETTING), saved_folder(args.wiki, WIKI_SETTING)
    try:
        httpd = make_server(args.host, args.port, code, ai, make_options(args.model, args.effort),
                            Backup(folder) if folder else None, Wiki(vault) if vault else None)
    except OSError as e:
        print(f"Port {args.port} is not free. Probably an ink server runs already. ({e})")
        sys.exit(1)
    if args.log:  # Only after the port is free, because the other server also writes there.
        sys.stdout = sys.stderr = open_log(LOG_FILE)
        print(f"\n{time.strftime('%Y-%m-%d %H:%M:%S')}")
    print(f"Ink server is ready{' in DEMO mode' if args.demo else ''}. Type this into the iPad app:")
    print(f"  Address:      {local_address()}:{args.port}")
    print(f"  Pairing code: {code}")
    print(f"  Backup:       {folder or 'off (add --backup <folder>)'}")
    print(f"  Wiki:         {vault or 'off (add --wiki <folder>)'}")
    if folder and not folder.parent.exists() or vault and not vault.exists():
        print("  WARNING: a drive or a folder does not exist now.")
    print("Press Ctrl+C to stop.", flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        if not args.demo:
            ai.close()


if __name__ == "__main__":
    main()
