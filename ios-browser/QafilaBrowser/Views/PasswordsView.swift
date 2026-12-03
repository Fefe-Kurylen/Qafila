import SwiftUI
import UIKit

/// Bandeau au-dessus de la barre : « Enregistrer le mot de passe ? », « Mettre à jour ? » ou « Remplir ».
struct PasswordOfferBar: View {
    @EnvironmentObject var store: BrowserStore
    let offer: PasswordOffer

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "key.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(.tint)
            switch offer.kind {
            case .save, .update:
                VStack(alignment: .leading, spacing: 1) {
                    Text(offer.kind == .save ? L("Enregistrer le mot de passe ?") : L("Mettre à jour le mot de passe ?"))
                        .font(.system(size: 15, weight: .semibold))
                    Text(offer.username.isEmpty ? offer.host : "\(offer.username) · \(offer.host)")
                        .font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if offer.kind == .save {
                    Button(L("Jamais")) { Passwords.setNever(offer.origin, true); store.passwordOffer = nil }
                        .font(.system(size: 15)).foregroundStyle(.secondary)
                }
                Button(offer.kind == .save ? L("Enregistrer") : L("Mettre à jour")) {
                    Passwords.save(origin: offer.origin, username: offer.username, password: offer.password)
                    store.passwordOffer = nil
                    store.flash(L("Mot de passe enregistré"))
                }
                .font(.system(size: 15, weight: .semibold))
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            case .fill(let users):
                if users.count == 1, let u = users.first {
                    Button { store.tabManager.fill(username: u, offer: offer); store.passwordOffer = nil } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L("Remplir avec Qafila")).font(.system(size: 15, weight: .semibold))
                            Text(u).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                } else {
                    Menu {
                        ForEach(users, id: \.self) { u in
                            Button(u) { store.tabManager.fill(username: u, offer: offer); store.passwordOffer = nil }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(L("Remplir avec Qafila")).font(.system(size: 15, weight: .semibold)).foregroundStyle(.primary)
                            Text(String(format: L("%d comptes enregistrés"), users.count)).font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            Button { store.passwordOffer = nil } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 10)
        .glassCapsule()
    }
}

/// Réglages › Mots de passe : liste par site, mot de passe montré ou copié après Face ID, suppression.
struct PasswordsView: View {
    @EnvironmentObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var logins: [SavedLogin] = []
    @State private var shown: [String: String] = [:]
    @State private var never: [String] = []
    @State private var query = ""

    private var filtered: [SavedLogin] {
        query.isEmpty ? logins : logins.filter { $0.host.localizedCaseInsensitiveContains(query) || $0.username.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(L("Qafila propose d'enregistrer le mot de passe quand vous vous connectez à un site, puis le remplit après Face ID. Les mots de passe restent sur cet iPhone. Ceux du Trousseau iCloud restent disponibles par la clé au-dessus du clavier."), systemImage: "key.fill")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if filtered.isEmpty {
                    Text(L("Aucun mot de passe enregistré")).foregroundStyle(.secondary)
                }
                ForEach(filtered) { l in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l.host).font(.headline)
                        Text(l.username.isEmpty ? "—" : l.username).foregroundStyle(.secondary)
                        HStack {
                            Text(shown[l.id] ?? "••••••••").font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            Spacer()
                            Button(shown[l.id] == nil ? L("Afficher") : L("Masquer")) { toggle(l) }.buttonStyle(.borderless)
                            Button(L("Copier")) { copy(l) }.buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 4)
                    .swipeActions { Button(L("Supprimer"), role: .destructive) { Passwords.delete(l); reload() } }
                }
                if !never.isEmpty {
                    Section(L("Jamais enregistrer pour")) {
                        ForEach(never, id: \.self) { o in
                            Text(URL(string: o)?.host ?? o)
                                .swipeActions { Button(L("Retirer"), role: .destructive) { Passwords.setNever(o, false); reload() } }
                        }
                    }
                }
            }
            .searchable(text: $query)
            .navigationTitle(L("Mots de passe"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("OK")) { dismiss() } } }
            .onAppear(perform: reload)
        }
    }

    private func reload() { logins = Passwords.all(); never = Passwords.neverList }

    private func toggle(_ l: SavedLogin) {
        if shown[l.id] != nil { shown[l.id] = nil; return }
        Passwords.password(origin: l.origin, username: l.username, reason: L("Afficher le mot de passe")) { pw in shown[l.id] = pw }
    }

    private func copy(_ l: SavedLogin) {
        Passwords.password(origin: l.origin, username: l.username, reason: L("Copier le mot de passe")) { pw in
            guard let pw else { return }
            // Presse-papiers local, effacé au bout de 60 s (FORMS.md §9).
            UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: pw]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
            store.flash(L("Mot de passe copié"))
        }
    }
}
