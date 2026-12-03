import SwiftUI
import Combine
import UIKit
import WebKit

/// État global : onglets, favoris, historique, réglages. Persisté en JSON dans Application Support.
@MainActor
final class BrowserStore: ObservableObject {
    @Published var tabs: [BrowserTab] = []
    @Published var selectedTabID: UUID?
    @Published var bookmarks: [Bookmark] = []
    @Published var folders: [BookmarkFolder] = []
    /// Dossier à ouvrir dans l'écran Favoris (tuile de dossier touchée ailleurs).
    @Published var openFolder: UUID?
    @Published var history: [HistoryEntry] = []
    @Published var settings: Settings = Settings() { didSet { scheduleSave() } }

    // UI
    @Published var showTabs = false
    @Published var showMenu = false
    @Published var showPasswords = false
    /// « Enregistrer le mot de passe ? » / « Remplir avec Qafila » au-dessus de la barre.
    @Published var passwordOffer: PasswordOffer?
    @Published var showSettings = false
    @Published var showBookmarks = false
    @Published var showHistory = false
    @Published var showToolbarEditor = false
    @Published var showToolbarGallery = false
    @Published var isEditingAddress = false
    @Published var siteThemeColor: Color?
    @Published var barsHidden = false
    /// Thème effectif de l'interface (pour « assombrir seulement en mode sombre »).
    @Published var isDarkScheme = false { didSet { if oldValue != isDarkScheme { tabManager.refreshDarken() } } }
    /// Page de réglages ouverte directement (mode démo).
    @Published var settingsRoute: SettingsRoute?
    @Published var toast: String?

    let tabManager: TabManager
    let support = SupportStore()
    private var saveTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init() {
        tabManager = TabManager()
        load()
        applyDemoIfRequested()
        if tabs.isEmpty { newTab() }
        if selectedTabID == nil { selectedTabID = tabs.first?.id }
        tabManager.store = self
        // Progression, état de navigation… : les vues qui en ont besoin observent directement `tabManager` (pas de relais ici,
        // qui redessinerait toute l'interface à chaque tic de chargement).
        support.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &cancellables)
        // Fin du soutien (abonnement App Store) : retour à l'icône classique. En mode Stripe, l'icône Or est pour tout le monde.
        support.onSupportEnded = { [weak self] in
            guard let self, self.settings.appIcon.supportersOnly, !self.support.goldUnlocked else { return }
            self.settings.appIcon = .classic
        }
        if settings.appIcon.supportersOnly && !support.goldUnlocked { settings.appIcon = .classic }
        $tabs.sink { [weak self] tabs in
            self?.scheduleSave()
            if !tabs.contains(where: { $0.isPrivate }) { self?.tabManager.dropPrivateData() }
        }.store(in: &cancellables)
        $bookmarks.sink { [weak self] _ in self?.scheduleSave() }.store(in: &cancellables)
        $folders.sink { [weak self] _ in self?.scheduleSave() }.store(in: &cancellables)
        $history.sink { [weak self] _ in self?.scheduleSave() }.store(in: &cancellables)
        $selectedTabID.sink { [weak self] _ in self?.scheduleSave() }.store(in: &cancellables)
        $selectedTabID.dropFirst().sink { [weak self] id in
            guard let self, let id else { return }
            self.update(id) { $0.lastVisited = Date() }
            self.tabManager.suspendBackgroundIfNeeded(keeping: id)
        }.store(in: &cancellables)
        NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in guard let self, let id = self.selectedTabID else { return }; self.tabManager.suspendBackgroundIfNeeded(keeping: id) }
            .store(in: &cancellables)
        closeExpiredTabs()
        tabManager.prefetchFavicons()
    }

    /// Fermeture automatique des onglets inactifs (Réglages › Onglets).
    func closeExpiredTabs() {
        guard let limit = settings.autoCloseTabs.interval else { return }
        let now = Date()
        let expired = tabs.filter { $0.id != selectedTabID && now.timeIntervalSince($0.lastVisited) > limit }
        guard !expired.isEmpty else { return }
        for t in expired { tabManager.discard(t.id) }
        tabs.removeAll { t in expired.contains { $0.id == t.id } }
        if tabs.isEmpty { newTab() }
    }

    // MARK: Onglets
    var selectedTab: BrowserTab? { tabs.first { $0.id == selectedTabID } }
    var selectedIndex: Int? { tabs.firstIndex { $0.id == selectedTabID } }

    func newTab(url: URL? = nil, isPrivate: Bool = false, select: Bool = true) {
        var tab = BrowserTab(isPrivate: isPrivate)
        tab.url = url ?? newTabURL()
        tabs.append(tab)
        if select { selectedTabID = tab.id }
        haptic(.light)
    }

    func openTab(url: URL) { newTab(url: url) }

    func close(tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs.remove(at: idx)
        tabManager.discard(tabID)
        if selectedTabID == tabID { selectedTabID = tabs[safe: min(idx, tabs.count - 1)]?.id }
        if tabs.isEmpty { newTab() }
        haptic(.medium)
    }

    func closeAllTabs(privateOnly: Bool? = nil) {
        let doomed = tabs.filter { privateOnly == nil || $0.isPrivate == privateOnly }
        for t in doomed { tabManager.discard(t.id) }
        tabs.removeAll { t in doomed.contains { $0.id == t.id } }
        if settings.clearDataOnCloseAll && privateOnly != true { clearWebsiteData() }
        if tabs.isEmpty { newTab() }
        if selectedTab == nil { selectedTabID = tabs.last?.id }
        haptic(.heavy)
    }

    func clearWebsiteData() {
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
    }

    /// Ne publie que si l'onglet change vraiment (titre ou adresse identiques renvoyés par WebKit : aucun redessin).
    func update(_ tabID: UUID, _ change: (inout BrowserTab) -> Void) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var t = tabs[idx]
        change(&t)
        if t != tabs[idx] { tabs[idx] = t }
    }

    func newTabURL() -> URL? {
        switch settings.newTabPage {
        case .start: return nil
        case .blank: return URL(string: "about:blank")
        case .search: return settings.searchEngine.url(for: "", settings: settings).flatMap { u in
            var c = URLComponents(url: u, resolvingAgainstBaseURL: false); c?.query = nil; c?.path = ""; return c?.url }
        case .custom: return URL(string: settings.newTabCustomURL)
        }
    }

    // MARK: Navigation
    func navigate(_ text: String) {
        guard let tab = selectedTab else { return }
        let url = urlFromInput(text)
        tabManager.load(url, in: tab.id)
        isEditingAddress = false
    }

    func urlFromInput(_ raw: String) -> URL {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: t), let scheme = u.scheme, ["http", "https", "about", "file"].contains(scheme) { return u }
        let looksLikeHost = !t.contains(" ") && t.contains(".") && !t.hasSuffix(".")
        if looksLikeHost, let u = URL(string: (settings.upgradeToHTTPS ? "https://" : "http://") + t) { return u }
        return settings.searchEngine.url(for: t, settings: settings) ?? URL(string: "https://www.google.com")!
    }

    func perform(_ action: ToolbarAction) {
        guard let tab = selectedTab else { return }
        let web = tabManager.webView(for: tab.id)
        haptic(.light)
        switch action {
        case .back:
            if web.canGoBack { web.goBack() }
            else if let from = tabManager.openers[tab.id], tabs.contains(where: { $0.id == from }) {
                // Première page d'un onglet ouvert par un lien : retour à l'onglet d'origine (comme Safari).
                tabManager.openers[tab.id] = nil
                close(tabID: tab.id); selectedTabID = from
            }
        case .forward: web.goForward()
        case .reload: if tabManager.loadState.loading.contains(tab.id) { web.stopLoading() } else { web.reload() }
        case .stop: web.stopLoading()
        case .tabs: showTabs = true
        case .newTab: newTab()
        case .newPrivateTab: newTab(isPrivate: true)
        case .closeTab: close(tabID: tab.id)
        case .closeAllTabs: closeAllTabs()
        case .bookmarks: showBookmarks = true
        case .addBookmark: toggleBookmark(tab)
        case .history: showHistory = true
        case .share: share(tab)
        case .find: tabManager.findInPage(tab.id)
        case .blocker: toggleBlocker(tab); web.reload()
        case .darken: toggleDarken(tab)
        case .reader: tabManager.toggleReader(tab.id)
        case .javascript: toggleJavaScript(tab); web.reload()
        case .desktopSite: toggleDesktop(tab); web.reload()
        case .translate:
            if let u = tab.url, let t = URL(string: "https://translate.google.com/translate?sl=auto&tl=\(settings.translateLanguage.rawValue)&u=" + (u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")) { tabManager.load(t, in: tab.id) }
        case .scrollTop: web.evaluateJavaScript("window.scrollTo({top:0,behavior:'smooth'})")
        case .scrollBottom: web.evaluateJavaScript("window.scrollTo({top:document.body.scrollHeight,behavior:'smooth'})")
        case .home: tabManager.load(newTabURL(), in: tab.id)
        case .settings: showSettings = true
        case .customize: showToolbarEditor = true
        case .menu: showMenu.toggle()
        case .address: beginEditing()
        case .darkMode: settings.appearance = isDarkScheme ? .light : .dark
        case .separator: break
        }
    }

    func beginEditing() {
        showMenu = false
        barsHidden = false
        isEditingAddress = true
    }

    func copyAddress() {
        guard let u = selectedTab?.url else { return }
        UIPasteboard.general.url = u
        flash(L("Adresse copiée"))
    }

    func flash(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in if self?.toast == message { self?.toast = nil } }
    }

    // MARK: Réglages par site
    func isBlockerActive(for url: URL?) -> Bool {
        guard settings.blockerEnabled else { return false }
        guard let h = url?.host else { return true }
        return !settings.blockerDisabledHosts.contains(h)
    }
    func toggleBlocker(_ tab: BrowserTab) {
        guard let h = tab.url?.host else { return }
        if settings.blockerDisabledHosts.contains(h) { settings.blockerDisabledHosts.remove(h) } else { settings.blockerDisabledHosts.insert(h) }
        tabManager.applyRules()
    }
    func isJavaScriptEnabled(for url: URL?) -> Bool {
        guard settings.javascriptEnabled else { return false }
        guard let h = url?.host else { return true }
        return !settings.javascriptDisabledHosts.contains(h)
    }
    func toggleJavaScript(_ tab: BrowserTab) {
        guard let h = tab.url?.host else { settings.javascriptEnabled.toggle(); return }
        if settings.javascriptDisabledHosts.contains(h) { settings.javascriptDisabledHosts.remove(h) } else { settings.javascriptDisabledHosts.insert(h) }
    }
    /// Assombrir : réglage global (éventuellement limité au mode sombre), inversé par site via les exceptions.
    var darkenByDefault: Bool { settings.darkenSites && (!settings.darkenOnlyInDarkMode || isDarkScheme) }
    func isDarkened(_ tab: BrowserTab) -> Bool {
        guard let h = tab.url?.host else { return false }
        return darkenByDefault != settings.darkenHosts.contains(h)
    }
    func toggleDarken(_ tab: BrowserTab) {
        guard let h = tab.url?.host else { settings.darkenSites.toggle(); return }
        if settings.darkenHosts.contains(h) { settings.darkenHosts.remove(h) } else { settings.darkenHosts.insert(h) }
        tabManager.applyDarken(tab.id, enabled: isDarkened(tab))
    }
    func isDesktop(_ tab: BrowserTab) -> Bool { settings.desktopByDefault != (tab.url?.host.map { settings.desktopHosts.contains($0) } ?? false) }
    func toggleDesktop(_ tab: BrowserTab) {
        guard let h = tab.url?.host else { return }
        if settings.desktopHosts.contains(h) { settings.desktopHosts.remove(h) } else { settings.desktopHosts.insert(h) }
        tabManager.applyUserAgent(tab.id)
    }

    // MARK: Favoris & historique
    // MARK: Dossiers de favoris

    func subfolders(of parent: UUID?) -> [BookmarkFolder] { folders.filter { $0.parent == parent } }
    func bookmarks(in folder: UUID?) -> [Bookmark] {
        let ids = Set(folders.map(\.id))
        return bookmarks.filter { folder == nil ? ($0.folder == nil || !ids.contains($0.folder!)) : $0.folder == folder }
    }
    /// Favoris d'un dossier et de ses sous-dossiers (miniatures de la tuile du dossier).
    func bookmarksDeep(in folder: UUID) -> [Bookmark] {
        var set: Set<UUID> = [folder]
        var grew = true
        while grew {
            grew = false
            for f in folders {
                if let p = f.parent, set.contains(p), !set.contains(f.id) { set.insert(f.id); grew = true }
            }
        }
        let all = set
        return bookmarks.filter { b in b.folder.map { all.contains($0) } ?? false }
    }
    @discardableResult func addFolder(_ name: String, parent: UUID? = nil) -> UUID {
        let f = BookmarkFolder(name: String(name.prefix(120)), parent: parent)
        folders.append(f)
        return f.id
    }
    func renameFolder(_ id: UUID, _ name: String) { if let i = folders.firstIndex(where: { $0.id == id }) { folders[i].name = String(name.prefix(120)) } }
    /// Supprime un dossier : son contenu remonte dans le dossier parent (rien n'est perdu).
    func deleteFolder(_ id: UUID) {
        guard let f = folders.first(where: { $0.id == id }) else { return }
        for i in bookmarks.indices where bookmarks[i].folder == id { bookmarks[i].folder = f.parent }
        for i in folders.indices where folders[i].parent == id { folders[i].parent = f.parent }
        folders.removeAll { $0.id == id }
    }
    func move(_ bookmark: UUID, to folder: UUID?) { if let i = bookmarks.firstIndex(where: { $0.id == bookmark }) { bookmarks[i].folder = folder } }

    func isBookmarked(_ tab: BrowserTab) -> Bool { tab.url.map { u in bookmarks.contains { $0.url == u } } ?? false }
    func toggleBookmark(_ tab: BrowserTab) {
        guard let u = tab.url else { return }
        if let i = bookmarks.firstIndex(where: { $0.url == u }) { bookmarks.remove(at: i); flash(L("Retiré des favoris")) }
        else { bookmarks.insert(Bookmark(title: tab.displayTitle, url: u), at: 0); flash(L("Ajouté aux favoris")) }
    }
    func recordVisit(_ tab: BrowserTab) {
        guard !tab.isPrivate, let u = tab.url, u.scheme?.hasPrefix("http") == true else { return }
        if let last = history.first, last.url == u { history[0].title = tab.displayTitle; return }
        history.insert(HistoryEntry(title: tab.displayTitle, url: u), at: 0)
        if history.count > 2000 { history.removeLast(history.count - 2000) }
    }
    func clearHistory() { history.removeAll() }

    func share(_ tab: BrowserTab) {
        guard let u = tab.url else { return }
        let av = UIActivityViewController(activityItems: [u], applicationActivities: nil)
        UIApplication.shared.topViewController?.present(av, animated: true)
    }

    /// L'icône de l'écran d'accueil suit le réglage (y compris au lancement : retour à l'icône classique si le soutien a pris fin).
    func syncAppIcon() {
        let app = UIApplication.shared
        guard app.supportsAlternateIcons else { return }
        let wanted = settings.appIcon.iconName
        // iOS garde en cache l'image d'une icône alternative choisie avant une mise à jour : quand les icônes changent
        // (révision 2 = versions Sombre et Teintée), l'icône alternative est réappliquée une fois pour que l'écran
        // d'accueil prenne les nouvelles apparences.
        let revision = 2, key = "qafila.appIconRevision"
        let defaults = UserDefaults.standard
        if let current = app.alternateIconName, current == wanted, defaults.integer(forKey: key) < revision {
            defaults.set(revision, forKey: key)
            app.setAlternateIconName(nil) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { app.setAlternateIconName(current) { _ in } }
            }
            return
        }
        defaults.set(revision, forKey: key)
        guard app.alternateIconName != wanted else { return }
        app.setAlternateIconName(wanted) { _ in }
    }

    /// Générateurs gardés et préparés : la vibration part sans délai au toucher.
    private var feedback: [UIImpactFeedbackGenerator.FeedbackStyle: UIImpactFeedbackGenerator] = [:]
    func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard settings.haptics else { return }
        let g = feedback[style] ?? UIImpactFeedbackGenerator(style: style)
        feedback[style] = g
        g.impactOccurred()
        g.prepare()
    }

    // MARK: Mode démo (captures d'écran des stores) : lancer avec -QafilaDemo page|start|menu|tabs|grid|editor|gallery|settings|appearance|address
    private func applyDemoIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        // Diagnostic (CI) : -QafilaURL <adresse> ouvre une seule page ; -QafilaJS <script> l'exécute 9 s plus tard
        // (ex. remplir et envoyer un formulaire) ; -QafilaSearch <texte> part de la page de démarrage, ouvre la saisie
        // d'adresse (clavier) puis lance la recherche comme un vrai utilisateur.
        tabManager.startDebugTimer()
        func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if let raw = arg("-QafilaURL") ?? (arg("-QafilaSearch") != nil ? "" : nil) {
            settings = Settings()
            let tab = BrowserTab(url: raw.isEmpty ? nil : URL(string: raw))
            tabs = [tab]; selectedTabID = tab.id
            if let q = arg("-QafilaSearch") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.isEditingAddress = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in self?.navigate(q) }
            }
            if let js = arg("-QafilaJS") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in self?.tabManager.evaluate(js, in: tab.id) }
            }
            return
        }
        guard let i = args.firstIndex(of: "-QafilaDemo"), i + 1 < args.count else { return }
        var screen = args[i + 1]
        let forceDark = screen.hasSuffix("-dark")
        if forceDark { screen = String(screen.dropLast(5)) }
        let now = Date()
        let demo: [(String, String, Int)] = [
            ("https://fr.wikipedia.org/wiki/Caravane_(convoi)", "Caravane (convoi) — Wikipédia", 19),
            ("https://fr.wikipedia.org/wiki/Route_de_la_soie", "Route de la soie — Wikipédia", 24),
            ("https://fr.wikipedia.org/wiki/Sahara", "Sahara — Wikipédia", 41),
            ("https://www.lemonde.fr/sciences/", "Sciences — Le Monde", 6),
            ("https://www.marmiton.org/recettes/recette_pate-a-crepes_12372.aspx", "La meilleure recette de pâte à crêpes", 4),
            ("https://www.marmiton.org/recettes/recette_gateau-au-chocolat-fondant-rapide_166352.aspx", "Gâteau au chocolat fondant rapide", 3),
            ("https://fefe-kurylen.github.io/Qafila/", "Qafila — Assistance", 2),
            ("https://www.openstreetmap.org", "OpenStreetMap", 1),
        ]
        tabs = demo.enumerated().map { i, d in
            var t = BrowserTab(url: URL(string: d.0), title: d.1, readingMinutes: d.2)
            t.lastVisited = now.addingTimeInterval(Double(-i) * 600)
            return t
        }
        if screen == "start" { tabs.insert(BrowserTab(), at: 0) }
        selectedTabID = tabs.first?.id
        bookmarks = [("Wikipédia", "https://fr.wikipedia.org"), ("Le Monde", "https://www.lemonde.fr"), ("OpenStreetMap", "https://www.openstreetmap.org"),
                     ("GitHub", "https://github.com"), ("Marmiton", "https://www.marmiton.org"), ("Arte", "https://www.arte.tv")]
            .map { Bookmark(title: $0.0, url: URL(string: $0.1)!) }
        // Démonstration : deux dossiers façon Safari (tuiles aux miniatures).
        let video = BookmarkFolder(name: "Vidéo"), news = BookmarkFolder(name: "Actualités")
        folders = [video, news]
        bookmarks += [("YouTube", "https://www.youtube.com", video.id), ("Netflix", "https://www.netflix.com", video.id), ("Disney+", "https://www.disneyplus.com", video.id),
                      ("France Info", "https://www.francetvinfo.fr", news.id), ("BBC", "https://www.bbc.com", news.id)]
            .map { Bookmark(title: $0.0, url: URL(string: $0.1)!, folder: $0.2) }
        settings = Settings()
        if forceDark { settings.appearance = .dark }
        if screen == "grid" { settings.tabsLayout = .grid }
        if screen == "floating" { settings.toolbar.style = .floating }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self else { return }
            switch screen {
            case "menu": self.showMenu = true
            case "shrunk": self.barsHidden = true
            case "tabs", "grid": self.showTabs = true
            case "editor": self.showToolbarEditor = true
            case "settings": self.showSettings = true
            case "appearance": self.settingsRoute = .appearance; self.showSettings = true
            case "address": self.settingsRoute = .address; self.showSettings = true
            case "support": self.settingsRoute = .support; self.showSettings = true
            case "gallery": self.showToolbarGallery = true
            default: break
            }
        }
    }

    // MARK: Persistance
    private struct Snapshot: Codable { var tabs: [BrowserTab]; var selected: UUID?; var bookmarks: [Bookmark]; var folders: [BookmarkFolder]?; var history: [HistoryEntry]; var settings: Settings }
    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Qafila", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("state.json")
    }
    private func load() {
        guard let data = try? Data(contentsOf: fileURL), let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        tabs = s.tabs.filter { !$0.isPrivate }   // les onglets privés ne survivent pas au redémarrage
        // L'onglet sélectionné était privé (ou a disparu) : on reprend le dernier onglet visité.
        selectedTabID = tabs.contains { $0.id == s.selected } ? s.selected : tabs.max { $0.lastVisited < $1.lastVisited }?.id
        bookmarks = s.bookmarks
        folders = s.folders ?? []
        history = s.history
        settings = s.settings
    }
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled, let self else { return }
            let snap = Snapshot(tabs: self.tabs, selected: self.selectedTabID, bookmarks: self.bookmarks, folders: self.folders, history: self.history, settings: self.settings)
            if let data = try? JSONEncoder().encode(snap) { try? data.write(to: self.fileURL, options: .atomic) }
        }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

extension UIApplication {
    var topViewController: UIViewController? {
        let scene = connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive } ?? connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var vc = scene?.keyWindow?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }
}
