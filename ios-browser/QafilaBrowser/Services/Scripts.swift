import Foundation

/// Scripts injectés dans les pages : temps de lecture, couleur du site, mode sombre, lecteur.
enum Scripts {
    /// Colle iOS du script des formulaires (FORMS.md §2.1) : observation et envois vers le natif.
    static let formsGlue = """
    ;(function () {
      var F = window.__qafilaForms, H = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.qafilaForms;
      if (!F || !H || window.__qafilaFormsGlue) return;
      window.__qafilaFormsGlue = true;
      F.observe(function (forms, meta) { H.postMessage(JSON.stringify({ t: 'observe', forms: forms, reason: meta && meta.reason, focused: (meta && meta.focused) || null })); });
      F.captureSubmit(function (sub) { H.postMessage(JSON.stringify({ t: 'submit', sub: sub })); });
    })();
    """

    /// Calcule le temps de lecture (200 mots/min) et la couleur de thème, puis les envoie à l'app.
    static let pageInfo = """
    (function(){
      try {
        var root = document.querySelector('#mw-content-text, article, main, [role=main]') || document.body;
        var count = function(t){ return (t || '').split(/\\s+/).filter(Boolean).length; };
        // Seuls les paragraphes comptent (pas les références, tableaux ni menus).
        var words = count(Array.prototype.map.call(root.querySelectorAll('p'), function(p){ return p.textContent; }).join(' '));
        if (words < 60) words = count(root.textContent);
        var meta = document.querySelector('meta[name="theme-color"]');
        var color = meta ? meta.getAttribute('content') : '';
        var icon = '';
        var links = document.querySelectorAll('link[rel~="icon"], link[rel="apple-touch-icon"]');
        for (var i = 0; i < links.length; i++) { if (links[i].href) { icon = links[i].href; if (/apple-touch/.test(links[i].rel)) break; } }
        window.webkit.messageHandlers.qafila.postMessage({ type: 'pageInfo', minutes: Math.max(0, Math.round(words / 200)), color: color || '', icon: icon });
      } catch (e) {}
    })();
    """

    /// Défilement rendu quand un bandeau de cookies a été masqué par le bloqueur (copie de shared/consent-unlock.js) :
    /// seulement si la page est vraiment bloquée et qu'aucune fenêtre du site (questionnaire, menu) n'est ouverte.
    static let consentUnlock = """
    (function () {
      var SEL = '#onetrust-consent-sdk,#onetrust-banner-sdk,#didomi-host,#didomi-popup,#CybotCookiebotDialog,#sp_message_container,[id^="sp_message_container_"],#qc-cmp2-container,.qc-cmp2-container,.fc-consent-root,#usercentrics-root,#tarteaucitronRoot,#axeptio_overlay,#cookie-banner,#cookie-consent,.cookie-consent,#cookie-wall,.cookie-wall,.cookiewall';
      var LOCKS = ['sp-message-open', 'didomi-popup-open', 'qc-cmp2-noscroll', 'ot-overflow-hidden', 'tarteaucitron-modal-open', 'axeptio-open', 'cmp-open', 'cookie-wall-open'];
      function visible(e) { var r = e.getBoundingClientRect(); var s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; }
      function unlock() {
        try {
          var root = document.documentElement, body = document.body;
          if (!root || !body) return;
          var banners = document.querySelectorAll(SEL);
          var hidden = Array.prototype.some.call(banners, function (e) { return getComputedStyle(e).display === 'none'; });
          if (!hidden) return;
          LOCKS.forEach(function (c) { root.classList.remove(c); body.classList.remove(c); });
          var dialog = Array.prototype.some.call(document.querySelectorAll('[role="dialog"],[aria-modal="true"],dialog[open]'), function (e) {
            return !e.closest(SEL) && visible(e);
          });
          if (dialog) return;
          [root, body].forEach(function (e) {
            var s = getComputedStyle(e);
            if (s.overflow === 'hidden' || s.overflowY === 'hidden') e.style.setProperty('overflow-y', 'auto', 'important');
          });
        } catch (e) {}
      }
      unlock(); setTimeout(unlock, 1200); setTimeout(unlock, 4000);
    })();
    """

    /// Mode sombre pour tous les sites : inversion douce, images et vidéos préservées.
    static let darkenCSS = """
    html { filter: invert(0.92) hue-rotate(180deg) !important; background: #111 !important; }
    img, video, canvas, picture, svg, iframe, [style*="background-image"] { filter: invert(1) hue-rotate(180deg) !important; }
    """
    static func darken(_ on: Bool) -> String {
        """
        (function(){
          var id = 'qafila-darken';
          var el = document.getElementById(id);
          if (\(on ? "true" : "false")) {
            if (!el) { el = document.createElement('style'); el.id = id; el.textContent = `\(darkenCSS)`; (document.head || document.documentElement).appendChild(el); }
          } else if (el) { el.remove(); }
        })();
        """
    }

    /// Lecteur : extrait l'article principal (heuristique simple inspirée de Readability) et le présente dans une page épurée.
    static let reader = """
    (function(){
      function score(el){ var t=(el.innerText||'').trim(); var p=el.querySelectorAll('p').length; return t.length + p*80 - el.querySelectorAll('a').length*30; }
      var candidates = Array.from(document.querySelectorAll('article, main, [role=main], .post, .article, .entry-content, .post-content, #content, .content'));
      var best = null, bestScore = 0;
      candidates.forEach(function(c){ var s = score(c); if (s > bestScore) { bestScore = s; best = c; } });
      if (!best) { var ps = Array.from(document.querySelectorAll('p')); var map = new Map(); ps.forEach(function(p){ var par = p.parentElement; map.set(par, (map.get(par)||0) + (p.innerText||'').length); }); map.forEach(function(v,k){ if (v > bestScore) { bestScore = v; best = k; } }); }
      if (!best) return null;
      var clone = best.cloneNode(true);
      clone.querySelectorAll('script, style, nav, aside, footer, form, iframe, .share, .social, .ad, .ads, [class*="related"], [class*="comment"]').forEach(function(e){ e.remove(); });
      var title = (document.querySelector('h1') || {}).innerText || document.title;
      var byline = (document.querySelector('[rel=author], .author, .byline') || {}).innerText || '';
      return JSON.stringify({ title: title, byline: byline, html: clone.innerHTML, host: location.host, url: location.href });
    })();
    """

    static func readerPage(title: String, byline: String, html: String, host: String, dark: Bool) -> String {
        """
        <!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: \(dark ? "dark" : "light"); }
        body { margin: 0; padding: 24px 20px 60px; font: 19px/1.6 -apple-system, "New York", Georgia, serif; background: \(dark ? "#141416" : "#fbfaf7"); color: \(dark ? "#ececec" : "#1b1b1b"); max-width: 680px; margin: 0 auto; }
        h1 { font: 700 30px/1.2 -apple-system, system-ui; margin: 0 0 8px; }
        .meta { color: #888; font: 14px -apple-system, system-ui; margin-bottom: 28px; }
        img, video { max-width: 100%; height: auto; border-radius: 10px; }
        a { color: \(dark ? "#8fb0ff" : "#004fd6"); }
        pre { white-space: pre-wrap; font-size: 15px; }
        </style></head><body><h1>\(title)</h1><div class="meta">\(byline.isEmpty ? "" : byline + " · ")\(host)</div>\(html)</body></html>
        """
    }
}
