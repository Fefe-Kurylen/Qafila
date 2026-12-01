import SwiftUI

// MARK: - Recherche

enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case duckduckgo, kagi, qwant, brave, startpage, ecosia, google, bing, searxng, qafila, custom
    var id: String { rawValue }
    /// Moteurs proposés dans les réglages (DuckDuckGo n'est plus proposé).
    static var selectable: [SearchEngine] { allCases.filter { $0 != .duckduckgo } }
    var label: String {
        switch self {
        case .duckduckgo: return L("DuckDuckGo")
        case .kagi: return L("Kagi")
        case .qwant: return L("Qwant")
        case .brave: return L("Brave Search")
        case .startpage: return L("Startpage")
        case .ecosia: return L("Ecosia")
        case .google: return L("Google")
        case .bing: return L("Bing")
        case .searxng: return L("SearXNG (instance)")
        case .qafila: return L("Qafila (mon serveur)")
        case .custom: return L("Personnalisé")
        }
    }
    var needsBaseURL: Bool { self == .qafila || self == .searxng }

    /// Caractères laissés tels quels dans la requête ; tout le reste (espaces, &, +, #, =…) est encodé pour arriver intact au moteur.
    static let queryAllowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    func url(for query: String, settings s: Settings) -> URL? {
        let q = query.addingPercentEncoding(withAllowedCharacters: Self.queryAllowed) ?? query
        let b = s.searchBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        switch self {
        // DuckDuckGo n'est plus proposé : un ancien choix est traité comme Google.
        case .duckduckgo: return SearchEngine.google.url(for: query, settings: s)
        case .kagi: return URL(string: "https://kagi.com/search?q=\(q)")
        case .qwant: return URL(string: "https://www.qwant.com/?q=\(q)")
        case .brave: return URL(string: "https://search.brave.com/search?q=\(q)\(s.hideAIAnswers ? "&summary=0" : "")")
        case .startpage: return URL(string: "https://www.startpage.com/do/search?q=\(q)")
        case .ecosia: return URL(string: "https://www.ecosia.org/search?q=\(q)")
        // Google : page complète (cartes, fiches d'établissement, résultats les plus pertinents d'abord) ; plus de filtre « Web » (udm=14).
        case .google: return URL(string: "https://www.google.com/search?q=\(q)")
        case .bing: return URL(string: "https://www.bing.com/search?q=\(q)")
        case .searxng: return URL(string: "\(b.isEmpty ? "https://searx.be" : b)/search?q=\(q)")
        case .qafila: return URL(string: "\(b.isEmpty ? "https://qafila.example.com" : b)/?q=\(q)")
        case .custom:
            let t = s.customSearchTemplate.contains("%s") ? s.customSearchTemplate : "https://www.google.com/search?q=%s"
            return URL(string: t.replacingOccurrences(of: "%s", with: q))
        }
    }

    func suggestURL(settings s: Settings) -> String? {
        switch self {
        case .qafila: return s.searchBaseURL.isEmpty ? nil : s.searchBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/api/suggest?q="
        case .bing: return "https://api.bing.com/osjson.aspx?query="
        default: return "https://suggestqueries.google.com/complete/search?client=firefox&q="
        }
    }
}

enum SuggestionsMode: String, Codable, CaseIterable, Identifiable {
    case everywhere, notPrivate, never
    var id: String { rawValue }
    var label: String { switch self { case .everywhere: return L("Partout"); case .notPrivate: return L("Sauf en navigation privée"); case .never: return L("Jamais") } }
}

// MARK: - Apparence

enum Appearance: String, Codable, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String { switch self { case .system: return L("Système"); case .light: return L("Clair"); case .dark: return L("Sombre") } }
    var colorScheme: ColorScheme? { switch self { case .system: return nil; case .light: return .light; case .dark: return .dark } }
}

enum AccentColor: String, Codable, CaseIterable, Identifiable {
    case mono, indigo, blue, teal, green, orange, pink, red
    var id: String { rawValue }
    var label: String {
        switch self { case .mono: return L("Monochrome"); case .indigo: return L("Indigo"); case .blue: return L("Bleu"); case .teal: return L("Turquoise"); case .green: return L("Vert"); case .orange: return L("Orange"); case .pink: return L("Rose"); case .red: return L("Rouge") }
    }
    var color: Color {
        switch self {
        case .mono: return Color.primary
        case .indigo: return Color(red: 0.43, green: 0.36, blue: 0.99)
        case .blue: return Color(red: 0.02, green: 0.38, blue: 1.0)
        case .teal: return Color(red: 0.17, green: 0.62, blue: 0.68)
        case .green: return Color(red: 0.01, green: 0.58, blue: 0.36)
        case .orange: return Color(red: 0.95, green: 0.43, blue: 0.08)
        case .pink: return Color(red: 0.90, green: 0.27, blue: 0.53)
        case .red: return Color(red: 0.88, green: 0.22, blue: 0.21)
        }
    }
}

/// Couleur de fond de la barre (comme la palette de Quiche), choisie séparément pour le mode clair et le mode sombre.
enum BarColor: String, Codable, CaseIterable, Identifiable {
    case auto, white, mist, lilac, blush, slate, graphite, black
    var id: String { rawValue }
    var label: String {
        switch self { case .auto: return L("Auto (couleur du site)"); case .white: return L("Blanc"); case .mist: return L("Gris clair"); case .lilac: return L("Lilas"); case .blush: return L("Rose"); case .slate: return L("Ardoise"); case .graphite: return L("Graphite"); case .black: return L("Noir") }
    }
    var color: Color? {
        switch self {
        case .auto: return nil
        case .white: return Color(red: 1, green: 1, blue: 1)
        case .mist: return Color(red: 0.949, green: 0.949, blue: 0.957)
        case .lilac: return Color(red: 0.937, green: 0.922, blue: 0.973)
        case .blush: return Color(red: 0.973, green: 0.886, blue: 0.914)
        case .slate: return Color(red: 0.494, green: 0.565, blue: 0.651)
        case .graphite: return Color(red: 0.173, green: 0.173, blue: 0.180)
        case .black: return Color(red: 0, green: 0, blue: 0)
        }
    }
}

enum ToolbarStyle: String, Codable, CaseIterable, Identifiable {
    case classic, glass, floating
    var id: String { rawValue }
    var label: String { switch self { case .classic: return L("Classique"); case .glass: return L("Verre"); case .floating: return L("Flottante") } }
}

enum ToolbarPosition: String, Codable, CaseIterable, Identifiable {
    case bottom, top
    var id: String { rawValue }
    var label: String { self == .bottom ? L("En bas") : L("En haut") }
}

enum ButtonWeight: String, Codable, CaseIterable, Identifiable {
    case thin, regular, bold
    var id: String { rawValue }
    var label: String { switch self { case .thin: return L("Fine"); case .regular: return L("Normale"); case .bold: return L("Grasse") } }
    /// « Normale » = poids des icônes de Safari (regular) ; « Fine » plus légère, « Grasse » plus appuyée.
    var fontWeight: Font.Weight { switch self { case .thin: return .regular; case .regular: return .medium; case .bold: return .semibold } }
    var stroke: CGFloat { switch self { case .thin: return 1.45; case .regular: return 1.85; case .bold: return 2.3 } }
}

/// Affichage des favoris (saisie d'adresse, page de démarrage) : grandes icônes de sites façon Safari, ou lettres en ligne.
enum FavoritesStyle: String, Codable, CaseIterable, Identifiable {
    case icons, letters
    var id: String { rawValue }
    var label: String { self == .icons ? L("Icônes (grille)") : L("Lettres (ligne)") }
}

/// Taille de l'interface (barre, menu, onglets) : multiplie les dimensions et les polices de la barre.
enum InterfaceSize: String, Codable, CaseIterable, Identifiable {
    case compact, standard, large
    var id: String { rawValue }
    var label: String { switch self { case .compact: return L("Compacte"); case .standard: return L("Normale"); case .large: return L("Grande") } }
    var scale: CGFloat { switch self { case .compact: return 0.9; case .standard: return 1; case .large: return 1.12 } }
}

enum MenuIconStyle: String, Codable, CaseIterable, Identifiable {
    case dots, dotsCircle, linesCircle
    var id: String { rawValue }
    var label: String { switch self { case .dots: return L("Points"); case .dotsCircle: return L("Points cerclés"); case .linesCircle: return L("Lignes cerclées") } }
    var symbol: String { switch self { case .dots: return "ellipsis"; case .dotsCircle: return "ellipsis.circle"; case .linesCircle: return "line.3.horizontal.circle" } }
}

enum ScrollBehavior: String, Codable, CaseIterable, Identifiable {
    case fixed, shrink, hide
    var id: String { rawValue }
    var label: String { switch self { case .fixed: return L("Fixe"); case .shrink: return L("Réduire"); case .hide: return L("Masquer") } }
}

enum AppIconChoice: String, Codable, CaseIterable, Identifiable {
    case classic, dark, ink, desert, gold
    var id: String { rawValue }
    var label: String { switch self { case .classic: return L("Classique"); case .dark: return L("Nuit"); case .ink: return L("Encre"); case .desert: return L("Désert"); case .gold: return L("Or") } }
    /// Nom de l'icône alternative (nil = icône principale).
    var iconName: String? { switch self { case .classic: return nil; case .dark: return "AppIcon-Dark"; case .ink: return "AppIcon-Ink"; case .desert: return "AppIcon-Desert"; case .gold: return "AppIcon-Gold" } }
    var preview: String { switch self { case .classic: return "PreviewIcon-Classic"; case .dark: return "PreviewIcon-Dark"; case .ink: return "PreviewIcon-Ink"; case .desert: return "PreviewIcon-Desert"; case .gold: return "PreviewIcon-Gold" } }
    /// Réservée aux personnes qui soutiennent Qafila.
    var supportersOnly: Bool { self == .gold }
}

// MARK: - Barre d'adresse

enum AddressStyle: String, Codable, CaseIterable, Identifiable {
    case safari, card, fullURL, domainPill, titleReading, centered, hidden
    var id: String { rawValue }
    var label: String {
        switch self { case .safari: return L("Comme Safari"); case .card: return L("Carte"); case .fullURL: return L("Adresse complète"); case .domainPill: return L("Domaine centré"); case .titleReading: return L("Titre et lecture"); case .centered: return L("Centré sans carte"); case .hidden: return L("Masquée") }
    }
}

enum AddressTapAction: String, Codable, CaseIterable, Identifiable {
    case edit, menu
    var id: String { rawValue }
    var label: String { self == .edit ? L("Modifier l'adresse") : L("Ouvrir le menu") }
}

enum AddressLongPressAction: String, Codable, CaseIterable, Identifiable {
    case menu, copy, none
    var id: String { rawValue }
    var label: String { switch self { case .menu: return L("Ouvrir le menu"); case .copy: return L("Copier l'adresse"); case .none: return L("Rien") } }
}

// MARK: - Onglets

enum TabsLayout: String, Codable, CaseIterable, Identifiable {
    case list, grid
    var id: String { rawValue }
    var label: String { self == .list ? L("Liste") : L("Grille") }
}

enum TabsSort: String, Codable, CaseIterable, Identifiable {
    case date, readingTime, title
    var id: String { rawValue }
    var label: String { switch self { case .date: return L("Date"); case .readingTime: return L("Temps de lecture"); case .title: return L("Titre") } }
}

enum ThumbnailSize: String, Codable, CaseIterable, Identifiable {
    case small, large
    var id: String { rawValue }
    var label: String { self == .small ? L("Petites") : L("Grandes") }
}

enum NewTabPage: String, Codable, CaseIterable, Identifiable {
    case start, search, blank, custom
    var id: String { rawValue }
    var label: String { switch self { case .start: return L("Démarrage"); case .search: return L("Moteur de recherche"); case .blank: return L("Page vide"); case .custom: return L("Site personnalisé") } }
}

enum AutoCloseTabs: String, Codable, CaseIterable, Identifiable {
    case never, day, week, month
    var id: String { rawValue }
    var label: String { switch self { case .never: return L("Jamais"); case .day: return L("Après 1 jour"); case .week: return L("Après 1 semaine"); case .month: return L("Après 1 mois") } }
    var interval: TimeInterval? { switch self { case .never: return nil; case .day: return 86_400; case .week: return 604_800; case .month: return 2_592_000 } }
}

// MARK: - Lecture

enum TranslateLanguage: String, Codable, CaseIterable, Identifiable {
    case fr, en, ar, es, de, it, pt
    var id: String { rawValue }
    var label: String { switch self { case .fr: return L("Français"); case .en: return L("Anglais"); case .ar: return L("Arabe"); case .es: return L("Espagnol"); case .de: return L("Allemand"); case .it: return L("Italien"); case .pt: return L("Portugais") } }
}

// MARK: - Styles prêts

/// Quatre styles complets et très différents : un seul choix change toute l'allure de Qafila
/// (barre, adresse, tailles, couleurs, défilement). Les réglages fins restent dans « Avancé ».
enum LookPreset: String, Codable, CaseIterable, Identifiable {
    case glass, classic, minimal, bold
    var id: String { rawValue }
    var label: String {
        switch self { case .glass: return L("Verre flottant"); case .classic: return L("Classique"); case .minimal: return L("Minimal"); case .bold: return L("Contraste") }
    }
    var description: String {
        switch self {
        case .glass: return L("Barre en verre détachée des bords, nom du site en gras, comme Safari.")
        case .classic: return L("Barre pleine en haut avec l'adresse complète, comme un navigateur d'ordinateur.")
        case .minimal: return L("Presque rien à l'écran : une petite barre qui disparaît pendant la lecture.")
        case .bold: return L("Grands boutons épais, barre sombre opaque, lisible au premier coup d'œil.")
        }
    }
    var symbol: String {
        switch self { case .glass: return "drop"; case .classic: return "rectangle.topthird.inset.filled"; case .minimal: return "minus"; case .bold: return "textformat.size.larger" }
    }

    func apply(to s: inout Settings) {
        let menu = s.toolbar.menu
        func bar(_ p: ToolbarConfig.Preset, _ size: ButtonSize = .medium) -> [ToolbarSlot] {
            ToolbarConfig.preset(p).bar.map { var x = $0; x.size = size; return x }
        }
        switch self {
        case .glass:
            s.toolbar = ToolbarConfig(bar: bar(.complete), menu: menu, style: .floating, position: .bottom)
            s.glassTransparency = 0.5; s.addressStyle = .safari; s.buttonWeight = .regular; s.interfaceSize = .standard
            s.scrollBehavior = .shrink; s.barColorLight = .mist; s.barColorDark = .graphite; s.accent = .mono
            s.favoritesStyle = .icons; s.menuIcon = .dots; s.tabsLayout = .grid
        case .classic:
            s.toolbar = ToolbarConfig(bar: bar(.complete), menu: menu, style: .classic, position: .top)
            s.glassTransparency = 0; s.addressStyle = .fullURL; s.buttonWeight = .regular; s.interfaceSize = .standard
            s.scrollBehavior = .fixed; s.barColorLight = .white; s.barColorDark = .black; s.accent = .blue
            s.favoritesStyle = .icons; s.menuIcon = .dotsCircle; s.tabsLayout = .list
        case .minimal:
            s.toolbar = ToolbarConfig(bar: bar(.minimal, .small), menu: menu, style: .glass, position: .bottom)
            s.glassTransparency = 0.75; s.addressStyle = .domainPill; s.buttonWeight = .thin; s.interfaceSize = .compact
            s.scrollBehavior = .hide; s.barColorLight = .white; s.barColorDark = .black; s.accent = .mono
            s.favoritesStyle = .letters; s.menuIcon = .dots; s.tabsLayout = .grid
        case .bold:
            s.toolbar = ToolbarConfig(bar: bar(.navigation, .large), menu: menu, style: .classic, position: .bottom)
            s.glassTransparency = 0; s.addressStyle = .safari; s.buttonWeight = .bold; s.interfaceSize = .large
            s.scrollBehavior = .fixed; s.barColorLight = .graphite; s.barColorDark = .black; s.accent = .orange
            s.favoritesStyle = .icons; s.menuIcon = .linesCircle; s.tabsLayout = .list
        }
        s.look = self
    }

    /// Le style correspond-il encore aux réglages (sinon « Personnalisé ») ?
    func matches(_ s: Settings) -> Bool {
        var t = s; apply(to: &t)
        return t.toolbar.style == s.toolbar.style && t.toolbar.position == s.toolbar.position && t.addressStyle == s.addressStyle
            && t.interfaceSize == s.interfaceSize && t.buttonWeight == s.buttonWeight && t.scrollBehavior == s.scrollBehavior
            && t.barColorLight == s.barColorLight && t.barColorDark == s.barColorDark
    }
}

// MARK: - Réglages

struct Settings: Codable, Equatable {
    // Recherche
    var searchEngine: SearchEngine = .google
    var searchBaseURL: String = ""
    var customSearchTemplate: String = "https://www.google.com/search?q=%s"
    var suggestions: SuggestionsMode = .everywhere
    var hideAIAnswers: Bool = true
    var newTabPage: NewTabPage = .start
    var newTabCustomURL: String = ""
    // Apparence
    var appearance: Appearance = .system
    var accent: AccentColor = .mono
    var barColorLight: BarColor = .mist
    var barColorDark: BarColor = .graphite
    var appIcon: AppIconChoice = .classic
    var haptics: Bool = true
    /// Dernier style prêt choisi (Réglages › Style).
    var look: LookPreset = .glass
    // Barre d'outils
    var toolbar: ToolbarConfig = .preset(.complete)
    /// Transparence du verre (styles Verre et Flottante) : 0 = couleur de barre opaque, 1 = le plus transparent.
    var glassTransparency: Double = 0.5
    var buttonWeight: ButtonWeight = .regular
    var interfaceSize: InterfaceSize = .standard
    var favoritesStyle: FavoritesStyle = .icons
    var menuIcon: MenuIconStyle = .dots
    var scrollBehavior: ScrollBehavior = .shrink
    var landscapeTopBar: Bool = true
    var edgeSwipeNavigation: Bool = true
    // Barre d'adresse
    var addressStyle: AddressStyle = .safari
    var addressShowsFavicon: Bool = true
    var addressShowsReadingTime: Bool = true
    var addressTap: AddressTapAction = .edit
    var addressLongPress: AddressLongPressAction = .menu
    // Onglets
    var tabsLayout: TabsLayout = .grid
    var thumbnailSize: ThumbnailSize = .large
    var tabsSort: TabsSort = .date
    var groupTabsByDomain: Bool = false
    var autoCloseTabs: AutoCloseTabs = .never
    var comfortMode: Bool = false
    // Confidentialité
    var blockAds: Bool = true
    var blockTrackers: Bool = true
    var blockCookieBanners: Bool = true
    var blockerDisabledHosts: Set<String> = []
    var javascriptEnabled: Bool = true
    var javascriptDisabledHosts: Set<String> = []
    var upgradeToHTTPS: Bool = true
    var clearDataOnCloseAll: Bool = false
    // Lecture
    var darkenSites: Bool = false
    var darkenOnlyInDarkMode: Bool = true
    var darkenHosts: Set<String> = []
    var textZoom: Double = 1.0
    /// Par défaut : la langue du téléphone si elle est proposée, sinon le français.
    var translateLanguage: TranslateLanguage = TranslateLanguage(rawValue: Locale.current.language.languageCode?.identifier ?? "fr") ?? .fr
    var desktopByDefault: Bool = false
    var desktopHosts: Set<String> = []
    var customUserAgent: String = ""
    // Énergie
    var suspendTabsInLowPower: Bool = true
    /// Version des réglages par défaut : à chaque nouvelle série de défauts, les anciens réglages sont adaptés une fois.
    var defaultsVersion: Int = Settings.currentDefaults
    static let currentDefaults = 4

    var ui: CGFloat { interfaceSize.scale }
    /// Style prêt en cours, ou nil si des réglages fins l'ont modifié.
    var currentLook: LookPreset? { look.matches(self) ? look : nil }
    var blockerEnabled: Bool { blockAds || blockTrackers || blockCookieBanners }
    func barColor(for scheme: ColorScheme) -> BarColor { scheme == .dark ? barColorDark : barColorLight }
}

/// Décodage tolérant : une clé absente ou d'un ancien format garde sa valeur par défaut (les réglages ne sont jamais perdus).
extension Settings {
    enum CodingKeys: String, CodingKey {
        case searchEngine, searchBaseURL, customSearchTemplate, suggestions, hideAIAnswers, newTabPage, newTabCustomURL
        case appearance, accent, barColorLight, barColorDark, appIcon, haptics, look
        case toolbar, glassTransparency, buttonWeight, interfaceSize, favoritesStyle, menuIcon, scrollBehavior, landscapeTopBar, edgeSwipeNavigation
        case addressStyle, addressShowsFavicon, addressShowsReadingTime, addressTap, addressLongPress
        case tabsLayout, thumbnailSize, tabsSort, groupTabsByDomain, autoCloseTabs, comfortMode
        case blockAds, blockTrackers, blockCookieBanners, blockerDisabledHosts, javascriptEnabled, javascriptDisabledHosts, upgradeToHTTPS, clearDataOnCloseAll
        case darkenSites, darkenOnlyInDarkMode, darkenHosts, textZoom, translateLanguage, desktopByDefault, desktopHosts, customUserAgent
        case suspendTabsInLowPower, defaultsVersion
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func v<T: Decodable>(_ key: CodingKeys, _ current: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? current }
        searchEngine = v(.searchEngine, searchEngine); searchBaseURL = v(.searchBaseURL, searchBaseURL)
        customSearchTemplate = v(.customSearchTemplate, customSearchTemplate); suggestions = v(.suggestions, suggestions)
        hideAIAnswers = v(.hideAIAnswers, hideAIAnswers); newTabPage = v(.newTabPage, newTabPage); newTabCustomURL = v(.newTabCustomURL, newTabCustomURL)
        appearance = v(.appearance, appearance); accent = v(.accent, accent); barColorLight = v(.barColorLight, barColorLight)
        barColorDark = v(.barColorDark, barColorDark); appIcon = v(.appIcon, appIcon); haptics = v(.haptics, haptics); look = v(.look, look)
        toolbar = v(.toolbar, toolbar); glassTransparency = min(max(v(.glassTransparency, glassTransparency), 0), 1); buttonWeight = v(.buttonWeight, buttonWeight); menuIcon = v(.menuIcon, menuIcon)
        scrollBehavior = v(.scrollBehavior, scrollBehavior); landscapeTopBar = v(.landscapeTopBar, landscapeTopBar); edgeSwipeNavigation = v(.edgeSwipeNavigation, edgeSwipeNavigation)
        addressStyle = v(.addressStyle, addressStyle); addressShowsFavicon = v(.addressShowsFavicon, addressShowsFavicon)
        addressShowsReadingTime = v(.addressShowsReadingTime, addressShowsReadingTime); addressTap = v(.addressTap, addressTap); addressLongPress = v(.addressLongPress, addressLongPress)
        tabsLayout = v(.tabsLayout, tabsLayout); thumbnailSize = v(.thumbnailSize, thumbnailSize); tabsSort = v(.tabsSort, tabsSort)
        groupTabsByDomain = v(.groupTabsByDomain, groupTabsByDomain); autoCloseTabs = v(.autoCloseTabs, autoCloseTabs); comfortMode = v(.comfortMode, comfortMode)
        blockAds = v(.blockAds, blockAds); blockTrackers = v(.blockTrackers, blockTrackers); blockCookieBanners = v(.blockCookieBanners, blockCookieBanners)
        blockerDisabledHosts = v(.blockerDisabledHosts, blockerDisabledHosts); javascriptEnabled = v(.javascriptEnabled, javascriptEnabled)
        javascriptDisabledHosts = v(.javascriptDisabledHosts, javascriptDisabledHosts); upgradeToHTTPS = v(.upgradeToHTTPS, upgradeToHTTPS); clearDataOnCloseAll = v(.clearDataOnCloseAll, clearDataOnCloseAll)
        darkenSites = v(.darkenSites, darkenSites); darkenOnlyInDarkMode = v(.darkenOnlyInDarkMode, darkenOnlyInDarkMode); darkenHosts = v(.darkenHosts, darkenHosts)
        textZoom = v(.textZoom, textZoom); translateLanguage = v(.translateLanguage, translateLanguage); desktopByDefault = v(.desktopByDefault, desktopByDefault)
        desktopHosts = v(.desktopHosts, desktopHosts); customUserAgent = v(.customUserAgent, customUserAgent)
        suspendTabsInLowPower = v(.suspendTabsInLowPower, suspendTabsInLowPower)
        interfaceSize = v(.interfaceSize, interfaceSize)
        favoritesStyle = v(.favoritesStyle, favoritesStyle)
        // Réglages enregistrés avant la version 2 (interface trop petite et trop fine) : nouveaux défauts plus grands et plus gras,
        // onglets en grille façon Safari. Les choix qui restent valables ne sont pas touchés.
        let version = ((try? c.decodeIfPresent(Int.self, forKey: .defaultsVersion)) ?? nil) ?? 1
        if version < 2 {
            if buttonWeight == .thin { buttonWeight = .regular }
            interfaceSize = .standard
            tabsLayout = .grid
            thumbnailSize = .large
            groupTabsByDomain = false
        }
        // Version 3 : barre d'adresse façon Safari (une ligne, nom du site en gras, capsule sombre) par défaut.
        if version < 3, addressStyle == .card { addressStyle = .safari }
        // Version 4 : menu simplifié, si l'ancien menu standard n'avait pas été modifié.
        if version < 4, toolbar.menu.map(\.action) == ToolbarConfig.previousStandardMenu.map(\.action) { toolbar.menu = ToolbarConfig.standardMenu }
        defaultsVersion = Settings.currentDefaults
    }
}
