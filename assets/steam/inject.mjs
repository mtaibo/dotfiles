// Puts the theme into Steam's interface, which is a web page, through Chromium's
// debugging port (modules/nixos/gaming/steam.nix opens it, on this computer only).
// It waits for Steam and comes back to it every time it starts.
//   node inject.mjs theme.js theme.css '#accent' 'Font'
import { readFileSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';

const [script, sheet, accent, font] = process.argv.slice(2);
const args = [readFileSync(sheet, 'utf8'), accent, font].map(a => JSON.stringify(a)).join(', ');
const source = `${readFileSync(script, 'utf8').trim()}(${args})`;
// One port per account, so that two sessions don't clash.
const port = 37080 + process.getuid();

const get = path => fetch(`http://127.0.0.1:${port}${path}`, { signal: AbortSignal.timeout(3000) }).then(r => r.json());

function connect(url) {
  const ws = new WebSocket(url), waiting = new Map();
  let last = 0;
  const closed = new Promise(done => { ws.onclose = done; });
  ws.onmessage = ({ data }) => {
    const m = JSON.parse(data);
    waiting.get(m.id)?.(m);
    waiting.delete(m.id);
  };
  const send = (method, params = {}) => new Promise((resolve, reject) => {
    const id = ++last;
    waiting.set(id, m => m.error ? reject(new Error(`${method}: ${m.error.message}`)) : resolve(m.result));
    closed.then(() => reject(new Error(`${method}: Steam closed the connection`)));
    ws.send(JSON.stringify({ id, method, params }));
  });
  return new Promise((resolve, reject) => {
    ws.onopen = () => resolve({ send, closed });
    ws.onerror = () => reject(new Error('could not connect'));
  });
}

async function theme(page) {
  const { send, closed } = await connect(page.webSocketDebuggerUrl.replace('localhost', '127.0.0.1'));
  const evaluate = async expression => (await send('Runtime.evaluate', { expression, returnByValue: true })).result.value;
  await send('Page.enable');
  await send('Page.addScriptToEvaluateOnNewDocument', { source });
  if (await evaluate('!!window.__dotfiles')) {
    console.log('windows updated:', await evaluate(source));
  } else if (await evaluate('(window.SteamUIStore?.RunningApps?.length ?? 0) > 0')) {
    // The reload below would take the overlay away from the game.
    console.log('a game is running: the theme waits for the next start of Steam');
  } else {
    // The windows that are already open were made without it.
    await send('Page.reload');
    console.log('theme loaded');
  }
  await closed;
}

for (;;) {
  try {
    const page = (await get('/json')).find(t => t.title === 'SharedJSContext' && t.url.startsWith('https://steamloopback.host/'));
    if (page) await theme(page);
  } catch (e) {
    // Steam isn't running: nothing to say.
    if (e.cause?.code !== 'ECONNREFUSED') console.error(e.message);
  }
  await sleep(500);
}
