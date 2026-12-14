import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let openClipboardHistory = Self("openClipboardHistory", initial: .init(.v, modifiers: [.shift, .command]))
    static let pauseClipboardHistory = Self("pauseClipboardHistory")
    static let pasteNextClipboardItem = Self("pasteNextClipboardItem", initial: .init(.downArrow, modifiers: .command))
    static let pasteNextClipboardItemFormatted = Self(
        "pasteNextClipboardItemFormatted", initial: .init(.v, modifiers: [.control, .option]))
}
