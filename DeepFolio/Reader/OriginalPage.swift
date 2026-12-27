import PDFKit
import SwiftUI

struct OriginalPage: UIViewRepresentable {
    let pdf: PDFDocument
    @Binding var index: Int
    let lines: [PDFSelection]
    var onTap: ((CGPoint, CGSize) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(index: $index)
    }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePage
        view.displayBox = .cropBox
        view.autoScales = true
        view.document = pdf
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged),
                                               name: .PDFViewPageChanged, object: view)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        context.coordinator.onTap = onTap
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        guard let page = pdf.page(at: index) else { return }
        view.backgroundColor = .clear
        context.coordinator.onTap = onTap
        context.coordinator.isUpdating = true
        defer { context.coordinator.isUpdating = false }
        if view.currentPage !== page {
            view.go(to: page)
            view.autoScales = true
        }
        for line in lines {
            line.color = UIColor.systemOrange.withAlphaComponent(0.35)
        }
        view.highlightedSelections = lines
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        @Binding private var index: Int
        var isUpdating = false
        var onTap: ((CGPoint, CGSize) -> Void)?

        init(index: Binding<Int>) {
            _index = index
        }

        @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view else { return }
            onTap?(recognizer.location(in: view), view.bounds.size)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func pageChanged(_ notification: Notification) {
            guard !isUpdating, let view = notification.object as? PDFView,
                  let pdf = view.document, let current = view.currentPage else { return }
            let target = pdf.index(for: current)
            if target != index && (0..<pdf.pageCount).contains(target) {
                index = target
            }
        }
    }
}
