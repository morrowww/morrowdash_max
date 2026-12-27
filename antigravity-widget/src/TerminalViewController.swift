import AppKit
import WebKit

final class DropEnabledWebView: WKWebView {
    var onActivateRequest: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    var onDragWindowStart: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent, NSView) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        // Drag the window from the top 22px edge strip or Option+drag anywhere
        let loc = convert(event.locationInWindow, from: nil)
        if (bounds.height - loc.y <= 22) || event.modifierFlags.contains(.option) {
            onDragWindowStart?(event)
            return
        }
        onActivateRequest?()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onActivateRequest?()
        onRightClick?(event, self)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) {
            return .copy
        }
        return super.draggingEntered(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        if let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty {
            onFilesDropped?(urls)
            return true
        }
        return super.performDragOperation(sender)
    }
}

final class ResizeHandleView: NSView {
    enum Edge { case left, right, bottom, bottomRight, bottomLeft, topRight, topLeft }
    let edge: Edge
    var onDragDelta: ((Edge, CGFloat, CGFloat) -> Void)?
    var onDragEnded: (() -> Void)?

    private var initialMouse: NSPoint = .zero
    private var isHovered = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    init(edge: Edge) {
        self.edge = edge
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func resetCursorRects() {
        let cursor: NSCursor
        switch edge {
        case .left, .right:
            cursor = .resizeLeftRight
        case .bottom:
            cursor = .resizeUpDown
        case .bottomRight, .topLeft:
            cursor = NSCursor.crosshair
        case .bottomLeft, .topRight:
            cursor = NSCursor.crosshair
        }
        addCursorRect(bounds, cursor: cursor)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard edge == .bottomRight else { return }
        let color = isHovered
            ? NSColor(srgbRed: 0.0, green: 240/255.0, blue: 1.0, alpha: 0.75)
            : NSColor(srgbRed: 11/255.0, green: 92/255.0, blue: 104/255.0, alpha: 0.65)
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.2
        // Subtle 3-line corner resize grip in bottom-right
        for offset in [4.0, 8.0, 12.0] {
            path.move(to: NSPoint(x: bounds.maxX - offset, y: 2))
            path.line(to: NSPoint(x: bounds.maxX - 2, y: offset))
        }
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        initialMouse = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        let cur = NSEvent.mouseLocation
        let dx = cur.x - initialMouse.x
        let dy = cur.y - initialMouse.y
        initialMouse = cur
        if abs(dx) > 0.25 || abs(dy) > 0.25 {
            onDragDelta?(edge, dx, dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        onDragEnded?()
    }
}

final class TerminalViewController: NSViewController, WKScriptMessageHandler, WKNavigationDelegate {
    private let leftResizeHandle = ResizeHandleView(edge: .left)
    private let rightResizeHandle = ResizeHandleView(edge: .right)
    private let bottomResizeHandle = ResizeHandleView(edge: .bottom)
    private let bottomRightResizeHandle = ResizeHandleView(edge: .bottomRight)
    private let bottomLeftResizeHandle = ResizeHandleView(edge: .bottomLeft)
    private let topRightResizeHandle = ResizeHandleView(edge: .topRight)
    private let topLeftResizeHandle = ResizeHandleView(edge: .topLeft)
    private var webView: DropEnabledWebView!
    private let pty = PTYProcess()

    private var lastCols: Int = 78
    private var lastRows: Int = 44
    private var webReady = false
    private var awaitingRestartEnter = false

    // Tmux & auto-scroll state
    private let tmuxSocket = "agy-widget"
    private let chatPaneTarget = "chat:0.1"
    private let tmuxBin: String = {
        for path in ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/usr/bin/tmux"] {
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return "/opt/homebrew/bin/tmux"
    }()
    private let tmuxQueue = DispatchQueue(label: "com.antigravity.widget.tmux", qos: .userInitiated)
    private let stateLock = NSLock()

    private var _mayBeInCopyMode = false
    private var _turnTrackingActive = true
    private var _turnTrackingStartedAt = Date()
    private var _sawBusyThisTurn = false
    private var _userManuallyScrolledThisTurn = false
    private var _lastPromptFingerprint = ""
    private var _scrollCheckScheduled = false
    private var _finalSettleScheduled = false
    private var _lastLeftMouseDown: (col: Int, row: Int, time: Date)?
    private var _lastSingleClickTime: Date = .distantPast

    var onRequestFocusWindow: (() -> Void)?
    var onResizeDragDelta: ((ResizeHandleView.Edge, CGFloat, CGFloat) -> Void)?
    var onResizeDragEnded: (() -> Void)?
    var onWindowMoved: (() -> Void)?
    var onFontSizeChanged: ((Int) -> Void)?

    private var mayBeInCopyMode: Bool {
        get { stateLock.withLock { _mayBeInCopyMode } }
        set { stateLock.withLock { _mayBeInCopyMode = newValue } }
    }

    private var turnTrackingActive: Bool {
        get { stateLock.withLock { _turnTrackingActive } }
        set { stateLock.withLock { _turnTrackingActive = newValue } }
    }

    private var userManuallyScrolledThisTurn: Bool {
        get { stateLock.withLock { _userManuallyScrolledThisTurn } }
        set { stateLock.withLock { _userManuallyScrolledThisTurn = newValue } }
    }

    private var lastTypingActivityPing: TimeInterval = 0

    /// Record real keyboard typing activity and immediately wake portrait if auto-frozen after 15m idle.
    private func recordUserTypingActivity() {
        let now = Date().timeIntervalSince1970
        let cfgDir = "\(NSHomeDirectory())/.config/agy-assistant"
        let statePath = "\(cfgDir)/anim_state"
        let actPath = "\(cfgDir)/last_activity"
        let pidPath = "\(cfgDir)/anim.pid"

        let curState = (try? String(contentsOfFile: statePath, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "on"

        if curState == "idle" {
            lastTypingActivityPing = now
            try? "on\n".write(toFile: statePath, atomically: true, encoding: .utf8)
            try? "\(Int(now))\n".write(toFile: actPath, atomically: true, encoding: .utf8)
            if let pidStr = try? String(contentsOfFile: pidPath, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               let pid = Int32(pidStr), pid > 0 {
                kill(pid, SIGUSR1)
            }
            return
        }

        if now - lastTypingActivityPing >= 2.0 {
            lastTypingActivityPing = now
            try? "\(Int(now))\n".write(toFile: actPath, atomically: true, encoding: .utf8)
        }
    }

    override func loadView() {
        // Pure #000000 surface with subtle #0b2f35 hairline frame matching BatteryWidget
        let root = NSView()
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.layer?.borderColor = NSColor(srgbRed: 11/255.0, green: 47/255.0, blue: 53/255.0, alpha: 1.0).cgColor
        root.layer?.borderWidth = 1.0
        self.view = root
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupWebView()
        setupPTYCallbacks()
    }

    private func setupWebView() {
        let contentController = WKUserContentController()
        contentController.add(self, name: "pty")

        let initScript = WKUserScript(
            source: "window.__INITIAL_FONT_SIZE = \(WidgetSettings.shared.fontSize);",
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(initScript)

        let config = WKWebViewConfiguration()
        config.userContentController = contentController

        webView = DropEnabledWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        webView.translatesAutoresizingMaskIntoConstraints = false

        webView.onActivateRequest = { [weak self] in
            self?.onRequestFocusWindow?()
        }
        webView.onFilesDropped = { [weak self] urls in
            self?.insertDroppedFiles(urls)
        }
        webView.onDragWindowStart = { [weak self] event in
            guard let self = self, let win = self.view.window else { return }
            win.performDrag(with: event)
            self.onWindowMoved?()
        }
        webView.onRightClick = { [weak self] event, view in
            self?.showContextMenu(event: event, in: view)
        }

        view.addSubview(webView)

        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        loadTerminalHTML()
    }

    private func loadTerminalHTML() {
        let webDir: URL
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("web", isDirectory: true),
           FileManager.default.fileExists(atPath: resURL.appendingPathComponent("index.html").path) {
            webDir = resURL
        } else {
            webDir = URL(fileURLWithPath: "\(NSHomeDirectory())/AntigravityWidget/web", isDirectory: true)
        }
        let indexURL = webDir.appendingPathComponent("index.html")
        webView.loadFileURL(indexURL, allowingReadAccessTo: webDir)
    }

    private func setupPTYCallbacks() {
        pty.onOutput = { [weak self] data in
            guard let self = self else { return }
            let b64 = data.base64EncodedString()
            self.webView.evaluateJavaScript("window.__ptyOutput('\(b64)')", completionHandler: nil)
            if WidgetSettings.shared.autoScrollTopOfReply && self.turnTrackingActive {
                self.scheduleAutoScrollCheck()
            }
        }

        pty.onExit = { [weak self] code in
            guard let self = self else { return }
            self.awaitingRestartEnter = true
            let msg = "\r\n\u{001B}[38;2;0;238;255m[AgyAssistant session ended (exit \(code)) — press Enter to restart]\u{001B}[0m\r\n"
            let b64 = Data(msg.utf8).base64EncodedString()
            self.webView.evaluateJavaScript("window.__ptyOutput('\(b64)')", completionHandler: nil)
        }
    }

    func startSession(continueConversation: Bool) {
        awaitingRestartEnter = false
        stateLock.withLock {
            _mayBeInCopyMode = false
            _turnTrackingActive = false
            _sawBusyThisTurn = false
            _userManuallyScrolledThisTurn = false
            _lastPromptFingerprint = ""
        }
        if webReady {
            webView.evaluateJavaScript("window.__resetTerminal()", completionHandler: nil)
            pty.start(cols: lastCols, rows: lastRows, continueConversation: continueConversation, attachExisting: false)
            focusTerminal()
        }
    }

    func toggleAssistantMode() {
        // Send F2 (SS3 Q) into tmux to flip between the two faces (Antigravity <-> Gemini)
        pty.write("\u{001B}OQ")
    }

    func setFontSize(_ size: Int) {
        let clamped = min(max(size, 10), 20)
        WidgetSettings.shared.fontSize = clamped
        webView.evaluateJavaScript("window.__setFontSize(\(clamped))", completionHandler: nil)
        onFontSizeChanged?(clamped)
    }

    func focusTerminal() {
        view.window?.makeFirstResponder(webView)
        webView.evaluateJavaScript("window.__focusTerminal()", completionHandler: nil)
    }

    func refitTerminal() {
        webView.evaluateJavaScript("window.__fitTerminal()", completionHandler: nil)
    }

    func shutdown() {
        pty.terminate()
    }

    // MARK: - Copy / Paste / Context Menu (Never Deselects)

    func copySelection() {
        webView.evaluateJavaScript("window.__getSelection ? window.__getSelection() : ''") { [weak self] result, _ in
            guard let self = self else { return }
            if let text = result as? String, !text.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
                return
            }
            self.copyTmuxSelectionWithoutClearing()
        }
    }

    private func copyTmuxSelectionWithoutClearing() {
        tmuxQueue.async { [weak self] in
            guard let self = self else { return }
            guard let status = self.runTmux(["display-message", "-t", self.chatPaneTarget, "-p", "#{pane_in_mode}|#{selection_present}"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            let parts = status.split(separator: "|")
            if parts.count == 2, parts[0] == "1", parts[1] == "1" {
                _ = self.runTmux(["send-keys", "-t", self.chatPaneTarget, "-X", "copy-pipe-no-clear", "pbcopy"])
            }
        }
    }

    func pasteClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        // If tmux is in copy-mode (selected text or scrolled up), exit copy-mode first so paste goes into the prompt
        _ = exitCopyModeIfNeededSync(forceCheck: true)
        let b64 = Data(text.utf8).base64EncodedString()
        webView.evaluateJavaScript("window.__pasteText('\(b64)')", completionHandler: nil)
        focusTerminal()
    }

    func selectAll() {
        webView.evaluateJavaScript("window.__selectAll && window.__selectAll()", completionHandler: nil)
    }

    func scrollToTopOfLatestReply(force: Bool = true) {
        tmuxQueue.async { [weak self] in
            self?.checkAndAlignReplyTop(force: force)
        }
    }

    func scrollToBottom() {
        tmuxQueue.async { [weak self] in
            guard let self = self else { return }
            _ = self.runTmux(["copy-mode", "-q", "-t", self.chatPaneTarget])
            _ = self.runTmux(["select-pane", "-t", self.chatPaneTarget])
            self.mayBeInCopyMode = false
        }
    }

    private func showContextMenu(event: NSEvent, in targetView: NSView) {
        let menu = NSMenu()
        menu.appearance = NSAppearance(named: .darkAqua)

        let copyItem = NSMenuItem(title: "Copy", action: #selector(contextCopy), keyEquivalent: "c")
        copyItem.target = self
        menu.addItem(copyItem)

        let pasteItem = NSMenuItem(title: "Paste", action: #selector(contextPaste), keyEquivalent: "v")
        pasteItem.target = self
        menu.addItem(pasteItem)

        menu.addItem(.separator())

        let topItem = NSMenuItem(title: "Scroll to Top of Last Reply", action: #selector(contextScrollToTopOfReply), keyEquivalent: "")
        topItem.target = self
        menu.addItem(topItem)

        let bottomItem = NSMenuItem(title: "Scroll to Bottom (Prompt)", action: #selector(contextScrollToBottom), keyEquivalent: "")
        bottomItem.target = self
        menu.addItem(bottomItem)

        NSMenu.popUpContextMenu(menu, with: event, for: targetView)
    }

    @objc private func contextCopy() { copySelection() }
    @objc private func contextPaste() { pasteClipboard() }
    @objc private func contextScrollToTopOfReply() { scrollToTopOfLatestReply(force: true) }
    @objc private func contextScrollToBottom() { scrollToBottom() }

    private func insertDroppedFiles(_ urls: [URL]) {
        _ = exitCopyModeIfNeededSync(forceCheck: true)
        let escaped = urls.map { url -> String in
            let p = url.path
            if p.rangeOfCharacter(from: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "'\"\\()&;<>|*?[]$`"))) != nil {
                return "'" + p.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            return p
        }.joined(separator: " ") + " "

        pty.write(escaped)
        onRequestFocusWindow?()
        focusTerminal()
    }

    // MARK: - Tmux Helpers & Auto-Scroll to Top of Reply

    @discardableResult
    private func runTmux(_ args: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: tmuxBin)
        proc.arguments = ["-L", tmuxSocket] + args
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    private func exitCopyModeIfNeededSync(forceCheck: Bool = false) -> Bool {
        if !forceCheck && !mayBeInCopyMode {
            return false
        }
        guard let mode = runTmux(["display-message", "-t", chatPaneTarget, "-p", "#{pane_in_mode}"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) else {
            mayBeInCopyMode = false
            return false
        }
        if mode == "1" {
            _ = runTmux(["copy-mode", "-q", "-t", chatPaneTarget])
            _ = runTmux(["select-pane", "-t", chatPaneTarget])
            mayBeInCopyMode = false
            return true
        }
        mayBeInCopyMode = false
        return false
    }

    private struct SGRMouseEvent {
        let button: Int
        let col: Int
        let row: Int
        let isRelease: Bool
    }

    private func parseSGRMouseEvent(_ data: String) -> SGRMouseEvent? {
        guard data.hasPrefix("\u{001B}[<"),
              let last = data.last,
              last == "M" || last == "m" else { return nil }
        let body = data.dropFirst(3).dropLast()
        let parts = body.split(separator: ";")
        guard parts.count == 3,
              let btn = Int(parts[0]),
              let col = Int(parts[1]),
              let row = Int(parts[2]) else { return nil }
        return SGRMouseEvent(button: btn, col: col, row: row, isRelease: last == "m")
    }

    private func positionPromptCursor(termCol: Int, termRow: Int, allowSecondPass: Bool = true) {
        guard let metaRaw = runTmux([
            "display-message", "-t", chatPaneTarget, "-p",
            "#{pane_in_mode}|#{pane_top}|#{pane_left}|#{pane_height}|#{pane_width}|#{cursor_x}|#{cursor_y}|#{selection_present}"
        ])?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }

        let parts = metaRaw.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 8 else { return }

        let inMode = (parts[0] == "1")
        let paneTop = Int(parts[1]) ?? 0
        let paneLeft = Int(parts[2]) ?? 0
        let paneHeight = Int(parts[3]) ?? 40
        let paneWidth = Int(parts[4]) ?? 78
        let cursorX = Int(parts[5]) ?? 0
        let cursorY = Int(parts[6]) ?? 0
        let selectionPresent = (parts[7] == "1")

        // Never jump cursor while scrolling history or selecting text
        if inMode || selectionPresent { return }

        let paneCol = (termCol - 1) - paneLeft
        let paneRow = (termRow - 1) - paneTop
        guard paneRow >= 0, paneRow < paneHeight, paneCol >= 0, paneCol < paneWidth else { return }

        guard let captured = runTmux(["capture-pane", "-t", chatPaneTarget, "-p"]) else { return }
        var lines = captured.components(separatedBy: "\n")
        if lines.last == "" && lines.count > paneHeight {
            lines.removeLast()
        }
        guard lines.count >= paneHeight else { return }

        // Locate the bottom prompt box framed by two horizontal rules
        let scanStart = max(0, lines.count - 16)
        var ruleRows: [Int] = []
        for idx in scanStart..<lines.count {
            if isHorizontalRule(lines[idx], minCount: 24) {
                ruleRows.append(idx)
            }
        }
        guard ruleRows.count >= 2 else { return }
        let topRuleRow = ruleRows[ruleRows.count - 2]
        let bottomRuleRow = ruleRows[ruleRows.count - 1]

        // Only act when both the click and the active cursor are inside the prompt box
        guard paneRow > topRuleRow, paneRow < bottomRuleRow,
              cursorY > topRuleRow, cursorY < bottomRuleRow else { return }

        let promptStartRow = topRuleRow + 1
        let promptEndRow = bottomRuleRow - 1

        func prefixWidth(for row: Int) -> Int {
            let line = lines[row]
            if row == promptStartRow {
                if line.hasPrefix("> ") || line.hasPrefix("❯ ") { return 2 }
                if line.hasPrefix(">") || line.hasPrefix("❯") { return 2 }
                return 0
            }
            return line.hasPrefix("  ") ? 2 : 0
        }

        func textEndCol(for row: Int) -> Int {
            let line = lines[row]
            let trimmed = line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            let pfx = prefixWidth(for: row)
            var endCol = max(pfx, trimmed.count)
            if row == cursorY {
                endCol = max(endCol, cursorX)
            }
            return min(paneWidth, endCol)
        }

        // Find the last non-empty prompt row (or cursor row) so clicking below text snaps to end
        var lastActiveRow = promptStartRow
        for r in promptStartRow...promptEndRow {
            let pfx = prefixWidth(for: r)
            if textEndCol(for: r) > pfx || r == cursorY {
                lastActiveRow = r
            }
        }

        let targetRow = min(paneRow, lastActiveRow)
        let targetPrefix = prefixWidth(for: targetRow)
        let targetMaxCol = textEndCol(for: targetRow)
        let targetCol = max(targetPrefix, min(paneCol, targetMaxCol))

        var charDelta = 0
        if targetRow == cursorY {
            charDelta = targetCol - cursorX
        } else {
            // Compute linear character offset across wrapped prompt lines
            func linearOffset(row: Int, col: Int) -> Int {
                var total = 0
                for r in promptStartRow..<row {
                    let pfx = prefixWidth(for: r)
                    let endC = textEndCol(for: r)
                    // +1 accounts for the space/newline wrap boundary between visual rows
                    total += max(0, endC - pfx) + 1
                }
                let pfx = prefixWidth(for: row)
                total += max(0, col - pfx)
                return total
            }
            charDelta = linearOffset(row: targetRow, col: targetCol) - linearOffset(row: cursorY, col: cursorX)
        }

        if charDelta == 0 { return }

        let arrow = charDelta < 0 ? "\u{001B}[D" : "\u{001B}[C"
        let steps = min(abs(charDelta), 400)
        pty.write(String(repeating: arrow, count: steps))

        // Second-pass closed-loop correction for multi-line wrapped sentences
        if allowSecondPass && targetRow != cursorY {
            tmuxQueue.asyncAfter(deadline: .now() + .milliseconds(35)) { [weak self] in
                self?.positionPromptCursor(termCol: termCol, termRow: termRow, allowSecondPass: false)
            }
        }
    }

    private func isMouseEscapeSequence(_ data: String) -> (isMouse: Bool, isWheel: Bool) {
        // SGR mouse: ESC [ < btn ; x ; y (M|m)
        if data.hasPrefix("\u{001B}[<") {
            let isWheel = data.hasPrefix("\u{001B}[<64;") || data.hasPrefix("\u{001B}[<65;")
            return (true, isWheel)
        }
        // X10 / UTF-8 mouse: ESC [ M cb cx cy
        if data.hasPrefix("\u{001B}[M"), data.utf8.count >= 4 {
            let bytes = Array(data.utf8)
            let cb = bytes[3]
            let isWheel = (cb == 96 || cb == 97)
            return (true, isWheel)
        }
        return (false, false)
    }

    private func scheduleAutoScrollCheck() {
        let shouldSchedule: Bool = stateLock.withLock {
            if _scrollCheckScheduled { return false }
            _scrollCheckScheduled = true
            return true
        }
        guard shouldSchedule else { return }

        tmuxQueue.asyncAfter(deadline: .now() + .milliseconds(220)) { [weak self] in
            guard let self = self else { return }
            self.stateLock.withLock { self._scrollCheckScheduled = false }
            self.checkAndAlignReplyTop(force: false)
        }
    }

    private func scheduleFinalSettleCheck() {
        let shouldSchedule: Bool = stateLock.withLock {
            if _finalSettleScheduled { return false }
            _finalSettleScheduled = true
            return true
        }
        guard shouldSchedule else { return }

        tmuxQueue.asyncAfter(deadline: .now() + .milliseconds(380)) { [weak self] in
            guard let self = self else { return }
            self.stateLock.withLock { self._finalSettleScheduled = false }
            self.checkAndAlignReplyTop(force: false, isFinalSettle: true)
        }
    }

    private func checkAndAlignReplyTop(force: Bool, isFinalSettle: Bool = false) {
        if !force && !WidgetSettings.shared.autoScrollTopOfReply { return }

        guard let metaRaw = runTmux([
            "display-message", "-t", chatPaneTarget, "-p",
            "#{pane_in_mode}|#{selection_present}|#{history_size}|#{scroll_position}|#{pane_height}|#{alternate_on}"
        ])?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }

        let parts = metaRaw.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 6 else { return }

        let inMode = (parts[0] == "1")
        let selectionPresent = (parts[1] == "1")
        let historySize = Int(parts[2]) ?? 0
        let currentScroll = Int(parts[3]) ?? 0
        let paneHeight = Int(parts[4]) ?? 40
        let alternateOn = (parts[5] == "1")

        mayBeInCopyMode = inMode

        // Never fight fullscreen apps or active text selection
        if alternateOn || selectionPresent { return }

        guard let captured = runTmux(["capture-pane", "-t", chatPaneTarget, "-p", "-S", "-1500"]) else { return }
        var lines = captured.components(separatedBy: "\n")
        if lines.last == "" && lines.count > paneHeight {
            lines.removeLast()
        }
        guard lines.count >= paneHeight, paneHeight > 4 else { return }

        guard let analysis = analyzeChatBuffer(lines: lines) else {
            // Still no reply text yet (maybe still thinking/running tools)
            let timedOut: Bool = stateLock.withLock {
                !_sawBusyThisTurn && Date().timeIntervalSince(_turnTrackingStartedAt) > 15.0
            }
            if timedOut && !force {
                turnTrackingActive = false
            }
            return
        }

        let isNewPrompt: Bool = stateLock.withLock {
            if !analysis.promptFingerprint.isEmpty && analysis.promptFingerprint != _lastPromptFingerprint {
                _lastPromptFingerprint = analysis.promptFingerprint
                _userManuallyScrolledThisTurn = false
                return true
            }
            return false
        }

        if analysis.isBusy {
            stateLock.withLock {
                _sawBusyThisTurn = true
                _turnTrackingActive = true
            }
        }

        if !force && !isNewPrompt && userManuallyScrolledThisTurn {
            return
        }

        if let replyStart = analysis.replyStartLine {
            let topVisibleAtBottom = lines.count - paneHeight
            let linesAboveTop = topVisibleAtBottom - replyStart

            if linesAboveTop > 0 && historySize > 0 {
                // Leave 1 line of breathing room above the start of the message when possible
                let desiredScroll = min(historySize, linesAboveTop + 1)
                if !inMode {
                    _ = runTmux(["copy-mode", "-eH", "-t", chatPaneTarget])
                    _ = runTmux(["send-keys", "-t", chatPaneTarget, "-X", "-N", "\(desiredScroll)", "scroll-up"])
                    mayBeInCopyMode = true
                } else if desiredScroll > currentScroll {
                    let delta = desiredScroll - currentScroll
                    _ = runTmux(["send-keys", "-t", chatPaneTarget, "-X", "-N", "\(delta)", "scroll-up"])
                    mayBeInCopyMode = true
                } else if desiredScroll < currentScroll {
                    let delta = currentScroll - desiredScroll
                    _ = runTmux(["send-keys", "-t", chatPaneTarget, "-X", "-N", "\(delta)", "scroll-down"])
                    mayBeInCopyMode = (desiredScroll > 0)
                }
            }
        }

        // Stop polling once the assistant finishes and we've completed the final settle alignment
        if !force && !analysis.isBusy {
            let shouldFinish: Bool = stateLock.withLock {
                if _sawBusyThisTurn {
                    if isFinalSettle {
                        _sawBusyThisTurn = false
                        _turnTrackingActive = false
                        return false
                    }
                    return true
                }
                if Date().timeIntervalSince(_turnTrackingStartedAt) > 12.0 {
                    _turnTrackingActive = false
                }
                return false
            }
            if shouldFinish {
                scheduleFinalSettleCheck()
            }
        }
    }

    private struct ChatBufferAnalysis {
        let replyStartLine: Int?
        let promptFingerprint: String
        let isBusy: Bool
    }

    private func isHorizontalRule(_ line: String, minCount: Int) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= minCount else { return false }
        let ruleChars = CharacterSet(charactersIn: "─━═—-")
        let matching = trimmed.unicodeScalars.filter { ruleChars.contains($0) }.count
        return matching * 10 >= trimmed.unicodeScalars.count * 9
    }

    private func startsWithSpinner(_ trimmed: String) -> Bool {
        guard let first = trimmed.unicodeScalars.first else { return false }
        // Braille patterns U+2800..U+28FF used by CLI spinners (⣾⣽⣻⢿⡿⣟⣯⣷⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏)
        return first.value >= 0x2800 && first.value <= 0x28FF
    }

    private func isActionOrStatusLine(_ line: String) -> Bool {
        let leadingSpaces = line.prefix(while: { $0 == " " }).count
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return false }
        if startsWithSpinner(trimmed) { return true }
        // agy's own thought/tool summary lines sit at column 0 and start with ○ / ● / …
        if leadingSpaces == 0 {
            let prefixes = ["○ ", "● ", "… "]
            for p in prefixes {
                if trimmed.hasPrefix(p) { return true }
            }
        }
        return false
    }

    private func analyzeChatBuffer(lines: [String]) -> ChatBufferAnalysis? {
        guard !lines.isEmpty else { return nil }

        // 1. Locate bottom input box (pair of full-width rules near the bottom of the pane)
        let bottomScanStart = max(0, lines.count - 14)
        var bottomRuleIndices: [Int] = []
        for idx in bottomScanStart..<lines.count {
            if isHorizontalRule(lines[idx], minCount: 24) {
                bottomRuleIndices.append(idx)
            }
        }

        let contentEnd: Int
        if bottomRuleIndices.count >= 2 {
            // The upper rule of the bottom prompt box
            contentEnd = max(0, bottomRuleIndices[bottomRuleIndices.count - 2] - 1)
        } else if let lastRule = bottomRuleIndices.last, lastRule >= lines.count - 6 {
            contentEnd = max(0, lastRule - 1)
        } else {
            contentEnd = lines.count - 1
        }

        // 2. Detect whether the assistant is currently working/streaming
        var isBusy = false
        let footerStart = max(0, contentEnd - 2)
        for idx in footerStart..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.lowercased().contains("esc to cancel") || startsWithSpinner(trimmed) {
                isBusy = true
                break
            }
        }

        // 3. Find the latest user prompt line in agy: horizontal rule followed by "> <prompt>"
        var promptLine: Int?
        var idx = contentEnd
        while idx >= 1 {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            if leadingSpaces <= 2 && trimmed.hasPrefix("> ") && trimmed.count > 2 {
                // Verify a horizontal rule immediately precedes it (skipping at most 1 blank line)
                var prev = idx - 1
                while prev >= 0 && idx - prev <= 2 && lines[prev].trimmingCharacters(in: .whitespaces).isEmpty {
                    prev -= 1
                }
                if prev >= 0 && isHorizontalRule(lines[prev], minCount: 20) {
                    promptLine = idx
                    break
                }
            }
            idx -= 1
        }

        // Fallback for Gemini CLI (responses start with "✦ ")
        if promptLine == nil {
            var gIdx = contentEnd
            while gIdx >= 0 {
                let trimmed = lines[gIdx].trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("✦ ") {
                    let fp = "gemini:\(gIdx):\(trimmed.prefix(40))"
                    return ChatBufferAnalysis(replyStartLine: gIdx, promptFingerprint: fp, isBusy: isBusy)
                }
                gIdx -= 1
            }
            return nil
        }

        guard let pLine = promptLine else { return nil }
        let nextLineSnippet = (pLine + 1 <= contentEnd) ? lines[pLine + 1].trimmingCharacters(in: .whitespaces).prefix(40) : ""
        let fingerprint = "\(lines[pLine].trimmingCharacters(in: .whitespaces).prefix(80))|\(nextLineSnippet)"

        // 4. Advance past wrapped user prompt lines until first blank line or status marker
        var scanStart = pLine + 1
        while scanStart <= contentEnd {
            let line = lines[scanStart]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || isActionOrStatusLine(line) {
                break
            }
            scanStart += 1
        }

        // 5. Find the last thought/action status line (○ / ● / …) between prompt and contentEnd
        var lastStatusIdx: Int?
        var firstNonEmptyAfterPrompt: Int?
        if scanStart <= contentEnd {
            for i in scanStart...contentEnd {
                let line = lines[i]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }
                if isActionOrStatusLine(line) {
                    lastStatusIdx = i
                } else if firstNonEmptyAfterPrompt == nil {
                    firstNonEmptyAfterPrompt = i
                }
            }
        }

        // The assistant's answer begins at the first non-empty, non-status line after the last status block
        var replyStart: Int?
        if let statusEnd = lastStatusIdx {
            var j = statusEnd + 1
            while j <= contentEnd {
                let line = lines[j]
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty && !isActionOrStatusLine(line) {
                    replyStart = j
                    break
                }
                j += 1
            }
        } else {
            replyStart = firstNonEmptyAfterPrompt
        }

        return ChatBufferAnalysis(replyStartLine: replyStart, promptFingerprint: fingerprint, isBusy: isBusy)
    }

    // MARK: - WKScriptMessageHandler

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "ready":
            webReady = true
            let cols = body["cols"] as? Int ?? 106
            let rows = body["rows"] as? Int ?? 54
            lastCols = cols
            lastRows = rows
            stateLock.withLock {
                _turnTrackingActive = true
                _turnTrackingStartedAt = Date()
            }
            pty.start(cols: cols, rows: rows, continueConversation: false, attachExisting: true)

        case "input":
            guard let data = body["data"] as? String else { return }
            if awaitingRestartEnter {
                if data.contains("\r") || data.contains("\n") {
                    startSession(continueConversation: false)
                }
                return
            }

            let mouseInfo = isMouseEscapeSequence(data)
            if !mouseInfo.isMouse {
                recordUserTypingActivity()
            }
            if mouseInfo.isMouse {
                mayBeInCopyMode = true
                if mouseInfo.isWheel {
                    userManuallyScrolledThisTurn = true
                }

                // Detect clean single-click (down+up on same cell) inside the prompt box to reposition cursor
                var clickToPosition: (col: Int, row: Int)?
                if let sgr = parseSGRMouseEvent(data), sgr.button == 0 {
                    let now = Date()
                    if !sgr.isRelease {
                        stateLock.withLock {
                            _lastLeftMouseDown = (sgr.col, sgr.row, now)
                        }
                    } else {
                        clickToPosition = stateLock.withLock {
                            defer { _lastLeftMouseDown = nil }
                            guard let down = _lastLeftMouseDown,
                                  down.col == sgr.col,
                                  down.row == sgr.row,
                                  now.timeIntervalSince(down.time) < 0.6 else {
                                return nil
                            }
                            // Ignore rapid second click of a double-click so word selection isn't disturbed
                            if now.timeIntervalSince(_lastSingleClickTime) < 0.32 {
                                _lastSingleClickTime = now
                                return nil
                            }
                            _lastSingleClickTime = now
                            return (sgr.col, sgr.row)
                        }
                    }
                }

                pty.write(data)

                if let click = clickToPosition {
                    tmuxQueue.asyncAfter(deadline: .now() + .milliseconds(20)) { [weak self] in
                        self?.positionPromptCursor(termCol: click.col, termRow: click.row)
                    }
                }
                return
            }

            // Allow PageUp/PageDown to scroll tmux copy-mode naturally
            let isPageScrollKey = (data == "\u{001B}[5~" || data == "\u{001B}[6~")
            if !isPageScrollKey {
                if data.contains("\r") || data.contains("\n") {
                    stateLock.withLock {
                        _turnTrackingActive = true
                        _turnTrackingStartedAt = Date()
                        _sawBusyThisTurn = false
                        _userManuallyScrolledThisTurn = false
                    }
                }
                if mayBeInCopyMode {
                    let exited = exitCopyModeIfNeededSync()
                    if exited && data == "\u{001B}" {
                        // Bare Escape simply clears selection / exits copy-mode without interrupting agy
                        return
                    }
                }
            }

            pty.write(data)

        case "binary":
            guard let b64 = body["base64"] as? String,
                  let raw = Data(base64Encoded: b64) else { return }
            pty.write(raw)

        case "resize":
            let cols = body["cols"] as? Int ?? lastCols
            let rows = body["rows"] as? Int ?? lastRows
            lastCols = cols
            lastRows = rows
            pty.resize(cols: cols, rows: rows)

        case "copy":
            if let text = body["text"] as? String, !text.isEmpty {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
            } else {
                copyTmuxSelectionWithoutClearing()
            }

        case "paste":
            pasteClipboard()

        case "openUrl":
            if let urlStr = body["url"] as? String, let url = URL(string: urlStr) {
                NSWorkspace.shared.open(url)
            }

        case "focus":
            onRequestFocusWindow?()

        case "fontDelta":
            let delta = body["delta"] as? Int ?? 0
            if delta == 0 {
                setFontSize(13)
            } else {
                setFontSize(WidgetSettings.shared.fontSize + delta)
            }

        default:
            break
        }
    }
}
