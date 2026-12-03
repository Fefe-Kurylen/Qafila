import SwiftUI
@preconcurrency import WebKit
import Combine

/// Progression et état de chargement, à part : seules la ligne de progression et l'icône Recharger les observent,
/// le reste de l'interface ne se redessine pas à chaque tic de chargement.
@MainActor
final class LoadState: ObservableObject {
    @Published var progress: [UUID: Double] = [:]
    @Published var loading: Set<UUID> = []
}

/// Icône d'un favori pour la page de démarrage.
struct StartIcon { let dataURL: String; let background: String; let fill: Bool }

extension UIImage {
    /// Réduction (côté le plus long = `side` px) pour les vignettes.
    func resized(to side: CGFloat) -> UIImage {
        let scale = min(1, side / max(size.width * self.scale, size.height * self.scale))
        guard scale < 1 else { return self }
        let target = CGSize(width: size.width * self.scale * scale, height: size.height * self.scale * scale)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }

    /// Couleur moyenne des bords de l'icône (fond de tuile assorti) et si elle peut remplir toute la tuile
    /// (grande icône, bords opaques, comme les icônes d'écran d'accueil). `nil` si l'image est illisible.
    func tileStyle() -> (color: UIColor, hex: String, fill: Bool)? {
        guard let cg = cgImage else { return nil }
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0, count = 0.0
        for y in 0..<n { for x in 0..<n where x == 0 || y == 0 || x == n - 1 || y == n - 1 {
            let i = (y * n + x) * 4
            r += Double(px[i]); g += Double(px[i + 1]); b += Double(px[i + 2]); a += Double(px[i + 3]); count += 1
        } }
        let alpha = a / count / 255
        let big = max(cg.width, cg.height) >= 96
        // Bords transparents : fond neutre (l'icône garde sa forme) ; sinon la couleur des bords.
        guard alpha > 0.6 else { return (UIColor.secondarySystemFill, "", false) }
        let c = UIColor(red: r / count / 255 / alpha, green: g / count / 255 / alpha, blue: b / count / 255 / alpha, alpha: 1)
        let hex = String(format: "#%02x%02x%02x", Int(min(255, r / count / alpha)), Int(min(255, g / count / alpha)), Int(min(255, b / count / alpha)))
        return (c, hex, big && alpha > 0.95)
    }
}

/// Icônes des sites favoris (grille façon Safari, page de démarrage), à part : seules les vues des favoris l'observent.
@MainActor
final class SiteIcons: ObservableObject {
    @Published var images: [String: UIImage] = [:]
}

/// Conserve une WKWebView par onglet (l'état de navigation survit aux changements d'onglet), applique les règles de blocage,
/// le mode sombre, le user agent, et remonte titre / URL / progression au store.
@MainActor
final class TabManager: NSObject, ObservableObject {
    weak var store: BrowserStore?
    let loadState = LoadState()
    @Published var navState: [UUID: (back: Bool, forward: Bool)] = [:]
    @Published var readerActive: Set<UUID> = []
    /// Couleur de fond de la page affichée (WebKit) : fondue sous l'heure en haut de l'écran, comme Safari.
    @Published var pageColor: UIColor?

    private var views: [UUID: WKWebView] = [:]
    private var observers: [UUID: [NSKeyValueObservation]] = [:]
    private var adsRules: WKContentRuleList?
    private var trackerRules: WKContentRuleList?
    private var cookieRules: WKContentRuleList?
    private let processPool = WKProcessPool()
    /// Données des onglets privés (cookies, cache) : créées avec le premier onglet privé, détruites avec le dernier.
    private var privateDataStore: WKWebsiteDataStore?
    /// Nombre maximal de pages gardées en mémoire ; au-delà, les moins récemment visitées sont libérées (rechargées à l'ouverture).
    static let maxLiveViews = 6
    // Icônes de site : une requête par hôte au plus (Data vide = aucune icône trouvée), trois téléchargements à la fois.
    private var faviconCache: [String: Data] = [:]
    private var faviconQueue: [(host: String, icon: String)] = []
    private var faviconWaiting: [String: [UUID]] = [:]
    private var faviconActive = 0
    let siteIcons = SiteIcons()
    /// Icônes gardées sur l'appareil (dossier Caches) : la grille des favoris s'affiche tout de suite au lancement.
    private static let iconFolder: URL = {
        let u = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("site-icons", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    private static func iconFile(_ host: String) -> URL { iconFolder.appendingPathComponent(host.replacingOccurrences(of: "/", with: "_")) }

    override init() {
        super.init()
        ContentBlocker.compile { [weak self] ads, trackers, cookies in
            Task { @MainActor in self?.adsRules = ads; self?.trackerRules = trackers; self?.cookieRules = cookies; self?.applyRules() }
        }
    }

    // MARK: Création
    func webView(for id: UUID) -> WKWebView {
        if let v = views[id] { return v }
        // Onglet déjà fermé (appel tardif pendant une animation) : une seule vue vide réutilisée, jamais une nouvelle
        // WKWebView (et un nouveau processus WebKit) à chaque appel — c'était la cause des blocages à la fermeture.
        guard let tab = store?.tabs.first(where: { $0.id == id }) else { return orphan }
        // Page vierge préparée à l'avance (onglets normaux) : le nouvel onglet s'affiche sans attendre la création de WebKit.
        let web: WKWebView
        if !tab.isPrivate, let ready = spare { web = ready; spare = nil } else { web = makeWebView(isPrivate: tab.isPrivate) }
        web.pageZoom = CGFloat(store?.settings.textZoom ?? 1)
        web.allowsBackForwardNavigationGestures = store?.settings.edgeSwipeNavigation ?? true
        views[id] = web
        observe(web, id: id)
        applyRules(to: web)
        applyUserAgent(id)
        if let url = tab.url { web.load(URLRequest(url: url)) } else { loadStartPage(web) }
        // Hors du cycle de rendu de SwiftUI (cette méthode est appelée depuis le conteneur de la page).
        Task { @MainActor [weak self] in self?.evictIfNeeded(keeping: id); self?.prepareSpareSoon() }
        return web
    }

    private lazy var orphan: WKWebView = { let w = WKWebView(frame: .zero); w.isUserInteractionEnabled = false; return w }()
    private var spare: WKWebView?
    /// Prépare la prochaine page vierge un peu après (jamais pendant une animation ou un chargement en cours d'affichage).
    private func prepareSpareSoon() {
        guard spare == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.spare == nil else { return }
            self.spare = self.makeWebView(isPrivate: false)
        }
    }

    private func makeWebView(isPrivate: Bool) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.processPool = processPool
        config.websiteDataStore = isPrivate ? privateStore() : .default()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.preferredContentMode = .mobile
        // Même signature que Safari : les sites (dont la connexion Google) traitent Qafila comme un vrai navigateur.
        config.applicationNameForUserAgent = "Version/18.0 Mobile/15E148 Safari/604.1"
        let controller = WKUserContentController()
        controller.add(LeakAvoider(self), name: "qafila")
        controller.addUserScript(WKUserScript(source: Scripts.pageInfo, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        controller.addUserScript(WKUserScript(source: Scripts.consentUnlock, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        // Mots de passe (shared/qafila-forms.js, FORMS.md) : dans un monde isolé, invisible pour la page ; jamais en privé.
        if !isPrivate, !ProcessInfo.processInfo.arguments.contains("-QafilaNoForms"), let forms = Self.formsScript {
            controller.addUserScript(WKUserScript(source: forms + Scripts.formsGlue, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.formsWorld))
            controller.add(LeakAvoider(self), contentWorld: Self.formsWorld, name: "qafilaForms")
        }
        config.userContentController = controller

        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isFindInteractionEnabled = true
        web.backgroundColor = .systemBackground
        web.isOpaque = false
        addPullToRefresh(web)
        return web
    }

    /// Comme Safari : tirer la page vers le bas depuis le haut la recharge.
    private func addPullToRefresh(_ web: WKWebView) {
        let rc = UIRefreshControl()
        rc.addTarget(self, action: #selector(pulledToRefresh(_:)), for: .valueChanged)
        web.scrollView.refreshControl = rc
    }

    /// Fin du rafraîchissement : la roue se range et la page revient exactement en haut (sous la barre d'état),
    /// sans le décalage que laisse UIRefreshControl avec nos marges de contenu.
    func finishRefresh(_ web: WKWebView) {
        guard let rc = web.scrollView.refreshControl, rc.isRefreshing else { return }
        rc.endRefreshing()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let sv = web.scrollView
            sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: -sv.adjustedContentInset.top), animated: true)
        }
    }

    @objc private func pulledToRefresh(_ rc: UIRefreshControl) {
        guard let web = views.values.first(where: { $0.scrollView.refreshControl === rc }) else { rc.endRefreshing(); return }
        store?.haptic(.light)
        if web.url?.scheme?.hasPrefix("http") == true { web.reload() } else { rc.endRefreshing() }
        // Filet de sécurité : la roue disparaît même si la page ne répond pas.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak web] in if let web { self?.finishRefresh(web) } }
    }

    private func privateStore() -> WKWebsiteDataStore {
        if let s = privateDataStore { return s }
        let s = WKWebsiteDataStore.nonPersistent()
        privateDataStore = s
        return s
    }

    /// Plus aucun onglet privé : les données de navigation privée disparaissent avec la dernière page.
    func dropPrivateData() { privateDataStore = nil }

    /// Garde au plus `maxLiveViews` pages vivantes : les moins récemment visitées sont libérées, jamais l'onglet sélectionné.
    private func evictIfNeeded(keeping id: UUID) {
        guard let store, views.count > Self.maxLiveViews else { return }
        let protected = Set([id, store.selectedTabID].compactMap { $0 })
        func visited(_ id: UUID) -> Date { store.tabs.first { $0.id == id }?.lastVisited ?? .distantPast }
        let victims = views.keys.filter { !protected.contains($0) }.sorted { visited($0) < visited($1) }
        for v in victims.prefix(views.count - Self.maxLiveViews) { discard(v) }
    }

    func discard(_ id: UUID) {
        observers[id]?.forEach { $0.invalidate() }
        observers[id] = nil
        if let web = views[id] {
            // Page arrêtée et délégués coupés : plus aucun rappel de WebKit pour un onglet fermé.
            web.stopLoading()
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.removeFromSuperview()
        }
        views[id] = nil
        loadState.progress[id] = nil; loadState.loading.remove(id); navState[id] = nil; readerActive.remove(id)
    }

    private func observe(_ web: WKWebView, id: UUID) {
        observers[id] = [
            // Progression arrondie au vingtième : quelques mises à jour par chargement au lieu de dizaines.
            web.observe(\.estimatedProgress) { [weak self] w, _ in Task { @MainActor in
                guard let load = self?.loadState else { return }
                let p = (w.estimatedProgress * 20).rounded() / 20
                if load.progress[id] != p { load.progress[id] = p }
            } },
            web.observe(\.isLoading) { [weak self] w, _ in Task { @MainActor in
                guard let load = self?.loadState else { return }
                if w.isLoading { if !load.loading.contains(id) { load.loading.insert(id) } } else if load.loading.contains(id) { load.loading.remove(id) }
            } },
            web.observe(\.title) { [weak self] w, _ in Task { @MainActor in self?.store?.update(id) { $0.title = w.title ?? "" } } },
            web.observe(\.url) { [weak self] w, _ in Task { @MainActor in
                guard let u = w.url, u.scheme != "about" else { return }
                self?.store?.update(id) { $0.url = u; $0.lastVisited = Date() }
                self?.readerActive.remove(id)
            } },
            web.observe(\.canGoBack) { [weak self] w, _ in Task { @MainActor in self?.setNav(id, w) } },
            web.observe(\.canGoForward) { [weak self] w, _ in Task { @MainActor in self?.setNav(id, w) } },
            // La zone sous la barre d'état (marge haute) prend la couleur de fond de la page : aucun aplat clair ou noir.
            web.observe(\.underPageBackgroundColor) { w, _ in Task { @MainActor in
                let c = w.underPageBackgroundColor ?? .systemBackground
                w.backgroundColor = c; w.scrollView.backgroundColor = c
            } },
            web.observe(\.themeColor) { [weak self] w, _ in Task { @MainActor in
                guard let store = self?.store, store.selectedTabID == id else { return }
                let c = w.themeColor.map { Color(uiColor: $0) }
                if store.siteThemeColor != c { store.siteThemeColor = c }
            } },
        ]
    }

    private func setNav(_ id: UUID, _ w: WKWebView) {
        let n = (back: w.canGoBack, forward: w.canGoForward)
        if let old = navState[id], old.back == n.back, old.forward == n.forward { return }
        navState[id] = n
    }

    // MARK: Navigation
    func load(_ url: URL?, in id: UUID) {
        let web = webView(for: id)
        readerActive.remove(id)
        if let url, url.scheme != "about" { web.load(URLRequest(url: url)); return }
        // Accueil ou page vide : l'onglet repart de zéro (adresse, titre, icône et temps de lecture de l'ancien site).
        store?.update(id) { $0.url = url; $0.title = ""; $0.faviconData = nil; $0.themeColorHex = nil; $0.readingMinutes = 0 }
        if store?.selectedTabID == id, store?.siteThemeColor != nil { store?.siteThemeColor = nil }
        if let url { web.load(URLRequest(url: url)) } else { loadStartPage(web) }
    }

    private func loadStartPage(_ web: WKWebView) {
        let icons = store?.settings.favoritesStyle != .letters
        // Icônes pour les 80 premiers favoris (page légère) ; les suivants, plus rarement vus, gardent leur initiale.
        let marks = (store?.bookmarks ?? []).prefix(300).enumerated().map { i, b in
            StartPage.Mark(id: b.id, title: b.title, url: b.url.absoluteString, icon: icons && i < 80 ? startIcon(for: b.url.host) : nil, folder: b.folder)
        }
        let folders = (store?.folders ?? []).map { StartPage.Folder(id: $0.id, name: $0.name, parent: $0.parent) }
        web.loadHTMLString(StartPage.html(dark: store?.isDarkScheme ?? false, bookmarks: Array(marks), folders: folders, iconGrid: icons, token: startToken), baseURL: nil)
    }

    /// Une icône de favori vient d'arriver : les pages de démarrage ouvertes sont redessinées (une fois, un peu plus tard).
    private var startRefresh: DispatchWorkItem?
    func refreshStartPagesSoon() {
        startRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refreshStartPages() }
        startRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func refreshStartPages() {
        guard let store else { return }
        for t in store.tabs where t.url == nil { if let web = views[t.id] { loadStartPage(web) } }
    }

    /// Réglages qui s'appliquent à toutes les pages ouvertes : zoom du texte, gestes de bord d'écran.
    func applySettings() {
        guard let s = store?.settings else { return }
        for web in views.values {
            let zoom = CGFloat(s.textZoom)
            if web.pageZoom != zoom { web.pageZoom = zoom }
            web.allowsBackForwardNavigationGestures = s.edgeSwipeNavigation
        }
    }

    func refreshDarken() {
        guard let store else { return }
        for (id, _) in views { if let tab = store.tabs.first(where: { $0.id == id }) { applyDarken(id, enabled: store.isDarkened(tab)) } }
    }

    /// Mode économie d'énergie : les onglets en arrière-plan libèrent leur page (rechargée à l'ouverture).
    func suspendBackgroundIfNeeded(keeping id: UUID) {
        guard store?.settings.suspendTabsInLowPower == true, ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for other in views.keys where other != id { discard(other) }
    }

    // MARK: Mots de passe

    static let formsWorld = WKContentWorld.world(name: "qafila")
    static let formsScript: String? = Bundle.main.url(forResource: "qafila-forms", withExtension: "js").flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// Messages du script des formulaires (données de la page, jamais des instructions) : proposer de remplir quand un
    /// champ de connexion prend le focus, proposer d'enregistrer quand un formulaire est envoyé.
    private func handleForms(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let web = message.webView, let id = tabID(for: web), let store,
              store.tabs.first(where: { $0.id == id })?.isPrivate == false,
              let raw = message.body as? String, raw.count < 64_000,
              let data = raw.data(using: .utf8), let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let origin = Passwords.origin(of: web.url) else { return }
        switch m["t"] as? String {
        case "observe":
            guard m["reason"] as? String == "focus", m["focused"] is String,
                  let forms = m["forms"] as? [[String: Any]], let f = forms.first, (f["origin"] as? String) == origin,
                  f["isSignup"] as? Bool != true else { return }
            let logins = Passwords.logins(for: origin)
            guard !logins.isEmpty, id == store.selectedTabID else { return }
            if store.passwordOffer?.kind == .save || store.passwordOffer?.kind == .update { return }
            store.passwordOffer = PasswordOffer(kind: .fill(logins.map(\.username)), tabID: id, origin: origin, form: f["form"] as? String)
        case "submit":
            guard let sub = m["sub"] as? [String: Any], (sub["origin"] as? String) == origin, !Passwords.isNever(origin) else { return }
            let user = String((sub["username"] as? String ?? "").prefix(256))
            let pass = String(((sub["newPassword"] as? String) ?? (sub["password"] as? String) ?? "").prefix(512))
            guard !pass.isEmpty else { return }
            let existing = Passwords.logins(for: origin).first { $0.username == user }
            let offer = PasswordOffer(kind: existing == nil ? .save : .update, tabID: id, origin: origin, username: user, password: pass)
            if existing != nil {
                // Même identifiant : ne demander « Mettre à jour ? » que si le mot de passe a vraiment changé.
                Passwords.password(origin: origin, username: user, reason: L("Vérifier le mot de passe enregistré")) { [weak store] old in
                    guard let store, old != pass else { return }
                    store.passwordOffer = offer
                }
            } else {
                store.passwordOffer = offer
            }
        default: break
        }
    }

    /// Remplit l'identifiant choisi après Face ID (origine revérifiée au moment du tap).
    func fill(username: String, offer: PasswordOffer) {
        let web = webView(for: offer.tabID)
        guard Passwords.origin(of: web.url) == offer.origin else { return }
        Passwords.password(origin: offer.origin, username: username, reason: L("Remplir le mot de passe de \(offer.host)")) { [weak web] pw in
            guard let web, let pw, Passwords.origin(of: web.url) == offer.origin else { return }
            var cred: [String: Any] = ["origin": offer.origin, "username": username, "password": pw]
            if let f = offer.form { cred["form"] = f }
            guard let json = try? JSONSerialization.data(withJSONObject: cred), let js = String(data: json, encoding: .utf8) else { return }
            web.evaluateJavaScript("window.__qafilaForms && window.__qafilaForms.fill(\(js))", in: nil, in: Self.formsWorld) { _ in }
        }
    }

    /// Exécute un script dans la page d'un onglet (diagnostic -QafilaJS).
    func evaluate(_ js: String, in id: UUID) { webView(for: id).evaluateJavaScript(js) }

    func findInPage(_ id: UUID) {
        webView(for: id).findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func toggleReader(_ id: UUID) {
        let web = webView(for: id)
        if readerActive.contains(id) { web.goBack(); readerActive.remove(id); return }
        web.evaluateJavaScript(Scripts.reader) { [weak self] result, _ in
            guard let json = result as? String, let data = json.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
            let dark = UITraitCollection.current.userInterfaceStyle == .dark
            let html = Scripts.readerPage(title: obj["title"] ?? "", byline: obj["byline"] ?? "", html: obj["html"] ?? "", host: obj["host"] ?? "", dark: dark)
            web.loadHTMLString(html, baseURL: URL(string: obj["url"] ?? ""))
            Task { @MainActor in self?.readerActive.insert(id) }
        }
    }

    // MARK: Règles, mode sombre, user agent
    func applyRules() { views.values.forEach { applyRules(to: $0) } }
    /// Listes séparées (pubs, traqueurs, bandeaux de cookies) ; un site en exception n'a aucune règle.
    private func applyRules(to web: WKWebView, url: URL? = nil) {
        let c = web.configuration.userContentController
        c.removeAllContentRuleLists()
        guard let store, store.isBlockerActive(for: url ?? web.url) else { return }
        if store.settings.blockAds, let l = adsRules { c.add(l) }
        if store.settings.blockTrackers, let l = trackerRules { c.add(l) }
        if store.settings.blockCookieBanners, let l = cookieRules { c.add(l) }
    }

    func applyDarken(_ id: UUID, enabled: Bool) {
        webView(for: id).evaluateJavaScript(Scripts.darken(enabled))
    }

    /// User agent de la page ; le mode de contenu (mobile / bureau) se décide à chaque navigation dans `decidePolicyFor`,
    /// car la configuration d'une WKWebView existante n'est qu'une copie.
    func applyUserAgent(_ id: UUID) {
        guard let store, let tab = store.tabs.first(where: { $0.id == id }) else { return }
        let web = webView(for: id)
        if !store.settings.customUserAgent.isEmpty { web.customUserAgent = store.settings.customUserAgent; return }
        web.customUserAgent = store.isDesktop(tab) ? "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15" : nil
    }

    /// Icônes des onglets restaurés mais pas encore ouverts (pour la liste des onglets) ; celles déjà connues alimentent le cache par hôte.
    func prefetchFavicons() {
        guard let store else { return }
        for t in store.tabs { if let h = t.url?.host, let d = t.faviconData, faviconCache[h] == nil { faviconCache[h] = d } }
        for t in store.tabs where t.faviconData == nil && !t.isPrivate { if let h = t.url?.host { fetchFavicon("", host: h, id: t.id) } }
    }

    /// Icône d'un site (mémoire, puis disque) ; sinon téléchargée en arrière-plan et publiée dans `siteIcons`.
    func icon(for host: String?) -> UIImage? {
        guard let host, !host.isEmpty else { return nil }
        if let img = siteIcons.images[host] { return img }
        if let d = faviconCache[host] ?? (try? Data(contentsOf: Self.iconFile(host))), !d.isEmpty, let img = UIImage(data: d) {
            faviconCache[host] = d
            DispatchQueue.main.async { [weak self] in if self?.siteIcons.images[host] == nil { self?.siteIcons.images[host] = img } }
            return img
        }
        if faviconCache[host] == nil, faviconWaiting[host] == nil {
            faviconQueue.append((host: host, icon: ""))
            faviconWaiting[host] = []
            startNextFavicon()
        }
        return nil
    }

    /// Icône prête pour la page de démarrage : image réduite (96 px, adresse data:), couleur de fond assortie à ses bords
    /// (l'icône se fond dans sa tuile) et « remplit » si l'icône est assez grande pour couvrir toute la tuile.
    func startIcon(for host: String?) -> StartIcon? {
        guard let host else { return nil }
        if let c = startIcons[host] { return c }
        guard let img = icon(for: host), let tile = img.tileStyle() else { return nil }
        let data = img.resized(to: 96).pngData() ?? Data()
        let icon = StartIcon(dataURL: "data:image/png;base64," + data.base64EncodedString(), background: tile.hex, fill: tile.fill)
        startIcons[host] = icon
        return icon
    }
    private var startIcons: [String: StartIcon] = [:]

    func applyUserAgentToOpenTabs() { for id in views.keys { applyUserAgent(id) } }

    /// Vignette d'une page vivante, à la largeur demandée (en points) plutôt qu'à la résolution de l'écran.
    func snapshot(_ id: UUID, width: CGFloat? = nil, completion: @escaping (UIImage?) -> Void) {
        guard let web = views[id] else { completion(nil); return }
        let config = WKSnapshotConfiguration()
        config.afterScreenUpdates = false
        if let width { config.snapshotWidth = NSNumber(value: Double(width)) }
        web.takeSnapshot(with: config) { img, _ in completion(img) }
    }

    private func tabID(for web: WKWebView) -> UUID? { views.first { $0.value === web }?.key }
    /// Passage en HTTPS : sites déjà basculés (et quand), et sites qui ne fonctionnent qu'en http.
    fileprivate var upgradedHosts: [String: Date] = [:]
    /// Onglet ouvert par un lien (target=_blank, window.open) → onglet d'origine : « Précédent » sur sa première page
    /// ferme l'onglet et revient à la page d'origine, comme Safari.
    var openers: [UUID: UUID] = [:]
    /// Type de la dernière navigation de chaque page (pour savoir s'il faut la remettre tout en haut à l'affichage).
    fileprivate var lastNavType: [ObjectIdentifier: WKNavigationType] = [:]
    /// Jeton de la page de démarrage : seuls les messages qui le portent peuvent ranger les favoris (une autre page
    /// about:blank ouverte par un site ne le connaît pas).
    let startToken = UUID().uuidString
    fileprivate var httpOnlyHosts: Set<String> = []
}

// MARK: - Délégués WebKit
extension TabManager: WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        let url = navigationAction.request.url
        preferences.allowsContentJavaScript = store?.isJavaScriptEnabled(for: url) ?? true
        if navigationAction.targetFrame?.isMainFrame == true { lastNavType[ObjectIdentifier(webView)] = navigationAction.navigationType }
        if let store, let id = tabID(for: webView), let tab = store.tabs.first(where: { $0.id == id }) {
            preferences.preferredContentMode = store.isDesktop(tab) ? .desktop : .mobile
        }
        if navigationAction.targetFrame?.isMainFrame == true { applyRules(to: webView, url: url) }
        // Passage automatique en HTTPS : seulement pour une simple ouverture de page (GET, pas un formulaire envoyé,
        // dont les réponses seraient perdues), et jamais deux fois pour un site qui renvoie lui-même vers http
        // (sinon la page tournait en boucle et ne s'affichait jamais).
        if let store, store.settings.upgradeToHTTPS, let u = url, u.scheme == "http", let host = u.host,
           navigationAction.targetFrame?.isMainFrame == true,
           (navigationAction.request.httpMethod ?? "GET") == "GET",
           navigationAction.navigationType != .formSubmitted, navigationAction.navigationType != .formResubmitted,
           !httpOnlyHosts.contains(host),
           var comps = URLComponents(url: u, resolvingAgainstBaseURL: false) {
            if let t = upgradedHosts[host], Date().timeIntervalSince(t) < 15 {
                // Le site vient de renvoyer vers http après notre passage en https : on le laisse en http.
                httpOnlyHosts.insert(host)
            } else {
                upgradedHosts[host] = Date()
                comps.scheme = "https"
                if let https = comps.url { webView.load(URLRequest(url: https)); decisionHandler(.cancel, preferences); return }
            }
        }
        // Liens externes (tel:, mailto:, stores)
        if let u = url, let scheme = u.scheme, !["http", "https", "about", "file", "data", "blob"].contains(scheme) {
            UIApplication.shared.open(u); decisionHandler(.cancel, preferences); return
        }
        decisionHandler(.allow, preferences)
    }

    /// La nouvelle page commence à s'afficher : la roue de « tirer pour recharger » se range dès maintenant.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        Self.dlog("didCommit \(webView.url?.absoluteString.prefix(80) ?? "")")
        finishRefresh(webView)
        showTopIfNew(webView)
        updatePageColor(webView)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak webView] in if let w = webView { self?.updatePageColor(w) } }
    }

    /// Couleur de fond de la page (onglet affiché seulement) ; page de démarrage = fond du système.
    func updatePageColor(_ web: WKWebView) {
        guard let id = tabID(for: web), id == store?.selectedTabID else { return }
        let c: UIColor? = store?.tabs.first(where: { $0.id == id })?.url == nil ? nil : web.underPageBackgroundColor
        if c != pageColor { pageColor = c }
    }

    /// Nouvelle page ou page actualisée : WebKit la place à y = 0, c'est-à-dire SOUS la barre d'état (la marge du haut
    /// est posée à la main, contentInset). On la ramène tout en haut, juste sous la barre d'état, sauf pour
    /// Précédent / Suivant (WebKit y remet la position d'avant) et une adresse avec #ancre.
    private func showTopIfNew(_ web: WKWebView) {
        let type = lastNavType.removeValue(forKey: ObjectIdentifier(web))
        guard type != .backForward, web.url?.fragment == nil else { return }
        let fix = { [weak web] in
            guard let sv = web?.scrollView, !sv.isTracking, !sv.isDragging else { return }
            let top = -sv.adjustedContentInset.top
            // Actualiser : toujours le haut de la page ; nouvelle page : seulement si WebKit l'a laissée sous la barre d'état.
            if type == .reload ? sv.contentOffset.y > top : (sv.contentOffset.y > top && sv.contentOffset.y <= 1) {
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: top), animated: false)
            }
        }
        DispatchQueue.main.async(execute: fix)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: fix)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: fix)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Self.dlog("didFinish \(webView.url?.absoluteString.prefix(80) ?? "")")
        finishRefresh(webView)
        updatePageColor(webView)
        guard let id = tabID(for: webView), let store else { return }
        if let tab = store.tabs.first(where: { $0.id == id }) {
            store.recordVisit(tab)
            if store.isDarkened(tab) { applyDarken(id, enabled: true) }
        }
    }

    /// Processus web tué par le système : la page visible est rechargée, une page d'arrière-plan est libérée (rechargée à l'ouverture).
    // MARK: Journal de diagnostic (-QafilaDebugLog, simulateur de la CI seulement)

    static let debugLog = ProcessInfo.processInfo.arguments.contains("-QafilaDebugLog")
    static func dlog(_ s: String) {
        guard debugLog, let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let line = "\(String(format: "%.2f", Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 1000))) \(s)\n"
        let url = dir.appendingPathComponent("qafila-debug.log")
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? Data(line.utf8).write(to: url) }
    }
    func startDebugTimer() {
        guard Self.debugLog else { return }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let id = self.store?.selectedTabID else { return }
                let w = self.webView(for: id)
                Self.dlog("etat url=\(w.url?.absoluteString.prefix(60) ?? "nil") loading=\(w.isLoading) prog=\(w.estimatedProgress) frame=\(w.frame) win=\(w.window != nil) super=\(w.superview.map { "\($0.bounds)" } ?? "nil") hidden=\(w.isHidden) alpha=\(w.alpha) offset=\(w.scrollView.contentOffset.y) inset=\(w.scrollView.contentInset.top),\(w.scrollView.contentInset.bottom) contentH=\(w.scrollView.contentSize.height)")
            }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        Self.dlog("PROCESSUS TERMINÉ")
        guard let id = tabID(for: webView) else { return }
        readerActive.remove(id)
        guard store?.selectedTabID == id else { discard(id); return }
        if webView.url?.scheme?.hasPrefix("http") == true { webView.reload() } else { load(store?.tabs.first { $0.id == id }?.url, in: id) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { Self.dlog("didFail \(error)"); showError(webView, error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { Self.dlog("didFailProvisional \(error)"); showError(webView, error) }
    private func showError(_ web: WKWebView, _ error: Error) {
        finishRefresh(web)
        let e = error as NSError
        guard e.code != NSURLErrorCancelled, e.code != 102 else { return }
        web.loadHTMLString(StartPage.error(message: e.localizedDescription, url: e.userInfo[NSURLErrorFailingURLStringErrorKey] as? String ?? ""), baseURL: nil)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // target=_blank / window.open : nouvel onglet construit avec la configuration fournie par WebKit, pour que la page
        // d'origine garde son lien avec la fenêtre (connexions Google / Apple, paiements, sites interactifs qui
        // communiquent avec leur fenêtre). Sans cela la fenêtre s'ouvrait vide ou ne renvoyait jamais sa réponse.
        guard let store else { return nil }
        let isPrivate = store.tabs.first { $0.id == tabID(for: webView) }?.isPrivate ?? store.selectedTab?.isPrivate ?? false
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isFindInteractionEnabled = true
        web.backgroundColor = .systemBackground
        web.isOpaque = false
        web.pageZoom = CGFloat(store.settings.textZoom)
        web.allowsBackForwardNavigationGestures = store.settings.edgeSwipeNavigation
        addPullToRefresh(web)
        var tab = BrowserTab(isPrivate: isPrivate)
        tab.url = navigationAction.request.url
        if let from = tabID(for: webView) { openers[tab.id] = from }
        views[tab.id] = web
        observe(web, id: tab.id)
        store.tabs.append(tab)
        store.selectedTabID = tab.id
        return web
    }

    /// La page a fermé sa fenêtre (window.close) : l'onglet ouvert pour elle se ferme.
    func webViewDidClose(_ webView: WKWebView) {
        guard let id = tabID(for: webView) else { return }
        store?.close(tabID: id)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: webView.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        UIApplication.shared.topViewController?.present(a, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: webView.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: L("Annuler"), style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        UIApplication.shared.topViewController?.present(a, animated: true)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "qafilaForms" { handleForms(message); return }
        if let body = message.body as? [String: Any], body["type"] as? String == "start" {
            guard body["token"] as? String == startToken, message.frameInfo.isMainFrame, let web = message.webView else { return }
            arrangeFavorites(body)
            // Déplacement : la page a déjà bougé la tuile. Dossier créé ou rempli : pages de démarrage redessinées.
            if body["op"] as? String != "place" {
                for (id, w) in views where w === web || store?.tabs.first(where: { $0.id == id })?.url == nil { loadStartPage(w) }
            }
            return
        }
        guard let body = message.body as? [String: Any], body["type"] as? String == "pageInfo",
              let web = message.webView, let id = tabID(for: web) else { return }
        let minutes = body["minutes"] as? Int ?? 0
        let color = body["color"] as? String ?? ""
        let icon = body["icon"] as? String ?? ""
        let previous = store?.tabs.first(where: { $0.id == id })?.themeColorHex
        store?.update(id) { $0.readingMinutes = minutes; if !color.isEmpty { $0.themeColorHex = color } }
        if let store, store.selectedTabID == id, !color.isEmpty, store.siteThemeColor == nil || previous != color {
            store.siteThemeColor = Color(hex: color)
        }
        fetchFavicon(icon, host: web.url?.host, id: id)
    }

    /// Favoris rangés depuis la page de démarrage (appui long puis glisser) : avant / après un élément du même type,
    /// dans un dossier, ou deux favoris réunis dans un nouveau dossier.
    private func arrangeFavorites(_ m: [String: Any]) {
        guard let store, let id = (m["id"] as? String).flatMap(UUID.init) else { return }
        switch m["op"] as? String {
        case "into":
            if let f = (m["folder"] as? String).flatMap(UUID.init) { store.move(id, to: f) }
        case "merge":
            guard let other = (m["with"] as? String).flatMap(UUID.init), let b = store.bookmarks.first(where: { $0.id == other }) else { return }
            let f = store.addFolder(L("Dossier"), parent: b.folder)
            store.move(other, to: f); store.move(id, to: f)
        case "place":
            guard let ref = (m["ref"] as? String).flatMap(UUID.init) else { return }
            let after = m["after"] as? Bool ?? false
            if m["kind"] as? String == "f" {
                guard let i = store.folders.firstIndex(where: { $0.id == id }) else { return }
                let item = store.folders.remove(at: i)
                guard let j = store.folders.firstIndex(where: { $0.id == ref }) else { store.folders.insert(item, at: i); return }
                store.folders.insert(item, at: after ? j + 1 : j)
            } else {
                guard let i = store.bookmarks.firstIndex(where: { $0.id == id }) else { return }
                let item = store.bookmarks.remove(at: i)
                guard let j = store.bookmarks.firstIndex(where: { $0.id == ref }) else { store.bookmarks.insert(item, at: i); return }
                store.bookmarks.insert(item, at: after ? j + 1 : j)
            }
        default: break
        }
    }

    func fetchFavicon(_ icon: String, host: String?, id: UUID) {
        guard let host else { return }
        if let data = faviconCache[host] { setFavicon(data, for: id); return }
        if faviconWaiting[host] == nil { faviconQueue.append((host: host, icon: icon)) }
        faviconWaiting[host, default: []].append(id)
        startNextFavicon()
    }

    private func setFavicon(_ data: Data, for id: UUID) {
        guard !data.isEmpty else { return }
        store?.update(id) { if $0.faviconData != data { $0.faviconData = data } }
    }

    private func startNextFavicon() {
        guard faviconActive < 3, !faviconQueue.isEmpty else { return }
        let (host, icon) = faviconQueue.removeFirst()
        faviconActive += 1
        let candidates = [icon, "https://\(host)/apple-touch-icon.png", "https://\(host)/favicon.ico"].filter { !$0.isEmpty }
        Task.detached {
            let found = await Self.downloadFavicon(candidates)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.faviconCache[host] = found
                if !found.isEmpty, let img = UIImage(data: found) {
                    try? found.write(to: Self.iconFile(host), options: .atomic)
                    self.siteIcons.images[host] = img
                    self.refreshStartPagesSoon()
                }
                for id in self.faviconWaiting.removeValue(forKey: host) ?? [] { self.setFavicon(found, for: id) }
                self.faviconActive -= 1
                self.startNextFavicon()
            }
        }
    }

    /// Première image valide parmi les adresses candidates (Data vide si aucune).
    nonisolated private static func downloadFavicon(_ candidates: [String]) async -> Data {
        for c in candidates {
            guard let u = URL(string: c), let result = try? await URLSession.shared.data(from: u),
                  (result.1 as? HTTPURLResponse)?.statusCode == 200, result.0.count < 400_000, UIImage(data: result.0) != nil else { continue }
            return result.0
        }
        return Data()
    }
}

/// Évite le cycle de rétention WKUserContentController → handler.
@MainActor
final class LeakAvoider: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

extension Color {
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 3, let v = UInt64(s.count == 3 ? s.map { "\($0)\($0)" }.joined() : s, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
