import Foundation
import Security
import LocalAuthentication

/// Mots de passe enregistrés par Qafila (03/12/2026).
///
/// Apple ne permet pas à un navigateur autre que Safari d'écrire dans le Trousseau iCloud : Qafila garde donc ses
/// identifiants dans le **trousseau de l'iPhone** (Keychain, « ce seul appareil »), chacun protégé par Face ID /
/// Touch ID / code (contrôle d'accès `.userPresence` : iOS demande la vérification à chaque lecture du mot de passe).
/// Les noms d'utilisateur et les sites se lisent sans vérification (liste, proposition de remplissage).
/// Le remplissage avec le Trousseau iCloud reste possible par la clé au-dessus du clavier (système).
struct SavedLogin: Identifiable, Hashable {
    let origin: String       // https://exemple.fr (correspondance stricte, FORMS.md §7)
    let username: String
    let created: Date?
    var id: String { origin + "\u{1}" + username }
    var host: String { URL(string: origin)?.host?.replacingOccurrences(of: "www.", with: "") ?? origin }
}

enum Passwords {
    private static let label = "Qafila"
    private static let neverKey = "qafila.passwords.never"

    /// Origine stricte d'une adresse (`scheme://host[:port]`), nil hors http(s).
    static func origin(of url: URL?) -> String? {
        guard let u = url, let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http", let host = u.host?.lowercased() else { return nil }
        let defaultPort = scheme == "https" ? 443 : 80
        if let p = u.port, p != defaultPort { return "\(scheme)://\(host):\(p)" }
        return "\(scheme)://\(host)"
    }

    private static func base(_ origin: String?, _ username: String? = nil) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassInternetPassword, kSecAttrLabel as String: label]
        if let origin { q[kSecAttrServer as String] = origin }
        if let username { q[kSecAttrAccount as String] = username }
        return q
    }

    /// Tous les identifiants (sans les mots de passe : aucune vérification demandée).
    static func all() -> [SavedLogin] {
        var q = base(nil)
        q[kSecReturnAttributes as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        q[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUISkip
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let items = out as? [[String: Any]] else { return [] }
        return items.compactMap { a in
            guard let o = a[kSecAttrServer as String] as? String, let u = a[kSecAttrAccount as String] as? String else { return nil }
            return SavedLogin(origin: o, username: u, created: a[kSecAttrCreationDate as String] as? Date)
        }.sorted { ($0.host, $0.username) < ($1.host, $1.username) }
    }

    static func logins(for origin: String) -> [SavedLogin] { all().filter { $0.origin == origin } }

    /// Mot de passe d'un identifiant : iOS demande Face ID / Touch ID / code avant de le donner.
    static func password(origin: String, username: String, reason: String, completion: @escaping (String?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var q = base(origin, username)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            let ctx = LAContext()
            ctx.localizedReason = reason
            q[kSecUseAuthenticationContext as String] = ctx
            var out: CFTypeRef?
            let st = SecItemCopyMatching(q as CFDictionary, &out)
            let pw = st == errSecSuccess ? (out as? Data).flatMap { String(data: $0, encoding: .utf8) } : nil
            DispatchQueue.main.async { completion(pw) }
        }
    }

    /// Enregistre (ou remplace) un identifiant, protégé par Face ID / Touch ID / code.
    @discardableResult
    static func save(origin: String, username: String, password: String) -> Bool {
        SecItemDelete(base(origin, username) as CFDictionary)
        var q = base(origin, username)
        q[kSecValueData as String] = Data(password.utf8)
        q[kSecAttrComment as String] = "Qafila"
        if let ac = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil) {
            q[kSecAttrAccessControl as String] = ac
        } else {
            q[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ login: SavedLogin) { SecItemDelete(base(login.origin, login.username) as CFDictionary) }

    // MARK: « Jamais pour ce site »

    static func isNever(_ origin: String) -> Bool { (UserDefaults.standard.stringArray(forKey: neverKey) ?? []).contains(origin) }
    static func setNever(_ origin: String, _ on: Bool) {
        var l = UserDefaults.standard.stringArray(forKey: neverKey) ?? []
        l.removeAll { $0 == origin }
        if on { l.append(origin) }
        UserDefaults.standard.set(l, forKey: neverKey)
    }
    static var neverList: [String] { UserDefaults.standard.stringArray(forKey: neverKey) ?? [] }
}

/// Proposition affichée au-dessus de la barre.
struct PasswordOffer: Equatable {
    enum Kind: Equatable { case save, update, fill([String]) }
    let kind: Kind
    let tabID: UUID
    let origin: String
    var username: String = ""
    /// Gardé en mémoire seulement le temps de la question (jamais écrit ailleurs que dans le trousseau).
    var password: String = ""
    var form: String?
    var host: String { URL(string: origin)?.host?.replacingOccurrences(of: "www.", with: "") ?? origin }
}
