import SwiftUI
import UIKit
import WebKit

/// One person in the saved or recent list. `view` is the Tree App they were last shown in.
struct Person: Codable, Identifiable, Equatable {
    var id: String
    var name = ""
    var dates = ""
    var view = ""
    var time = Date()
    /// Set on search matches only: why WikiTree counts this person as notable.
    var notable: Notable? = nil

    func isSame(_ other: String) -> Bool { id.caseInsensitiveCompare(other) == .orderedSame }
}

/// A notable person: a "... Notables" category, a Notables Sticker or a Notability template.
/// `tag` is a short line such as "Shropshire Notables" or "Entertainment · California";
/// `about` is the Notability template's text, if it has one.
struct Notable: Codable, Equatable {
    var tag: String
    var about: String
    /// For ordering: 2 with a Notability template or a Notables category, 1 with a sticker only.
    var rank = 1

    /// Read from a searchPerson match fetched with Categories and Templates. A template's params
    /// come back as an object, or as an empty array when it has none.
    static func from(_ p: [String: Any]) -> Notable? {
        let categories = (p["Categories"] as? [String] ?? [])
            .map { $0.replacingOccurrences(of: "_", with: " ") }
            .filter { $0.hasSuffix(" Notables") || $0 == "Notables" }
        let templates = p["Templates"] as? [[String: Any]] ?? []
        func params(_ name: String) -> [String: String]? {
            guard let t = templates.first(where: { ($0["name"] as? String)?.caseInsensitiveCompare(name) == .orderedSame })
            else { return nil }
            return (t["params"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        }
        let notability = params("Notability")
        let sticker = params("Notables Sticker") ?? params("Notables")
        guard !categories.isEmpty || notability != nil || sticker != nil else { return nil }
        let about = plain(notability?["text"] ?? "")
        let theme = [notability?["theme"], notability?["location"]]
            .compactMap { $0.map(plain) }.filter { !$0.isEmpty }
        // The sticker's first unnamed param is the category it shows, e.g. "England, Notables".
        let stickerTag = sticker?.first(where: { $0.value.isEmpty && $0.key.hasSuffix("Notables") })?.key
        // Local categories ("Shropshire Notables") say more than country ones ("England, Notables",
        // with a comma), so they go first.
        let named = Array(Set(categories + [stickerTag].compactMap { $0 }))
            .sorted { ($0.contains(",") ? 1 : 0, $0) < ($1.contains(",") ? 1 : 0, $1) }
            .map { $0.replacingOccurrences(of: ",", with: "") }
        let tag = !theme.isEmpty ? theme.joined(separator: " · ")
            : named.isEmpty ? String(localized: "Notable") : named.prefix(2).joined(separator: ", ")
        return Notable(tag: tag, about: about, rank: notability != nil || !categories.isEmpty ? 2 : 1)
    }

    /// Wiki text to plain text: links keep their label, bold/italic quotes and templates go.
    static func plain(_ wiki: String) -> String {
        var s = wiki
        for (pattern, with) in [(#"\[\[[^\]|]*\|([^\]]*)\]\]"#, "$1"), (#"\[\[([^\]]*)\]\]"#, "$1"),
                                (#"\[https?://\S+ ([^\]]*)\]"#, "$1"), (#"\{\{[^}]*\}\}"#, ""),
                                (#"<[^>]+>"#, ""), (#"'{2,}"#, ""), (#"\s+"#, " ")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        for (entity, char) in [("&quot;", "\""), ("&#34;", "\""), ("&#39;", "'"), ("&apos;", "'"),
                               ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            s = s.replacingOccurrences(of: entity, with: char)
        }
        return s.trimmingCharacters(in: .whitespaces)
    }
}

/// Calls to the WikiTree API as the logged-in member, with the web view's cookies. They go to the
/// site's own address, where those cookies count: without them WikiTree holds back the details of
/// private profiles the member may see. Logged out, or if that call fails, the public API is asked.
/// Mirrors WikiTreeApi.kt on Android.
enum WikiTreeAPI {
    private static let site = "https://www.wikitree.com/api.php"
    private static let publicSite = "https://api.wikitree.com/api.php"
    /// (ephemeral, and never answered from a cache: an answer may be for this member only)
    private static let session = URLSession(configuration: .ephemeral)

    /// The login cookies, if any, as a header to pass to `call`.
    @MainActor
    static func cookie() async -> String? {
        let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            .filter { "www.wikitree.com".hasSuffix($0.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
        return cookies.isEmpty ? nil : HTTPCookie.requestHeaderFields(with: cookies)["Cookie"]
    }

    /// Ask the API; nil if no answer came. `items` is the query without the app's ID, and `accept`
    /// says whether an answer is what was asked for (not an error, say). `asMember` tells whether
    /// it was asked with the member's login.
    static func call(_ items: [URLQueryItem], cookie: String?,
                     accept: ([String: Any]) -> Bool = { _ in true }) async -> (json: [String: Any], asMember: Bool)? {
        if let cookie, let json = await get(site, items, cookie), accept(json) { return (json, true) }
        if let json = await get(publicSite, items, nil), accept(json) { return (json, false) }
        return nil
    }

    private static func get(_ api: String, _ items: [URLQueryItem], _ cookie: String?) async -> [String: Any]? {
        guard var parts = URLComponents(string: api) else { return nil }
        parts.queryItems = [URLQueryItem(name: "appId", value: "TreeAppsMobile")] + items
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        if let cookie { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.first
    }
}

/// Saved (starred) and recently viewed people, kept on the phone only. Names and dates come from
/// the WikiTree API, looked up as the logged-in member and cached. Mirrors People.kt on Android.
final class PeopleStore: ObservableObject {
    @Published private(set) var saved: [Person]
    @Published private(set) var recent: [Person]
    /// The member logged in to WikiTree in the app, read from the site's login cookie.
    @Published private(set) var me: Person?
    /// Whether `findMe` has looked yet: until then, nobody logged in means "not known yet".
    @Published private(set) var meChecked = false
    /// Counts the times `findMe` found a session with the site but no sign of whose it is. That is
    /// a login that stopped halfway (see `WikiTreeLogin.finishApps`), or nobody logged in at all.
    @Published private(set) var halfLogins = 0

    private let defaults = UserDefaults.standard
    /// Lookups under way or answered since the app was opened, as "member|person".
    private var looking = Set<String>()
    private static let maxRecent = 25

    init() {
        saved = Self.read("peopleSaved")
        recent = Self.read("peopleRecent")
        updateShortcuts()
    }

    func isSaved(_ id: String) -> Bool { saved.contains { $0.isSame(id) } }

    /// Find who is logged in from WikiTree's cookies (shared with the web view): the member's ID
    /// from the Tree Apps login (WikiTreeAPI_userName) or the site's remember-me cookie, and a site
    /// session (wikitree_wtb__session) beside it. With no site session, profiles would show
    /// logged out, so nobody is shown and the start screen offers to log in.
    /// `afterLogin`: just after the login sheet closes. On a slow connection the Tree Apps part of
    /// the login can still be finishing then, and the cookie with the member's ID arrives a few
    /// seconds later; with a site session already there, keep looking for it for up to 20 seconds.
    func findMe(afterLogin: Bool = false) {
        guard !loggingOut else { return }
        let run = logOuts
        Task { @MainActor in
            var cookies: [HTTPCookie] = []
            var site = false
            var id = ""
            for attempt in 0..<(afterLogin ? 20 : 5) {
                cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
                let wikitree = cookies.filter { $0.domain.hasSuffix("wikitree.com") && !$0.value.isEmpty }
                site = wikitree.contains { $0.name.hasSuffix("wtb__session") || $0.name.hasSuffix("wtb_UserName") }
                id = (site ? wikitree.first { $0.name == "WikiTreeAPI_userName" || $0.name.hasSuffix("wtb_UserName") } : nil)?
                    .value.removingPercentEncoding?.replacingOccurrences(of: " ", with: "_") ?? ""
                // Just after launch the cookie store can answer empty for a moment.
                let waiting = cookies.isEmpty || (afterLogin && site && id.isEmpty)
                if !waiting || attempt == (afterLogin ? 19 : 4) { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            // (logged out meanwhile: what was found no longer counts)
            guard run == logOuts else { return }
            meChecked = true
            guard id.range(of: #"^\S+-\d+$"#, options: .regularExpression) != nil else {
                me = nil
                if site { halfLogins += 1 }
                return
            }
            halfLogins = 0
            if me?.isSame(id) != true {
                me = Person(id: id, name: cachedName(id), dates: cachedDates(id))
                // Someone has logged in (or the app was opened afresh): private people may now have names.
                lookUp([id] + (saved + recent).map(\.id))
            } else {
                lookUp([id])
            }
        }
    }

    /// A logout is under way: until the cookies are gone, nobody is looked for or logged in.
    @Published private(set) var loggingOut = false
    private var logOuts = 0

    /// The start screen turns to its login button at once, not when the cookies have gone.
    func beginLogOut() {
        logOuts += 1
        halfLogins = 0
        loggingOut = true
        me = nil
        meChecked = true
        forgetPrivate()
    }

    func endLogOut() { loggingOut = false }

    /// Note that `id` was shown in Tree App `view`.
    func visit(_ id: String, view: String) {
        guard !id.isEmpty, !view.isEmpty else { return }
        let index = recent.firstIndex { $0.isSame(id) }
        if index == 0, recent[0].view == view { return }
        var person = index.map { recent.remove(at: $0) } ?? Person(id: id, name: cachedName(id), dates: cachedDates(id))
        person.view = view
        person.time = Date()
        recent.insert(person, at: 0)
        recent = Array(recent.prefix(Self.maxRecent))
        // Keep a saved person's last app current too, so tapping them reopens where they were.
        if let i = saved.firstIndex(where: { $0.isSame(id) }) { saved[i].view = view }
        persist()
        lookUp([id])
    }

    func toggleSaved(_ id: String, view: String) {
        if let i = saved.firstIndex(where: { $0.isSame(id) }) {
            saved.remove(at: i)
        } else {
            saved.insert(Person(id: id, name: cachedName(id), dates: cachedDates(id), view: view), at: 0)
            lookUp([id])
        }
        persist()
    }

    func removeSaved(at offsets: IndexSet) {
        saved.remove(atOffsets: offsets)
        persist()
    }

    func removeRecent(_ id: String) {
        recent.removeAll { $0.isSame(id) }
        persist()
    }

    func clearRecent() {
        recent = []
        persist()
    }

    /// The Tree Apps used most recently, newest first, from the apps the recent people were shown in.
    func recentApps(_ limit: Int = 3) -> [String] {
        var seen = Set<String>()
        return Array(recent.map(\.view).filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(limit))
    }

    // MARK: Storage

    private static func read(_ key: String) -> [Person] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Person].self, from: data)) ?? []
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(saved), forKey: "peopleSaved")
        defaults.set(try? JSONEncoder().encode(recent), forKey: "peopleRecent")
        updateShortcuts()
    }

    // MARK: Home-screen shortcuts

    /// Long-press shortcuts on the app icon: saved people first, then recent ones, each opening in
    /// the Tree App they were last shown in, plus one to change person.
    private func updateShortcuts() {
        var seen = Set<String>()
        let picks = (saved + recent).filter { seen.insert($0.id.lowercased()).inserted }.prefix(3)
        var items = picks.map { p in
            UIApplicationShortcutItem(
                type: QuickAction.person,
                localizedTitle: p.name.isEmpty ? p.id : p.name,
                localizedSubtitle: p.name.isEmpty ? nil : p.id,
                icon: UIApplicationShortcutIcon(systemImageName: "person.fill"),
                userInfo: ["id": p.id as NSString, "view": p.view as NSString])
        }
        items.append(UIApplicationShortcutItem(
            type: QuickAction.people, localizedTitle: String(localized: "Change person"), localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: "magnifyingglass"), userInfo: nil))
        UIApplication.shared.shortcutItems = items
    }

    // MARK: Names from the WikiTree API

    private func cachedName(_ id: String) -> String { defaults.string(forKey: "name_" + id) ?? "" }
    private func cachedDates(_ id: String) -> String { defaults.string(forKey: "dates_" + id) ?? "" }

    /// In "as_" + ID: anyone may see the name cached for that person.
    private static let anyone = "public"
    /// How many people one getPeople call is asked for.
    private static let lookUpKeys = 100

    /// Whether the cached name of `id` is all that `member` (nil: nobody logged in) can see. A
    /// private person's name depends on who asks, so it is kept with who it was fetched for.
    private func isKnown(_ id: String, _ member: String?) -> Bool {
        guard defaults.object(forKey: "name_" + id) != nil else { return false }
        let seenBy = defaults.string(forKey: "as_" + id)
        return seenBy == Self.anyone || seenBy == member
    }

    /// Fetch people's names and years, as the logged-in member, unless they are known already.
    private func lookUp(_ ids: [String]) {
        let member = me?.id
        func mark(_ id: String) -> String { (member ?? "") + "|" + id }
        let wanted = ids.filter { !$0.isEmpty && !isKnown($0, member) && looking.insert(mark($0)).inserted }
        guard !wanted.isEmpty else { return }
        Task { @MainActor in
            var cookie: String?
            if member != nil { cookie = await WikiTreeAPI.cookie() }
            for start in stride(from: 0, to: wanted.count, by: Self.lookUpKeys) {
                let keys = Array(wanted[start..<min(start + Self.lookUpKeys, wanted.count)])
                let answer = await WikiTreeAPI.call([
                    URLQueryItem(name: "action", value: "getPeople"),
                    URLQueryItem(name: "fields", value: "Name,FirstName,RealName,LastNameAtBirth,LastNameCurrent,BirthDate,DeathDate,BirthDecade,DeathDecade,Privacy"),
                    URLQueryItem(name: "keys", value: keys.joined(separator: ",")),
                ], cookie: cookie) { $0["people"] != nil }
                if let answer {
                    keep(keys, answer.json, asMember: answer.asMember, member: member)
                } else {
                    looking.subtract(keys.map(mark))
                }
            }
        }
    }

    /// Store the names in a getPeople answer, fetched for `member`.
    private func keep(_ keys: [String], _ json: [String: Any], asMember: Bool, member: String?) {
        // That member has logged out meanwhile: what only they may see is not kept.
        if asMember, member != me?.id { return }
        guard let people = json["people"] as? [String: Any],
              let byKey = json["resultByKey"] as? [String: Any] else { return }
        var names: [String: (name: String, dates: String)] = [:]
        for id in keys {
            guard let number = (byKey[id] as? [String: Any])?["Id"],
                  let p = people["\(number)"] as? [String: Any] else { continue }
            // (a late answer from the public API does not replace what the member can see)
            if !asMember, isKnown(id, me?.id) { continue }
            guard let found = Self.describe(p) else { continue }
            names[id.lowercased()] = found
            defaults.set(found.name, forKey: "name_" + id)
            defaults.set(found.dates, forKey: "dates_" + id)
            if p["Privacy_IsAtLeastPublic"] as? Bool == true {
                defaults.set(Self.anyone, forKey: "as_" + id)
            } else if asMember {
                defaults.set(member, forKey: "as_" + id)
            } else {
                defaults.removeObject(forKey: "as_" + id)
            }
        }
        if !names.isEmpty { rename { names[$0.lowercased()] } }
    }

    /// After logging out: forget the names and dates that only the member who left may see.
    private func forgetPrivate() {
        looking = []
        let ids = defaults.dictionaryRepresentation()
            .filter { $0.key.hasPrefix("as_") && $0.value as? String != Self.anyone }
            .map { String($0.key.dropFirst("as_".count)) }
        guard !ids.isEmpty else { return }
        for id in ids {
            for key in ["name_", "dates_", "as_"] { defaults.removeObject(forKey: key + id) }
        }
        let gone = Set(ids.map { $0.lowercased() })
        rename { gone.contains($0.lowercased()) ? (name: "", dates: "") : nil }
    }

    /// Give the people saved and recent, and the member, the name and dates `found` has for their ID.
    private func rename(_ found: @escaping (String) -> (name: String, dates: String)?) {
        func renamed(_ p: Person) -> Person {
            guard let new = found(p.id) else { return p }
            var p = p
            p.name = new.name
            p.dates = new.dates
            return p
        }
        saved = saved.map(renamed)
        recent = recent.map(renamed)
        me = me.map(renamed)
        persist()
    }

    /// Matches shown at a time (besides notables): "Show more" adds this many again.
    static let searchLimit = 10
    /// Matches fetched per call: notables among them are all shown, the rest `searchLimit` at a time.
    static let searchFetch = 50

    /// One page of a name search: the people who can be listed, in WikiTree's order (their dates
    /// include the birthplace), how many matches WikiTree sent, and how many there are in all.
    /// WikiTree counts private profiles but sends them without a name, so those can't be listed.
    struct SearchPage {
        let people: [Person]
        let received: Int
        let total: Int
        var hidden: Int { received - people.count }
    }

    /// Search WikiTree by name, with birth and death years and places if given (see NameSearch):
    /// the last word of the name is the last name, anything before it the first name. `done` gets
    /// up to `searchFetch` matches from match `start` on (see `SearchPage`), or nil if the search
    /// failed. Categories and Templates come in the same call to tell notables apart.
    /// Without `variants` only that last name is matched; with it, WikiTree also matches names it
    /// counts as variants (George Beacall also finds Georg Bickel and Johann Georg Büchel).
    ///
    /// It searches as the logged-in member (see `WikiTreeAPI`), so private profiles that member
    /// may see are listed too.
    func search(_ text: String, start: Int = 0, variants: Bool, done: @escaping (SearchPage?) -> Void) {
        let query = NameSearch(text)
        let items: [URLQueryItem] = [
            URLQueryItem(name: "action", value: "searchPerson"),
            URLQueryItem(name: "fields", value: "Name,FirstName,RealName,LastNameAtBirth,LastNameCurrent,BirthDate,DeathDate,BirthLocation,Categories,Templates"),
            URLQueryItem(name: "limit", value: String(Self.searchFetch)),
            URLQueryItem(name: "start", value: String(start)),
            URLQueryItem(name: "LastName", value: query.last),
            URLQueryItem(name: "FirstName", value: query.first),
        ] + (variants ? [] : [URLQueryItem(name: "skipVariants", value: "1")]) + query.queryItems
        Task { @MainActor in
            var cookie: String?
            if !loggingOut { cookie = await WikiTreeAPI.cookie() }
            guard let result = await WikiTreeAPI.call(items, cookie: cookie, accept: { $0["matches"] is [[String: Any]] })?.json,
                  let sent = result["matches"] as? [[String: Any]] else { return done(nil) }
            let people: [Person] = sent.compactMap { p in
                guard let id = p["Name"] as? String, !id.isEmpty, let found = Self.describe(p) else { return nil }
                let detail = [found.dates, p["BirthLocation"] as? String ?? ""].filter { !$0.isEmpty }
                return Person(id: id, name: found.name, dates: detail.joined(separator: "  ·  "),
                              notable: Notable.from(p))
            }
            done(SearchPage(people: people, received: sent.count, total: result["total"] as? Int ?? 0))
        }
    }

    /// The matches to list: notables first (highest rank first), then the first `others` of the
    /// rest, each in WikiTree's order.
    static func ranked(_ list: [Person], others: Int) -> [Person] {
        let notables = list.enumerated().filter { $0.element.notable != nil }.sorted { a, b in
            a.element.notable!.rank != b.element.notable!.rank
                ? a.element.notable!.rank > b.element.notable!.rank : a.offset < b.offset
        }.map(\.element)
        return notables + list.filter { $0.notable == nil }.prefix(others)
    }

    /// "Donald Cameron" and "1841–1878" from a profile the API sent.
    static func describe(_ p: [String: Any]) -> (name: String, dates: String)? {
        func text(_ key: String) -> String { p[key] as? String ?? "" }
        let first = text("RealName").isEmpty ? text("FirstName") : text("RealName")
        let birthName = text("LastNameAtBirth"), current = text("LastNameCurrent")
        let last = !current.isEmpty && !birthName.isEmpty && current != birthName
            ? "(\(birthName)) \(current)" : (birthName.isEmpty ? current : birthName)
        let name = "\(first) \(last)".trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        func year(_ date: String, _ decade: String) -> String {
            let y = String(text(date).prefix(4))
            if y.count == 4, y != "0000" { return y }
            let d = text(decade)
            return d == "unknown" ? "" : d
        }
        let born = year("BirthDate", "BirthDecade"), died = year("DeathDate", "DeathDecade")
        return (name, born.isEmpty && died.isEmpty ? "" : "\(born)–\(died)")
    }
}

/// Home-screen quick actions (long-press the app icon). The scene delegate stores the chosen one
/// here and ContentView acts on it, whether the app was running or not.
enum QuickAction {
    static let person = "org.wikitree.treeapps.person"
    static let people = "org.wikitree.treeapps.people"
    static let chosen = Notification.Name("QuickActionChosen")
    static var pending: UIApplicationShortcutItem? {
        didSet { if pending != nil { NotificationCenter.default.post(name: chosen, object: nil) } }
    }
    /// A wikitree.com link tapped in another app (a universal link), waiting to be opened.
    static var pendingLink: URL? {
        didSet { if pendingLink != nil { NotificationCenter.default.post(name: chosen, object: nil) } }
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let item = options.shortcutItem { QuickAction.pending = item }
        if let link = options.userActivities.compactMap(Self.link).first { QuickAction.pendingLink = link }
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        if let link = Self.link(userActivity) { QuickAction.pendingLink = link }
    }

    private static func link(_ activity: NSUserActivity) -> URL? {
        activity.activityType == NSUserActivityTypeBrowsingWeb ? activity.webpageURL : nil
    }

    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        QuickAction.pending = shortcutItem
        completionHandler(true)
    }
}

/// The People screen: type a WikiTree ID, or pick a saved or recent person. Tap the star to save
/// or unsave, swipe a row to remove it.
///
/// With `start` set it is the start screen shown when the app is opened afresh: it adds the
/// member who is logged in, anniversaries and the list of Tree Apps, and has no Done. Its sections fold
/// away under their headings, and stay as they were left. The Tree Apps need a WikiTree login, so
/// while the member is logged out the start screen shows nothing but a big "Log in to WikiTree" button.
struct PeopleView: View {
    struct Start {
        let apps: [(key: String, title: String)]
        let onApp: (String) -> Void
        /// The Tree App still loaded underneath (after "Home"), for "Back to …"; nil if none.
        var backTo: String? = nil
        var onBack: () -> Void = {}
        var onLogOut: () -> Void = {}
    }

    @ObservedObject var store: PeopleStore
    /// The member's watchlist, for anniversaries and name suggestions.
    @ObservedObject var watchlist: WatchlistStore
    let currentId: String
    let currentView: String
    let appTitle: (String) -> String?
    let onPick: (String, String) -> Void
    /// Every Tree App, for the long-press menu's "Open in" items.
    var apps: [(key: String, title: String)] = []
    var start: Start?

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var genieQuestion = ""
    /// A name in a Genie question that fits more than one person, waiting for "Which ... do you mean?".
    @State private var genieWhich: GenieAsk?
    /// Whether Genie has an AI key (questions in your own words) or not (short searches).
    @State private var genieHasKey = Genie.hasAiKey()
    @State private var showingGenieHelp = false
    /// What Genie's ? sheet asked for, done once the sheet has gone.
    @State private var afterGenieHelp: (() -> Void)?
    @State private var matches: [Person] = []
    @State private var searchNote: String?
    @State private var searchRun = 0
    /// The last name search: every match fetched so far (in WikiTree's order), how many there are
    /// in all, how many of those that are not notable are listed, and how they were found.
    @State private var found: [Person] = []
    @State private var foundTotal = 0
    /// How many matches WikiTree has sent so far, and how many of those were private, so not in `found`.
    @State private var foundReceived = 0
    @State private var foundHidden = 0
    @State private var othersShown = PeopleStore.searchLimit
    @State private var foundBy: (query: NameSearch, variants: Bool, placeDropped: Bool)?
    @State private var loadingMore = false
    @State private var suggestions: [Relative] = []
    /// People the Tree Apps have loaded (ancestors, CC7 and so on) matching what is typed.
    @State private var seenSuggestions: [Relative] = []
    @StateObject private var voice = VoiceListener()
    @State private var allBirthdays = false
    /// A profile on www.wikitree.com, shown in a sheet with the member's WikiTree login.
    @State private var profile: ShellModel.SheetURL?
    @State private var loggingIn = false
    /// Finishes a login that stopped halfway, unseen, while the start screen offers to log in.
    @StateObject private var finisher = WikiTreeLogin()
    // Which start-screen sections are open. Anniversaries start folded: few people want them every time.
    @AppStorage("openMe") private var openMe = true
    @AppStorage("openBorn") private var openBorn = false
    @AppStorage("openSaved") private var openSaved = true
    @AppStorage("openRecent") private var openRecent = true
    @AppStorage("openApps") private var openApps = true
    /// Whom the start screen's Tree Apps list is for: the last person shown, else the member.
    private var appsFor: String { currentId.isEmpty ? store.me?.id ?? "" : currentId }

    /// Genie on an iPad: shown full screen rather than in a sheet (see `body`).
    private var genieFullScreen: Binding<ShellModel.SheetURL?> {
        Binding(get: { profile?.genie != nil && !Rotation.isPhone ? profile : nil },
                set: { profile = $0 })
    }
    /// Everything else in `profile` (and Genie on a phone, where a sheet already fills the screen).
    private var pageInSheet: Binding<ShellModel.SheetURL?> {
        Binding(get: { profile?.genie != nil && !Rotation.isPhone ? nil : profile },
                set: { profile = $0 })
    }
    private func profileClosed() {
        if start != nil { store.findMe() }
        // (a key may have been added in WBE's settings meanwhile)
        genieHasKey = Genie.hasAiKey()
    }

    /// Whether a search has something to show. It comes straight under the search box: in landscape
    /// there is room for little else, so the Genie box makes way until the search box is cleared or
    /// changed.
    private var hasResults: Bool {
        !suggestions.isEmpty || !seenSuggestions.isEmpty || !matches.isEmpty || searchNote != nil
    }

    /// The start screen while logged out: only the login button (see `loginGate`).
    private var loggedOut: Bool { start != nil && store.me == nil }

    var body: some View {
        NavigationStack {
            Group {
            if loggedOut {
                loginGate
            } else {
            List {
                Section {
                    HStack {
                        TextField("Name or WikiTree ID", text: $draft)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit(go)
                        VoiceButton(listener: voice, start: listen)
                        Button("Find", action: go)
                            .buttonStyle(.borderedProminent)
                            .tint(wtButton)
                            .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if voice.listening {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(voice.heard.isEmpty ? String(localized: "Listening… say a name, such as “John Smith, born 1850 in Yorkshire”.") : voice.heard)
                                .foregroundStyle(voice.heard.isEmpty ? .secondary : .primary)
                            Text("\(VoiceLanguage.currentTitle). Touch and hold the microphone to change it.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } else if let note = voice.note {
                        Text(note).font(.footnote).foregroundStyle(.secondary)
                    }
                    if start != nil, Wbe.shared.isEnabled, !hasResults {
                        // Genie, WBE's assistant: a question, or a search in Genie's own words.
                        HStack {
                            // Genie's lamp, from WBE's own icon.
                            Image("Genie")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 28, height: 28)
                                .foregroundStyle(wtAccent)
                                .accessibilityHidden(true)
                            // Without an AI key Genie understands short searches, not questions, so the
                            // box gives an example rather than inviting any question (short, as the
                            // phone's row has little room; the line below says why).
                            TextField(genieHasKey ? String(localized: "Ask Genie anything")
                                                  : String(localized: "Try “my fan chart”"),
                                      text: $genieQuestion)
                                .submitLabel(.send)
                                .onSubmit(askGenie)
                            Button { showingGenieHelp = true } label: {
                                Image(systemName: "questionmark.circle").font(.title3)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(wtAccent)
                            .accessibilityLabel("What can I type in Genie?")
                            Button("Ask", action: askGenie)
                                .buttonStyle(.borderedProminent)
                                .tint(wtButton)
                                .accessibilityLabel("Ask Genie, the WikiTree Browser Extension's assistant")
                        }
                        if !genieHasKey {
                            Text("Without an AI key, Genie understands short searches, not questions. Tap ? for examples.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !currentId.isEmpty, start == nil {
                        Button {
                            store.toggleSaved(currentId, view: currentView)
                        } label: {
                            Label(store.isSaved(currentId) ? String(localized: "Unsave \(currentId)") : String(localized: "Save \(currentId)"),
                                  systemImage: store.isSaved(currentId) ? "star.fill" : "star")
                                .foregroundStyle(wtAccent)
                        }
                    }
                }
                if !suggestions.isEmpty {
                    Section("From your watchlist") {
                        ForEach(suggestions) { s in
                            row(Person(id: s.id, name: s.name,
                                       dates: [s.dates, s.place].filter { !$0.isEmpty }.joined(separator: "  ·  ")),
                                match: true)
                        }
                    }
                }
                if !seenSuggestions.isEmpty {
                    Section("From your Tree Apps") {
                        ForEach(seenSuggestions) { s in
                            row(Person(id: s.id, name: s.name,
                                       dates: [s.dates, s.place].filter { !$0.isEmpty }.joined(separator: "  ·  ")),
                                match: true)
                        }
                    }
                }
                if !matches.isEmpty || searchNote != nil {
                    Section("Matches") {
                        ForEach(matches) { p in
                            row(p, match: true)
                                .listRowBackground(p.notable == nil ? nil : Self.notableTint)
                        }
                        if let searchNote { Text(searchNote).foregroundStyle(.secondary) }
                        if canShowMore {
                            Button(loadingMore ? String(localized: "Searching WikiTree…") : String(localized: "Show more"), action: showMore)
                                .foregroundStyle(wtAccent)
                                .disabled(loadingMore)
                        }
                    }
                }
                if start != nil, let me = store.me {
                    Section {
                        if openMe { row(me, match: true) }
                    } header: {
                        heading(String(localized: "Logged in as"), open: $openMe)
                    }
                }
                if start != nil { birthdays }
                Section {
                    if fold(openSaved) {
                        if store.saved.isEmpty {
                            Text("Tap the star next to a person to keep them here.").foregroundStyle(.secondary)
                        }
                        ForEach(store.saved) { row($0) }
                            .onDelete { store.removeSaved(at: $0) }
                    }
                } header: {
                    heading(String(localized: "Saved"), count: store.saved.count, open: $openSaved)
                }
                // A saved person is already listed under Saved, so they are not repeated here.
                let recent = store.recent.filter { !store.isSaved($0.id) }
                Section {
                    if fold(openRecent) {
                        if recent.isEmpty {
                            Text("People you look at appear here.").foregroundStyle(.secondary)
                        }
                        ForEach(recent) { row($0, inRecent: true) }
                            .onDelete { offsets in offsets.map { recent[$0].id }.forEach(store.removeRecent) }
                    }
                } header: {
                    HStack {
                        heading(String(localized: "Recent"), count: recent.count, open: $openRecent)
                        Spacer()
                        if fold(openRecent), !store.recent.isEmpty {
                            Button("Clear") { store.clearRecent() }.font(.footnote)
                        }
                    }
                }
                // The Tree Apps list needs someone to show: the last person, else the member.
                if let start, !appsFor.isEmpty {
                    Section {
                        ForEach(openApps ? start.apps : [], id: \.key) { app in
                            Button {
                                start.onApp(app.key)
                            } label: {
                                HStack {
                                    Text(app.title).foregroundStyle(.primary)
                                    Spacer()
                                    if app.key == currentView { Image(systemName: "checkmark") }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        heading(String(localized: "Tree Apps for \(appsFor)"), open: $openApps)
                    }
                }
            }
            }
            }
            .navigationTitle(start == nil ? String(localized: "People") : String(localized: "WikiTree Tree Apps"))
            .navigationBarTitleDisplayMode(.inline)
            // The start screen has the shell's green bar at the top, so the clock stays readable.
            .toolbarBackground(wtGreen, for: .navigationBar)
            .toolbarBackground(start == nil ? .automatic : .visible, for: .navigationBar)
            .toolbarColorScheme(start == nil ? nil : .dark, for: .navigationBar)
            .toolbar {
                if start == nil {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                } else if let start, !loggedOut, store.me != nil {
                    // The start screen's own ⋮ menu: back to the chart left underneath, and log out.
                    if #available(iOS 26.0, *) {
                        // Plain white dots on the green bar, without iOS 26's pale glass circle.
                        ToolbarItem(placement: .primaryAction) { startMenu(start) }
                            .sharedBackgroundVisibility(.hidden)
                    } else {
                        ToolbarItem(placement: .primaryAction) { startMenu(start) }
                    }
                }
            }
        }
        .tint(wtAccent)
        .sheet(item: pageInSheet, onDismiss: profileClosed) {
            PageSheet(url: $0.url, listen: $0.listen, genie: $0.genie, genieHelp: $0.genieHelp)
        }
        // On an iPad a sheet is a box in the middle of the screen, so Genie covers the whole
        // screen instead, as it does on a phone (its × or Done closes it).
        .fullScreenCover(item: genieFullScreen, onDismiss: profileClosed) {
            PageSheet(url: $0.url, listen: $0.listen, genie: $0.genie, genieHelp: $0.genieHelp)
        }
        .sheet(isPresented: $showingGenieHelp, onDismiss: {
            let next = afterGenieHelp
            afterGenieHelp = nil
            next?()
        }) {
            GenieHelp(hasKey: genieHasKey) { choice in
                afterGenieHelp = {
                    switch choice {
                    case .example(let text):
                        genieQuestion = text
                        askGenie()
                    case .more:
                        profile = ShellModel.SheetURL(url: Genie.page(for: appsFor), genie: "", genieHelp: "examples")
                    case .addKey:
                        profile = ShellModel.SheetURL(url: Genie.page(for: appsFor), genie: "", genieHelp: "ai")
                    }
                }
                showingGenieHelp = false
            }
        }
        .confirmationDialog(String(localized: "Which \(genieWhich?.unsure ?? "") do you mean?"),
                            isPresented: Binding(get: { genieWhich != nil }, set: { if !$0 { genieWhich = nil } }),
                            titleVisibility: .visible, presenting: genieWhich) { ask in
            ForEach(ask.choices, id: \.id) { p in
                Button([p.name.isEmpty ? p.id : p.name, p.dates, p.id].filter { !$0.isEmpty }.joined(separator: "  ·  ")) {
                    var next = ask
                    next.chosen[ask.unsure] = p.id
                    genieWhich = nil
                    // The dialog closes first, then the next step (another question or the sheet).
                    DispatchQueue.main.async { askGenie(next) }
                }
            }
        }
        .sheet(isPresented: $loggingIn, onDismiss: { store.findMe(afterLogin: true) }) { LoginView() }
        .onChange(of: draft) { text in
            // Suggest people from the watchlist while typing, as wikitree.com does.
            let typed = text.trimmingCharacters(in: .whitespaces)
            let name = NameSearch(typed).name
            suggestions = name.count >= 2 ? watchlist.suggest(name) : []
            seenSuggestions = name.count >= 2 ? watchlist.suggestSeen(name, except: suggestions) : []
            searchRun += 1
            matches = []
            searchNote = nil
            foundBy = nil
            loadingMore = false
        }
        .onAppear {
            // Once a week the watchlist is fetched again, quietly, if it has been loaded before.
            if start != nil, watchlist.isStale { watchlist.refresh(quiet: true) }
            if start != nil { store.findMe() }
        }
        .onDisappear {
            voice.stop()
            finisher.cancel()
        }
        .onChange(of: store.loggingOut) { if $0 { finisher.cancel() } }
    }

    private func startMenu(_ start: Start) -> some View {
        Menu {
            if let title = start.backTo {
                Button(action: start.onBack) {
                    Label(String(localized: "Back to \(title)"), systemImage: "chart.pie")
                }
            }
            if Rotation.isPhone { HomeLandscapeToggle() }
            Button("Log out of WikiTree", action: start.onLogOut)
        } label: {
            Image(systemName: "ellipsis")
                .rotationEffect(.degrees(90))
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }

    /// Start screen, logged out: the Tree Apps need a WikiTree login, so there is nothing to show
    /// but a big button to log in (the phone's password manager can fill the form). Until the
    /// cookies have been checked, just after launch, it waits rather than flash the button.
    @ViewBuilder private var loginGate: some View {
        VStack(spacing: 20) {
            if store.meChecked {
                Text("The Tree Apps need a WikiTree login.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                Button { loggingIn = true } label: {
                    Text("Log in to WikiTree")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: 420)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(wtButton)
                // A login now would lose its cookies to the logout (a second at most).
                .disabled(store.loggingOut)
                // (a login that stopped halfway is being finished; it can take a while)
                if finisher.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Checking for a WikiTree login…")
                    }
                    .font(.callout)
                    .foregroundColor(.secondary)
                }
            } else {
                ProgressView()
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The privacy policy (app store rules want it reachable in the app), then the version and
        // build number in small print at the bottom, so testers who can't log in can still say
        // which build they have.
        .overlay(alignment: .bottom) {
            VStack(spacing: 6) {
                Button("Privacy policy") { profile = ShellModel.SheetURL(url: ShellModel.privacyPolicy) }
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                AppVersion.label
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.bottom, 8)
        }
        .background(Color(.systemGroupedBackground))
        // Logged in to the site but not the Tree Apps: finish that without asking again. The
        // button stays meanwhile, for someone who is not logged in at all.
        .background(LoginWebHost(login: finisher).frame(width: 1, height: 1).allowsHitTesting(false))
        .onReceive(store.$halfLogins) { count in
            // (a few times at most, so that it can't go round and round)
            guard (1...5).contains(count), !loggingIn, !finisher.busy, !store.loggingOut else { return }
            finisher.finishApps { ok in if ok { store.findMe(afterLogin: true) } }
        }
        .onChange(of: loggingIn) { if $0 { finisher.cancel() } }
    }

    /// The People screen (no `start`) has nothing to fold: every section is always open there.
    private func fold(_ open: Bool) -> Bool { start == nil || open }

    /// A section heading. On the start screen a triangle shows whether the section is open and a
    /// tap folds or unfolds it; folded, it says how many it holds.
    @ViewBuilder private func heading(_ title: String, count: Int? = nil, open: Binding<Bool>) -> some View {
        if start == nil {
            Text(title)
        } else {
            Button {
                withAnimation { open.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: open.wrappedValue ? "arrowtriangle.down.fill" : "arrowtriangle.right.fill")
                        .font(.system(size: 9))
                    Text(open.wrappedValue || count == nil || count == 0 ? title : "\(title) (\(count!))")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(open.wrappedValue ? String(localized: "Open") : String(localized: "Folded"))
        }
    }

    /// Start screen: who on the watchlist was born or died on this day, then the watchlist and
    /// notification lines.
    @ViewBuilder private var birthdays: some View {
        Section {
            if openBorn {
                if watchlist.isLoaded {
                    let list = watchlist.today
                    // A long list would push Saved and Recent off the screen, so it starts short.
                    let shown = allBirthdays || list.count <= 4 ? list : WatchlistFile.pick(list, 3)
                    if list.isEmpty {
                        Text("Nobody on your watchlist was born or died on this day.").foregroundStyle(.secondary)
                    }
                    ForEach(shown) {
                        row(Person(id: $0.person.id, name: $0.person.name, dates: $0.detail()), match: true, kind: $0.kind)
                    }
                    if shown.count < list.count {
                        Button("Show all \(list.count)") { allBirthdays = true }.font(.footnote)
                    }
                }
                Button(watchlistStatus) { watchlist.refresh() }
                    .font(.footnote)
                    .disabled(watchlist.loading)
                if watchlist.isLoaded {
                    Button(watchlist.notify ? String(localized: "Daily anniversaries notification: on. Tap to turn off.")
                           : String(localized: "Daily anniversaries notification: off. Tap to turn on.")) {
                        watchlist.setNotify(!watchlist.notify)
                    }
                    .font(.footnote)
                }
            }
        } header: {
            heading(String(localized: "Anniversaries, \(WatchlistFile.dayLabel(Date()))"),
                    count: watchlist.isLoaded ? watchlist.today.count : nil, open: $openBorn)
        }
    }

    private var watchlistStatus: String {
        if watchlist.loading { return String(localized: "Loading your watchlist. A long list takes a minute or two…") }
        if let note = watchlist.note { return note }
        guard let at = watchlist.fetchedAt else {
            return String(localized: "Tap to load your WikiTree watchlist, for anniversaries and name suggestions.")
        }
        let count = NumberFormatter.localizedString(from: NSNumber(value: watchlist.people.count), number: .decimal)
        return String(localized: "Watchlist: \(count) people, updated \(at.formatted(date: .abbreviated, time: .omitted)). Tap to refresh.")
    }

    /// Notable search matches: a warm orange that reads on white and on the tinted row (a lighter
    /// orange in dark mode).
    static let notableColor = Color.adaptive(light: 0xA85500, dark: 0xF0A44E)
    /// Behind notable rows: the same light warm beige as on Android (orange at 9% over white), or a
    /// dark brown in dark mode.
    static let notableTint = Color.adaptive(light: 0xF8EEE3, dark: 0x3A2B1A)

    /// `kind` marks a row of the Anniversaries section: "b." or "d." in place of the person icon.
    private func row(_ p: Person, match: Bool = false, kind: Anniversary.Kind? = nil, inRecent: Bool = false) -> some View {
        HStack {
            // The person's profile on www.wikitree.com, in a sheet with the member's login.
            Button {
                let id = p.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? p.id
                if let url = URL(string: "https://www.wikitree.com/wiki/" + id) { profile = .init(url: url) }
            } label: {
                ZStack {
                    Circle().fill(kind == .death ? Color(red: 0xDD / 255, green: 0xDB / 255, blue: 0xD3 / 255)
                                  : Color(red: 0x25 / 255, green: 0x42 / 255, blue: 0x2D / 255))
                    if let kind {
                        Text(kind == .birth ? String(localized: "b.") : String(localized: "d."))
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundStyle(kind == .birth ? Color(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255)
                                             : Color(red: 0x4A / 255, green: 0x4A / 255, blue: 0x4A / 255))
                    } else {
                        Image(systemName: "person.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Color(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255))
                    }
                }
                .frame(width: 28, height: 28)
                .padding(.trailing, 4)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Open the WikiTree profile of \(p.name.isEmpty ? p.id : p.name)")
            Button {
                dismiss()
                onPick(p.id, match ? currentView : p.view)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name.isEmpty ? p.id : p.name).foregroundStyle(.primary)
                    Text([p.name.isEmpty ? nil : p.id, p.dates.isEmpty ? nil : p.dates, match ? nil : appTitle(p.view)]
                        .compactMap { $0 }.joined(separator: "  ·  "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let notable = p.notable {
                        HStack(spacing: 4) {
                            Image(systemName: "rosette")
                            Text(notable.tag)
                        }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Self.notableColor)
                            .lineLimit(1)
                        if !notable.about.isEmpty {
                            Text(notable.about)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .lineLimit(4)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                store.toggleSaved(p.id, view: match ? currentView : p.view)
            } label: {
                Image(systemName: store.isSaved(p.id) ? "star.fill" : "star")
                    .padding(.vertical, 6)
                    .padding(.leading, 12)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(store.isSaved(p.id) ? String(localized: "Unsave \(p.id)") : String(localized: "Save \(p.id)"))
        }
        // Long-press: a card about the person, then what can be done with them.
        .contextMenu {
            menu(p, match: match, inRecent: inRecent)
        } preview: {
            card(p)
        }
    }

    private static func profileURL(_ id: String) -> URL? {
        URL(string: "https://www.wikitree.com/wiki/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id))
    }

    private func title(_ key: String) -> String {
        apps.first { $0.key == key }?.title ?? appTitle(key) ?? key
    }

    /// The long-press menu: the latest Tree Apps and all of them, the profile, its biography read
    /// aloud, save, share, copy.
    @ViewBuilder private func menu(_ p: Person, match: Bool, inRecent: Bool) -> some View {
        let open: (String) -> Void = { key in
            dismiss()
            onPick(p.id, key)
        }
        Section {
            ForEach(store.recentApps(), id: \.self) { key in
                Button { open(key) } label: { Label(title(key), systemImage: "arrow.up.forward.app") }
            }
            if !apps.isEmpty {
                Menu {
                    ForEach(apps, id: \.key) { app in
                        Button(app.title) { open(app.key) }
                    }
                } label: {
                    Label("All Tree Apps", systemImage: "square.grid.2x2")
                }
            }
        }
        Section {
            Button {
                if let url = Self.profileURL(p.id) { profile = .init(url: url) }
            } label: {
                Label("WikiTree profile", systemImage: "person.crop.circle")
            }
            Button {
                if let url = Self.profileURL(p.id) { profile = .init(url: url, listen: true) }
            } label: {
                Label("Read biography", systemImage: "speaker.wave.2")
            }
            Button {
                store.toggleSaved(p.id, view: match ? currentView : p.view)
            } label: {
                Label(store.isSaved(p.id) ? String(localized: "Unsave") : String(localized: "Save"), systemImage: store.isSaved(p.id) ? "star.slash" : "star")
            }
            if let url = Self.profileURL(p.id) {
                ShareLink(item: url, subject: Text(p.name.isEmpty ? p.id : p.name),
                          message: Text(p.name.isEmpty ? p.id : String(localized: "\(p.name) (\(p.id)) on WikiTree"))) {
                    Label("Share profile link", systemImage: "square.and.arrow.up")
                }
            }
            Button {
                UIPasteboard.general.string = p.id
            } label: {
                Label("Copy WikiTree ID", systemImage: "doc.on.doc")
            }
        }
        if inRecent {
            Button(role: .destructive) {
                store.removeRecent(p.id)
            } label: {
                Label("Remove from Recent", systemImage: "clock.badge.xmark")
            }
        }
    }

    /// The long-press preview: who this is, without opening anything.
    private func card(_ p: Person) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(Color(red: 0x25 / 255, green: 0x42 / 255, blue: 0x2D / 255))
                Image(systemName: "person.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Color(red: 0xF2 / 255, green: 0xC1 / 255, blue: 0x4E / 255))
            }
            .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(p.name.isEmpty ? p.id : p.name).font(.headline)
                if !p.name.isEmpty { Text(p.id).font(.subheadline).foregroundStyle(.secondary) }
                if !p.dates.isEmpty { Text(p.dates).font(.subheadline).foregroundStyle(.secondary) }
                if let notable = p.notable {
                    Label(notable.tag, systemImage: "rosette")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Self.notableColor)
                    if !notable.about.isEmpty { Text(notable.about).font(.subheadline).lineLimit(6) }
                }
            }
        }
        .padding(16)
        .frame(width: 320, alignment: .leading)
        .background(Color(.systemBackground))
    }

    /// Names in the member's own tree, which voice search is steered towards.
    private var treeNames: NameSounds {
        let mine = store.saved + store.recent + [store.me].compactMap { $0 }
        return NameSounds(names: watchlist.people.map(\.name) + mine.map(\.name))
    }

    /// Birthplaces of the people on the watchlist, for putting right a place the phone misheard.
    private var treePlaces: NameSounds { NameSounds(names: watchlist.people.map(\.place), loose: true) }

    /// Listen for a name and put what was heard in the search box, for checking before Find.
    private func listen() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let names = treeNames
        let places = treePlaces
        voice.start(hints: names.hints() + places.hints(30)) { heard in
            // Of the recognizer's guesses, the one with most names from the tree; else its best.
            let searches = heard.map { text -> NameSearch in
                var q = names.correct(NameSearch(text))
                q.bornPlace = places.correctPlace(q.bornPlace)
                q.diedPlace = places.correctPlace(q.diedPlace)
                return q
            }
            let best = searches.enumerated().max { a, b in
                let sa = names.score(a.element), sb = names.score(b.element)
                return sa != sb ? sa < sb : a.offset > b.offset
            }?.element
            if let best, !best.isEmpty { draft = best.text }
            else { voice.note = String(localized: "No name was heard in “\(heard.first ?? "")”. Try again, or type it.") }
        }
    }

    /// Open Genie over the start screen, on the profile of the person the Tree Apps list is for
    /// (so Genie knows who "him" or "her" is), or WikiTree's home page with nobody.
    private func askGenie() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let question = genieQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        genieQuestion = ""
        let shown = [store.me].compactMap { $0 } + store.saved + store.recent + matches
        let known = shown.map { GenieNames.Known(id: $0.id, name: $0.name, onScreen: true, dates: $0.dates) }
            + watchlist.today.map { GenieNames.Known(id: $0.person.id, name: $0.person.name, onScreen: true, dates: $0.person.dates) }
            + watchlist.people.map { GenieNames.Known(id: $0.id, name: $0.name, onScreen: false) }
        askGenie(GenieAsk(question: question, known: known))
    }

    /// A question for Genie on its way: the people it may name, and whom names were found to mean.
    struct GenieAsk {
        var question: String
        var known: [GenieNames.Known]
        var chosen: [String: String] = [:]
        var unsure = ""
        var choices: [GenieNames.Known] = []
    }

    /// People the question names who are on the start screen go in as their WikiTree IDs, and Genie
    /// opens on the first of them (see [GenieNames]); a name that fits two of them is asked about
    /// first ("Which George do you mean?").
    private func askGenie(_ ask: GenieAsk) {
        let r = GenieNames.resolve(ask.question, people: ask.known, chosen: ask.chosen)
        if let unsure = r.unsure {
            var next = ask
            next.unsure = unsure
            next.choices = r.choices
            genieWhich = next
            return
        }
        profile = ShellModel.SheetURL(url: Genie.page(for: r.personId ?? appsFor), genie: r.question)
    }

    /// Open a typed WikiTree ID ("Windsor-1"), or look a name up and list the matches.
    private func go() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if text.range(of: #"^\S+-\d+$"#, options: .regularExpression) != nil {
            dismiss()
            onPick(text, currentView)
            return
        }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        searchRun += 1
        let run = searchRun
        foundBy = nil
        loadingMore = false
        guard !NameSearch(text).isEmpty else {
            searchNote = String(localized: "Add a name to search for, such as “John Smith, born 1850”.")
            return
        }
        suggestions = []
        seenSuggestions = []
        matches = []
        searchNote = String(localized: "Searching WikiTree…")
        search(run, text, NameSearch(text), placeDropped: false)
    }

    /// Look `query` up and list the matches. The last name is matched exactly as typed first;
    /// when nobody has it, WikiTree's variants of it are tried (a name is often spelled several
    /// ways), and the list says so. A place is easily misheard or spelled another way, so when
    /// still nobody matches with it, the search is tried once more without it, and says so.
    private func search(_ run: Int, _ text: String, _ query: NameSearch, placeDropped: Bool, variants: Bool = false) {
        store.search(query.text, variants: variants) { page in
            guard run == searchRun else { return }
            if let page, page.received == 0 {
                if !variants { return search(run, text, query, placeDropped: placeDropped, variants: true) }
                if !query.bornPlace.isEmpty || !query.diedPlace.isEmpty {
                    var anywhere = query
                    anywhere.bornPlace = ""
                    anywhere.diedPlace = ""
                    return search(run, text, anywhere, placeDropped: true, variants: false)
                }
            }
            guard let page else {
                matches = []
                searchNote = String(localized: "The search did not work. Check the connection and try again.")
                return
            }
            found = page.people
            foundTotal = page.total
            foundReceived = page.received
            foundHidden = page.hidden
            othersShown = PeopleStore.searchLimit
            foundBy = (query, variants, placeDropped)
            showMatches(text)
        }
    }

    /// List what has been found so far, with a note on how it was found or how to narrow it down.
    private func showMatches(_ text: String = "") {
        guard let by = foundBy else { return }
        matches = PeopleStore.ranked(found, others: othersShown)
        var note: String?
        if matches.isEmpty, foundHidden > 0 {
            note = nil
        } else if matches.isEmpty {
            note = by.query.hasMore || by.placeDropped
                ? String(localized: "Nobody found for “\(text)”. Try without the year or place.")
                : String(localized: "Nobody found for “\(text)”. Try a first name and a last name.")
        } else if by.placeDropped {
            note = String(localized: "Nobody matched that place, so these matches are from any place.")
        } else if by.variants {
            note = String(localized: "Nobody has that last name exactly, so these include other spellings of it.")
        } else if foundTotal > matches.count + foundHidden {
            note = by.query.first.isEmpty
                ? String(localized: "Showing \(matches.count) of \(foundTotal). Add a first name to narrow it down.")
                : by.query.born.isEmpty && by.query.bornPlace.isEmpty
                ? String(localized: "Showing \(matches.count) of \(foundTotal). Add a birth year or place to narrow it down.")
                : String(localized: "Showing \(matches.count) of \(foundTotal).")
        }
        let privacy = foundHidden > 0 ? String(localized: "Not shown due to privacy: \(foundHidden)") : nil
        let notes = [note, privacy].compactMap { $0 }
        searchNote = notes.isEmpty ? nil : notes.joined(separator: "\n")
    }

    private var canShowMore: Bool {
        foundBy != nil && (!matches.isEmpty || foundHidden > 0)
            && (found.filter { $0.notable == nil }.count > othersShown || foundReceived < foundTotal)
    }

    /// List more matches: those already fetched first, then the next page from WikiTree.
    private func showMore() {
        guard let by = foundBy, !loadingMore else { return }
        let others = found.filter { $0.notable == nil }.count
        if others >= othersShown + PeopleStore.searchLimit || foundReceived >= foundTotal {
            othersShown += PeopleStore.searchLimit
            return showMatches()
        }
        let run = searchRun
        loadingMore = true
        store.search(by.query.text, start: foundReceived, variants: by.variants) { page in
            guard run == searchRun else { return }
            loadingMore = false
            let known = Set(found.map { $0.id.lowercased() })
            let more = (page?.people ?? []).filter { !known.contains($0.id.lowercased()) }
            // Nothing new: the total was larger than what WikiTree will hand out, so stop here.
            if page?.received == 0 { foundTotal = foundReceived }
            foundReceived += page?.received ?? 0
            foundHidden += page?.hidden ?? 0
            found += more
            othersShown += PeopleStore.searchLimit
            showMatches()
        }
    }
}

// MARK: Logging in to WikiTree

/// A native WikiTree login: email and password (the phone's password manager can fill them), sent
/// to WikiTree's own login forms by a web view nobody sees. It shares the app's cookies, so the
/// member ends up logged in to the www.wikitree.com site and to the Tree Apps, as if they had used
/// the web pages. The password is not kept.
struct LoginView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var login = WikiTreeLogin()
    @State private var email = ""
    @State private var password = ""
    @State private var webPage: ShellModel.SheetURL?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .onSubmit(go)
                } footer: {
                    Text("Your email and password go only to WikiTree. The app does not keep them.")
                }
                if let error = login.error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                // (not once the site has taken the login: its page would only say so, and leaving
                // now would stop the Tree Apps part)
                if login.busy, login.slow, !login.onSite {
                    // WikiTree can be slow, and on some iPads the unseen login has stalled. Rather
                    // than leave a spinner with no way on, offer the WikiTree page itself.
                    Section {
                        Text("WikiTree is taking a while. You can keep waiting, or log in on the WikiTree page instead.")
                            .font(.callout)
                        Button("Log in on the WikiTree page") {
                            login.cancel()
                            // The site may have taken the login already and only be slow to say so;
                            // then the app finishes it, and the page isn't needed.
                            login.finishApps(within: 15) { ok in
                                if ok { dismiss() } else {
                                    webPage = .init(url: URL(string: "https://www.wikitree.com/index.php?title=Special:Userlogin")!)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button(action: go) {
                        HStack {
                            Text(login.busy ? String(localized: "Logging in…") : String(localized: "Log in")).fontWeight(.semibold)
                            Spacer()
                            if login.busy { ProgressView() }
                        }
                    }
                    .disabled(login.busy || email.isEmpty || password.isEmpty)
                    Button("Forgot your password? Use the WikiTree page") {
                        webPage = .init(url: URL(string: "https://www.wikitree.com/index.php?title=Special:Userlogin")!)
                    }
                    .font(.footnote)
                }
            }
            .navigationTitle("Log in to WikiTree")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(wtGreen, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { login.cancel(); dismiss() } }
            }
        }
        // The unseen login web view lives here, inside this sheet, so it is always in the window
        // the member is looking at (an iPad can have several of the app's windows open).
        .background(LoginWebHost(login: login).frame(width: 1, height: 1).allowsHitTesting(false))
        .onDisappear { login.cancel() }
        .tint(wtAccent)
        // WikiTree's page logs in to the site only, so the Tree Apps part follows when it closes.
        .sheet(item: $webPage, onDismiss: { login.finishApps { _ in dismiss() } }) { PageSheet(url: $0.url) }
    }

    private func go() {
        guard !login.busy, !email.isEmpty, !password.isEmpty else { return }
        login.logIn(email: email.trimmingCharacters(in: .whitespaces), password: password) { ok in
            password = ""
            if ok { dismiss() }
        }
    }
}

/// Posts the login to www.wikitree.com (the site, with "remember me"), then opens the Tree Apps
/// page, which logs in to the Tree Apps from that by itself, in a web view that is on screen but invisible, so the site's own
/// pages and scripts run as usual and the cookies land in the app's store.
@MainActor final class WikiTreeLogin: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    /// The login has run for a while without an answer: the form offers the WikiTree page.
    @Published private(set) var slow = false
    /// The site has taken the login; the Tree Apps part is under way.
    @Published private(set) var onSite = false
    /// A view inside the login sheet (see `LoginWebHost`) that holds the unseen web view.
    weak var host: UIView?

    private var web: WKWebView?
    private var step = 0
    private var tries = 0
    private var email = ""
    private var password = ""
    private var done: ((Bool) -> Void)?

    func logIn(email: String, password: String, done: @escaping (Bool) -> Void) {
        busy = true
        slow = false
        error = nil
        self.email = email
        self.password = password
        self.done = done
        // WikiTree's own login page, filled in and sent as a person would; that also takes care
        // of anything the site checks first (its firewall's challenge, a session cookie).
        let web = open("https://www.wikitree.com/index.php?title=Special:Userlogin")
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.web === web, self.busy else { return }
            self.slow = true
        }
        // A site login that hangs gives up after a minute. WikiTree can be slow (pages taking 25s
        // or more), and it may have logged the member in even though its last page has not finished
        // loading, so once the form was sent the Tree Apps page is tried before calling it a
        // failure. (The Tree Apps part has its own time limit.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, self.web === web, self.busy else { return }
            if self.step == 1 { self.appsLogin(web) } else if self.step == 0 {
                self.finish(false, String(localized: "WikiTree did not answer. Check the connection and try again."))
            }
        }
    }

    /// The Tree Apps part alone, for a member the site already has logged in: after WikiTree's own
    /// login page, or when a login stopped halfway. The Tree Apps page asks the API who is logged
    /// in to the site and finishes by itself, with no password. `done` gets false, and no error is
    /// shown, when nobody is logged in to the site.
    func finishApps(within seconds: Int = 45, done: @escaping (Bool) -> Void) {
        guard !busy else { return done(false) }
        busy = true
        slow = false
        error = nil
        self.done = done
        let web = open("https://www.wikitree.com/apps/")
        onSite = true
        step = Self.finishing
        Task { @MainActor in
            for _ in 0..<seconds {
                guard self.web === web, self.busy else { return }
                if await self.cookie("WikiTreeAPI_userName") { break }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard self.web === web else { return }
            let ok = await self.cookie("WikiTreeAPI_userName")
            guard self.web === web else { return }
            self.finish(ok, nil)
        }
    }

    /// `step` while `finishApps` runs, apart from the steps of `logIn`.
    private static let finishing = 10

    /// Load `address` in a new unseen web view.
    private func open(_ address: String) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        web.navigationDelegate = self
        // Off screen, or in a window nobody is looking at, WebKit pauses it and the login never
        // finishes. So it sits, unseen, inside the login sheet itself. Picking "the" key window
        // from the app's scenes was not safe: on an iPad with more than one of the app's windows
        // the first one found can be in the background.
        if let host, host.window != nil {
            host.addSubview(web)
        } else {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
            scene?.keyWindow?.addSubview(web)
        }
        self.web = web
        onSite = false
        step = 0
        tries = 0
        web.load(URLRequest(url: URL(string: address)!))
        return web
    }

    private func post(_ web: WKWebView, _ address: String, _ fields: [String: String]) {
        var request = URLRequest(url: URL(string: address)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        request.httpBody = fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&").data(using: .utf8)
        web.load(request)
    }

    private func cookie(_ suffix: String) async -> Bool {
        await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            .contains { $0.domain.hasSuffix("wikitree.com") && $0.name.hasSuffix(suffix) && !$0.value.isEmpty }
    }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in await self.pageDone(webView) }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        Task { @MainActor in self.failed(webView, error) }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                             withError error: Error) {
        Task { @MainActor in self.failed(webView, error) }
    }

    private func failed(_ webView: WKWebView, _ error: Error) {
        // A page replaced by the next one (a redirect done by script) is not a failure.
        guard webView === web, (error as NSError).code != NSURLErrorCancelled else { return }
        if step == Self.finishing { return finish(false, nil) }
        if step == 2 { apiLogin(webView) } else if step == 3 { finish(false, Self.appsFailed) } else {
            finish(false, String(localized: "The login did not go through. Check the connection and try again."))
        }
    }

    private func pageDone(_ webView: WKWebView) async {
        guard webView === web, busy else { return }
        if step == Self.finishing {
            // WikiTree asks for a login: nobody is logged in to the site after all.
            let form = try? await webView.evaluateJavaScript("!!document.querySelector('input[name=wpPassword], input[type=password]')") as? Bool
            if webView === web, form == true { finish(false, nil) }
            return
        }
        if step == 0 {
            let values = (try? JSONSerialization.data(withJSONObject: [email, password]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
            let result = try? await webView.evaluateJavaScript("(function(a){var e=document.querySelector('input[name=wpEmail]');var p=document.querySelector('input[name=wpPassword]')||document.querySelector('input[type=password]');var f=(e&&e.form)||(p&&p.form);if(!e||!p||!f){if(document.querySelector('#watchlistSuggestionForm, form[name=watchlistSuggestionForm]'))return 'already';return 'noform '+document.title+' | forms: '+[].map.call(document.forms,function(x){return (x.id||x.name||'?')+'['+[].map.call(x.elements,function(i){return i.name}).join(',')+']'}).join(' ');}e.value=a[0];p.value=a[1];var r=document.getElementById('wpRemember');if(r)r.checked=true;var b=document.getElementById('wpLoginattempt');if(b)b.click();else f.submit();return 'ok';})(" + values + ")") as? String
            if result == "ok" {
                step = 1
            } else if result == "already" {
                // The site already counts the member as logged in; only the Tree Apps part may be missing.
                if await cookie("WikiTreeAPI_userName") { finish(true, nil) } else { appsLogin(webView) }
            } else {
                // Not the login form yet (a firewall check reloads the page by itself).
                tries += 1
                if tries >= 3 { finish(false, String(localized: "The WikiTree login page did not open. Try the WikiTree page below.")) }
            }
            return
        }
        if step == 1 {
            // Logged in once the login form is gone; otherwise WikiTree says why on the page
            // (wrong password, unknown email, ...), or the page title shows where it ended up.
            let said = (try? await webView.evaluateJavaScript("(function(){if(document.querySelector('input[name=wpPassword]')){var m=document.querySelector('.errorbox, .error, .alert-danger, .warningbox');var t=m?m.innerText.trim():'';return 'fail:'+(t?t:'('+document.title+')');}return document.querySelector('a[href*=\"Special:\"], a[href*=\"/wiki/\"]')?'ok':'wait';})()") as? String) ?? ""
            guard webView === web, busy, step == 1 else { return }
            // Not a WikiTree page yet (its firewall's check, which reloads by itself).
            if said == "wait" { return }
            guard said == "ok" else {
                finish(false, "WikiTree did not log you in. " + said.replacingOccurrences(of: "fail:", with: ""))
                return
            }
            appsLogin(webView)
        } else if step == 2 {
            // The Tree Apps page sends someone the site has not logged in to its login form.
            let form = try? await webView.evaluateJavaScript("!!document.querySelector('input[name=wpPassword]')") as? Bool
            if webView === web, step == 2, form == true {
                finish(false, String(localized: "The login did not go through. Check the connection and try again."))
            }
        }
    }

    /// The Tree Apps login, once the site has taken the login. The Tree Apps page asks who is
    /// logged in to the site and finishes by itself, so that is tried first. Posting the login to
    /// the API as well used to be the only way here, but the API turns requests away when it has
    /// had too many ("Limit exceeded") and then never comes back to the Tree Apps page: the login
    /// hung for a minute and the start screen asked for it again. Now that is only the second try.
    /// Either way, the login is done when the cookie with the member's ID is there.
    private func appsLogin(_ webView: WKWebView) {
        step = 2
        onSite = true
        webView.load(URLRequest(url: URL(string: "https://www.wikitree.com/apps/")!))
        Task { @MainActor in
            for second in 0..<45 {
                guard self.web === webView, self.busy else { return }
                if await self.cookie("WikiTreeAPI_userName") {
                    if self.web === webView { self.finish(true, nil) }
                    return
                }
                if second == 25, self.web === webView, self.step == 2 { self.apiLogin(webView) }
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if self.web === webView { self.finish(false, Self.appsFailed) }
        }
    }

    private static let appsFailed = String(localized: "WikiTree has logged you in, but the Tree Apps did not answer. Wait a minute, then try again.")

    /// The Tree Apps login through the API, which comes back to the Tree Apps page to finish.
    private func apiLogin(_ webView: WKWebView) {
        step = 3
        post(webView, "https://api.wikitree.com/api.php",
             ["action": "clientLogin", "doLogin": "1", "returnURL": "https://www.wikitree.com/apps/",
              "wpEmail": email, "wpPassword": password])
    }

    /// Stop a login under way, quietly (the member cancelled or chose the WikiTree page).
    func cancel() {
        guard busy else { return }
        done = nil
        finish(false, nil)
    }

    private func finish(_ ok: Bool, _ message: String?) {
        guard busy else { return }
        busy = false
        slow = false
        error = message
        email = ""
        password = ""
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        let done = self.done
        self.done = nil
        done?(ok)
    }
}

/// An empty 1×1 view in the login sheet that holds `WikiTreeLogin`'s unseen web view.
private struct LoginWebHost: UIViewRepresentable {
    let login: WikiTreeLogin

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.isUserInteractionEnabled = false
        login.host = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { login.host = view }
}

/// Genie's ? on the start screen: what to type, as examples to tap (Genie's own, from WBE's chat.js),
/// and what an AI key adds, with Genie's own help on getting one and its full list of what it
/// understands. Mirrors PeopleDialog.genieHelp on Android.
private struct GenieHelp: View {
    enum Choice { case example(String), more, addKey }
    let hasKey: Bool
    let choose: (Choice) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(hasKey ? Genie.aiExamples : Genie.examples, id: \.self) { example in
                        Button { choose(.example(example)) } label: { Text(verbatim: "“\(example)”") }
                            .foregroundStyle(wtAccent)
                    }
                } header: {
                    Text(hasKey ? "Genie has your AI key, so you can ask in your own words. For example (tap one to try it):"
                                : "Without an AI key, Genie understands short searches, not questions. Searches like these work (tap one to try it):")
                        .textCase(nil)
                        .font(.callout)
                        .foregroundStyle(.primary)
                }
                if !hasKey {
                    Section {
                        Text("With an AI API key added in the Browser Extension's settings, Genie also takes questions in your own words, such as “Who were my great-grandparents?” or “Beacalls who emigrated to Australia”. You pay the AI company directly, usually very little, and some have free use.")
                            .font(.callout)
                        Button("Add an AI key") { choose(.addKey) }
                    }
                }
                Section {
                    Button("More examples") { choose(.more) }
                }
            }
            .navigationTitle("What to type in Genie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(wtAccent)
        .presentationDetents([.medium, .large])
    }
}
