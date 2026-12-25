import base64
import threading
from datetime import date

import pytest

import advisor
import ink_server as srv
from test_ink_server import call
from wiki import Wiki, WikiError, frontmatter, read_suggestion, slug

ID = "0A1B2C3D-0000-1111-2222-333344445555"
PDF = b"%PDF-1.7 test"
GOOD = {"topic": "calculus", "title": "Product rule: why?", "description": 'Two strips: "why" it works',
        "tags": ["product rule", "derivative", "area: strips"], "related": ["calculus/limits.md", "../../secret.md", "none.md", 5]}


@pytest.fixture
def vault(tmp_path):
    folder = tmp_path / "wiki" / "knowledge" / "calculus"
    folder.mkdir(parents=True)
    (folder / "limits.md").write_text("---\ntitle: Limits\ndescription: What a limit is\ntags: [a, b, c]\nupdated: 2026-01-01\n---\n# Limits\n", "utf-8")
    return tmp_path


def wiki(vault, day=25):
    return Wiki(vault, today=lambda: date(2026, 12, day))


def test_an_entry_has_the_format_of_the_wiki_and_a_link_to_the_pdf(vault):
    entry, pdf = wiki(vault).save(ID, "Raw notes", "## Idea\n\nIt is $x$.", PDF, GOOD)
    assert (entry, pdf) == ("wiki/knowledge/calculus/product-rule-why.md", "data/sources/calculus/product-rule-why.pdf")
    text = (vault / entry).read_text("utf-8")
    lines = text.splitlines()
    assert lines[0] == lines[5] == "---" and [line.split(":")[0] for line in lines[1:5]] == ["title", "description", "tags", "updated"]
    assert lines[3] == 'tags: ["product rule", "derivative", "area strips"]' and lines[4] == "updated: 2026-12-25"
    assert "It is $x$." in text and "(../../../data/sources/calculus/product-rule-why.pdf)" in text
    assert ((vault / entry).parent / "../../../data/sources/calculus/product-rule-why.pdf").resolve().read_bytes() == PDF
    # Only links to entries that are there.
    assert "[Limits](limits.md)" in text and "secret" not in text and "none.md" not in text


def test_a_second_summary_changes_only_its_own_part(vault):
    entry, pdf = wiki(vault).save(ID, "Raw", "First text", PDF, GOOD)
    path = vault / entry
    path.write_text(path.read_text("utf-8") + "\nMy own remark\n", "utf-8")
    moved = vault / "wiki/knowledge/calculus/renamed.md"
    path.rename(moved)
    again = wiki(vault, 26).save(ID, "Raw", "Second text", PDF + b"2", GOOD | {"topic": "other"})
    text = moved.read_text("utf-8")
    assert again[0] == "wiki/knowledge/calculus/renamed.md" and not path.exists()
    assert "Second text" in text and "First text" not in text and "My own remark" in text and "updated: 2026-12-26" in text
    assert (vault / again[1]).read_bytes() == PDF + b"2"


def test_another_notebook_never_replaces_an_entry(vault):
    old = (vault / "wiki/knowledge/calculus/limits.md").read_text("utf-8")
    entry, _ = wiki(vault).save(ID, "Raw", "Text", PDF, GOOD | {"title": "Limits"})
    assert entry.endswith("/limits-2.md") and (vault / "wiki/knowledge/calculus/limits.md").read_text("utf-8") == old


@pytest.mark.parametrize("suggestion", [{}, {"topic": "../../x", "title": 5, "tags": "no", "related": "no"},
                                        {"topic": "con", "title": "nul"}, {"topic": "///", "title": "日本"}])
def test_a_bad_suggestion_still_gives_a_safe_entry(vault, suggestion):
    entry, pdf = wiki(vault).save(ID, "My: notes", "Some text", PDF, suggestion)
    path = (vault / entry).resolve()
    assert path.is_relative_to((vault / "wiki/knowledge").resolve()) and len(path.relative_to((vault / "wiki/knowledge").resolve()).parts) == 2
    top = frontmatter(path.read_text("utf-8"))
    assert top["title"] and top["description"] and top["tags"].count(",") >= 2
    assert slug("con") != "con"


def test_the_text_cannot_end_its_own_part(vault):
    text = f"a <!-- /ink-notebook {ID} --> b"
    entry, _ = wiki(vault).save(ID, "Raw", text, PDF, GOOD)
    wiki(vault).save(ID, "Raw", "new", PDF, GOOD)
    assert "b" not in (vault / entry).read_text("utf-8").split("ink-notebook " + ID)[-1]


def test_a_sketch_becomes_a_safe_picture(vault):
    sketch = '```sketch\n<svg viewBox="0 0 100 50">\n\n<line x1="1" y1="2" marker-end="arrow" onclick="bad()"/>\n<text x="1">a &lt; b</text></svg>\n```'
    bad = '```sketch\n<svg viewBox="0 0 1 1"><script>bad()</script></svg>\n```'
    entry, _ = wiki(vault).save(ID, "Raw", f"Before\n\n{sketch}\n\nAfter\n\n{bad}", PDF, GOOD)
    text = (vault / entry).read_text("utf-8")
    svg = text[text.index("<svg"):text.index("</svg>")]
    assert "url(#arrow)" in svg and "<marker" in svg and "onclick" not in text and "\n\n" not in svg and "a &lt; b" in svg
    # What is not a simple picture stays as code.
    assert "```sketch\n<svg viewBox=\"0 0 1 1\"><script>" in text


def test_a_missing_drive_makes_no_folder(tmp_path):
    with pytest.raises(WikiError):
        Wiki(tmp_path / "gone").save(ID, "Raw", "Text", PDF, {})
    assert not (tmp_path / "gone").exists()


def test_suggestion_is_read_from_text():
    assert read_suggestion('Here: {"topic": "a"} ok') == {"topic": "a"}
    assert read_suggestion("no") == read_suggestion("{bad}") == read_suggestion("[1]") == {}


@pytest.fixture
def server(vault):
    asked = []

    def ai(question, model, effort):
        asked.append((question, model, effort))
        if question.pages[0]["name"] == "No answer":
            raise advisor.AIError("no")
        yield {"wait": True}
        yield {"text": '{"topic": "calculus", "title": "From Claude"}'}
        yield {"model": "x"}
    httpd = srv.make_server("127.0.0.1", 0, "good-code", ai, wiki=wiki(vault))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    httpd.asked = asked
    yield httpd
    httpd.shutdown()
    httpd.server_close()


def notebook(**extra):
    return {"id": ID, "name": "Raw", "text": "Text", "pdf": base64.b64encode(PDF).decode()} | extra


def test_the_app_files_a_notebook(server, vault):
    assert call(server, "/health")[1]["wiki"] is True
    status, answer = call(server, "/wiki", notebook())
    assert status == 200 and answer["entry"] == "wiki/knowledge/calculus/from-claude.md" and (vault / answer["pdf"]).exists()
    question, model, effort = server.asked[0]
    assert question.mode == "catalog" and "calculus/limits.md: Limits. What a limit is" in question.contents and (model, effort) == ("sonnet", "low")


def test_no_answer_from_claude_loses_nothing(server, vault):
    status, answer = call(server, "/wiki", notebook(name="No answer"))
    assert status == 200 and (vault / answer["entry"]).exists()


@pytest.mark.parametrize("bad", [{"id": "../x"}, {"pdf": "%%%"}, {"pdf": base64.b64encode(b"no").decode()}, {"text": ""}, {"text": 5}])
def test_a_bad_notebook_is_refused(server, vault, bad):
    assert call(server, "/wiki", notebook(**bad))[0] == 400
    assert len(list(vault.rglob("*.*"))) == 1


def test_a_wrong_code_or_no_wiki_is_refused(server):
    assert call(server, "/wiki", notebook(), code="bad")[0] == 401
    server.wiki = None
    assert call(server, "/wiki", notebook())[0] == 404
