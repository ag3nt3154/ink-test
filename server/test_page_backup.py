import base64
import json
import os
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
    assert backup.load_page(A) == ({"id": A, "notes": [{"text": "x = 6 ✓"}]}, b"strokes")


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
    assert call(server, "/backup") == (200, {"pages": []})
    assert call(server, f"/backup/{A}", upload(A))[0] == 200
    assert call(server, "/backup", {"pages": [A], "deleted": []}) == (200, {"pages": [A]})
    status, body = call(server, f"/backup/{A}")
    assert status == 200
    assert body["page"] == {"id": A, "notes": []} and base64.b64decode(body["ink"]) == b"ink"


def test_backup_needs_the_code(server):
    assert call(server, f"/backup/{A}", upload(A), code="bad")[0] == 401
    assert call(server, "/backup", code="bad")[0] == 401
    assert call(server, "/backup") == (200, {"pages": []})


@pytest.mark.parametrize("path,body", [
    (f"/backup/{A}", {}), (f"/backup/{A}", upload(B)), (f"/backup/{A}", upload(A) | {"pdf": "aGk="}),
    (f"/backup/{A}", upload(A) | {"ink": "***"}), (f"/backup/{A}", b"no json"), (f"/backup/{A}", b"[]"),
    ("/backup/..%2f..", upload(A)), ("/backup", {"pages": "x"}), ("/backup", {}), ("/backup", b"[]"),
])
def test_bad_backup_requests_are_refused(server, path, body):
    assert call(server, path, body)[0] == 400
    assert call(server, "/backup") == (200, {"pages": []})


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
