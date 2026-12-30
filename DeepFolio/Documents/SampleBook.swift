import UIKit

enum SampleBook {
    @MainActor
    static func make() -> Data {
        let paper = CGRect(x: 0, y: 0, width: 420, height: 580)
        let ink = UIColor(red: 0.12, green: 0.25, blue: 0.22, alpha: 1)
        func draw(_ text: String, x: CGFloat = 36, y: CGFloat, width: CGFloat = 348, size: CGFloat) {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 6
            let box = CGRect(x: x, y: y, width: width, height: paper.height - y)
            (text as NSString).draw(in: box, withAttributes: [
                .font: UIFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size),
                .paragraphStyle: style,
                .foregroundColor: ink
            ])
        }
        return UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            context.beginPage()
            #if DEBUG
            if ProcessInfo.processInfo.environment["TEST_FIGURES"] == "1" {
                draw("An illustration between paragraphs.", y: 40, size: 16)
                let illustration = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 160)).image { renderer in
                    ink.setFill()
                    renderer.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
                    UIColor.systemOrange.setFill()
                    renderer.cgContext.fillEllipse(in: CGRect(x: 110, y: 30, width: 100, height: 100))
                }
                illustration.draw(at: CGPoint(x: 50, y: 100))
                draw("The equation follows the illustration.", y: 300, size: 16)
                draw("E = mc²", x: 165, y: 365, width: 170, size: 22)
                draw("Return here after inspecting the equation.", y: 450, size: 16)
                return
            }
            #endif
            draw("DEEP FOLIO     /     01", y: 38, size: 12)
            draw("The quiet hour", y: 104, size: 35)
            draw("At six the first light reached the window. The street below was still, except for a bicycle leaning into the wind and the soft clink of bottles outside the bakery.", y: 184, size: 18)
            draw("She opened the book where a folded ticket marked her place. By the time the city woke, she was several hundred miles away.", y: 350, size: 18)
            draw("Compare the words above with the Text view.", y: 522, size: 13)

            context.beginPage()
            draw("DEEP FOLIO     /     02", y: 38, size: 12)
            draw("Two columns", y: 104, size: 35)
            draw("First, read down this column. The path winds along the ridge, through silver grass and over a low stone wall. At the last bend, it turns east.", y: 186, width: 160, size: 17)
            draw("Next, read down this column. From here the sea looks close enough to touch. A line of gulls drifts above the dark water.", x: 224, y: 186, width: 160, size: 17)
            draw("Check whether the extracted columns stay separate.", y: 522, size: 13)

            context.beginPage()
            let image = UIGraphicsImageRenderer(bounds: paper).image { _ in
                UIColor.white.setFill()
                UIRectFill(paper)
                draw("DEEP FOLIO     /     03", y: 38, size: 12)
                draw("An image only", y: 104, size: 35)
                draw("This page is a picture of text, like a scanned book. The original should stay readable even when the text layer is missing.", y: 186, size: 18)
            }
            image.draw(in: paper)
        }
    }
}
