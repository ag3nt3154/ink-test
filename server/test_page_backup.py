import base64
import http.client
import json
import os
import socket
import threading
from datetime import datetime, timedelta

import pytest

import ink_server as srv
from page_backup import Backup, BackupError
from test_ink_server import call

A = "AAAAAAAA-0000-4000-8000-000000000001"
B = "BBBBBBBB-0000-4000-8000-000000000002"
C = "CCCCCCCC-0000-4000-8000-000000000003"
PDF = b"%PDF-1.3 page"
EMPTY = {"pages": [], "documents": [], "pdfs": []}


@pytest.fixture
def clock():
    class Clock:
        now = datetime(2026, 12, 23, 10, 0, 0)

        def __call__(self):
            return self.now
    return Clock()


@pytest.fixture
def backup(tmp_path, clock):
    return Backup(tmp_path / "ink", clock)


def save(backup, page_id, ink=b"ink", notes=()):
    backup.save_page(page_id, {"id": page_id, "notes": list(notes)}, ink, PDF + ink)


def pdfs(backup):
    return {p.name: p.read_bytes() for p in (backup.root / "pdf").iterdir()}


def versions(backup, page_id):
    folder = backup.root / "pages" / page_id / "versions"
    return sorted(folder.iterdir()) if folder.exists() else []


def test_a_saved_page_comes_back(backup):
    save(backup, A, b"strokes", [{"text": "x = 6 ✓"}])
    assert backup.pages() == [A]
    assert backup.load_page(A) == ({"id": A, "notes": [{"text": "x = 6 ✓"}]}, b"strokes", {})


def test_pdfs_follow_the_page_order(backup):
    save(backup, A, b"a")
    save(backup, B, b"b")
    backup.set_order([B, A], [])
    assert pdfs(backup) == {"Page 001.pdf": PDF + b"b", "Page 002.pdf": PDF + b"a"}
    save(backup, A, b"a2")
    assert pdfs(backup)["Page 002.pdf"] == PDF + b"a2"


def test_a_new_ipad_install_does_not_remove_old_pages(backup):
    save(backup, A)
    save(backup, B)
    backup.set_order([A, B], [])
    save(backup, C)
    assert backup.set_order([C], []) == [C, A, B]


def test_a_deleted_page_leaves_the_list_but_its_files_stay(backup):
    save(backup, A)
    save(backup, B)
    assert backup.set_order([B], [A]) == [B]
    assert list(pdfs(backup)) == ["Page 001.pdf"]
    assert backup.load_page(A)[1] == b"ink"
    save(backup, A)
    assert backup.pages() == [B, A]


def test_old_versions_are_kept_at_most_every_ten_minutes(backup, clock):
    save(backup, A, b"1" * 10)
    save(backup, A, b"2" * 11)
    assert [(v / "ink.pkdrawing").read_bytes() for v in versions(backup, A)] == [b"1" * 10]
    clock.now += timedelta(minutes=5)
    save(backup, A, b"3" * 12)
    assert len(versions(backup, A)) == 1
    clock.now += timedelta(minutes=6)
    save(backup, A, b"4" * 13)
    assert len(versions(backup, A)) == 2


def test_a_large_erase_always_keeps_the_old_version(backup, clock):
    save(backup, A, b"1" * 100)
    save(backup, A, b"2" * 101)
    clock.now += timedelta(minutes=1)
    save(backup, A, b"3")
    assert (versions(backup, A)[-1] / "ink.pkdrawing").read_bytes() == b"2" * 101


def test_the_same_page_again_makes_no_version(backup):
    save(backup, A)
    save(backup, A)
    assert versions(backup, A) == []


def test_only_the_newest_versions_stay(backup, clock):
    for i in range(35):
        clock.now += timedelta(hours=1)
        save(backup, A, b"x" * (i + 1))
    kept = versions(backup, A)
    assert len(kept) == 30
    assert (kept[-1] / "ink.pkdrawing").read_bytes() == b"x" * 34


@pytest.mark.parametrize("bad", ["../../evil", "..", "", "page", A + "/..", A + "\n", 5, None])
def test_only_page_ids_can_become_file_names(backup, bad):
    with pytest.raises(BackupError):
        backup.save_page(bad, {}, b"", PDF)
    with pytest.raises(BackupError):
        backup.load_page(bad)
    with pytest.raises(BackupError):
        backup.set_order([bad], [])


def test_missing_drive_is_an_error_and_makes_no_folder(tmp_path):
    backup = Backup(tmp_path / "no-drive" / "ink")
    with pytest.raises(BackupError, match="folder"):
        save(backup, A)
    assert not (tmp_path / "no-drive").exists()


def test_damaged_page_list_is_kept_and_the_pages_stay(backup):
    save(backup, A)
    (backup.root / "notebook.json").write_text("{broken")
    assert backup.pages() == [A]
    save(backup, B)
    assert sorted(backup.pages()) == [A, B]


def test_a_failed_write_keeps_the_old_page(backup, monkeypatch):
    save(backup, A, b"good")

    def broken(*_):
        raise OSError("disk full")
    monkeypatch.setattr(os, "replace", broken)
    with pytest.raises(BackupError, match="disk full"):
        save(backup, A, b"new!!")
    assert backup.load_page(A)[1] == b"good"


@pytest.fixture
def server(tmp_path):
    httpd = srv.make_server("127.0.0.1", 0, "good-code", None, backup=Backup(tmp_path / "ink"))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    yield httpd
    httpd.shutdown()
    httpd.server_close()


def upload(page_id, ink=b"ink"):
    return {"page": {"id": page_id, "notes": []}, "ink": base64.b64encode(ink).decode(),
            "pdf": base64.b64encode(PDF).decode()}


def test_backup_and_restore_over_http(server):
    assert call(server, "/backup") == (200, EMPTY)
    assert call(server, f"/backup/{A}", upload(A))[0] == 200
    assert call(server, "/backup", {"pages": [A], "deleted": []}) == (200, {"pages": [A]})
    status, body = call(server, f"/backup/{A}")
    assert status == 200
    assert body["page"] == {"id": A, "notes": []} and base64.b64decode(body["ink"]) == b"ink"


def test_backup_needs_the_code(server):
    assert call(server, f"/backup/{A}", upload(A), code="bad")[0] == 401
    assert call(server, "/backup", code="bad")[0] == 401
    assert call(server, "/backup") == (200, EMPTY)


@pytest.mark.parametrize("path,body", [
    (f"/backup/{A}", {}), (f"/backup/{A}", upload(B)), (f"/backup/{A}", upload(A) | {"pdf": "aGk="}),
    (f"/backup/{A}", upload(A) | {"ink": "***"}), (f"/backup/{A}", b"no json"), (f"/backup/{A}", b"[]"),
    ("/backup/..%2f..", upload(A)), ("/backup", {"pages": "x"}), ("/backup", {}), ("/backup", b"[]"),
])
def test_bad_backup_requests_are_refused(server, path, body):
    assert call(server, path, body)[0] == 400
    assert call(server, "/backup") == (200, EMPTY)


def test_unknown_page_is_404(server):
    assert call(server, f"/backup/{A}")[0] == 404


def test_server_with_no_backup_folder_says_so():
    httpd = srv.make_server("127.0.0.1", 0, "good-code", None)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    try:
        status, body = call(httpd, "/backup")
        assert status == 404 and "--backup" in body["error"]
        assert call(httpd, "/health")[1]["backup"] is False
    finally:
        httpd.shutdown()
        httpd.server_close()


def test_the_backup_folder_is_remembered(tmp_path):
    setting = tmp_path / "settings" / "backup.txt"
    assert srv.backup_folder(None, setting) is None
    assert srv.backup_folder("D:/x", setting) == srv.Path("D:/x")
    assert srv.backup_folder(None, setting) == srv.Path("D:/x")


# Documents: notebooks and imported PDFs

D = "DDDDDDDD-0000-4000-8000-000000000004"
E = "EEEEEEEE-0000-4000-8000-000000000005"


def document(doc_id, name, *pages, pdf=False):
    return {"id": doc_id, "name": name, "isPDF": pdf, "pages": [{"id": p} for p in pages]}


def tree(backup):
    root = backup.root / "pdf"
    return {p.relative_to(root).as_posix(): p.read_bytes() for p in root.rglob("*.pdf")}


def test_a_saved_document_comes_back(backup):
    doc = document(D, "Physik ✓", A, B)
    backup.save_document(D, doc)
    assert backup.documents() == [D]
    assert backup.load_document(D) == doc


def test_readable_copies_are_in_a_folder_for_each_document(backup):
    save(backup, A, b"a")
    assert tree(backup) == {"Page 001.pdf": PDF + b"a"}
    backup.save_document(D, document(D, "Maths", B, A))
    backup.save_document(E, document(E, "Maths", C))
    save(backup, C, b"c")
    assert tree(backup) == {"Maths/Page 002.pdf": PDF + b"a", "Maths (2)/Page 001.pdf": PDF + b"c"}
    backup.save_document(D, document(D, "Algebra", A))
    assert tree(backup) == {"Algebra/Page 001.pdf": PDF + b"a", "Maths/Page 001.pdf": PDF + b"c"}


def test_files_of_the_user_in_the_pdf_folder_stay(backup):
    save(backup, A)
    backup.save_document(D, document(D, "Maths", A))
    (backup.root / "pdf" / "Maths" / "my own.txt").write_text("keep")
    backup.save_document(D, document(D, "Algebra", A))
    assert (backup.root / "pdf" / "Maths" / "my own.txt").read_text() == "keep"


@pytest.mark.parametrize("name", ["../../evil", "..", "C:\\evil", "a/b", "CON", "nul.txt", "", " . ", "x" * 500, "a\nb?*"])
def test_a_document_name_cannot_leave_the_pdf_folder(backup, name):
    save(backup, A)
    backup.save_document(D, document(D, name, A))
    path, = tree(backup)
    assert path.count("/") == 1 and path.endswith("/Page 001.pdf")
    assert [p.name for p in backup.root.parent.iterdir()] == ["ink"]


def test_a_new_install_does_not_remove_old_documents(backup):
    backup.save_document(D, document(D, "Old", A))
    backup.save_document(E, document(E, "New", B))
    backup.set_order([], [], [E], [])
    assert backup.documents() == [E, D]


def test_a_deleted_document_leaves_the_list_but_its_files_stay(backup):
    save(backup, A)
    backup.save_document(D, document(D, "Maths", A))
    backup.set_order([], [A], [], [D])
    assert backup.documents() == [] and tree(backup) == {}
    assert backup.load_document(D)["name"] == "Maths" and backup.load_page(A)[1] == b"ink"


def test_an_old_app_that_sends_no_documents_changes_none(backup):
    save(backup, A)
    backup.save_document(D, document(D, "Maths", A))
    backup.set_order([A], [])
    assert backup.documents() == [D]


@pytest.mark.parametrize("bad", ["../../evil", "", D + "/..", 5, None])
def test_only_document_ids_can_become_file_names(backup, bad):
    for action in (lambda: backup.save_document(bad, document(bad, "x")), lambda: backup.load_document(bad),
                   lambda: backup.pdf_path(bad), lambda: backup.set_order([], [], [bad], [])):
        with pytest.raises(BackupError):
            action()


def test_a_document_with_a_bad_page_list_is_refused(backup):
    for pages in ("x", [5], [{"id": "../evil"}], [{}]):
        with pytest.raises(BackupError):
            backup.save_document(D, {"id": D, "name": "x", "pages": pages})
    assert backup.documents() == []


def raw(server, path, data=None, length=None, code="good-code"):
    connection = http.client.HTTPConnection("127.0.0.1", server.server_address[1], timeout=10)
    headers = {"Authorization": f"Bearer {code}"}
    if data is not None:
        headers["Content-Length"] = str(len(data) if length is None else length)
    connection.request("GET" if data is None else "POST", path, data, headers)
    if length is not None:
        connection.sock.shutdown(socket.SHUT_WR)
    response = connection.getresponse()
    result = response.status, response.read()
    connection.close()
    return result


def test_documents_and_pdf_files_over_http(server):
    doc, book = document(D, "Book", A, pdf=True), PDF * 200_000
    assert call(server, f"/backup/document/{D}", doc)[0] == 200
    assert raw(server, f"/backup/pdf/{D}", book)[0] == 200
    assert call(server, "/backup") == (200, {"pages": [], "documents": [D], "pdfs": [D]})
    assert call(server, f"/backup/document/{D}") == (200, doc)
    assert raw(server, f"/backup/pdf/{D}") == (200, book)
    order = {"pages": [], "deleted": [], "documents": [], "deletedDocuments": [D]}
    assert call(server, "/backup", order)[0] == 200
    assert call(server, "/backup") == (200, EMPTY)


def test_a_broken_pdf_upload_keeps_the_old_file(server):
    call(server, f"/backup/document/{D}", document(D, "Book", pdf=True))
    raw(server, f"/backup/pdf/{D}", PDF)
    assert raw(server, f"/backup/pdf/{D}", PDF * 10, length=99999)[0] == 400
    assert raw(server, f"/backup/pdf/{D}", b"no pdf")[0] == 400
    assert raw(server, f"/backup/pdf/{D}") == (200, PDF)
    folder = server.backup.root / "documents" / D
    assert sorted(p.name for p in folder.iterdir()) == ["document.json", "source.pdf"]


def test_pdf_requests_need_the_code_and_a_known_document(server):
    assert raw(server, f"/backup/pdf/{D}", PDF)[0] == 404
    assert raw(server, f"/backup/pdf/{D}")[0] == 404
    assert call(server, f"/backup/document/{D}")[0] == 404
    assert raw(server, f"/backup/pdf/{D}", PDF, code="bad")[0] == 401
    assert raw(server, f"/backup/pdf/{D}", code="bad")[0] == 401
    assert raw(server, "/backup/pdf/..%2f..", PDF)[0] == 400
    assert call(server, f"/backup/document/{D}", document(E, "Other"))[0] == 400
    assert call(server, f"/backup/document/{D}", [])[0] == 400


def test_a_pdf_that_is_too_large_is_refused(server, monkeypatch):
    call(server, f"/backup/document/{D}", document(D, "Book", pdf=True))
    monkeypatch.setattr(srv, "MAX_PDF", 5)
    assert raw(server, f"/backup/pdf/{D}", PDF)[0] == 413


def test_the_list_file_is_written_with_the_first_item(backup):
    save(backup, A)
    assert json.loads((backup.root / "notebook.json").read_text())["pages"] == [A]
    (backup.root / "notebook.json").unlink()
    backup.save_document(D, document(D, "Maths", A))
    assert json.loads((backup.root / "notebook.json").read_text())["documents"] == [D]
    (backup.root / "notebook.json").unlink()
    backup.set_order([A], [], [D], [])
    assert json.loads((backup.root / "notebook.json").read_text())["pages"] == [A]


def test_pictures_come_back_with_their_page(backup):
    backup.save_page(A, {"id": A}, b"ink", b"%PDF", {B: b"jpeg"})
    backup.save_page(A, {"id": A}, b"more ink", b"%PDF")
    assert backup.load_page(A)[2] == {B: b"jpeg"}


def test_a_picture_name_cannot_leave_the_folder(backup):
    with pytest.raises(BackupError):
        backup.save_page(A, {"id": A}, b"ink", b"%PDF", {"../../evil": b"x"})
