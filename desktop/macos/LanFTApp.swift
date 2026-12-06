import AppKit
import WebKit

private let localAppURL = URL(string: "http://127.0.0.1:53318/")!

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate {
    private var window: NSWindow!
    private var webView: WKWebView!
    private var agentProcess: Process?
    private var agentLogHandle: FileHandle?
    private var loadedApplication = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenu()
        createWindow()
        showLoading(message: "正在启动局域网传输服务…")
        startAgent()
        waitForAgent(attempt: 0)

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopAgent()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func configureMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 LanFT", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "隐藏 LanFT", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "退出 LanFT", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func createWindow() {
        let configuration = WKWebViewConfiguration()
        // The desktop shell always renders the Web UI bundled with the current
        // agent build. A non-persistent store prevents an older CSS/JS response
        // from surviving an app upgrade and making macOS look different from
        // the browser version.
        configuration.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1040, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "LanFT"
        window.minSize = NSSize(width: 760, height: 560)
        window.contentView = webView
        window.delegate = self
        window.center()
    }

    private func startAgent() {
        guard let executableURL = resolveAgentExecutable() else {
            showFailure(
                title: "找不到 LanFT Agent",
                detail: "应用包内缺少 lanft-agent。请使用 desktop/scripts/build-macos.sh 构建完整应用。"
            )
            return
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["-no-open"]

        do {
            let logURL = try prepareLogFile()
            let handle = try FileHandle(forWritingTo: logURL)
            try handle.seekToEnd()
            process.standardOutput = handle
            process.standardError = handle
            agentLogHandle = handle
        } catch {
            // Logging must never prevent the transfer service from starting.
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        process.terminationHandler = { [weak self] task in
            DispatchQueue.main.async {
                guard let self, !self.loadedApplication else { return }
                self.showFailure(
                    title: "传输服务启动失败",
                    detail: "lanft-agent 已退出（状态码 \(task.terminationStatus)）。日志位于 ~/Library/Logs/LanFT/agent.log。"
                )
            }
        }

        do {
            try process.run()
            agentProcess = process
        } catch {
            showFailure(title: "无法启动传输服务", detail: error.localizedDescription)
        }
    }

    private func resolveAgentExecutable() -> URL? {
        if let customPath = ProcessInfo.processInfo.environment["LANFT_AGENT_PATH"], !customPath.isEmpty {
            let url = URL(fileURLWithPath: customPath)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }

        if let bundled = Bundle.main.url(forResource: "lanft-agent", withExtension: nil),
           FileManager.default.isExecutableFile(atPath: bundled.path) {
            return bundled
        }

        let currentDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let developmentCandidates = [
            currentDirectory.appendingPathComponent("agent/lanft"),
            currentDirectory.appendingPathComponent("../agent/lanft").standardizedFileURL
        ]
        return developmentCandidates.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    private func prepareLogFile() throws -> URL {
        let logDirectory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/LanFT", isDirectory: true)
        try FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
        let logURL = logDirectory.appendingPathComponent("agent.log")
        if !FileManager.default.fileExists(atPath: logURL.path) {
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
        }
        return logURL
    }

    private func waitForAgent(attempt: Int) {
        guard !loadedApplication else { return }
        guard attempt < 80 else {
            showFailure(
                title: "连接本机服务超时",
                detail: "请检查 53318 端口是否被占用。日志位于 ~/Library/Logs/LanFT/agent.log。"
            )
            return
        }

        var request = URLRequest(url: localAppURL.appendingPathComponent("api/state"))
        request.timeoutInterval = 1
        URLSession.shared.dataTask(with: request) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                guard let self, !self.loadedApplication else { return }
                if let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 {
                    self.loadedApplication = true
                    var appRequest = URLRequest(url: localAppURL)
                    appRequest.cachePolicy = .reloadIgnoringLocalCacheData
                    self.webView.load(appRequest)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    self.waitForAgent(attempt: attempt + 1)
                }
            }
        }.resume()
    }

    private func stopAgent() {
        guard let process = agentProcess, process.isRunning else {
            try? agentLogHandle?.close()
            return
        }
        process.terminate()
        process.waitUntilExit()
        try? agentLogHandle?.close()
    }

    private func showLoading(message: String) {
        webView.loadHTMLString(statusPage(title: "LanFT", detail: message, failed: false), baseURL: nil)
    }

    private func showFailure(title: String, detail: String) {
        webView.loadHTMLString(statusPage(title: title, detail: detail, failed: true), baseURL: nil)
    }

    private func statusPage(title: String, detail: String, failed: Bool) -> String {
        let safeTitle = htmlEscape(title)
        let safeDetail = htmlEscape(detail)
        let symbol = failed ? "!" : ""
        let symbolClass = failed ? "mark failed" : "mark"
        return """
        <!doctype html>
        <html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
        <style>
        :root { color-scheme: dark; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
        * { box-sizing: border-box; }
        body { margin: 0; min-height: 100vh; display: grid; place-items: center; color: #e8eef7;
          background: radial-gradient(900px 500px at 10% -10%, rgba(61,214,198,.18), transparent 55%),
          radial-gradient(800px 480px at 100% 0%, rgba(91,140,255,.2), transparent 50%), #0f1419; }
        main { width: min(440px, calc(100% - 48px)); padding: 32px; text-align: center; border-radius: 20px;
          border: 1px solid rgba(255,255,255,.1); background: rgba(255,255,255,.06); }
        .brand { font-size: 28px; font-weight: 750; background: linear-gradient(120deg,#3dd6c6,#5b8cff);
          -webkit-background-clip: text; color: transparent; }
        .mark { width: 28px; height: 28px; margin: 26px auto; border-radius: 50%; border: 3px solid rgba(255,255,255,.16);
          border-top-color: #3dd6c6; animation: spin .8s linear infinite; }
        .mark.failed { display: grid; place-items: center; border: 0; background: #ff6b7a; color: #1b1114;
          font-weight: 800; animation: none; }
        h1 { font-size: 18px; margin: 0 0 10px; } p { margin: 0; color: #8b9bb4; line-height: 1.55; font-size: 14px; }
        @keyframes spin { to { transform: rotate(360deg); } }
        </style></head><body><main><div class="brand">LanFT</div><div class="\(symbolClass)">\(symbol)</div>
        <h1>\(safeTitle)</h1><p>\(safeDetail)</p></main></body></html>
        """
    }

    private func htmlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        if url.scheme == "about" || (url.host == "127.0.0.1" && url.port == 53318) {
            decisionHandler(.allow)
            return
        }
        if navigationAction.navigationType == .linkActivated {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.title = parameters.allowsDirectories ? "选择文件夹" : "选择要发送的文件"
        panel.prompt = "选择"
        panel.canChooseFiles = true
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.resolvesAliases = true

        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
