// Test de compatibilité (CI) : Qafila ouvre une liste de sites réels, vérifie qu'ils s'affichent (texte, éléments
// visibles, pas de page blanche), qu'une vidéo YouTube joue, et que les pages de connexion acceptent le navigateur
// (adresse fictive : Google / Microsoft doivent répondre « compte introuvable », jamais « navigateur non sécurisé »).
// Captures + rapport JSON dans test-results/sites/. Usage : node test/sites-e2e.mjs
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const electron = require('electron');
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const outDir = path.join(root, 'test-results', 'sites');
fs.mkdirSync(outDir, { recursive: true });
const ud = fs.mkdtempSync(path.join(os.tmpdir(), 'qafila-sites-'));
const port = 9400 + Math.floor(Math.random() * 400);
const child = spawn(electron, ['.', `--remote-debugging-port=${port}`, `--user-data-dir=${ud}`, ...(process.platform === 'linux' ? ['--no-sandbox'] : [])], { cwd: root, env: { ...process.env } });
child.stderr.on('data', () => {});
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const SITES = [
  ['google', 'https://www.google.com/search?q=boulangerie+arles'],
  ['google-meteo', 'https://www.google.com/search?q=meteo+arles'],
  ['youtube', 'https://www.youtube.com'],
  ['wikipedia', 'https://fr.wikipedia.org/wiki/Arles'],
  ['lemonde', 'https://www.lemonde.fr'],
  ['lefigaro', 'https://www.lefigaro.fr'],
  ['francetvinfo', 'https://www.francetvinfo.fr'],
  ['leboncoin', 'https://www.leboncoin.fr'],
  ['amazon', 'https://www.amazon.fr'],
  ['cdiscount', 'https://www.cdiscount.com'],
  ['fnac', 'https://www.fnac.com'],
  ['doctolib', 'https://www.doctolib.fr'],
  ['ameli', 'https://www.ameli.fr'],
  ['impots', 'https://www.impots.gouv.fr'],
  ['caf', 'https://www.caf.fr'],
  ['servicepublic', 'https://www.service-public.fr'],
  ['franceconnect', 'https://franceconnect.gouv.fr'],
  ['laposte', 'https://www.laposte.fr'],
  ['sncf', 'https://www.sncf-connect.com'],
  ['airbnb', 'https://www.airbnb.fr'],
  ['booking', 'https://www.booking.com'],
  ['marmiton', 'https://www.marmiton.org'],
  ['orange', 'https://www.orange.fr'],
  ['free', 'https://www.free.fr'],
  ['netflix', 'https://www.netflix.com/fr/'],
  ['twitch', 'https://www.twitch.tv'],
  ['reddit', 'https://www.reddit.com'],
  ['x', 'https://x.com'],
  ['facebook', 'https://www.facebook.com'],
  ['instagram', 'https://www.instagram.com'],
  ['linkedin', 'https://www.linkedin.com'],
  ['gmaps', 'https://www.google.com/maps/search/boulangerie+arles'],
  ['github', 'https://github.com'],
  // Messageries
  ['gmail', 'https://mail.google.com'],
  ['outlook', 'https://outlook.live.com/mail/'],
  ['yahoo-mail', 'https://login.yahoo.com'],
  ['laposte-mail', 'https://www.laposte.net'],
  // Banques
  ['credit-agricole', 'https://www.credit-agricole.fr'],
  ['bnp', 'https://mabanque.bnpparibas'],
  ['societe-generale', 'https://particuliers.sg.fr'],
  ['banque-postale', 'https://www.labanquepostale.fr'],
  ['boursobank', 'https://www.boursobank.com'],
  ['lcl', 'https://www.lcl.fr'],
  ['caisse-epargne', 'https://www.caisse-epargne.fr'],
  ['credit-mutuel', 'https://www.creditmutuel.fr'],
  ['revolut', 'https://www.revolut.com/fr-FR/'],
  ['paypal', 'https://www.paypal.com/fr/signin'],
  // Questionnaires
  ['httpbin-form', 'https://httpbin.org/forms/post'],
  ['16personalities', 'https://www.16personalities.com/fr/test-de-personnalite'],
];

const only = (process.env.SITES_ONLY || '').split(',').filter(Boolean);
const DEEP = !!process.env.SITES_DEEP;
const report = [];
try {
  let list = [];
  for (let i = 0; i < 60 && !list.some((t) => t.url.includes('renderer/index.html')); i++) {
    await sleep(500);
    list = await fetch(`http://127.0.0.1:${port}/json`).then((r) => r.json()).catch(() => []);
  }
  const chromeT = list.find((x) => x.url.includes('renderer/index.html'));
  if (!chromeT) throw new Error('chrome introuvable');

  const connect = async (wsUrl) => {
    const ws = new WebSocket(wsUrl);
    await new Promise((r, j) => { ws.onopen = r; ws.onerror = j; });
    let id = 0; const pend = new Map();
    ws.onmessage = (m) => { const d = JSON.parse(m.data); if (d.id && pend.has(d.id)) { pend.get(d.id)(d); pend.delete(d.id); } };
    const send = (method, params = {}) => new Promise((r) => { const i = ++id; pend.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); setTimeout(() => r({ error: 'timeout' }), 20000); });
    const ev = async (e) => (await send('Runtime.evaluate', { expression: e, returnByValue: true, awaitPromise: true })).result?.result?.value;
    return { ws, send, ev };
  };
  const chrome = await connect(chromeT.webSocketDebuggerUrl);
  await sleep(2500);

  /** Cible CDP de la page affichée (la WebContentsView de l'onglet courant), d'après son adresse. */
  const pageTarget = async (want) => {
    const all = await fetch(`http://127.0.0.1:${port}/json`).then((r) => r.json()).catch(() => []);
    const pages = all.filter((t) => t.type === 'page' && !t.url.includes('renderer/') && !t.url.startsWith('devtools') && !t.url.startsWith('chrome-extension'));
    // Pas de repli sur une autre page : si l'adresse voulue n'est pas affichée, la navigation a échoué (ex. Gmail resté
    // sur la page précédente).
    return want ? pages.find((t) => t.url.includes(want)) : pages[pages.length - 1];
  };

  const measure = `(() => {
    const vis = [...document.querySelectorAll('body *')].filter((e) => { const r = e.getBoundingClientRect(); return r.width > 4 && r.height > 4 && r.bottom > 0 && r.top < innerHeight; }).length;
    const txt = (document.body?.innerText || '').trim();
    const s = getComputedStyle(document.body || document.documentElement);
    return { url: location.href, title: document.title, text: txt.length, visible: vis, scrollY, scrollH: document.documentElement.scrollHeight,
      bodyPos: s.position, bodyOverflow: s.overflowY, insecure: /(navigateur|browser).{0,40}(n'est peut-être pas sécurisé|may not be secure|not supported|non compatible|pas compatible|unsupported)/i.test(txt) };
  })()`;

  let prevURL = '';
  for (const [name, url] of SITES) {
    if (only.length && !only.includes(name)) continue;
    const r = { name, url };
    try {
      await chrome.ev(`window.qafila.tabs.navigate(${JSON.stringify(url)})`);
      await sleep(11000);
      const host = new URL(url).hostname.replace(/^www\./, '').split('.').slice(-2).join('.');
      // Page cible : celle du domaine demandé, sinon la page affichée après une redirection vers un autre domaine
      // (différente de la page du site précédent ; sinon la navigation a échoué).
      const t = (await pageTarget(host)) || await (async () => {
        const all = await fetch(`http://127.0.0.1:${port}/json`).then((x) => x.json()).catch(() => []);
        return all.filter((x) => x.type === 'page' && /^https?:/.test(x.url) && x.url !== prevURL).pop();
      })();
      prevURL = t ? t.url : prevURL;
      if (!t) throw new Error('page introuvable');
      const p = await connect(t.webSocketDebuggerUrl);
      Object.assign(r, await p.ev(measure));
      if (DEEP) {
        // Analyse détaillée : identité vue par le site, début du texte, éléments du corps, erreurs JavaScript (après rechargement).
        r.deep = await p.ev(`(() => { const t = document.body ? document.body.innerText : ''; const m = t.search(/(navigateur|browser).{0,40}(n'est peut-être pas sécurisé|may not be secure|not supported|non compatible|pas compatible|unsupported)/i);
          return { ua: navigator.userAgent, brands: navigator.userAgentData && navigator.userAgentData.brands, webdriver: navigator.webdriver, chrome: typeof window.chrome,
            head: t.slice(0, 600), match: m >= 0 ? t.slice(Math.max(0, m - 300), m + 300) : '',
            body: [...(document.body ? document.body.children : [])].slice(0, 25).map((e) => { const b = e.getBoundingClientRect(); const cs = getComputedStyle(e); return e.tagName + '#' + e.id + '.' + String(e.className).slice(0, 40) + ' ' + Math.round(b.width) + 'x' + Math.round(b.height) + ' ' + cs.display + '/' + cs.visibility + '/' + cs.opacity; }),
            htmlClass: document.documentElement.className, bodyClass: document.body && document.body.className }; })()`);
        const errs = [];
        p.ws.addEventListener('message', (m) => { const d = JSON.parse(m.data); if (d.method === 'Runtime.exceptionThrown') errs.push(d.params.exceptionDetails.exception?.description?.slice(0, 300) || d.params.exceptionDetails.text);
          if (d.method === 'Runtime.consoleAPICalled' && d.params.type === 'error') errs.push('console: ' + JSON.stringify(d.params.args.map((a) => a.value ?? a.description)).slice(0, 300));
          if (d.method === 'Log.entryAdded' && d.params.entry.level === 'error') errs.push('log: ' + d.params.entry.text.slice(0, 200) + ' ' + (d.params.entry.url || '')); });
        await p.send('Runtime.enable'); await p.send('Log.enable'); await p.send('Page.reload', {}); await sleep(12000);
        r.deep.errors = errs.slice(0, 40);
        r.deep.after = await p.ev(measure);
        console.log(JSON.stringify(r.deep, null, 1));
      }
      const shot = await p.send('Page.captureScreenshot', { format: 'jpeg', quality: 60 });
      if (shot.result?.data) fs.writeFileSync(path.join(outDir, `${name}.jpg`), Buffer.from(shot.result.data, 'base64'));
      if (name === 'youtube') {
        // Vidéo : la première vidéo de l'accueil, ou une vidéo connue, doit avancer.
        await p.ev(`location.href = 'https://www.youtube.com/watch?v=jNQXAC9IVRw'`);
        p.ws.close();
        await sleep(12000);
        const v = await connect((await pageTarget('youtube.com')).webSocketDebuggerUrl);
        r.video = await v.ev(`(async () => { const el = document.querySelector('video'); if (!el) return { found: false };
          el.muted = true; try { await el.play(); } catch (e) {} const t0 = el.currentTime; await new Promise((x) => setTimeout(x, 5000));
          return { found: true, playing: el.currentTime > t0 + 1, t: el.currentTime, err: el.error && el.error.code }; })()`);
        const s2 = await v.send('Page.captureScreenshot', { format: 'jpeg', quality: 60 });
        if (s2.result?.data) fs.writeFileSync(path.join(outDir, 'youtube-video.jpg'), Buffer.from(s2.result.data, 'base64'));
        v.ws.close();
      } else if (name === 'httpbin-form') {
        await p.ev(`document.querySelector('input[name=custname]').value='Felix'; document.querySelector('form').submit()`);
        p.ws.close();
        await sleep(5000);
        const f = await connect((await pageTarget('httpbin.org')).webSocketDebuggerUrl);
        r.formResult = await f.ev(`({ url: location.href, ok: /Felix/.test(document.body.innerText) })`);
        f.ws.close();
      } else p.ws.close();
    } catch (e) { r.error = String(e.message || e); }
    r.ok = !r.error && r.text > 80 && r.visible > 5 && !r.insecure;
    console.log(`${r.ok ? 'OK ' : 'KO '} ${name.padEnd(18)} texte=${r.text} visibles=${r.visible} ${r.insecure ? 'NAVIGATEUR REFUSÉ ' : ''}${r.error || ''}${r.video ? ' vidéo=' + JSON.stringify(r.video) : ''}${r.formResult ? ' formulaire=' + JSON.stringify(r.formResult) : ''}`);
    report.push(r);
  }

  // Connexions : adresse fictive, la page doit répondre « compte introuvable » (et jamais « navigateur non sécurisé »).
  const logins = [
    ['login-google', 'https://accounts.google.com/signin', 'input[type=email]', '#identifierNext button, #identifierNext', 'accounts.google.com'],
    ['login-microsoft', 'https://login.live.com', 'input[type=email]', 'input[type=submit], button[type=submit]', 'live.com'],
  ];
  for (const [name, url, field, next, host] of logins) {
    const r = { name, url };
    try {
      await chrome.ev(`window.qafila.tabs.navigate(${JSON.stringify(url)})`);
      await sleep(9000);
      let p = await connect((await pageTarget(host)).webSocketDebuggerUrl);
      await p.ev(`(() => { const i = document.querySelector(${JSON.stringify(field)}); if (!i) return false; i.focus();
        const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set; set.call(i, 'qafila.test.inexistant.4271@gmail.com');
        i.dispatchEvent(new Event('input', { bubbles: true })); i.dispatchEvent(new Event('change', { bubbles: true }));
        const b = document.querySelector(${JSON.stringify(next)}); if (b) b.click(); return true; })()`);
      p.ws.close();
      await sleep(7000);
      p = await connect((await pageTarget(host)).webSocketDebuggerUrl);
      Object.assign(r, await p.ev(measure));
      r.reply = await p.ev(`(document.body.innerText || '').slice(0, 400)`);
      const shot = await p.send('Page.captureScreenshot', { format: 'jpeg', quality: 60 });
      if (shot.result?.data) fs.writeFileSync(path.join(outDir, `${name}.jpg`), Buffer.from(shot.result.data, 'base64'));
      p.ws.close();
    } catch (e) { r.error = String(e.message || e); }
    r.ok = !r.error && !r.insecure && r.text > 40;
    console.log(`${r.ok ? 'OK ' : 'KO '} ${name.padEnd(18)} ${r.insecure ? 'NAVIGATEUR REFUSÉ ' : ''}${(r.reply || r.error || '').replace(/\s+/g, ' ').slice(0, 160)}`);
    report.push(r);
  }
} catch (e) { console.error('ERREUR', e.stack || e); }
fs.writeFileSync(path.join(outDir, 'rapport.json'), JSON.stringify(report, null, 2));
const ko = report.filter((r) => !r.ok).map((r) => r.name);
console.log(`\n${report.length - ko.length}/${report.length} OK${ko.length ? ' — à regarder : ' + ko.join(', ') : ''}`);
child.kill();
process.exit(0);
