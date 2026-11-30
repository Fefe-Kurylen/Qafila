/*
 * Qafila — défilement rendu après le masquage d'un bandeau de cookies (iPhone, Android, PC : même script).
 * Beaucoup de bandeaux bloquent le défilement de la page (overflow: hidden) tant qu'on n'a pas répondu ; une fois
 * le bandeau masqué par le bloqueur, la page resterait figée. On ne touche à la page QUE si :
 *   - un bandeau connu est présent ET masqué,
 *   - la page est réellement bloquée (overflow hidden sur html ou body),
 *   - et aucune fenêtre du site lui-même n'est ouverte (questionnaire, menu, galerie : role=dialog / aria-modal
 *     visible) — c'est alors le site qui bloque volontairement le défilement.
 * Rien n'est jamais forcé sur toutes les pages (l'ancienne règle « html, body { overflow: auto; position: static } »
 * cassait l'affichage de nombreux sites et questionnaires).
 */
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
