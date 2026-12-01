// Témoin : Electron sans aucun réglage de Qafila (même moteur, même machine). Usage : electron test/vanilla-site.cjs <nom> <adresse>
const { app, BrowserWindow } = require('electron');
const fs = require('fs'), path = require('path');
const [name, url] = process.argv.slice(-2);
app.whenReady().then(async () => {
  const w = new BrowserWindow({ width: 1024, height: 570, show: true });
  w.loadURL(url).catch(() => {});
  await new Promise((r) => setTimeout(r, 16000));
  const t = await w.webContents.executeJavaScript('document.body ? document.body.innerText.slice(0, 300) : ""').catch(() => '');
  const img = await w.webContents.capturePage();
  const out = path.join(__dirname, '..', 'test-results', 'sites', 'vanilla'); fs.mkdirSync(out, { recursive: true });
  fs.writeFileSync(path.join(out, name + '.jpg'), img.toJPEG(70));
  console.log('vanilla', name, JSON.stringify(t.replace(/\s+/g, ' ')));
  app.quit();
});
