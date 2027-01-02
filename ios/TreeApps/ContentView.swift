import SafariServices
import SwiftUI
import WebKit

/// The shell's colours. The green bar is the same in light and dark; the rest follows the phone's
/// dark mode setting (Settings > Display & Brightness).
let wtGreen = Color(red: 0x25 / 255, green: 0x42 / 255, blue: 0x2D / 255)
let wtGold = Color(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255)
/// The page behind everything: WikiTree's tan, or a near black in dark mode.
let wtTan = Color(UIColor.wtTan)
/// Green text, stars, links and buttons: WikiTree green, or a light green that reads on dark.
let wtAccent = Color.adaptive(light: 0x25422D, dark: 0x8CC79B)
/// Behind white text on a filled button.
let wtButton = Color.adaptive(light: 0x25422D, dark: 0x2F6B43)

extension UIColor {
    static let wtTan = adaptive(light: 0xF7F6F0, dark: 0x141714)

    /// One colour in light mode and another in dark mode, from 0xRRGGBB values.
    static func adaptive(light: UInt32, dark: UInt32) -> UIColor {
        func ui(_ rgb: UInt32) -> UIColor {
            UIColor(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
                    blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
        }
        return UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) }
    }
}

extension Color {
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor.adaptive(light: light, dark: dark))
    }
}

struct ContentView: View {
    @EnvironmentObject private var shell: ShellModel
    @StateObject private var watchlist = WatchlistStore()
    @State private var showingPeople = false
    @State private var showingLogin = false
    @State private var autoRotate = Rotation.auto
    @State private var showHint = false
    // Regular both ways: an iPad window at least about two thirds wide (split view follows it).
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass

    var body: some View {
        VStack(spacing: 0) {
            if shell.started { bar }
            if shell.loading {
                ProgressView().progressViewStyle(.linear).tint(wtAccent)
            }
            ZStack(alignment: .top) {
                WebViewHolder(webView: shell.webView)
                if !shell.started {
                    // The start screen after a fresh launch: nothing loads until a choice is made.
                    PeopleView(
                        store: shell.people,
                        watchlist: watchlist,
                        currentId: shell.personId,
                        currentView: shell.viewKey,
                        appTitle: { key in shell.apps.first { $0.key == key }?.title },
                        onPick: { id, view in shell.show(id: id, view: view.isEmpty ? shell.viewKey : view) },
                        apps: shell.apps.map { ($0.key, $0.title) },
                        start: PeopleView.Start(
                            apps: shell.apps.map { ($0.key, $0.title) },
                            onApp: { key in
                                shell.show(id: shell.personId.isEmpty ? shell.people.me?.id ?? "" : shell.personId, view: key)
                            },
                            backTo: shell.hasTreeApp ? shell.appTitle : nil,
                            onBack: { shell.resume() },
                            onLogOut: {
                                // The watchlist belongs to the member who is leaving, so it goes too.
                                watchlist.clear()
                                shell.logOut()
                            }
                        )
                    )
                }
                if showHint {
                    Label("This app's controls are hidden. Tap the sliders button or swipe down on the green bar to show them.",
                          systemImage: "slider.horizontal.3")
                        .font(.footnote)
                        .foregroundColor(.white)
                        .padding(10)
                        .background(Color.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                        .padding(8)
                        .transition(.opacity)
                        .onTapGesture { showHint = false }
                }
                if shell.failed { OfflineView(retry: shell.reload) }
            }
        }
        .background(wtGreen.ignoresSafeArea(edges: .top))
        .background(wtTan.ignoresSafeArea())
        .sheet(isPresented: $showingPeople) {
            PeopleView(
                store: shell.people,
                watchlist: watchlist,
                currentId: shell.personId,
                currentView: shell.viewKey,
                appTitle: { key in shell.apps.first { $0.key == key }?.title },
                onPick: { id, view in shell.show(id: id, view: view.isEmpty ? shell.viewKey : view) },
                apps: shell.apps.map { ($0.key, $0.title) }
            )
            // Not a wide chart: the landscape lock is let go while it is open (see [Rotation]).
            .onAppear { Rotation.pageOpened() }
            .onDisappear { Rotation.pageClosed() }
        }
        .sheet(isPresented: $showingLogin, onDismiss: { shell.reload() }) { LoginView() }
        .onAppear(perform: runQuickAction)
        .onReceive(NotificationCenter.default.publisher(for: QuickAction.chosen)) { _ in runQuickAction() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in collectPeople() }
        // Full screen, as on Android: on an iPad a sheet is a box floating over the app.
        .fullScreenCover(item: $shell.sheet) { item in
            PageSheet(url: item.url, listen: item.listen)
        }
        .onAppear { Rotation.apply(for: shell.started ? shell.viewKey : "") }
        // The start screen ("") is only locked sideways if the user chose that, whatever the last
        // chart was.
        .onChange(of: shell.started) { on in
            Rotation.apply(for: on ? shell.viewKey : "")
            // Home: the Tree App stays loaded underneath, so what it has loaded can be kept now.
            if !on { collectPeople() }
        }
        .onChange(of: shell.hasControls) { has in
            // Explain the hidden controls the first few times they are hidden.
            let shown = UserDefaults.standard.integer(forKey: "controlsHintCount")
            guard has, !shell.showControls, shown < 3 else { return }
            UserDefaults.standard.set(shown + 1, forKey: "controlsHintCount")
            withAnimation { showHint = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { withAnimation { showHint = false } }
        }
        .onChange(of: shell.viewKey) { key in if shell.started { Rotation.apply(for: key) } }
    }

    private func barIcon(_ symbol: String, _ label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    /// The slim bar that replaces the site header and the Tree App / ID form.
    private var bar: some View {
        HStack(spacing: 0) {
            // Retraces the charts shown, then the start screen, as Android's Back does.
            barIcon("chevron.backward", "Back") {
                showHint = false
                shell.goBack()
            }
            Menu {
                Picker("Tree App", selection: Binding(
                    get: { shell.viewKey },
                    set: { key in
                        if shell.personId.isEmpty {
                            shell.show(id: "", view: key)
                            askPerson()
                        } else {
                            shell.show(id: shell.personId, view: key)
                        }
                    }
                )) {
                    ForEach(shell.apps) { app in
                        Text(app.title).tag(app.key)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(shell.appTitle).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }

            // On an iPad the bar has room for Share, Print, Open in browser and Saved people, which
            // phones keep in the ⋮ menu.
            if widthClass == .regular && heightClass == .regular {
                barIcon("square.and.arrow.up", "Share this chart") { shell.shareChart() }
                barIcon("printer", "Print or save as PDF") { shell.printChart() }
                barIcon("safari", "Open this page in browser") { shell.openInBrowser() }
                barIcon("star", "Saved and recent people") { askPerson() }
            }

            Button {
                showHint = false
                shell.setControls(!shell.showControls)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundColor(shell.showControls ? wtGold : .white)
                    .padding(.horizontal, 12)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .opacity(shell.hasControls ? 1 : 0.35)
            .disabled(!shell.hasControls)
            .accessibilityLabel(shell.showControls ? String(localized: "Hide this app's controls") : String(localized: "Show this app's controls"))

            Button(action: askPerson) {
                Text(shell.personId.isEmpty ? String(localized: "Person") : shell.personId)
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: 170, maxHeight: .infinity)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Menu {
                if !shell.personId.isEmpty {
                    Button { shell.goHome() } label: { Label("Home", systemImage: "house") }
                }
                if !shell.loggedIn {
                    // The same native form as the start screen's button.
                    Button("Log in to WikiTree") { showingLogin = true }
                }
                Button("Reload") { shell.reload() }
                Button { shell.shareChart() } label: { Label("Share this chart", systemImage: "square.and.arrow.up") }
                Button { shell.printChart() } label: { Label("Print or save as PDF", systemImage: "printer") }
                Button { shell.openInBrowser() } label: {
                    Label("Open this page in browser", systemImage: "safari")
                }
                Button { askPerson() } label: { Label("Saved and recent people", systemImage: "star") }
                if !shell.personId.isEmpty {
                    Button("Open profile") { shell.openProfile() }
                    Button { shell.openProfile(listen: true) } label: {
                        Label("Listen to biography", systemImage: "speaker.wave.2")
                    }
                }
                Button(shell.showBars ? String(localized: "Hide WikiTree page bars") : String(localized: "Show WikiTree page bars")) {
                    shell.toggleBars()
                }
                if Rotation.isPhone {
                    Toggle("Landscape for wide charts", isOn: Binding(
                        get: { autoRotate },
                        set: { on in
                            autoRotate = on
                            Rotation.auto = on
                            Rotation.apply(for: shell.viewKey)
                        }
                    ))
                    HomeLandscapeToggle()
                }
                Button("Privacy policy") { shell.openPrivacyPolicy() }
                if shell.loggedIn {
                    Button("Log out of WikiTree") {
                        // The watchlist belongs to the member who is leaving, so it goes too.
                        watchlist.clear()
                        shell.logOut()
                    }
                }
                // Greyed out at the bottom, so testers can say which build they have, e.g. "Version 1.0 (583420)".
                Divider()
                AppVersion.label
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .padding(.horizontal, 14)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More")
        }
        .font(.subheadline)
        .foregroundColor(.white)
        .frame(height: 44)
        .background(wtGreen.ignoresSafeArea(edges: [.top, .horizontal]))
        // Swipe down on the bar to show the app's controls, up to hide them. High priority so a
        // swipe that starts on a button (Person, the app menu) doesn't also press it.
        .highPriorityGesture(DragGesture(minimumDistance: 12).onEnded { drag in
            guard shell.hasControls, abs(drag.translation.height) > abs(drag.translation.width) else { return }
            showHint = false
            shell.setControls(drag.translation.height > 0)
        })
    }

    private func askPerson() {
        collectPeople()
        showingPeople = true
    }

    /// Keep the people the Tree App on screen has loaded (ancestors, CC7 and so on), for the
    /// People screen's name suggestions (see "People the Tree Apps load" in shell.js).
    private func collectPeople() {
        // (logging out has just cleared what was kept for the member who is leaving)
        guard !shell.people.loggingOut else { return }
        shell.webView.evaluateJavaScript("window.__wtShellTakePeople ? __wtShellTakePeople() : null") { result, _ in
            guard let text = result as? String, let data = text.data(using: .utf8),
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
            watchlist.addSeen(list)
        }
    }

    /// Act on a home-screen quick action: open the chosen person, or the People screen.
    private func runQuickAction() {
        if let link = QuickAction.pendingLink {
            QuickAction.pendingLink = nil
            // (a profile opens over whatever is showing; a chart is under it all)
            if ShellModel.isTreeApps(link) { showingPeople = false }
            shell.open(link)
        }
        guard let item = QuickAction.pending else { return }
        QuickAction.pending = nil
        if item.type == QuickAction.person, let id = item.userInfo?["id"] as? String {
            showingPeople = false
            shell.closePages()
            shell.jump(id: id, view: item.userInfo?["view"] as? String ?? "")
        } else {
            if !shell.started { shell.start() }
            askPerson()
        }
    }
}

/// "Home screen in landscape", in the ⋮ menus of the start screen and the Tree Apps (phones only).
struct HomeLandscapeToggle: View {
    @AppStorage(Rotation.homeKey) private var on = false
    var body: some View {
        Toggle("Home screen in landscape", isOn: Binding(get: { on }, set: { on = $0; Rotation.home = $0 }))
    }
}

/// The web view sits in a plain view that SwiftUI sizes, not handed to SwiftUI itself: SwiftUI
/// would put its frame straight back when a whole-chart picture makes it taller (ChartCapture).
private struct WebViewHolder: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> UIView {
        let holder = UIView()
        webView.removeFromSuperview()
        webView.frame = holder.bounds
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(webView)
        return holder
    }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// A page full screen over the app (a profile, a source, a help page); closing it returns to where
/// the app was. wikitree.com pages open in the app's own web view, which shares the member's
/// WikiTree login; other sites open in a Safari view.
struct PageSheet: View {
    let url: URL
    /// Read the profile's biography aloud as soon as it opens.
    var listen = false
    /// Open Genie once the page has loaded, asking this ("" just opens it). See [Genie].
    var genie: String?
    /// With `genie`: "examples" or "ai" opens one of Genie's own help panels too.
    var genieHelp: String?
    var body: some View {
        Group {
            if url.host?.hasSuffix("wikitree.com") == true {
                WikiTreeSheet(url: url, listen: listen, genie: genie, genieHelp: genieHelp)
            } else {
                SafariSheet(url: url).ignoresSafeArea()
            }
        }
        // A wide chart's landscape lock is let go while the page is open (see [Rotation]).
        .onAppear { Rotation.pageOpened() }
        .onDisappear { Rotation.pageClosed() }
    }
}

/// A wikitree.com page in a web view that uses the app's cookies, so the member is logged in as
/// they are in the Tree Apps (a Safari sheet keeps a login of its own). Links leaving
/// wikitree.com open in Safari. On a profile, a speaker button reads the biography aloud, with a
/// bar at the bottom to pause or stop; closing the sheet stops it.
///
/// The WikiTree Browser Extension runs on the pages here (see [Wbe]), with a WBE menu for its
/// settings, the tools its right-click menu offers on a computer, and a switch to turn it off.
/// With `genie` set, WBE's Genie opens on the page as soon as it has loaded (see [Genie]). Genie then
/// fills the sheet: the page underneath is covered until Genie is up, and closing Genie closes the
/// sheet.
private struct WikiTreeSheet: View {
    let url: URL
    var listen = false
    var genie: String?
    var genieHelp: String?
    @Environment(\.dismiss) private var dismiss
    @StateObject private var page = WikiTreePage()
    @StateObject private var reader = BioReader()
    @State private var settingsChangesBefore = 0

    /// A profile shows the person's name in large type right under the bar, so the bar leaves it
    /// out there.
    private var title: String {
        if page.onGeniePage { return "Genie" }
        return Biography.profileId(page.url ?? url) != nil ? "" : page.title
    }

    var body: some View {
        NavigationStack {
            WebViewHolder(webView: page.webView)
                .ignoresSafeArea(edges: .bottom)
                // Genie full screen: the page it opens on stays covered until Genie is up over it.
                .overlay {
                    if page.genieCover {
                        ZStack {
                            Color(.systemBackground).ignoresSafeArea()
                            VStack(spacing: 12) {
                                ProgressView()
                                Text("Opening Genie…").font(.callout).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .overlay(alignment: .top) {
                    if page.loading { ProgressView().progressViewStyle(.linear).tint(wtGold) }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) { BioPlayerBar(reader: reader) }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(wtGreen, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        if !page.onGeniePage, let id = Biography.profileId(page.url ?? url) {
                            Button { reader.start(id) } label: { Image(systemName: "speaker.wave.2") }
                                .accessibilityLabel("Listen to the biography")
                        }
                        Button { page.webView.goBack() } label: { Image(systemName: "chevron.backward") }
                            .disabled(!page.canGoBack)
                            .accessibilityLabel("Back")
                        if !Wbe.isWbePage(page.url ?? url) && !page.onGeniePage {
                            Button { UIApplication.shared.open(page.webView.url ?? url) } label: { Image(systemName: "safari") }
                                .accessibilityLabel("Open in Safari")
                        }
                        if Wbe.shared.isAvailable && !Wbe.isWbePage(page.url ?? url) {
                            wbeMenu
                        }
                    }
                }
        }
        .tint(.white)
        // WBE's settings in a page of their own; if anything changed there, this page reloads so
        // the change shows.
        .fullScreenCover(isPresented: $page.showingWbeSettings, onDismiss: {
            if Wbe.shared.settingsChanges != settingsChangesBefore { page.webView.reload() }
        }) {
            WikiTreeSheet(url: Wbe.optionsURL)
                .onAppear { settingsChangesBefore = Wbe.shared.settingsChanges }
        }
        .onAppear {
            if page.webView.url == nil {
                page.askGenie = genie
                page.genieHelp = genieHelp
                page.genieCover = genie != nil
                page.webView.load(URLRequest(url: url))
                if listen, let id = Biography.profileId(url) { reader.start(id) }
            }
        }
        .onDisappear { reader.stop() }
        // Genie was closed: the sheet goes with it.
        .onChange(of: page.genieClosed) { closed in if closed { dismiss() } }
        // Leaving the app stops the reading for good, rather than pausing it until the app returns.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in reader.stop() }
    }

    /// WBE's menu: settings, the right-click tools of the features running on this page, and the
    /// on/off switch.
    private var wbeMenu: some View {
        Menu {
            if page.wbeOn {
                Button("Extension settings") { page.showingWbeSettings = true }
                ForEach(Wbe.tools.filter { page.wbeRunning.contains($0.feature) }, id: \.self) { tool in
                    Button(tool.title) { Wbe.shared.sendToPage(page.webView, message: ["action": tool.action]) }
                }
                Button("Turn off the Browser Extension") { page.setWbe(on: false) }
            } else {
                Button("Turn on the Browser Extension") { page.setWbe(on: true) }
            }
            if !Wbe.shared.version.isEmpty {
                Text("WikiTree Browser Extension \(Wbe.shared.version)")
            }
        } label: {
            Text("WBE").font(.subheadline.weight(.semibold))
        }
        .accessibilityLabel("WikiTree Browser Extension menu")
    }
}

private final class WikiTreePage: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    @Published var title = ""
    @Published var showingWbeSettings = false
    @Published var wbeOn = Wbe.shared.isEnabled
    /// WBE features running on the page, to list only their tools in the WBE menu.
    @Published var wbeRunning: Set<String> = []
    @Published var canGoBack = false
    @Published var loading = false
    @Published var url: URL?
    /// "Ask Genie" on the start screen: asked when a wikitree.com page has loaded, again on the
    /// next page if that page went away first (a redirect or a reload), for the first minute.
    var askGenie: String? {
        didSet { genieUntil = askGenie == nil ? nil : Date().addingTimeInterval(60) }
    }
    private var genieUntil: Date?
    var genieHelp: String?
    /// Covers the page while Genie opens over it.
    @Published var genieCover = false
    /// The page Genie opened on, and whether Genie is up on the page showing now.
    private var geniePage: URL?
    private var genieShowing = false
    @Published var onGeniePage = false
    /// Genie was closed (its ×), so the sheet closes.
    @Published var genieClosed = false
    private var watching: [NSKeyValueObservation] = []

    override init() {
        // The default data store is the one the Tree Apps web view uses: same cookies, same login.
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        Wbe.shared.configure(config)
        Self.addPageLayout(config.userContentController)
        webView = WKWebView(frame: .zero, configuration: config)
        // Its own colour for the cursor and selected text: from the sheet it would take the white
        // of the bar's buttons, which can't be seen on the page.
        webView.tintColor = .systemBlue
        super.init()
        #if DEBUG
        // Lets Safari's Develop menu show the page's console (WBE's messages among them).
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #endif
        Wbe.shared.register(webView, actions: Wbe.Actions(
            openOptions: { [weak self] in self?.showingWbeSettings = true },
            openUrl: { [weak self] url in
                // A link WBE would open in a new tab: wikitree.com here, other sites in Safari.
                if url.scheme == "https", url.host?.hasSuffix("wikitree.com") == true {
                    self?.webView.load(URLRequest(url: url))
                } else {
                    UIApplication.shared.open(url)
                }
            }
        ))
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        watching = [
            webView.observe(\.title) { [weak self] view, _ in
                DispatchQueue.main.async { self?.title = view.title ?? "" }
            },
            webView.observe(\.canGoBack) { [weak self] view, _ in
                DispatchQueue.main.async { self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.isLoading) { [weak self] view, _ in
                DispatchQueue.main.async { self?.loading = view.isLoading }
            },
            webView.observe(\.url) { [weak self] view, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.url = view.url
                    self.onGeniePage = self.geniePage != nil && view.url == self.geniePage
                }
            },
        ]
    }

    /// The app's own phone layout for the site's pages (G2G's lists; shared/pages.js), with or
    /// without WBE.
    private static func addPageLayout(_ controller: WKUserContentController) {
        guard let url = Bundle.main.url(forResource: "pages", withExtension: "js"),
              let js = try? String(contentsOf: url, encoding: .utf8) else { return }
        controller.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }

    /// Turns WBE on or off for this and later pages, and reloads this one.
    func setWbe(on: Bool) {
        Wbe.shared.isEnabled = on
        let controller = webView.configuration.userContentController
        // Either way the page's scripts are all taken off first, the app's own layout with them.
        if on { Wbe.shared.attach(controller) } else { Wbe.shared.detach(controller) }
        Self.addPageLayout(controller)
        wbeOn = on
        wbeRunning = []
        webView.reload()
    }

    /// WBE starts its features after the page loads, some only after reading its settings, so look
    /// again a little later too.
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        genieShowing = false
    }

    /// Genie is up on this page: uncover it, and the bar treats it as Genie's.
    private func genieUp() {
        geniePage = webView.url
        genieShowing = true
        genieCover = false
        onGeniePage = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard wbeOn else {
            // (no WBE, no Genie: show the page itself)
            askGenie = nil
            genieCover = false
            return
        }
        if let question = askGenie {
            if let until = genieUntil, Date() < until {
                if webView.url?.host == "www.wikitree.com" {
                    Genie.ask(webView, question: question, help: genieHelp) { [weak self] done in
                        DispatchQueue.main.async {
                            guard let self else { return }
                            if done {
                                self.askGenie = nil
                                self.genieUp()
                            } else if !self.webView.isLoading {
                                // (if a new page is on its way, Genie is asked again there,
                                // within the first minute; otherwise show the page itself)
                                self.askGenie = nil
                                self.genieCover = false
                            }
                        }
                    }
                }
            } else {
                // Genie didn't come up in time: show the page itself.
                askGenie = nil
                genieCover = false
            }
        } else if let home = geniePage, webView.url == home, !genieShowing {
            // Back to Genie's page from a page a link in Genie opened: Genie again, not the profile.
            genieCover = true
            Genie.ask(webView, question: "") { [weak self] done in
                DispatchQueue.main.async {
                    if done { self?.genieUp() } else { self?.genieCover = false }
                }
            }
        }
        let ids = Array(Set(Wbe.tools.map(\.feature)))
        for delay in [0.0, 1.5, 4.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                Wbe.shared.runningFeatures(self.webView, ids: ids) { running in
                    DispatchQueue.main.async { self.wbeRunning = running }
                }
            }
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.allow) }
        if url.absoluteString == Genie.closedURL {
            genieClosed = true
            return decisionHandler(.cancel)
        }
        let web = url.scheme == "http" || url.scheme == "https"
        // Tapped links to other sites, and mailto: and the like, go to the system.
        if !web && url.scheme != "about" && url.scheme != "blob" && url.scheme != "data" && url.scheme != Wbe.scheme
            || web && action.navigationType == .linkActivated && url.host?.hasSuffix("wikitree.com") != true {
            UIApplication.shared.open(url)
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    /// iOS stopped the page (short of memory): load it again rather than leave the sheet white.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        loading = false
        webView.reload()
    }

    /// Links that ask for a new window open in this one.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }
}

/// A web page from another site in a Safari sheet over the app.
struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredBarTintColor = UIColor(wtGreen)
        controller.preferredControlTintColor = .white
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Shown over the web view when WikiTree can't be reached (no connection, a timeout, a DNS
/// failure). Retry loads again the page that failed; the screen stays until a load succeeds.
struct OfflineView: View {
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "wifi.slash")
                .font(.system(size: 52, weight: .regular))
                .foregroundStyle(wtAccent)
                .accessibilityHidden(true)
            Text("No connection")
                .font(.title2.weight(.semibold))
                .padding(.top, 16)
            Text("Tree Apps couldn't reach WikiTree. Check your Wi-Fi or mobile data, then try again.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .padding(.top, 8)
            Button(action: retry) {
                Text("Retry")
                    .fontWeight(.semibold)
                    .frame(minWidth: 140)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .tint(wtButton)
            .padding(.top, 24)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(wtTan)
    }
}

/// "Version 1.0 (583420)": the version and build number the store upload workflow gave this build
/// (MARKETING_VERSION and CURRENT_PROJECT_VERSION), for the ⋮ menu and the login screen, so
/// testers can say which build they have.
enum AppVersion {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    static var label: Text { Text("Version \(version) (\(build))") }
}
