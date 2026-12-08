// RootView — Document picker session for web file inputs.

import UIKit
import UniformTypeIdentifiers

@MainActor
final class FileUploadPickerCoordinator: NSObject {
    private let completion: @MainActor @Sendable ([URL]?) -> Void
    private var finished = false
    private static var active: [FileUploadPickerCoordinator] = []

    init(completion: @escaping @MainActor @Sendable ([URL]?) -> Void) {
        self.completion = completion
        super.init()
    }

    func makePicker(allowsMultipleSelection: Bool) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.delegate = self
        return picker
    }

    func beginRetainingSelf() {
        Self.active.append(self)
    }

    private func finish(with urls: [URL]?) {
        guard !finished else { return }
        finished = true
        Self.active.removeAll { $0 === self }
        completion(urls)
    }

    func cancel() {
        finish(with: nil)
    }
}

extension FileUploadPickerCoordinator: UIDocumentPickerDelegate {
    func documentPicker(_: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(with: urls)
    }

    func documentPickerWasCancelled(_: UIDocumentPickerViewController) {
        finish(with: nil)
    }
}
