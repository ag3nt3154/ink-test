// Runs on the GitHub Mac with PageGeometry.swift, AIOptions.swift and others. See build.yml.
import CoreGraphics
import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print(ok ? "ok    \(name)" : "FAIL  \(name)")
    if !ok { failures += 1 }
}

let size = CGSize(width: 200, height: 60)
func placed(_ anchor: CGRect, _ obstacles: [CGRect]) -> CGRect {
    CGRect(origin: NotePlacer.place(size: size, near: anchor, avoiding: obstacles), size: size)
}

// Model and effort choices
let options = try JSONDecoder().decode(AIOptions.self, from: Data("""
{"ok": true, "model": "opus", "effort": "medium",
 "models": [{"id": "opus", "name": "Opus"}, {"id": "haiku", "name": "Haiku"}],
 "efforts": [{"id": "low", "name": "Low"}, {"id": "medium", "name": "Medium"}]}
""".utf8))
check(options.model(for: "haiku").name == "Haiku", "the saved model is used")
check(options.model(for: nil).id == "opus", "no saved model gives the PC default")
check(options.effort(for: "gone").id == "medium", "an effort that the PC does not offer gives the default")

// Backup queue
let (one, two, three) = (UUID(), UUID(), UUID())
var queue = BackupQueue()
check(queue.uploads(local: [one, two], known: [one]) == [two], "a page that the PC does not know is sent")
queue.pageChanged(one)
check(queue.uploads(local: [one, two], known: [one, two]) == [one], "a changed page is sent")
let revision = queue.changed[one]
queue.pageChanged(one)
queue.uploaded(one, revision: revision)
check(queue.changed[one] != nil, "a page that changed during the upload is sent again")
queue.uploaded(one, revision: queue.changed[one])
check(queue.isEmpty, "an uploaded page leaves the queue")
queue.pageChanged(three)
queue.pageDeleted(three)
check(queue.changed[three] == nil && queue.deleted == [three], "a deleted page is not sent")
let saved = try JSONDecoder().decode(BackupQueue.self, from: JSONEncoder().encode(queue))
check(saved == queue, "the queue is the same after a restart")
queue.sentDeleted([three])
check(queue.isEmpty, "a sent deletion leaves the queue")

// Ruled paper
check(abs(RuledPaper.spacing - 34.13) < 0.1, "lines are 7 mm apart on A4 paper")
check(RuledPaper.lines.allSatisfy { $0 > 0 && $0 < PageGeometry.size.height }, "all lines are on the page")
check(RuledPaper.lines.count > 30, "the page is full of lines")

// Selection
let circle = CGRect(x: 100, y: 100, width: 200, height: 100)
check(Selection.includes(CGRect(x: 120, y: 120, width: 50, height: 20), in: circle), "ink in the circle is selected")
check(Selection.includes(CGRect(x: 80, y: 120, width: 60, height: 20), in: circle), "ink that is mostly in the circle is selected")
check(!Selection.includes(CGRect(x: 280, y: 120, width: 60, height: 20), in: circle), "ink that is mostly outside is not selected")
check(!Selection.includes(CGRect(x: 500, y: 500, width: 60, height: 20), in: circle), "ink outside is not selected")
let copied = CGRect(x: 100, y: 100, width: 200, height: 50)
let middle = copied.offsetBy(dx: Selection.offset(of: copied, toCenter: CGPoint(x: 512, y: 700)).dx,
                             dy: Selection.offset(of: copied, toCenter: CGPoint(x: 512, y: 700)).dy)
check(middle.midX == 512 && middle.midY == 700, "pasted ink is in the center")
let corner = Selection.offset(of: copied, toCenter: CGPoint(x: 1020, y: 1445))
check(PageGeometry.rect.contains(copied.offsetBy(dx: corner.dx, dy: corner.dy)), "pasted ink stays on the page")

// New ink
let letters = (0..<5).map { CGRect(x: 100 + $0 * 40, y: 100, width: 30, height: 40) }
let far = CGRect(x: 100, y: 600, width: 30, height: 40)
check(InkGroups.boxes(of: letters + [far]) == [CGRect(x: 100, y: 100, width: 190, height: 40), far],
      "a line of letters is one box")
check(InkGroups.boxes(of: [letters[0], letters[4], letters[2], letters[1], letters[3]]).count == 1,
      "the order of the strokes is not important")
check(InkGroups.boxes(of: []).isEmpty, "no ink gives no boxes")

// LaTeX look
typealias Piece = MathText.Piece
check(MathText.pieces(of: "x² + y₁₂") == [
    Piece(text: "x", style: .normal), Piece(text: "2", style: .raised),
    Piece(text: " + y", style: .normal), Piece(text: "12", style: .lowered)
], "raised and lowered numbers")
check(MathText.pieces(of: "10⁻³ⁿ").last == Piece(text: "−3n", style: .raised), "a raised minus and letter")
check(MathText.pieces(of: "2α, ω") == [
    Piece(text: "2", style: .normal), Piece(text: "\u{1D6FC}", style: .math),
    Piece(text: ", ", style: .normal), Piece(text: "\u{1D714}", style: .math)
], "single Greek letters are math")
check(MathText.pieces(of: "λόγος") == [Piece(text: "λόγος", style: .normal)], "an accent does not split a Greek word")
check(MathText.pieces(of: "και") == [Piece(text: "και", style: .normal)], "a Greek word stays normal text")
check(MathText.pieces(of: "").isEmpty, "an empty note")

// Note placement
let ink = CGRect(x: 100, y: 200, width: 400, height: 80)
let near = placed(ink, [ink])
check(!near.intersects(ink), "note does not cover the ink")
check(near.insetBy(dx: -40, dy: -40).intersects(ink), "note is near the ink")
check(near.minY >= ink.minY, "note is not above the ink when there is space below")

let second = placed(ink, [ink, near])
check(!second.intersects(ink) && !second.intersects(near), "second note covers nothing")

let bottom = CGRect(x: 100, y: 1380, width: 800, height: 60)
let raised = placed(bottom, [bottom])
check(PageGeometry.rect.contains(raised) && !raised.intersects(bottom), "note at the page end stays on the page")

let full = placed(ink, [PageGeometry.rect])
check(PageGeometry.rect.contains(full), "note on a full page is still on the page")

// Picture scale
let pageScale = PictureScale.best(for: PageGeometry.size)
check(PictureScale.fits(PageGeometry.size, pageScale) && pageScale > 1.4, "full page is sharp and inside the limits")
check(PictureScale.best(for: CGSize(width: 200, height: 100)) == 3, "small area uses the largest scale")
let wide = CGSize(width: 1024, height: 40)
check(PictureScale.fits(wide, PictureScale.best(for: wide)), "wide area is inside the limits")

// Picture pixels to page points
let area = CGRect(x: 100, y: 200, width: 300, height: 300)
let moved = PictureScale.pageRect(box: [20, 40, 220, 240], area: area, scale: 2)
check(moved == CGRect(x: 110, y: 220, width: 100, height: 100), "box moves to the page")
check(PictureScale.pageRect(box: [0, 0, 9999, 9999], area: area, scale: 2) == area, "large box is cut to the area")
let badBoxes: [[Double]] = [[1, 2, 3], [5, 5, 5, 5], [9, 9, 1, 1], [.nan, 0, 1, 1], [5000, 5000, 6000, 6000]]
for box in badBoxes {
    check(PictureScale.pageRect(box: box, area: area, scale: 2) == nil, "bad box \(box) is refused")
}

exit(failures == 0 ? 0 : 1)
