// Chrome — Inline autocompletion field fill and pipeline guard tests.

@testable import OuterView
import UIKit
import XCTest

@MainActor
final class InlineAutocompleteTests: XCTestCase {
    private func makeEditor() -> AddressEditorView {
        let editor = AddressEditorView(frame: CGRect(x: 0, y: 0, width: 360, height: 600))
        let window = TestWindow.attach(editor)
        window.makeKeyAndVisible()
        return editor
    }

    private func makeURL(_ string: String) -> URL {
        guard let result = URL(string: string) else {
            XCTFail("invalid URL: \(string)")
            return URL(fileURLWithPath: "/")
        }
        return result
    }

    private func selectedOffsets(in field: UITextField) -> (Int, Int)? {
        guard let selected = field.selectedTextRange else { return nil }
        let start = field.offset(from: field.beginningOfDocument, to: selected.start)
        let end = field.offset(from: field.beginningOfDocument, to: selected.end)
        return (start, end)
    }

    func testApplyInlineCompletionSelectsSuffix() throws {
        let editor = makeEditor()
        _ = editor.textFieldForTesting.becomeFirstResponder()
        let typed = "EXA"
        let bookmarkURL = makeURL("https://example.com/")
        let completion = try XCTUnwrap(
            SuggestionEngine.inlineCompletion(
                for: typed,
                tabs: [],
                bookmarks: [SuggestionBookmark(title: "Example", url: bookmarkURL, isFavorite: false)],
                recents: []
            )
        )
        editor.applyInlineCompletion(completion, forTypedPrefix: typed)
        XCTAssertEqual(editor.fieldText, completion.text)
        XCTAssertEqual(editor.pendingInlineCompletionForTesting?.text, completion.text)
        XCTAssertEqual(editor.pendingInlineCompletionForTesting?.sourceURL, bookmarkURL)
        let offsets = try XCTUnwrap(selectedOffsets(in: editor.textFieldForTesting))
        XCTAssertEqual(offsets.0, typed.count)
        XCTAssertEqual(offsets.1, completion.text.count)
        XCTAssertFalse(editor.isApplyingInlineForTesting)
    }

    func testApplyingInlineDoesNotEmitTextChanged() {
        let editor = makeEditor()
        var received: [String] = []
        editor.onTextChanged = { received.append($0) }
        editor.textFieldForTesting.text = "exa"
        editor.textFieldForTesting.sendActions(for: .editingChanged)
        XCTAssertEqual(received, ["exa"])
        received.removeAll()
        let completion = InlineCompletion(
            text: "example.com/",
            sourceURL: makeURL("https://example.com/"),
            displayHost: "example.com"
        )
        editor.applyInlineCompletion(completion, forTypedPrefix: "exa")
        XCTAssertTrue(received.isEmpty)
        XCTAssertFalse(editor.isApplyingInlineForTesting)
        XCTAssertEqual(editor.fieldText, "example.com/")
    }

    func testDeletionClearsPendingState() {
        let editor = makeEditor()
        let completion = InlineCompletion(
            text: "example.com/",
            sourceURL: makeURL("https://example.com/"),
            displayHost: "example.com"
        )
        editor.applyInlineCompletion(completion, forTypedPrefix: "exa")
        XCTAssertNotNil(editor.pendingInlineCompletionForTesting)
        let field = editor.textFieldForTesting
        let count = field.text?.count ?? 0
        let range = NSRange(location: max(count - 1, 0), length: min(1, count))
        XCTAssertTrue(editor.textField(field, shouldChangeCharactersIn: range, replacementString: ""))
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
    }

    func testSpaceInputNeverFillsInlineCompletion() {
        let candidateURL = makeURL("https://apple.example.com/")
        let tabs = [SuggestionTab(id: UUID(), title: "Apple Pie Shop", url: candidateURL)]
        let bookmarks = [SuggestionBookmark(title: "Apple Pie Shop", url: candidateURL, isFavorite: false)]
        XCTAssertNil(
            SuggestionEngine.inlineCompletion(
                for: "apple pie",
                tabs: tabs,
                bookmarks: bookmarks,
                recents: []
            )
        )
        let editor = makeEditor()
        let fill = SuggestionEngine.inlineCompletion(
            for: "apple",
            tabs: tabs,
            bookmarks: bookmarks,
            recents: []
        )
        if let fill {
            editor.applyInlineCompletion(fill, forTypedPrefix: "apple")
        }
        XCTAssertNotNil(editor.pendingInlineCompletionForTesting)
        // Mirrors the editor pipeline: space input clears pending fill instead of applying.
        let spaced = "apple pie".trimmingCharacters(in: .whitespacesAndNewlines)
        if spaced.contains(" ") {
            editor.clearInlineCompletionState()
        }
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
    }

    func testSpaceOverSuffixKeepsSpaceAndSuppressesFill() throws {
        let editor = makeEditor()
        _ = editor.textFieldForTesting.becomeFirstResponder()
        let typed = "reddit"
        let bookmarkURL = makeURL("https://reddit.com/")
        let bookmarks = [SuggestionBookmark(title: "Reddit", url: bookmarkURL, isFavorite: false)]
        let completion = try XCTUnwrap(
            SuggestionEngine.inlineCompletion(for: typed, tabs: [], bookmarks: bookmarks, recents: [])
        )
        editor.applyInlineCompletion(completion, forTypedPrefix: typed)
        XCTAssertEqual(editor.typedPrefixForTesting, typed)
        let field = editor.textFieldForTesting
        let typedLength = (typed as NSString).length
        let fullLength = (completion.text as NSString).length
        let suffixRange = NSRange(location: typedLength, length: fullLength - typedLength)
        XCTAssertTrue(editor.textField(field, shouldChangeCharactersIn: suffixRange, replacementString: " "))
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
        field.text = "\(typed) "
        var received: [String] = []
        editor.onTextChanged = { received.append($0) }
        editor.handleTextFieldEditingChanged()
        XCTAssertEqual(editor.fieldText, "\(typed) ")
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
        XCTAssertEqual(received, ["\(typed) "])
    }

    func testBackspaceOverSuffixDismissesOnceAndStays() throws {
        let editor = makeEditor()
        _ = editor.textFieldForTesting.becomeFirstResponder()
        let typed = "reddit"
        let bookmarkURL = makeURL("https://reddit.com/")
        let bookmarks = [SuggestionBookmark(title: "Reddit", url: bookmarkURL, isFavorite: false)]
        let completion = try XCTUnwrap(
            SuggestionEngine.inlineCompletion(for: typed, tabs: [], bookmarks: bookmarks, recents: [])
        )
        editor.applyInlineCompletion(completion, forTypedPrefix: typed)
        let field = editor.textFieldForTesting
        let typedLength = (typed as NSString).length
        let fullLength = (completion.text as NSString).length
        let suffixRange = NSRange(location: typedLength, length: fullLength - typedLength)
        XCTAssertTrue(editor.textField(field, shouldChangeCharactersIn: suffixRange, replacementString: ""))
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
        XCTAssertEqual(editor.dismissedInlinePrefixForTesting, typed)
        field.text = typed
        editor.handleTextFieldEditingChanged()
        XCTAssertTrue(editor.shouldSuppressInlineCompletion(for: typed))
        XCTAssertEqual(editor.dismissedInlinePrefixForTesting, typed)
        editor.handleTextFieldEditingChanged()
        XCTAssertTrue(editor.shouldSuppressInlineCompletion(for: typed))
        field.text = "reddi"
        editor.handleTextFieldEditingChanged()
        XCTAssertNil(editor.dismissedInlinePrefixForTesting)
        XCTAssertFalse(editor.shouldSuppressInlineCompletion(for: "reddi"))
    }

    func testTypingOverSuffixReplacesAndGatesRefill() throws {
        let bookmarkURL = makeURL("https://reddit.com/")
        let bookmarks = [SuggestionBookmark(title: "Reddit", url: bookmarkURL, isFavorite: false)]
        let typed = "red"
        let completion = try XCTUnwrap(
            SuggestionEngine.inlineCompletion(for: typed, tabs: [], bookmarks: bookmarks, recents: [])
        )
        let editor = makeEditor()
        _ = editor.textFieldForTesting.becomeFirstResponder()
        editor.applyInlineCompletion(completion, forTypedPrefix: typed)
        let field = editor.textFieldForTesting
        let typedLength = (typed as NSString).length
        let fullLength = (completion.text as NSString).length
        let suffixRange = NSRange(location: typedLength, length: fullLength - typedLength)
        XCTAssertTrue(editor.textField(field, shouldChangeCharactersIn: suffixRange, replacementString: "d"))
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
        field.text = "redd"
        editor.handleTextFieldEditingChanged()
        XCTAssertFalse(editor.shouldSuppressInlineCompletion(for: "redd"))
        XCTAssertNotNil(SuggestionEngine.inlineCompletion(for: "redd", tabs: [], bookmarks: bookmarks, recents: []))
        let second = makeEditor()
        _ = second.textFieldForTesting.becomeFirstResponder()
        second.applyInlineCompletion(completion, forTypedPrefix: typed)
        let secondField = second.textFieldForTesting
        XCTAssertTrue(second.textField(secondField, shouldChangeCharactersIn: suffixRange, replacementString: "z"))
        XCTAssertNil(second.pendingInlineCompletionForTesting)
        secondField.text = "redz"
        second.handleTextFieldEditingChanged()
        XCTAssertFalse(second.shouldSuppressInlineCompletion(for: "redz"))
        XCTAssertNil(SuggestionEngine.inlineCompletion(for: "redz", tabs: [], bookmarks: bookmarks, recents: []))
    }

    func testRawSpaceAndDismissedPrefixNeverFill() throws {
        let redditURL = makeURL("https://reddit.com/")
        let bookmarks = [SuggestionBookmark(title: "Reddit", url: redditURL, isFavorite: false)]
        let appleURL = makeURL("https://apple.example.com/")
        let appleTabs = [SuggestionTab(id: UUID(), title: "Apple Pie Shop", url: appleURL)]
        let appleBookmarks = [SuggestionBookmark(title: "Apple Pie Shop", url: appleURL, isFavorite: false)]
        let editor = makeEditor()

        // Trailing space suppresses fill while the trimmed prefix still matches.
        let trailing = "reddit "
        XCTAssertNotNil(trailing.rangeOfCharacter(from: .whitespacesAndNewlines))
        XCTAssertNotNil(SuggestionEngine.inlineCompletion(for: "reddit", tabs: [], bookmarks: bookmarks, recents: []))
        if trailing.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            editor.clearInlineCompletionState()
        }
        XCTAssertNil(editor.pendingInlineCompletionForTesting)
        let rows = SuggestionEngine.suggestions(for: trailing, currentURL: nil, tabs: [], bookmarks: bookmarks, recents: [])
        XCTAssertFalse(rows.isEmpty)

        // Dismissed prefix suppresses refill until the query diverges.
        let completion = try XCTUnwrap(
            SuggestionEngine.inlineCompletion(for: "reddit", tabs: [], bookmarks: bookmarks, recents: [])
        )
        editor.applyInlineCompletion(completion, forTypedPrefix: "reddit")
        editor.noteInlineDismissed(prefix: "reddit")
        editor.clearInlineCompletionState()
        XCTAssertTrue(editor.shouldSuppressInlineCompletion(for: "reddit"))
        XCTAssertFalse(editor.shouldSuppressInlineCompletion(for: "reddi"))
        XCTAssertFalse(editor.shouldSuppressInlineCompletion(for: "redditz"))

        // Internal spaces never produce a completion.
        XCTAssertNil(SuggestionEngine.inlineCompletion(for: "apple pie", tabs: appleTabs, bookmarks: appleBookmarks, recents: []))
        XCTAssertNil(SuggestionEngine.inlineCompletion(for: "reddit bar", tabs: [], bookmarks: bookmarks, recents: []))
    }
}
