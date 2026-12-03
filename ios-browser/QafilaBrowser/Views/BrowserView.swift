import SwiftUI
import UIKit

/// Écran principal (refait le 03/12/2026, demande de Félix : moins de bugs, plus fluide, façon Safari).
///
/// Principes de cette version :
/// - la page occupe tout l'écran avec des marges FIXES (elles ne changent jamais pendant le défilement : plus de
///   saccades ni de page qui saute quand la barre se réduit) ;
/// - une seule barre en verre en bas, composée d'éléments natifs : le menu ⋯ est un `Menu` SwiftUI (le menu natif
///   d'iOS, qui sort du bouton avec l'animation du système) ;
/// - en haut, la couleur de fond de la page se fond doucement sous l'heure (comme Safari), sans flou gris ;
/// - animations courtes et douces du système (`.smooth`), une seule animation par changement d'état.
struct BrowserView: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var editor = AddressEditModel()
    /// Distance de défilement cumulée dans un même sens (sans redessin).
    @State private var scrollRun = ValueBox()

    private var s: Settings { store.settings }
    private var ui: CGFloat { s.ui }
    private var compact: Bool { store.barsHidden && !store.isEditingAddress }
    /// Hauteur de la barre déployée (fixe : la page garde toujours la même marge en bas).
    private var barHeight: CGFloat { 54 * ui }

    var body: some View {
        GeometryReader { geo in
            let safe = geo.safeAreaInsets
            ZStack(alignment: .bottom) {
                web(safe)
                Observing(store.tabManager) { topFade(safe) }
                if store.isEditingAddress {
                    Color.black.opacity(0.001).ignoresSafeArea()
                        .onTapGesture { store.isEditingAddress = false; editor.reset() }
                }
                VStack(spacing: 8) {
                    if let offer = store.passwordOffer, offer.tabID == store.selectedTabID, !store.isEditingAddress {
                        PasswordOfferBar(offer: offer)
                            .padding(.horizontal, 14)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if store.isEditingAddress {
                        SuggestionsPanel(editor: editor)
                            .padding(.horizontal, 12)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    Observing(store.tabManager) { bar }
                        .padding(.horizontal, 14)
                        .padding(.bottom, store.isEditingAddress ? 8 : max(safe.bottom - 14, 8))
                }
                if let t = store.toast { toast(t) }
            }
            .ignoresSafeArea(.container, edges: .bottom)
        }
        .animation(.smooth(duration: 0.28), value: compact)
        .animation(.smooth(duration: 0.25), value: store.isEditingAddress)
        .animation(.smooth(duration: 0.25), value: store.toast)
        .animation(.smooth(duration: 0.25), value: store.passwordOffer)
        // Favoris ou dossiers modifiés : les pages de démarrage ouvertes suivent.
        .onChange(of: store.bookmarks) { _, _ in store.tabManager.refreshStartPagesSoon() }
        .onChange(of: store.folders) { _, _ in store.tabManager.refreshStartPagesSoon() }
        .fullScreenCover(isPresented: $store.showTabs) { TabsView().environmentObject(store) }
        .sheet(isPresented: $store.showSettings, onDismiss: { store.settingsRoute = nil }) { SettingsView().environmentObject(store) }
        .sheet(isPresented: $store.showBookmarks) { BookmarksView().environmentObject(store) }
        .sheet(isPresented: $store.showHistory) { HistoryView().environmentObject(store) }
        .sheet(isPresented: $store.showToolbarEditor) { ToolbarEditorView().environmentObject(store) }
        .sheet(isPresented: $store.showToolbarGallery) { ToolbarGalleryView().environmentObject(store) }
        .sheet(isPresented: $store.showPasswords) { PasswordsView().environmentObject(store) }
        .onChange(of: store.selectedTabID) { _, id in
            store.siteThemeColor = nil; store.barsHidden = false; store.showMenu = false
            if let id { store.tabManager.updatePageColor(store.tabManager.webView(for: id)) }
        }
        .onChange(of: store.showMenu) { _, v in if v { store.showMenu = false } }   // l'ancien menu en carte n'existe plus
        // Fin de la saisie d'adresse : le clavier se ferme toujours (même si la recherche a été lancée autrement).
        .onChange(of: store.isEditingAddress) { _, v in
            if !v { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
        .onAppear { store.isDarkScheme = scheme == .dark }
        .onChange(of: scheme) { _, v in store.isDarkScheme = v == .dark }
        .onChange(of: scenePhase) { _, p in if p == .active { store.closeExpiredTabs(); store.syncAppIcon() } }
        .onChange(of: s) { old, new in applyChanges(old, new) }
    }

    // MARK: Page

    private func web(_ safe: EdgeInsets) -> some View {
        Group {
            if let tab = store.selectedTab {
                WebContainer(tabID: tab.id,
                             topInset: safe.top,
                             bottomInset: barHeight + max(safe.bottom - 14, 8) + 6,
                             onScroll: handleScroll)
                    .id(tab.id)
            }
        }
        .ignoresSafeArea()
    }

    /// Haut de l'écran : la couleur de fond de la page (lue par WebKit) se fond sous l'heure, comme Safari.
    private func topFade(_ safe: EdgeInsets) -> some View {
        let c = Color(store.tabManager.pageColor ?? UIColor.systemBackground)
        return LinearGradient(stops: [.init(color: c, location: 0), .init(color: c, location: 0.55),
                                      .init(color: c.opacity(0.75), location: 0.75), .init(color: c.opacity(0), location: 1)],
                              startPoint: .top, endPoint: .bottom)
            .frame(height: safe.top + 14)
            .frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.2), value: store.tabManager.pageColor)
    }

    // MARK: Barre

    @ViewBuilder private var bar: some View {
        if store.isEditingAddress {
            AddressEditorRow(editor: editor)
                .padding(.horizontal, 10)
                .frame(height: barHeight)
                .glassCapsule()
        } else if compact {
            // Défilement vers le bas : petite pastille avec le nom du site (toucher = barre complète).
            Button { store.barsHidden = false } label: {
                Text(domain).font(.system(size: 14 * ui, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 16).frame(height: 32 * ui)
            }
            .buttonStyle(.plain)
            .glassCapsule()
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
        } else {
            HStack(spacing: 2) {
                barButton(.back, enabled: canBack) { store.perform(.back) }
                address
                barButton(.tabs) { store.perform(.tabs) }
                menuButton
            }
            .padding(.horizontal, 6)
            .frame(height: barHeight)
            .glassCapsule()
            .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
        }
    }

    private var canBack: Bool {
        guard let t = store.selectedTab else { return false }
        return store.tabManager.navState[t.id]?.back == true || store.tabManager.openers[t.id] != nil
    }

    private var domain: String {
        guard let u = store.selectedTab?.url else { return L("Rechercher ou saisir une adresse") }
        return AddressCard.shortURL(u)
    }

    /// Adresse au centre : nom du site (ou invite), toucher = saisie ; bouton recharger / arrêter à droite.
    private var address: some View {
        HStack(spacing: 4) {
            Button {
                editor.text = store.selectedTab?.url?.absoluteString ?? ""
                store.isEditingAddress = true
            } label: {
                HStack(spacing: 6) {
                    if store.selectedTab?.isPrivate == true { Image(systemName: "hand.raised.fill").font(.system(size: 13 * ui)) }
                    Text(domain)
                        .font(.system(size: 17 * ui, weight: store.selectedTab?.url == nil ? .regular : .semibold))
                        .foregroundStyle(store.selectedTab?.url == nil ? .secondary : .primary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 40 * ui)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if store.selectedTab?.url != nil {
                Button { store.perform(.reload) } label: {
                    ReloadGlyph(load: store.tabManager.loadState, size: 17 * ui, weight: .medium, tint: nil)
                        .frame(width: 36 * ui, height: 40 * ui)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .frame(maxWidth: .infinity)
    }

    private func barButton(_ a: ToolbarAction, enabled: Bool = true, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            ActionGlyph(tabManager: store.tabManager, action: a, size: 19 * ui)
                .frame(width: 44 * ui, height: 44 * ui)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(a.label)
    }

    /// Menu ⋯ natif d'iOS : il sort du bouton avec l'animation du système. Contenu = menu réglé dans Personnaliser
    /// (icônes seules consécutives = rangée de boutons en haut, comme Safari).
    private var menuButton: some View {
        Menu {
            ForEach(Array(menuGroups.enumerated()), id: \.offset) { _, group in
                if group.allSatisfy({ !$0.showsLabel }) && group.count > 1 {
                    ControlGroup { ForEach(group) { slot in menuItem(slot.action) } }
                } else {
                    Section { ForEach(group) { slot in menuItem(slot.action) } }
                }
            }
        } label: {
            Image(systemName: s.menuIcon.symbol)
                .font(.system(size: 19 * ui, weight: s.buttonWeight.fontWeight))
                .foregroundStyle(.primary)
                .frame(width: 44 * ui, height: 44 * ui)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(L("Menu"))
    }

    private var menuGroups: [[ToolbarSlot]] {
        var out: [[ToolbarSlot]] = [[]]
        for slot in s.toolbar.menu {
            if slot.action == .separator { if !(out.last?.isEmpty ?? true) { out.append([]) } } else { out[out.count - 1].append(slot) }
        }
        return out.filter { !$0.isEmpty }
    }

    @ViewBuilder private func menuItem(_ a: ToolbarAction) -> some View {
        Button(role: (a == .closeTab || a == .closeAllTabs) ? ButtonRole.destructive : nil) {
            // Laisser le menu se refermer avant d'ouvrir une feuille ou une saisie (évite les animations qui se chevauchent).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { store.perform(a) }
        } label: {
            Label(a.label, systemImage: menuSymbol(a))
        }
    }

    private func menuSymbol(_ a: ToolbarAction) -> String {
        switch a {
        case .darkMode: return store.isDarkScheme ? "sun.max" : "moon"
        case .addBookmark: return store.selectedTab.map(store.isBookmarked) == true ? "bookmark.fill" : "bookmark"
        case .tabs: return "square.on.square"
        default: return a.symbol
        }
    }

    private func toast(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .padding(.horizontal, 18).padding(.vertical, 11)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
    }

    // MARK: Comportements

    /// Défilement : la barre se réduit après ~40 pt vers le bas et revient après ~24 pt vers le haut (distance cumulée
    /// dans un même sens). Les marges de la page ne bougent pas : seule la barre change.
    private func handleScroll(_ delta: CGFloat) {
        guard s.scrollBehavior != .fixed, !store.isEditingAddress else { scrollRun.value = 0; return }
        if delta <= -1000 { scrollRun.value = 0; if store.barsHidden { store.barsHidden = false }; return }
        let run = scrollRun.value
        scrollRun.value = (run >= 0) == (delta >= 0) ? run + delta : delta
        if scrollRun.value > 40, !store.barsHidden { store.barsHidden = true; scrollRun.value = 0 }
        else if scrollRun.value < -24, store.barsHidden { store.barsHidden = false; scrollRun.value = 0 }
    }

    /// Les réglages modifiés s'appliquent immédiatement aux pages ouvertes.
    private func applyChanges(_ old: Settings, _ new: Settings) {
        let tm = store.tabManager
        if old.textZoom != new.textZoom || old.edgeSwipeNavigation != new.edgeSwipeNavigation { tm.applySettings() }
        if old.blockAds != new.blockAds || old.blockTrackers != new.blockTrackers || old.blockCookieBanners != new.blockCookieBanners
            || old.blockerDisabledHosts != new.blockerDisabledHosts { tm.applyRules() }
        if old.darkenSites != new.darkenSites || old.darkenOnlyInDarkMode != new.darkenOnlyInDarkMode { tm.refreshDarken() }
        if old.desktopByDefault != new.desktopByDefault || old.customUserAgent != new.customUserAgent {
            tm.applyUserAgentToOpenTabs()
        }
        if old.appIcon != new.appIcon { store.syncAppIcon() }
        if old.scrollBehavior != new.scrollBehavior { store.barsHidden = false }
        if old.favoritesStyle != new.favoritesStyle { tm.refreshStartPages() }
    }

    /// Marge des aperçus de barre dans les réglages.
    static let floatMargin: CGFloat = 18
}

extension View {
    /// Capsule en verre : Liquid Glass sur iOS 26, verre dépoli du système avant.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
        }
    }
}

/// Redessine son contenu quand le gestionnaire d'onglets change (navigation possible, couleur de la page…),
/// sans redessiner tout l'écran.
struct Observing<Content: View>: View {
    @ObservedObject var tm: TabManager
    let content: () -> Content
    init(_ tm: TabManager, @ViewBuilder content: @escaping () -> Content) { self.tm = tm; self.content = content }
    var body: some View { content() }
}

/// Boîtes mutables sans observation (mesures qui ne doivent pas provoquer de redessin).
final class FrameBox { var frame: CGRect = .zero }
final class ValueBox { var value: CGFloat = 0 }

/// Apparition d'une carte (gardé pour l'aperçu des réglages).
struct MenuPop: ViewModifier {
    var progress: CGFloat
    var anchor: UnitPoint
    func body(content: Content) -> some View {
        content
            .scaleEffect(0.18 + 0.82 * progress, anchor: anchor)
            .blur(radius: (1 - progress) * 6)
            .opacity(Double(min(1, progress * 1.6)))
    }
}
