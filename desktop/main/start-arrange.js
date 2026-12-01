'use strict';
// Page de démarrage : ranger les favoris à la souris, comme dans la barre de favoris (bar.js installBarDrag).
// Glisser une tuile : bord gauche / droit d'une tuile du même type = avant / après ; sur un dossier = rangée dedans ;
// sur un autre favori = nouveau dossier avec les deux. Script injecté dans un monde isolé (la page de démarrage
// n'exécute aucun script, CSP « default-src 'none' ») ; il ne parle qu'à la passerelle __qafilaStart (preload/page.js,
// exposée seulement aux pages data:), et le processus principal vérifie que l'expéditeur est bien la page de démarrage.
module.exports = String.raw`(function () {
  var B = window.__qafilaStart; if (!B || window.__qafilaStartOn) return; window.__qafilaStartOn = true;
  var css = document.createElement('style');
  css.textContent = '.tile{position:relative;-webkit-user-drag:none;user-select:none}.tile img{-webkit-user-drag:none}.tile.drag{opacity:.35}' +
    '.qghost{position:fixed;z-index:9;pointer-events:none;transform:scale(1.08);filter:drop-shadow(0 10px 24px rgba(0,0,0,.25))}' +
    '.tile.before::before,.tile.after::after{content:"";position:absolute;top:8px;width:4px;height:64px;border-radius:2px;background:#0a84ff}' +
    '.tile.before::before{left:-6px}.tile.after::after{right:-6px}.tile.into .ic{outline:3px solid #0a84ff;outline-offset:3px}';
  document.head.appendChild(css);
  var drag = null, ghost = null, start = null, mark = null, moved = false;
  function clear() { if (mark) { mark.el.classList.remove('before', 'after', 'into'); mark = null; } }
  function tileAt(x, y) { var e = document.elementFromPoint(x, y); return e && e.closest ? e.closest('.tile') : null; }
  function begin(x, y) {
    moved = true; drag.classList.add('drag');
    var r = drag.getBoundingClientRect(); ghost = drag.cloneNode(true); ghost.classList.remove('drag'); ghost.classList.add('qghost');
    ghost.style.left = r.left + 'px'; ghost.style.top = r.top + 'px'; ghost.style.width = r.width + 'px';
    ghost.dx = x - r.left; ghost.dy = y - r.top; document.body.appendChild(ghost);
  }
  function over(x, y) {
    ghost.style.left = (x - ghost.dx) + 'px'; ghost.style.top = (y - ghost.dy) + 'px';
    clear(); var t = tileAt(x, y);
    if (!t || t === drag || t.parentNode !== drag.parentNode) return;
    var r = t.getBoundingClientRect(), f = (x - r.left) / r.width, same = t.dataset.k === drag.dataset.k, k = null;
    if (document.dir === 'rtl') f = 1 - f;
    if (same && f < 0.28) k = 'before'; else if (same && f > 0.72) k = 'after';
    else if (drag.dataset.k === 'b') k = 'into';
    else if (same) k = f < 0.5 ? 'before' : 'after';
    if (k) { t.classList.add(k); mark = { el: t, k: k }; }
  }
  document.addEventListener('pointerdown', function (e) {
    if (e.button !== 0) return;
    var t = e.target.closest && e.target.closest('.tile[data-id]'); if (!t) return;
    drag = t; start = { x: e.clientX, y: e.clientY }; moved = false;
  }, true);
  document.addEventListener('pointermove', function (e) {
    if (!drag) return;
    if (!moved) { if (Math.hypot(e.clientX - start.x, e.clientY - start.y) < 6) return; begin(start.x, start.y); }
    e.preventDefault(); over(e.clientX, e.clientY);
  }, true);
  document.addEventListener('pointerup', function () {
    if (ghost) { ghost.remove(); ghost = null; }
    if (drag && moved && mark) {
      var a = drag.dataset, b = mark.el.dataset;
      if (mark.k === 'into') B.post(JSON.stringify(b.k === 'f' ? { op: 'into', id: a.id, folder: b.id } : { op: 'merge', id: a.id, with: b.id }));
      else { B.post(JSON.stringify({ op: 'place', kind: a.k, id: a.id, ref: b.id, after: mark.k === 'after' })); mark.el.parentNode.insertBefore(drag, mark.k === 'after' ? mark.el.nextSibling : mark.el); }
    }
    if (drag) drag.classList.remove('drag');
    if (moved) { var stop = function (ev) { ev.preventDefault(); ev.stopPropagation(); document.removeEventListener('click', stop, true); }; document.addEventListener('click', stop, true); setTimeout(function () { document.removeEventListener('click', stop, true); }, 50); }
    drag = null; moved = false; clear();
  }, true);
  document.addEventListener('dragstart', function (e) { if (e.target.closest && e.target.closest('.tile')) e.preventDefault(); }, true);
})();`;
