/// The page a host serves to browsers: pairing, controls, search, and lyrics.
/// Song data is only ever inserted as text, never as markup.
library;

const webPagePolicy = "default-src 'none'; style-src 'unsafe-inline'; "
    "script-src 'unsafe-inline'; connect-src 'self'; "
    "img-src 'self' https: data:";

const webPage = r'''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>Lyricsflow</title>
<style>
  * { box-sizing: border-box; margin: 0; }
  body { background: #000; color: #fff; font: 16px/1.5 system-ui, sans-serif; height: 100dvh;
         display: flex; flex-direction: column; overflow: hidden; }
  [hidden] { display: none !important; }
  button, input { font: inherit; color: inherit; }
  button { background: none; border: 0; border-radius: 12px; padding: 10px 14px; cursor: pointer; min-height: 44px; }
  button:hover { background: #ffffff1a; }
  :focus-visible { outline: 2px solid #fff; outline-offset: 2px; }
  input[type=text], input[type=search] { background: #ffffff14; border: 0; border-radius: 12px;
         padding: 12px 14px; width: 100%; }
  input[type=range] { width: 100%; accent-color: #fff; }
  #pair { margin: auto; padding: 24px; width: min(360px, 100%); display: grid; gap: 14px; }
  #pair input { font-size: 28px; letter-spacing: .3em; text-align: center; }
  #lyrics { flex: 1; overflow-y: auto; padding: 38vh 24px; text-align: center; scrollbar-width: none; }
  #lyrics p { font-size: clamp(22px, 5vw, 44px); font-weight: 700; line-height: 1.25; padding: 10px 0;
         color: #ffffff4d; transition: color .3s; cursor: pointer; }
  #lyrics p.now { color: #fff; }
  #note { text-align: center; color: #ffb4a9; min-height: 1.5em; padding: 0 16px; }
  footer { padding: 10px 20px calc(14px + env(safe-area-inset-bottom)); background: #0c0c10; }
  #song { display: flex; gap: 12px; align-items: center; }
  #song img { width: 48px; height: 48px; border-radius: 8px; object-fit: cover; background: #ffffff1a; }
  #song div { min-width: 0; flex: 1; }
  #title, #artist, .row span { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
  #title { font-weight: 700; } #artist, .row small { color: #ffffff99; font-size: 14px; }
  #controls { display: flex; justify-content: center; gap: 8px; }
  #find { position: fixed; inset: 0; background: #0c0c10; padding: 16px; display: flex; flex-direction: column; gap: 12px; }
  #find form { display: flex; gap: 8px; }
  #results { overflow-y: auto; }
  .row { display: flex; align-items: center; }
  .row > button:first-child { flex: 1; min-width: 0; text-align: left; display: grid; }
</style>
</head>
<body>
<form id="pair" hidden>
  <h1>Join this player</h1>
  <p>On the device playing music, open Devices, choose “Pair a device”, and type the code here.</p>
  <input id="code" type="text" inputmode="numeric" autocomplete="off" maxlength="6" aria-label="Pairing code" required>
  <button>Join</button>
</form>
<main id="lyrics" hidden></main>
<p id="note" role="status"></p>
<footer id="bar" hidden>
  <div id="song"><img id="art" alt=""><div><div id="title"></div><div id="artist"></div></div>
    <button id="openFind">Search</button></div>
  <input id="seek" type="range" min="0" value="0" aria-label="Position">
  <div id="controls">
    <button id="previous">Previous</button><button id="toggle">Play</button><button id="next">Next</button>
  </div>
  <input id="volume" type="range" min="0" max="100" aria-label="Volume">
</footer>
<section id="find" hidden>
  <form id="search"><input id="query" type="search" placeholder="Song or artist" aria-label="Song or artist">
    <button>Search</button><button type="button" id="closeFind">Close</button></form>
  <div id="results"></div>
</section>
<script>
const $ = id => document.getElementById(id);
let token = null, state = null, readAt = 0, lyricsFor = null, lines = [], shown = -1, seeking = false;
try { token = localStorage.getItem('token'); } catch {}

async function post(path, body) {
  const headers = { 'Content-Type': 'application/json' };
  if (token) headers.Authorization = 'Bearer ' + token;
  let response;
  try {
    response = await fetch(path, { method: 'POST', headers, body: JSON.stringify(body),
                                   signal: AbortSignal.timeout(30000) });
  } catch { throw new Error('Can’t reach the player. It may be asleep. Reconnecting…'); }
  const json = await response.json();
  if (response.status === 401) { setToken(null); view(); }
  if (!response.ok) throw new Error(json.error || 'That did not work.');
  return json;
}
const call = async (method, args = {}) => (await post('/r1/call', { ...args, method })).result;
function setToken(value) {
  token = value;
  try { value ? localStorage.setItem('token', value) : localStorage.removeItem('token'); } catch {}
}
function view() {
  $('pair').hidden = !!token; $('lyrics').hidden = $('bar').hidden = !token;
  if (!token) $('find').hidden = true;
}
async function run(action) {
  try { await action(); $('note').textContent = ''; } catch (e) { $('note').textContent = e.message; }
}
function position() {
  if (!state) return 0;
  const elapsed = state.isPlaying ? Math.min(performance.now() - readAt, 8000) : 0;
  return Math.min(state.progressMs + elapsed, state.durationMs);
}

async function poll() {
  const asked = performance.now();
  const result = await call('state');
  readAt = (asked + performance.now()) / 2;
  state = result.now; if (state) state.delay = result.outputDelayMs;
  $('title').textContent = state ? state.title : 'Nothing is playing';
  $('artist').textContent = state ? state.artist : '';
  $('toggle').textContent = state && state.isPlaying ? 'Pause' : 'Play';
  const art = state && state.artUrl;
  if (art) { if ($('art').getAttribute('src') !== art) $('art').src = art; } else $('art').removeAttribute('src');
  if (state && !seeking) { $('seek').max = state.durationMs; $('seek').value = position(); }
  $('volume').hidden = !state || state.volumePercent == null;
  if (state && document.activeElement !== $('volume')) $('volume').value = state.volumePercent ?? 0;
  if ((state && state.id) !== lyricsFor) loadLyrics(state && state.id);
}
async function loadLyrics(id) {
  lyricsFor = id; lines = []; shown = -1; $('lyrics').replaceChildren();
  if (!id) return;
  try {
    const result = await call('lyrics');
    if (result.id !== id || lyricsFor !== id) { if (lyricsFor === id) lyricsFor = null; return; }
    lines = result.lines;
  } catch { lyricsFor = null; return; }
  if (!lines.length) { const p = document.createElement('p'); p.textContent = 'No synced lyrics found.'; $('lyrics').append(p); }
  for (const line of lines) {
    const p = document.createElement('p');
    p.textContent = line.text || '♪';
    p.onclick = () => run(async () => { await call('seek', { positionMs: line.ms }); await poll(); });
    $('lyrics').append(p);
  }
}
function tick() {
  if (state && lines.length) {
    const at = position() - state.delay;
    let index = -1;
    while (index + 1 < lines.length && lines[index + 1].ms <= at) index++;
    if (index !== shown) {
      const all = $('lyrics').children;
      if (all[shown]) all[shown].classList.remove('now');
      if (all[index]) { all[index].classList.add('now'); all[index].scrollIntoView({ block: 'center', behavior: 'smooth' }); }
      shown = index;
    }
  }
  if (state && !seeking) $('seek').value = position();
}

const press = (id, method, args) => $(id).onclick = () => run(async () => { await call(method(), args); await poll(); });
press('toggle', () => state && state.isPlaying ? 'pause' : 'play');
press('next', () => 'next');
press('previous', () => 'previous');
$('seek').oninput = () => seeking = true;
$('seek').onchange = () => run(async () => {
  try { await call('seek', { positionMs: Math.round($('seek').value) }); await poll(); } finally { seeking = false; }
});
$('volume').onchange = () => run(() => call('volume', { percent: +$('volume').value }));
$('pair').onsubmit = event => {
  event.preventDefault();
  run(async () => {
    const result = await post('/r1/pair', { code: $('code').value.trim(), name: 'Browser' });
    setToken(result.token); $('code').value = ''; view(); await poll();
  });
};
$('openFind').onclick = () => { $('find').hidden = false; $('query').focus(); };
$('closeFind').onclick = () => $('find').hidden = true;
$('search').onsubmit = event => {
  event.preventDefault();
  const say = text => { const p = document.createElement('p'); p.textContent = text; $('results').replaceChildren(p); };
  (async () => {
    say('Searching…');
    try {
      const songs = await call('search', { query: $('query').value });
      if (!songs.length) return say('No songs found.');
      $('results').replaceChildren(...songs.map(song => {
        const row = document.createElement('div'); row.className = 'row';
        const play = document.createElement('button'), add = document.createElement('button');
        const title = document.createElement('span'), artist = document.createElement('small');
        title.textContent = song.title; artist.textContent = song.artist; play.append(title, artist);
        play.onclick = async () => {
          try { await call('playTrack', { uri: song.uri }); $('find').hidden = true; run(poll); } catch (e) { say(e.message); }
        };
        add.textContent = 'Add';
        add.setAttribute('aria-label', 'Add ' + song.title + ' to the queue');
        add.onclick = async () => {
          add.disabled = true;
          try { await call('enqueue', { uri: song.uri }); add.textContent = 'Added'; } catch (e) { say(e.message); }
        };
        row.append(play, add); return row;
      }));
    } catch (e) { say(e.message); }
  })();
};

view();
setInterval(tick, 100);
(async function loop() {
  if (token && !document.hidden) await run(poll);
  setTimeout(loop, 1200);
})();
</script>
</body>
</html>
''';
