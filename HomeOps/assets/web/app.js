// HomeOps Web (1.6.0): the start page, Home, Music and the medicine log of
// the HomeOps on the PC that serves this page. All text is set with
// textContent (never as HTML); every change sends X-HomeOps-Request.
'use strict';

const $ = (id) => document.getElementById(id);
let me = null;
let timer = null;

function el(tag, attrs, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === null || v === undefined || v === false) continue;
    if (k === 'class') e.className = v;
    else if (k === 'text') e.textContent = v;
    else if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else e.setAttribute(k, v === true ? '' : String(v));
  }
  for (const k of kids.flat()) if (k !== null && k !== undefined && k !== false) e.append(k instanceof Node ? k : document.createTextNode(String(k)));
  return e;
}

function toast(text) {
  const t = $('toast');
  t.textContent = text;
  t.classList.remove('hidden');
  clearTimeout(toast.h);
  toast.h = setTimeout(() => t.classList.add('hidden'), 3500);
}

async function api(path, body) {
  const opts = { credentials: 'same-origin', headers: { 'X-HomeOps-Request': '1', Accept: 'application/json' } };
  if (body !== undefined) {
    opts.method = 'POST';
    opts.headers['Content-Type'] = 'application/json';
    opts.body = JSON.stringify(body);
  }
  const r = await fetch('/api/' + path, opts);
  let j = null;
  try { j = await r.json(); } catch (_) { j = null; }
  if (!r.ok) throw new Error((j && j.error) || ('HomeOps answered ' + r.status));
  return j;
}

const can = (p) => !!me && me.perms.includes(p);
const homeAllowed = () => ['scenes', 'devices', 'groups', 'echo', 'appleTv'].some(can);

const pages = [
  { id: 'overview', label: 'Overview', show: () => true, render: renderOverview },
  { id: 'home', label: 'Home', show: homeAllowed, render: renderHome },
  { id: 'music', label: 'Music', show: () => me && me.music, render: renderMusic },
  { id: 'medicines', label: 'Medicines', show: () => can('medicines'), render: renderMedicines },
];

function route() {
  const [id, ...rest] = (location.hash.replace(/^#/, '') || 'overview').split('/');
  const page = pages.find((p) => p.id === id && p.show()) || pages[0];
  for (const b of $('tabs').children) b.setAttribute('aria-current', b.dataset.id === page.id ? 'page' : 'false');
  clearInterval(timer);
  timer = null;
  const main = $('page');
  main.replaceChildren();
  page.render(main, rest.map(decodeURIComponent));
}

function every(ms, fn) {
  clearInterval(timer);
  timer = setInterval(() => { if (!document.hidden) fn(); }, ms);
}

async function start() {
  try {
    me = await api('me');
  } catch (e) {
    $('page').replaceChildren(el('p', { class: 'muted', text: e.message }));
    return;
  }
  const meBox = $('me');
  meBox.replaceChildren(
    me.avatar ? el('img', { class: 'avatar', src: me.avatar, alt: '' }) : el('span', { class: 'avatar', text: me.initials }),
    el('span', { text: me.name + (me.admin ? ' (admin)' : '') }),
  );
  const tabs = $('tabs');
  for (const p of pages) if (p.show()) tabs.append(el('button', { class: 'tab', 'data-id': p.id, onclick: () => { location.hash = p.id; }, text: p.label }));
  window.addEventListener('hashchange', route);
  route();
  setupPlayer();
}

// ---- Overview -------------------------------------------------------------

function clockBox() {
  const t = el('div', { class: 'clock' });
  const d = el('div', { class: 'date' });
  const tick = () => {
    const n = new Date();
    t.textContent = n.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    d.textContent = n.toLocaleDateString([], { weekday: 'long', day: 'numeric', month: 'long' });
  };
  tick();
  setInterval(tick, 10000);
  return el('div', { class: 'card' }, t, d);
}

async function renderOverview(main) {
  main.append(el('h1', { text: 'Overview' }));
  if (can('clock')) main.append(clockBox());
  const box = el('div');
  main.append(box);
  const load = async () => {
    let o;
    try { o = await api('overview'); } catch (e) { box.replaceChildren(el('p', { class: 'muted', text: e.message })); return; }
    const parts = [];
    if (o.greeting) parts.push(el('p', { class: 'muted', text: o.greeting }));
    if (o.scenes && o.scenes.length) parts.push(el('h2', { text: 'Scenes' }), scenesRow(o.scenes));
    if (o.alerts && o.alerts.length) {
      parts.push(el('h2', { text: 'Needs attention' }), el('div', { class: 'grid' }, o.alerts.map((a) => el('div', { class: 'card alert' + (a.critical ? ' critical' : '') }, el('h3', { text: a.title }), el('div', { class: 'muted', text: a.detail })))));
    }
    if (o.servers) {
      parts.push(el('h2', { text: 'Servers' }));
      parts.push(o.servers.length
        ? el('div', { class: 'grid' }, o.servers.map((s) => el('div', { class: 'card' },
            el('div', { class: 'row' }, el('span', { class: 'dot ' + (s.online ? 'ok' : (s.status === 'unreachable' || s.status === 'failed' ? 'bad' : '')) }), el('h3', { text: s.name })),
            el('div', { class: 'muted', text: s.online ? 'Online' : s.status }),
            s.cpu !== undefined ? meterRow('CPU', s.cpu) : null,
            s.mem !== undefined ? meterRow('Memory', s.mem) : null,
          )))
        : el('p', { class: 'muted', text: 'No servers.' }));
    }
    box.replaceChildren(...parts);
  };
  await load();
  every(5000, load);
}

function meterRow(label, pct) {
  const bar = el('span');
  bar.style.width = Math.max(0, Math.min(100, pct)) + '%';
  return el('div', { class: 'row' }, el('span', { class: 'muted', text: label }), el('div', { class: 'meter' }, bar), el('span', { text: pct + ' %' }));
}

function scenesRow(scenes) {
  return el('div', { class: 'chips' }, scenes.map((s) => el('button', {
    class: 'btn',
    title: s.asks ? 'This scene asks first: run it in the app' : 'Run ' + s.name,
    disabled: s.asks,
    onclick: async (ev) => {
      const b = ev.currentTarget;
      b.disabled = true;
      try {
        const r = await api('scenes/run', { id: s.id });
        toast(r.summary || (s.name + ' done'));
      } catch (e) { toast(e.message); }
      b.disabled = false;
    },
    text: s.name,
  })));
}

// ---- Home ----------------------------------------------------------------

async function renderHome(main) {
  main.append(el('h1', { text: 'Home' }));
  const box = el('div');
  main.append(box);
  let busy = false;
  const load = async () => {
    if (busy) return;
    let h;
    try { h = await api('home'); } catch (e) { box.replaceChildren(el('p', { class: 'muted', text: e.message })); return; }
    const parts = [el('p', { class: 'muted', text: h.status })];
    if (h.scenes && h.scenes.length) parts.push(el('h2', { text: 'Scenes' }), scenesRow(h.scenes));
    if (h.groups && h.groups.length) {
      parts.push(el('h2', { text: 'Groups' }), el('div', { class: 'chips' }, h.groups.map((g) => el('button', {
        class: 'btn' + (g.on ? ' on' : ''),
        onclick: () => act('group', { id: g.id, on: !g.on }),
        text: g.name + (g.on ? ' · on' : ' · off'),
      }))));
    }
    const devices = h.devices.filter((d) => !d.media && d.kind !== 'echo' && d.kind !== 'appletv');
    const media = h.devices.filter((d) => d.kind === 'echo' || d.kind === 'appletv');
    if (devices.length) parts.push(el('h2', { text: 'Devices' }), el('div', { class: 'grid' }, devices.map(deviceCard)));
    if (media.length) parts.push(el('h2', { text: 'Echo and Apple TV' }), el('div', { class: 'grid' }, media.map(mediaCard)));
    if (!devices.length && !media.length && !(h.scenes || []).length) parts.push(el('p', { class: 'empty', text: 'Nothing on the Home page yet.' }));
    box.replaceChildren(...parts);
  };
  async function act(what, body) {
    busy = true;
    try {
      const r = await api('home/' + what, body);
      if (r.message) toast(r.message);
    } catch (e) { toast(e.message); }
    busy = false;
    await load();
  }
  function deviceCard(d) {
    return el('div', { class: 'card' },
      el('div', { class: 'row between' }, el('h3', { text: d.name }), el('span', { class: 'dot ' + (d.on ? 'ok' : '') })),
      el('div', { class: 'muted', text: d.available ? (d.on ? 'On' : 'Off') : 'Not reachable' }),
      el('div', { class: 'row wrap' },
        d.switchable ? el('button', { class: 'btn small' + (d.on ? ' on' : ''), disabled: !d.available, onclick: () => act('power', { id: d.id, on: !d.on }), text: d.on ? 'Switch off' : 'Switch on' }) : null,
        d.kind === 'bulb' || d.level !== undefined ? el('input', { type: 'range', min: 1, max: 100, value: d.level || 100, 'aria-label': 'Brightness of ' + d.name, onchange: (ev) => act('light', { id: d.id, level: Number(ev.target.value) }) }) : null,
      ));
  }
  function mediaCard(d) {
    const m = d.media || {};
    return el('div', { class: 'card' },
      el('h3', { text: d.name }),
      el('div', { class: 'muted', text: m.title ? (m.title + (m.artist ? ' · ' + m.artist : '')) : (d.available ? d.state || '' : 'Not reachable') }),
      el('div', { class: 'row wrap' },
        el('button', { class: 'btn small', 'aria-label': 'Previous on ' + d.name, onclick: () => act('media', { id: d.id, cmd: 'previous' }), text: '⏮' }),
        el('button', { class: 'btn small', onclick: () => act('media', { id: d.id, cmd: m.playing ? 'pause' : 'play' }), text: m.playing ? 'Pause' : 'Play' }),
        el('button', { class: 'btn small', 'aria-label': 'Next on ' + d.name, onclick: () => act('media', { id: d.id, cmd: 'next' }), text: '⏭' }),
        typeof m.volume === 'number' ? el('input', { type: 'range', min: 0, max: 100, value: Math.round(m.volume * 100), 'aria-label': 'Volume of ' + d.name, onchange: (ev) => act('volume', { id: d.id, level: Number(ev.target.value) / 100 }) }) : null,
      ));
  }
  await load();
  every(5000, load);
}

// ---- Medicines -----------------------------------------------------------

async function renderMedicines(main) {
  main.append(el('h1', { text: 'Medicines' }));
  const box = el('div', { class: 'grid' });
  main.append(box);
  const show = (m) => {
    box.replaceChildren(...m.slots.filter((s) => s.doses.length).map((s) => el('div', { class: 'card' },
      el('h3', { text: s.label }),
      s.doses.map((d) => el('div', { class: 'dose' },
        el('span', { text: d.name }),
        el('button', {
          class: 'btn small' + (d.taken ? ' on' : ''),
          onclick: async () => { try { show(await api('medicines/log', { id: d.id, slot: s.slot, taken: !d.taken })); } catch (e) { toast(e.message); } },
          text: d.taken ? 'Taken ✓' : 'Mark taken',
        }))))));
    if (!box.children.length) box.replaceChildren(el('p', { class: 'empty', text: 'No medicines.' }));
  };
  try { show(await api('medicines')); } catch (e) { box.replaceChildren(el('p', { class: 'muted', text: e.message })); }
}

// ---- Music ----------------------------------------------------------------

const cover = (id, size) => (id ? '/api/music/cover/' + encodeURIComponent(id) + '?size=' + (size || 300) : '');
const fmt = (s) => { s = Math.max(0, Math.floor(s || 0)); return Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0'); };

function albumTile(a) {
  return el('button', { class: 'album', onclick: () => { location.hash = 'music/album/' + encodeURIComponent(a.id); }, 'aria-label': a.name + (a.artist ? ', ' + a.artist : '') },
    el('img', { src: cover(a.coverArt), alt: '', loading: 'lazy' }),
    el('div', { class: 't', text: a.name }),
    el('div', { class: 'a', text: a.artist || '' }));
}

function songList(songs) {
  return el('ul', { class: 'songs' }, songs.map((s, i) => el('li', {
    class: 'song' + (player.current() && player.current().id === s.id ? ' now' : ''),
    tabindex: 0,
    onclick: () => player.play(songs, i),
    onkeydown: (ev) => { if (ev.key === 'Enter') player.play(songs, i); },
  },
  el('span', { class: 'n', text: s.track || i + 1 }),
  el('div', {}, el('div', { text: s.title }), el('div', { class: 's', text: s.artist || '' })),
  el('span', { class: 's', text: s.starred ? '♥' : '' }),
  el('span', { class: 's', text: fmt(s.duration) }))));
}

async function renderMusic(main, rest) {
  const [view, id] = rest;
  const nav = el('div', { class: 'chips' }, [
    ['', 'Listen Now'], ['albums', 'Albums'], ['artists', 'Artists'], ['playlists', 'Playlists'], ['search', 'Search'],
  ].map(([v, label]) => el('button', { class: 'btn' + ((view || '') === v ? ' on' : ''), onclick: () => { location.hash = 'music' + (v ? '/' + v : ''); }, text: label })));
  main.append(el('h1', { text: 'Music' }), nav);
  const box = el('div');
  main.append(box);
  const fail = (e) => box.replaceChildren(el('p', { class: 'muted', text: e.message }));
  try {
    if (view === 'album' && id) {
      const a = await api('music/album/' + encodeURIComponent(id));
      box.append(el('div', { class: 'head' },
        el('img', { class: 'cover', src: cover(a.coverArt, 600), alt: '' }),
        el('div', {}, el('h1', { text: a.name }), el('div', { class: 'muted', text: [a.artist, a.year, a.songs.length + ' songs'].filter(Boolean).join(' · ') }),
          el('div', { class: 'row' }, el('button', { class: 'btn primary', onclick: () => player.play(a.songs, 0), text: 'Play' }), el('button', { class: 'btn', onclick: () => player.play(shuffle(a.songs), 0), text: 'Shuffle' })))),
      songList(a.songs));
    } else if (view === 'artist' && id) {
      const a = await api('music/artist/' + encodeURIComponent(id));
      box.append(el('h2', { text: a.name }), el('div', { class: 'albums' }, a.albums.map(albumTile)));
    } else if (view === 'playlist' && id) {
      const p = await api('music/playlist/' + encodeURIComponent(id));
      box.append(el('h2', { text: p.name }), el('div', { class: 'row' }, el('button', { class: 'btn primary', onclick: () => player.play(p.songs, 0), text: 'Play' }), el('button', { class: 'btn', onclick: () => player.play(shuffle(p.songs), 0), text: 'Shuffle' })), songList(p.songs));
    } else if (view === 'albums') {
      const r = await api('music/albums?type=alphabeticalByName');
      box.append(el('div', { class: 'albums' }, r.albums.map(albumTile)));
    } else if (view === 'artists') {
      const r = await api('music/artists');
      box.append(el('div', { class: 'grid' }, r.artists.map((a) => el('button', { class: 'card btn', onclick: () => { location.hash = 'music/artist/' + encodeURIComponent(a.id); } }, el('h3', { text: a.name }), el('div', { class: 'muted', text: a.albumCount + ' albums' })))));
    } else if (view === 'playlists') {
      const r = await api('music/playlists');
      box.append(r.playlists.length ? el('div', { class: 'grid' }, r.playlists.map((p) => el('button', { class: 'card btn', onclick: () => { location.hash = 'music/playlist/' + encodeURIComponent(p.id); } }, el('h3', { text: p.name }), el('div', { class: 'muted', text: p.songCount + ' songs' })))) : el('p', { class: 'empty', text: 'No playlists.' }));
    } else if (view === 'search') {
      const input = el('input', { type: 'search', placeholder: 'Artists, albums, songs', 'aria-label': 'Search the music' });
      const out = el('div');
      let h;
      input.addEventListener('input', () => {
        clearTimeout(h);
        h = setTimeout(async () => {
          try {
            const r = await api('music/search?q=' + encodeURIComponent(input.value));
            out.replaceChildren(
              r.albums.length ? el('h2', { text: 'Albums' }) : null, r.albums.length ? el('div', { class: 'shelf' }, r.albums.map(albumTile)) : null,
              r.songs.length ? el('h2', { text: 'Songs' }) : null, r.songs.length ? songList(r.songs) : null,
              !r.albums.length && !r.songs.length && input.value.trim() ? el('p', { class: 'empty', text: 'Nothing found.' }) : null);
          } catch (e) { toast(e.message); }
        }, 350);
      });
      box.append(input, out);
      input.focus();
    } else {
      box.append(el('div', { class: 'row' }, el('button', { class: 'btn primary', onclick: async () => { try { const r = await api('music/random'); player.play(r.songs, 0); } catch (e) { toast(e.message); } }, text: 'Shuffle all' })));
      for (const [type, title] of [['newest', 'Recently added'], ['recent', 'Recently played'], ['frequent', 'Most played'], ['random', 'Discover']]) {
        const r = await api('music/albums?type=' + type);
        if (r.albums.length) box.append(el('h2', { text: title }), el('div', { class: 'shelf' }, r.albums.map(albumTile)));
      }
    }
  } catch (e) { fail(e); }
}

function shuffle(list) {
  const a = list.slice();
  for (let i = a.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [a[i], a[j]] = [a[j], a[i]]; }
  return a;
}

// The player of this page: plays in the browser, the songs come through
// HomeOps (the browser never sees the music server).
const player = (() => {
  let queue = [];
  let index = -1;
  let played = null;
  const audio = () => $('audio');
  const current = () => (index >= 0 ? queue[index] : null);
  function show() {
    const s = current();
    $('player').classList.toggle('hidden', !s);
    if (!s) return;
    $('ptitle').textContent = s.title;
    $('partist').textContent = s.artist || '';
    $('pcover').src = cover(s.coverArt, 120);
    const a = audio();
    $('pplay').textContent = a.paused ? '▶' : '⏸';
    $('pplay').title = a.paused ? 'Play' : 'Pause';
    $('pplay').setAttribute('aria-label', $('pplay').title);
    if ('mediaSession' in navigator) {
      navigator.mediaSession.metadata = new MediaMetadata({ title: s.title, artist: s.artist || '', album: s.album || '', artwork: s.coverArt ? [{ src: cover(s.coverArt, 600), sizes: '600x600' }] : [] });
    }
  }
  function load() {
    const s = current();
    if (!s) return;
    played = null;
    const a = audio();
    a.src = '/api/music/stream/' + encodeURIComponent(s.id);
    a.play().catch((e) => toast('The song could not be played (' + e.message + ').'));
    api('music/scrobble', { id: s.id, submission: false }).catch(() => {});
    show();
  }
  return {
    current,
    play(list, i) { queue = list.slice(); index = i; load(); },
    next() { if (index + 1 < queue.length) { index++; load(); } else { audio().pause(); show(); } },
    prev() { const a = audio(); if (a.currentTime > 3 || index === 0) a.currentTime = 0; else { index--; load(); } },
    toggle() { const a = audio(); if (!current()) return; if (a.paused) a.play().catch(() => {}); else a.pause(); },
    tick() {
      const a = audio();
      const s = current();
      if (!s) return;
      const len = a.duration && isFinite(a.duration) ? a.duration : (s.duration || 0);
      $('ppos').textContent = fmt(a.currentTime);
      $('plen').textContent = fmt(len);
      if (len > 0 && !player.dragging) $('pseek').value = Math.round((a.currentTime / len) * 1000);
      if (played !== s.id && len > 0 && (a.currentTime * 2 >= len || a.currentTime >= 240)) {
        played = s.id;
        api('music/scrobble', { id: s.id, submission: true }).catch(() => {});
      }
    },
    show,
  };
})();

function setupPlayer() {
  const a = $('audio');
  a.addEventListener('timeupdate', player.tick);
  a.addEventListener('play', player.show);
  a.addEventListener('pause', player.show);
  a.addEventListener('ended', () => player.next());
  a.addEventListener('error', () => toast('The song could not be played.'));
  $('pplay').addEventListener('click', () => player.toggle());
  $('pnext').addEventListener('click', () => player.next());
  $('pprev').addEventListener('click', () => player.prev());
  const seek = $('pseek');
  seek.addEventListener('input', () => { player.dragging = true; });
  seek.addEventListener('change', () => {
    player.dragging = false;
    const len = a.duration && isFinite(a.duration) ? a.duration : 0;
    if (len) a.currentTime = (Number(seek.value) / 1000) * len;
  });
  $('pvol').addEventListener('input', (ev) => { a.volume = Number(ev.target.value) / 100; });
  if ('mediaSession' in navigator) {
    navigator.mediaSession.setActionHandler('play', () => a.play());
    navigator.mediaSession.setActionHandler('pause', () => a.pause());
    navigator.mediaSession.setActionHandler('nexttrack', () => player.next());
    navigator.mediaSession.setActionHandler('previoustrack', () => player.prev());
  }
}

start();
