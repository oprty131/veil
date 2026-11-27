'use strict';

var $ = function (sel) { return document.querySelector(sel); };

var S = {
  session: null,
  user: null,
  servers: [],
  server: null,
  mode: 'dms',
  authMode: 'register',
  channel: null,
  conversations: [],
  active: null,
  messages: new Map(),
  blobs: new Map(),
  objectUrls: new Map(),
  ws: null,
  reconnect: null,
  typingTimer: null,
  toastTimer: null,
  lastTyping: 0,
  opening: 0,
  searchToken: 0,
  searchTimer: null,
  userTimer: null
};

function el(tag, cls, text) {
  var node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text !== undefined && text !== null) node.textContent = text;
  return node;
}

function toast(message, isError) {
  var node = $('#toast');
  node.textContent = message;
  node.className = 'toast on' + (isError ? ' error' : '');
  clearTimeout(S.toastTimer);
  S.toastTimer = setTimeout(function () { node.className = 'toast' + (isError ? ' error' : ''); }, 4200);
}

function uid() {
  return crypto.randomUUID ? crypto.randomUUID() : 'c' + Date.now() + Math.random().toString(36).slice(2);
}

function deviceId() {
  var id = localStorage.getItem('veil.device');
  if (!id) { id = uid(); localStorage.setItem('veil.device', id); }
  return id;
}

function loadSession() {
  try { return JSON.parse(localStorage.getItem('veil.session') || 'null'); } catch (e) { return null; }
}
function saveSession() { localStorage.setItem('veil.session', JSON.stringify(S.session)); }

function clearSession() {
  localStorage.removeItem('veil.session');
  S.session = null;
  S.user = null;
  S.servers = [];
  S.server = null;
  S.channel = null;
  S.active = null;
  S.conversations = [];
  S.messages.clear();
  S.blobs.clear();
  S.objectUrls.forEach(function (url) { try { URL.revokeObjectURL(url); } catch (e) {} });
  S.objectUrls.clear();
  clearTimeout(S.reconnect);
  clearTimeout(S.typingTimer);
  if (S.ws) {
    S.ws.onclose = null;
    try { S.ws.close(); } catch (e) {}
    S.ws = null;
  }
  setConnected(false);
}

async function refreshSession() {
  if (!S.session) throw new Error('Not signed in');
  var res = await fetch('/v1/auth/refresh', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ refreshToken: S.session.refreshToken, deviceId: S.session.deviceId })
  });
  if (!res.ok) throw new Error('Session expired');
  var data = await res.json();
  S.session = { accessToken: data.accessToken, refreshToken: data.refreshToken, deviceId: data.deviceId };
  S.user = data.user;
  saveSession();
}

async function api(path, opts) {
  opts = opts || {};
  var headers = {};
  var body;
  if (opts.body instanceof FormData) {
    body = opts.body;
  } else if (opts.body !== undefined) {
    headers['content-type'] = 'application/json';
    body = JSON.stringify(opts.body);
  }
  if (S.session) headers.authorization = 'Bearer ' + S.session.accessToken;
  var res = await fetch(path, { method: opts.method || 'GET', headers: headers, body: body });
  if (res.status === 401 && S.session && !opts.noRetry && path.indexOf('/v1/auth/') !== 0) {
    await refreshSession();
    return api(path, { method: opts.method, body: opts.body, noRetry: true });
  }
  var data = null;
  try { data = await res.json(); } catch (e) {}
  if (!res.ok) {
    var message = data && data.error && data.error.message ? data.error.message : 'Request failed (' + res.status + ')';
    throw new Error(message);
  }
  return data;
}

async function apiBlob(url) {
  var res = await fetch(url, { headers: { authorization: 'Bearer ' + S.session.accessToken } });
  if (res.status === 401 && S.session) {
    await refreshSession();
    res = await fetch(url, { headers: { authorization: 'Bearer ' + S.session.accessToken } });
  }
  if (!res.ok) throw new Error('Media unavailable');
  return res.blob();
}

function streamableMediaUrl(att) {
  var url = att.url || '';
  if ((att.kind === 'video' || att.kind === 'audio') && /^https?:\/\//i.test(url)) return url;
  if ((att.kind === 'video' || att.kind === 'audio') && url.charAt(0) === '/' && S.session && S.session.accessToken) {
    return url + (url.indexOf('?') === -1 ? '?' : '&') + 'token=' + encodeURIComponent(S.session.accessToken);
  }
  return null;
}

function mediaUrl(att, opts) {
  if (S.objectUrls.has(att.id)) return Promise.resolve(S.objectUrls.get(att.id));
  var stream = !opts || opts.stream !== false;
  var direct = stream ? streamableMediaUrl(att) : null;
  if (direct) {
    S.objectUrls.set(att.id, direct);
    return Promise.resolve(direct);
  }
  return apiBlob(att.url).then(function (blob) {
    var url = URL.createObjectURL(blob);
    S.objectUrls.set(att.id, url);
    return url;
  });
}

function setConnected(on) {
  var dot = $('#conn');
  if (!dot) return;
  dot.classList.toggle('on', !!on);
  dot.title = on ? 'Connected' : 'Offline';
}

function authError(message) {
  var node = $('#auth-error');
  if (message) { node.textContent = message; node.classList.remove('hidden'); }
  else { node.textContent = ''; node.classList.add('hidden'); }
}

function setMode(next) {
  S.authMode = next;
  $('#tab-login').classList.toggle('active', next === 'login');
  $('#tab-register').classList.toggle('active', next === 'register');
  $('#display-row').classList.toggle('hidden', next !== 'register');
  $('#auth-title').textContent = next === 'login' ? 'Welcome back' : 'Make an account';
  $('#auth-subtitle').textContent = next === 'login'
    ? 'Your friends are right where you left them.'
    : 'No feed, no noise. Just you and your friends.';
  $('#auth-submit').textContent = next === 'login' ? 'Sign in' : 'Create my account';
  $('#google-note').textContent = next === 'login'
    ? 'Google sign-in isn’t connected yet. Sign in with your username and password.'
    : 'Google sign-in isn’t connected yet. Username and password sign-up is ready.';
  $('#password').autocomplete = next === 'login' ? 'current-password' : 'new-password';
  authError('');
}

function fmtTime(iso) {
  if (!iso) return '';
  var d = new Date(iso);
  var now = new Date();
  if (d.toDateString() === now.toDateString()) return d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return d.toLocaleDateString([], { month: 'short', day: 'numeric' }) + ' ' + d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
}

function dayKey(iso) { var d = new Date(iso); return d.getFullYear() + '-' + d.getMonth() + '-' + d.getDate(); }

function fmtDay(iso) {
  var d = new Date(iso);
  var now = new Date();
  var yesterday = new Date(now.getTime() - 86400000);
  if (d.toDateString() === now.toDateString()) return 'Today';
  if (d.toDateString() === yesterday.toDateString()) return 'Yesterday';
  return d.toLocaleDateString([], { weekday: 'long', month: 'long', day: 'numeric' });
}

function fmtBytes(bytes) {
  if (!bytes) return '0 B';
  if (bytes < 1024) return bytes + ' B';
  if (bytes < 1024 * 1024) return Math.round(bytes / 1024) + ' KB';
  return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
}

function initials(name) {
  var parts = (name || '?').replace(/_/g, ' ').trim().split(/\s+/).slice(0, 2);
  return parts.map(function (p) { return p.charAt(0).toUpperCase(); }).join('') || '?';
}

function hue(name) {
  var h = 0;
  var s = name || '?';
  for (var i = 0; i < s.length; i += 1) h = (h * 31 + s.charCodeAt(i)) % 360;
  return h;
}

function avatarBg(name) {
  var h = hue(name);
  return 'linear-gradient(135deg,hsl(' + h + ' 62% 54%),hsl(' + ((h + 38) % 360) + ' 58% 36%))';
}

function avatarNode(name, cls) {
  var node = el('div', 'avatar ' + (cls || ''));
  node.textContent = initials(name);
  node.style.background = avatarBg(name);
  return node;
}

function conversationName(c) {
  if (!c) return 'Conversation';
  if (c.kind === 'direct') {
    var other = c.members.find(function (m) { return m.id !== S.user.id; });
    return other ? other.displayName : 'Direct message';
  }
  return c.title || 'Group';
}

function dmOther(c) {
  return c.members.find(function (m) { return m.id !== S.user.id; }) || null;
}

function findMember(userId) {
  if (!S.active) return null;
  return S.active.members.find(function (m) { return m.id === userId; }) || null;
}

function preview(m) {
  if (!m) return 'No messages yet';
  if (m.deletedAt) return 'Message deleted';
  if (m.type === 'image') return 'Photo';
  if (m.type === 'video') return 'Video';
  if (m.type === 'audio') return 'Voice message';
  if (m.type === 'file') return m.attachments && m.attachments[0] ? m.attachments[0].filename : 'File';
  if (m.type === 'call') return 'Call';
  return (m.body && m.body.text) || 'Message';
}

function activity(c) { return new Date((c.lastMessage && c.lastMessage.createdAt) || c.createdAt).getTime(); }

function channelIds() {
  var set = new Set();
  S.servers.forEach(function (s) { s.channels.forEach(function (ch) { set.add(ch.conversationId); }); });
  return set;
}

function dms() {
  var ids = channelIds();
  return S.conversations.filter(function (c) { return c.kind === 'direct' && !ids.has(c.id); }).sort(function (a, b) { return activity(b) - activity(a); });
}

function conversationById(id) {
  return S.conversations.find(function (c) { return c.id === id; }) || null;
}

function channelForConversation(id) {
  for (var i = 0; i < S.servers.length; i += 1) {
    var chs = S.servers[i].channels;
    for (var j = 0; j < chs.length; j += 1) if (chs[j].conversationId === id) return chs[j];
  }
  return null;
}

function serverForChannel(ch) {
  return S.servers.find(function (s) { return s.channels.indexOf(ch) >= 0; }) || S.server;
}

function defaultServer() {
  return S.servers.find(function (s) { return s.isDefault; }) || S.servers[0] || null;
}

function seqCompare(a, b) {
  var x = BigInt(a.seq), y = BigInt(b.seq);
  return x < y ? -1 : x > y ? 1 : 0;
}

function setIdentity() {
  if (!S.user) return;
  $('#me').textContent = S.user.displayName;
  $('#me-handle').textContent = '@' + S.user.username;
  var me = $('#me-avatar');
  me.textContent = initials(S.user.displayName);
  me.style.background = avatarBg(S.user.displayName);
  var railMe = $('#rail-me');
  railMe.textContent = initials(S.user.displayName);
  railMe.style.background = avatarBg(S.user.displayName);
}

/* ---------------------------------------------------------------- shell */

function renderRail() {
  var box = $('#rail-servers');
  box.innerHTML = '';
  box.classList.add('hidden');
  $('#rail-dm').classList.toggle('active', S.mode === 'dms');
  $('#rail-dm').setAttribute('aria-current', S.mode === 'dms' ? 'page' : 'false');
  $('#rail-me').title = S.user ? S.user.displayName + ' — sign out' : 'Sign out';
  $('#rail-brand').onclick = enterDmMode;
  $('#rail-brand').setAttribute('aria-label', 'Go to your chats');
}

function sectionHeader(text, extra) {
  var row = el('div', 'section-head');
  row.appendChild(el('span', null, text));
  if (extra) row.appendChild(extra);
  return row;
}

function channelRow(ch) {
  var active = S.active && S.active.id === ch.conversationId;
  var btn = el('button', 'channel' + (active ? ' active' : ''));
  btn.type = 'button';
  btn.appendChild(el('span', 'hash', '#'));
  btn.appendChild(el('span', 'label', ch.name));
  btn.setAttribute('aria-current', active ? 'page' : 'false');
  if (ch.unreadCount > 0) btn.appendChild(el('span', 'badge', String(ch.unreadCount)));
  btn.onclick = function () { openChannel(ch); };
  return btn;
}

function dmRow(c) {
  var active = S.active && S.active.id === c.id;
  var name = conversationName(c);
  var btn = el('button', 'dm' + (active ? ' active' : ''));
  btn.type = 'button';
  btn.appendChild(avatarNode(name, 'sm'));
  var main = el('div', 'dm-main');
  main.appendChild(el('div', 'dm-name', name));
  var text = (c.lastMessage && c.lastMessage.senderId === S.user.id ? 'You: ' : '') + preview(c.lastMessage);
  main.appendChild(el('div', 'dm-preview', text));
  btn.appendChild(main);
  btn.setAttribute('aria-current', active ? 'page' : 'false');
  btn.setAttribute('aria-label', 'Chat with ' + name + (text ? '. ' + text : ''));
  if (c.unreadCount > 0) btn.appendChild(el('span', 'badge', String(c.unreadCount)));
  btn.onclick = function () { openDm(c); };
  return btn;
}

function newDmButton() {
  var btn = el('button', 'side-new');
  btn.type = 'button';
  btn.setAttribute('aria-label', 'Start a new chat');
  btn.innerHTML = '<span class="side-new-plus" aria-hidden="true"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg></span><span>Start a new chat</span>';
  btn.onclick = openModal;
  return btn;
}

function setHeroIcon(node, kind) {
  if (kind !== 'chat' && kind !== 'community') { node.textContent = '#'; return; }
  node.classList.add('chat-icon');
  var svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('fill', 'none');
  svg.setAttribute('stroke', 'currentColor');
  svg.setAttribute('stroke-width', '1.6');
  svg.setAttribute('stroke-linecap', 'round');
  svg.setAttribute('stroke-linejoin', 'round');
  svg.setAttribute('aria-hidden', 'true');
  if (kind === 'chat') {
    var bubble = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    bubble.setAttribute('d', 'M20 11.5a7.5 7.5 0 0 1-7.5 7.5H6l-3 2v-5.5A7.5 7.5 0 1 1 20 11.5Z');
    svg.appendChild(bubble);
    [[8,11],[12,11],[16,11]].forEach(function (point) {
      var dot = document.createElementNS('http://www.w3.org/2000/svg', 'circle');
      dot.setAttribute('cx', point[0]); dot.setAttribute('cy', point[1]); dot.setAttribute('r', '.65');
      dot.setAttribute('fill', 'currentColor'); dot.setAttribute('stroke', 'none');
      svg.appendChild(dot);
    });
  } else {
    var people = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    people.setAttribute('d', 'M16 20v-1.5a4.5 4.5 0 0 0-4.5-4.5h-3A4.5 4.5 0 0 0 4 18.5V20m6-9a3.5 3.5 0 1 0 0-7 3.5 3.5 0 0 0 0 7Zm6-6.5a3.5 3.5 0 0 1 0 6.8m2 3.2a4.5 4.5 0 0 1 3 4.3V20');
    svg.appendChild(people);
  }
  node.replaceChildren(svg);
}

function renderSidebar() {
  var body = $('#side-body');
  body.innerHTML = '';
  var list = dms();
  $('#side-kicker').textContent = 'Your people';
  $('#side-title').textContent = 'Chats';
  body.appendChild(sectionHeader('Recent chats', el('span', 'badge soft', String(list.length))));
  if (!list.length) {
    body.appendChild(el('div', 'search-empty', 'No chats yet. Find someone to start a conversation.'));
  }
  list.forEach(function (c) { body.appendChild(dmRow(c)); });
  body.appendChild(newDmButton());
  $('#new-chat').classList.add('hidden');
}

function selectServer(server) {
  S.mode = 'server';
  S.server = server;
  S.channel = null;
  renderRail();
  renderSidebar();
  showNoChat('Community', server.name, server.channels.length
    ? 'You’re in the community. Choose a channel to join the conversation.'
    : 'This community doesn’t have any channels yet.');
}

function enterDmMode() {
  S.mode = 'dms';
  S.channel = null;
  S.server = null;
  renderRail();
  renderSidebar();
  var list = dms();
  if (list.length) openDm(list[0]);
  else showNoChat('Chats', 'Your chats', 'Find a friend and start a conversation.');
}

function updateChatHeader(c) {
  var ch = S.channel && S.channel.conversationId === c.id ? S.channel : channelForConversation(c.id);
  var title = $('#chat-title');
  title.innerHTML = '';
  if (ch) {
    title.appendChild(el('span', 'hash', '#'));
    title.appendChild(document.createTextNode(ch.name));
    $('#chat-sub').textContent = ch.topic || (c.members.length + ' members');
    $('#text').placeholder = 'Message #' + ch.name;
  } else {
    title.textContent = conversationName(c);
    var other = c.kind === 'direct' ? dmOther(c) : null;
    $('#chat-sub').textContent = other ? '@' + other.username : (c.kind === 'direct' ? 'Direct message' : (c.members.length + ' members'));
    $('#text').placeholder = 'Message ' + conversationName(c);
  }
  document.title = (ch ? '#' + ch.name : conversationName(c)) + ' · Veil';
}

function showNoChat(kicker, title, sub) {
  S.active = null;
  document.body.classList.remove('chat-open');
  $('#composer').classList.add('hidden');
  $('#chat-title').textContent = title;
  $('#chat-sub').textContent = sub || '';
  var box = $('#messages');
  box.innerHTML = '';
  S.opening += 1;
  var hero = el('div', 'hero');
  var icon = el('div', 'hero-ic');
  setHeroIcon(icon, kicker === 'Chats' ? 'chat' : kicker === 'Community' ? 'community' : 'channel');
  hero.appendChild(icon);
  hero.appendChild(el('h2', null, title));
  hero.appendChild(el('p', null, sub || ''));
  box.appendChild(hero);
  document.title = 'Veil';
}

/* ---------------------------------------------------------------- channels & chat */

async function openChannel(ch, opts) {
  var server = serverForChannel(ch);
  if (server) S.server = server;
  S.mode = 'server';
  S.channel = ch;
  renderRail();
  renderSidebar();
  var c = conversationById(ch.conversationId);
  if (!c) {
    try {
      c = await api('/v1/conversations/' + ch.conversationId);
      S.conversations.push(c);
    } catch (e) { toast(e.message, true); return; }
  }
  await openConv(c, opts);
}

function openDm(c) {
  S.mode = 'dms';
  S.channel = null;
  S.server = null;
  renderRail();
  renderSidebar();
  openConv(c);
}

async function openConv(c, opts) {
  opts = opts || {};
  S.opening += 1;
  var token = S.opening;
  S.active = c;
  document.body.classList.add('chat-open');
  updateChatHeader(c);
  $('#composer').classList.remove('hidden');
  $('#typing').className = 'typing';
  $('#messages').innerHTML = '<div class="message-loading" role="status" aria-label="Loading messages"><span></span><span></span><span></span></div>'; 
  renderSidebar();
  resizeTextarea();

  var url = '/v1/conversations/' + c.id + '/messages?limit=50';
  if (opts.aroundSeq) {
    var upper = (BigInt(opts.aroundSeq) + 1n).toString();
    url += '&before=' + encodeURIComponent(upper);
  }
  try {
    var page = await api(url);
    if (token !== S.opening) return;
    S.messages.set(c.id, { items: page.messages || [], hasMore: !!page.hasMore });
    renderMessages('bottom');
    c.unreadCount = 0;
    if (S.channel && S.channel.conversationId === c.id) S.channel.unreadCount = 0;
    renderSidebar();
    markRead(c.id);
    if (opts.highlightId) {
      setTimeout(function () {
        var node = document.querySelector('[data-mid="' + opts.highlightId + '"]');
        if (node) { node.classList.add('flash'); node.scrollIntoView({ block: 'center' }); }
      }, 80);
    } else if (window.innerWidth > 900) {
      $('#text').focus();
    }
  } catch (e) {
    if (token !== S.opening) return;
    toast(e.message, true);
  }
}

function messageNode(m, prev) {
  if (m.type === 'system') {
    var sys = el('div', 'system');
    sys.appendChild(el('span', null, (m.body && m.body.text) || 'System message'));
    return sys;
  }
  var sender = findMember(m.senderId);
  var name = sender ? sender.displayName : 'Veil user';
  var own = m.senderId === S.user.id;
  var grouped = !!prev && prev.type !== 'system' && prev.senderId === m.senderId &&
    (new Date(m.createdAt).getTime() - new Date(prev.createdAt).getTime() < 5 * 60 * 1000) &&
    dayKey(prev.createdAt) === dayKey(m.createdAt);
  var row = el('div', 'msg' + (grouped ? ' grouped' : '') + (own ? ' own' : '') + (m.deletedAt ? ' deleted' : ''));
  row.dataset.mid = m.id;

  if (grouped) row.appendChild(el('div', 'avatar-spacer'));
  else row.appendChild(avatarNode(name));

  var main = el('div', 'msg-main');
  var head = el('div', 'msg-head');
  var nameNode = el('span', 'msg-name', name);
  nameNode.style.color = 'hsl(' + hue(name) + ' 72% 72%)';
  head.appendChild(nameNode);
  if (own) head.appendChild(el('span', 'msg-tag', 'YOU'));
  head.appendChild(el('span', 'msg-time', fmtTime(m.createdAt) + (m.editedAt ? ' · edited' : '')));
  main.appendChild(head);

  if (m.deletedAt) {
    main.appendChild(el('div', 'msg-text', 'Message deleted'));
  } else {
    if (m.type === 'call') {
      var call = el('div', 'call-line');
      call.textContent = 'Call started';
      main.appendChild(call);
    } else if (m.body && m.body.text) {
      main.appendChild(el('div', 'msg-text', m.body.text));
    }
    (m.attachments || []).forEach(function (att) { main.appendChild(attachmentNode(att)); });
  }
  row.appendChild(main);
  return row;
}

var lazyVideoObserver = null;
function ensureLazyVideoObserver() {
  if (lazyVideoObserver || !('IntersectionObserver' in window)) return lazyVideoObserver;
  var root = document.getElementById('messages');
  lazyVideoObserver = new IntersectionObserver(function (entries) {
    for (var i = 0; i < entries.length; i++) {
      var entry = entries[i];
      if (!entry.isIntersecting) continue;
      var video = entry.target;
      lazyVideoObserver.unobserve(video);
      var src = video.dataset.src;
      if (src && !video.getAttribute('src')) {
        video.preload = 'metadata';
        video.src = src + '#t=0.001';
        video.load();
      }
    }
  }, { root: root || null, rootMargin: '400px 0px' });
  return lazyVideoObserver;
}
function lazyLoadVideo(video, url) {
  video.dataset.src = url;
  var observer = ensureLazyVideoObserver();
  if (!observer) {
    video.preload = 'metadata';
    video.src = url + '#t=0.001';
    return;
  }
  observer.observe(video);
}

function attachmentNode(att) {
  if (att.kind === 'file') {
    var chip = el('div', 'file-chip');
    chip.appendChild(el('div', 'file-ic', '↧'));
    var meta = el('div', 'file-meta');
    meta.appendChild(el('div', 'file-name', att.filename));
    meta.appendChild(el('div', 'file-size', fmtBytes(att.bytes)));
    chip.appendChild(meta);
    chip.appendChild(el('span', 'file-dl', 'Download'));
    chip.onclick = function () { downloadAttachment(att); };
    return chip;
  }

  var wrap = el('div', 'att' + (att.kind === 'video' ? ' video' : ''));
  var loading = el('div', 'att-loading');
  loading.appendChild(el('span', 'spinner'));
  loading.appendChild(el('span', null, att.kind === 'video' ? 'Loading video…' : 'Loading…'));
  wrap.appendChild(loading);

  mediaUrl(att).then(function (url) {
    loading.remove();
    if (att.kind === 'image') {
      var img = document.createElement('img');
      img.src = url;
      img.alt = att.filename;
      img.loading = 'lazy';
      img.onclick = function () { openLightbox(url, att.filename); };
      wrap.appendChild(img);
    } else if (att.kind === 'video') {
      var video = document.createElement('video');
      video.preload = 'none';
      video.controls = true;
      video.playsInline = true;
      wrap.appendChild(video);
      lazyLoadVideo(video, url);
    } else {
      var audio = document.createElement('audio');
      audio.src = url;
      audio.controls = true;
      wrap.appendChild(audio);
    }
  }).catch(function () {
    loading.textContent = 'Media unavailable';
  });
  return wrap;
}

function openLightbox(url, alt) {
  $('#lightbox-img').src = url;
  $('#lightbox-img').alt = alt || '';
  $('#lightbox').classList.remove('hidden');
}
function closeLightbox() { $('#lightbox').classList.add('hidden'); $('#lightbox-img').src = ''; }

async function downloadAttachment(att) {
  try {
    var url = await mediaUrl(att, { stream: false });
    var blobUrl = url;
    var revoke = false;
    if (/^https?:/i.test(url)) {
      try {
        var sameOrigin = new URL(url, location.origin).origin === location.origin;
        if (!sameOrigin) {
          var res = await fetch(url);
          if (!res.ok) throw new Error('Download failed');
          blobUrl = URL.createObjectURL(await res.blob());
          revoke = true;
        }
      } catch (e) {
        if (!blobUrl || blobUrl === url) throw e;
      }
    }
    var a = document.createElement('a');
    a.href = blobUrl;
    a.download = att.filename || 'download';
    document.body.appendChild(a);
    a.click();
    a.remove();
    if (revoke && blobUrl.startsWith('blob:')) URL.revokeObjectURL(blobUrl);
  } catch (e) { toast(e.message, true); }
}

function renderMessages(mode) {
  var box = $('#messages');
  if (!S.active) return;
  var state = S.messages.get(S.active.id);
  if (!state) return;
  var nearBottom = box.scrollHeight - box.scrollTop - box.clientHeight < 150;
  var previousHeight = box.scrollHeight;
  var previousTop = box.scrollTop;
  box.innerHTML = '';

  if (!state.items.length) {
    var ch = S.channel && S.channel.conversationId === S.active.id ? S.channel : channelForConversation(S.active.id);
    var hero = el('div', 'hero');
    var icon = el('div', 'hero-ic');
    setHeroIcon(icon, ch ? 'channel' : 'chat');
    hero.appendChild(icon);
    hero.appendChild(el('h2', null, ch ? 'Welcome to #' + ch.name : 'This is the beginning'));
    hero.appendChild(el('p', null, ch ? (ch.topic || 'Say hello and start the conversation.') : 'Send the first message. No pressure.'));
    var hint = el('div', 'hint', ch ? 'This is the start of #' + ch.name + '.' : 'Only the two of you can see this.');
    hero.appendChild(hint);
    box.appendChild(hero);
    return;
  }

  if (state.hasMore) {
    var more = el('button', 'load-more', 'Load earlier messages');
    more.type = 'button';
    more.onclick = loadOlder;
    box.appendChild(more);
  }

  var prev = null;
  var lastDay = '';
  state.items.forEach(function (m) {
    var key = dayKey(m.createdAt);
    if (key !== lastDay) {
      lastDay = key;
      var day = el('div', 'day');
      day.appendChild(el('span', null, fmtDay(m.createdAt)));
      box.appendChild(day);
      prev = null;
    }
    box.appendChild(messageNode(m, prev));
    if (m.type !== 'system') prev = m;
  });

  if (mode === 'bottom' || (mode !== 'keep' && nearBottom)) {
    box.scrollTop = box.scrollHeight;
  } else if (mode === 'keep') {
    box.scrollTop = previousTop + (box.scrollHeight - previousHeight);
  }
}

async function loadOlder() {
  if (!S.active) return;
  var state = S.messages.get(S.active.id);
  if (!state || !state.items.length) return;
  try {
    var page = await api('/v1/conversations/' + S.active.id + '/messages?limit=50&before=' + encodeURIComponent(state.items[0].seq));
    state.items = page.messages.concat(state.items);
    state.hasMore = !!page.hasMore;
    renderMessages('keep');
  } catch (e) { toast(e.message, true); }
}

function markRead(id) {
  var state = S.messages.get(id);
  if (!state || !state.items.length) return;
  var seq = state.items[state.items.length - 1].seq;
  api('/v1/conversations/' + id + '/read', { method: 'POST', body: { upToSeq: seq } }).catch(function () {});
}

function showTyping(userId) {
  var member = findMember(userId);
  var node = $('#typing');
  node.textContent = (member ? member.displayName : 'Someone') + ' is typing…';
  node.classList.add('on');
  clearTimeout(S.typingTimer);
  S.typingTimer = setTimeout(function () { node.classList.remove('on'); }, 2600);
}

function receive(m) {
  var state = S.messages.get(m.conversationId);
  var c = conversationById(m.conversationId);
  if (!c) { loadConversations().catch(function () {}); return; }

  if (state) {
    var index = state.items.findIndex(function (x) { return x.id === m.id; });
    if (index >= 0) state.items[index] = m;
    else state.items.push(m);
    state.items.sort(seqCompare);
  }
  c.lastMessage = m;
  var ch = channelForConversation(m.conversationId);
  if (ch && S.mode === 'server' && S.server && S.server.channels.indexOf(ch) >= 0) {
    ch.unreadCount = ch.unreadCount || 0;
  }

  var isActive = S.active && S.active.id === m.conversationId;
  if (isActive) {
    if (!state) {
      state = { items: [m], hasMore: false };
      S.messages.set(m.conversationId, state);
    }
    renderMessages('auto');
    if (m.senderId !== S.user.id) markRead(m.conversationId);
    c.unreadCount = 0;
    if (ch) ch.unreadCount = 0;
  } else if (m.senderId !== S.user.id) {
    c.unreadCount = (c.unreadCount || 0) + 1;
    if (ch) ch.unreadCount = (ch.unreadCount || 0) + 1;
  }
  renderSidebar();
  renderRail();
}

async function loadConversations() {
  S.conversations = await api('/v1/conversations');
  if (S.active) {
    var fresh = conversationById(S.active.id);
    if (fresh) S.active = fresh;
  }
  renderSidebar();
}

/* ---------------------------------------------------------------- realtime */

function handleFrame(f) {
  if (f.t === 'ready') { setConnected(true); return; }
  if (f.t === 'message.new' || f.t === 'message.ack' || f.t === 'message.updated') { receive(f.message); return; }
  if (f.t === 'typing' && S.active && f.conversationId === S.active.id && f.userId !== S.user.id) {
    showTyping(f.userId);
  }
}

function connect() {
  if (!S.session) return;
  clearTimeout(S.reconnect);
  if (S.ws) { try { S.ws.close(); } catch (e) {} }
  var proto = location.protocol === 'https:' ? 'wss' : 'ws';
  var ws = new WebSocket(proto + '://' + location.host + '/v1/ws?token=' + encodeURIComponent(S.session.accessToken));
  S.ws = ws;
  ws.onopen = function () { if (S.ws === ws) setConnected(true); };
  ws.onmessage = function (ev) {
    var frame = null;
    try { frame = JSON.parse(ev.data); } catch (e) { return; }
    handleFrame(frame);
  };
  ws.onclose = function (ev) {
    if (S.ws !== ws) return;
    setConnected(false);
    S.ws = null;
    if (!S.session) return;
    if (ev.code === 4401 || ev.code === 4403) {
      refreshSession().then(connect).catch(showAuth);
    } else {
      S.reconnect = setTimeout(connect, 2200);
    }
  };
  ws.onerror = function () {};
}

/* ---------------------------------------------------------------- composer */

function resizeTextarea() {
  var input = $('#text');
  if (!input) return;
  input.style.height = 'auto';
  input.style.height = Math.min(input.scrollHeight, 150) + 'px';
}

function onTyping() {
  if (!S.active) return;
  var now = Date.now();
  if (now - S.lastTyping < 3000) return;
  S.lastTyping = now;
  api('/v1/conversations/' + S.active.id + '/typing', { method: 'POST', body: {} }).catch(function () {});
}

async function postMessage(conversationId, type, body) {
  return api('/v1/conversations/' + conversationId + '/messages', {
    method: 'POST',
    body: { clientId: uid(), conversationId: conversationId, type: type, body: body }
  });
}

async function send() {
  if (!S.active) return;
  var input = $('#text');
  var text = input.value.trim();
  if (!text) return;
  var c = S.active;
  input.value = '';
  resizeTextarea();
  try {
    var data = await postMessage(c.id, 'text', { text: text });
    receive(data.message);
    markRead(c.id);
  } catch (e) {
    input.value = text;
    resizeTextarea();
    toast(e.message, true);
  }
}

function setUploading(on, name) {
  var box = $('#uploading');
  box.classList.toggle('hidden', !on);
  if (on) $('#uploading-text').textContent = 'Uploading ' + (name || 'file') + '…';
  $('#attach').disabled = !!on;
}

async function uploadAndSend(file) {
  if (!file) return;
  if (!S.active) { toast('Open a channel or conversation first.', true); return; }
  if (file.size > 100 * 1024 * 1024) { toast('Files are limited to 100 MB.', true); return; }
  var c = S.active;
  var caption = $('#text').value.trim();
  setUploading(true, file.name);
  try {
    var form = new FormData();
    form.append('file', file, file.name);
    var att = await api('/v1/media', { method: 'POST', body: form });
    var body = { attachmentIds: [att.id] };
    if (caption) body.text = caption;
    var type = att.kind === 'image' || att.kind === 'video' || att.kind === 'audio' ? att.kind : 'file';
    var data = await postMessage(c.id, type, body);
    $('#text').value = '';
    resizeTextarea();
    receive(data.message);
    markRead(c.id);
  } catch (e) {
    toast(e.message, true);
  } finally {
    setUploading(false);
    $('#file').value = '';
  }
}

/* ---------------------------------------------------------------- auth & boot */

async function submitAuth(ev) {
  ev.preventDefault();
  var username = $('#username').value.trim().toLowerCase();
  var password = $('#password').value;
  var displayName = $('#display-name').value.trim();
  if (S.authMode === 'register' && !displayName) displayName = username;
  var body = { username: username, password: password, device: { id: deviceId(), name: 'Browser', platform: 'web' } };
  if (S.authMode === 'register') body.displayName = displayName;
  var btn = $('#auth-submit');
  btn.disabled = true;
  btn.textContent = 'Please wait…';
  try {
    var data = await api(S.authMode === 'register' ? '/v1/auth/register' : '/v1/auth/login', { method: 'POST', body: body });
    S.session = { accessToken: data.accessToken, refreshToken: data.refreshToken, deviceId: data.deviceId };
    S.user = data.user;
    saveSession();
    await enter();
  } catch (e) {
    authError(e.message);
  } finally {
    btn.disabled = false;
    btn.textContent = S.authMode === 'login' ? 'Sign in' : 'Create my account';
  }
}

async function enter() {
  $('#auth').classList.add('hidden');
  $('#app').classList.remove('hidden');
  setIdentity();
  S.servers = [];
  try {
    S.conversations = await api('/v1/conversations');
  } catch (e) {
    S.conversations = [];
    toast(e.message, true);
  }
  S.mode = 'dms';
  S.server = null;
  S.channel = null;
  renderRail();
  renderSidebar();
  var list = dms();
  if (list.length) openDm(list[0]);
  else showNoChat('Chats', 'Your chats', 'Find a friend and start a conversation.');
  connect();
}

function showAuth() {
  clearSession();
  $('#app').classList.add('hidden');
  $('#auth').classList.remove('hidden');
  document.body.classList.remove('chat-open');
  setMode('register');
}

async function logout() {
  if (S.session && !window.confirm('Sign out of Veil on this browser?')) return;
  try { await api('/v1/auth/logout', { method: 'POST' }); } catch (e) {}
  showAuth();
}

/* ---------------------------------------------------------------- people & search */

function openModal() {
  $('#modal').classList.remove('hidden');
  $('#user-search').value = '';
  $('#user-results').innerHTML = '<div class="search-empty">Type a name to find someone.</div>';
  setTimeout(function () { $('#user-search').focus(); }, 40);
}
function closeModal() { $('#modal').classList.add('hidden'); }

async function searchUsers(q) {
  var box = $('#user-results');
  box.innerHTML = '';
  if (!q) { box.appendChild(el('div', 'search-empty', 'Type a name to find someone.')); return; }
  try {
    var users = await api('/v1/users?q=' + encodeURIComponent(q));
    users = users.filter(function (u) { return u.id !== S.user.id; });
    if (!users.length) { box.appendChild(el('div', 'search-empty', 'No people found for "' + q + '".')); return; }
    users.forEach(function (u) {
      var btn = el('button', 'result');
      btn.type = 'button';
      btn.appendChild(avatarNode(u.displayName, 'sm'));
      var main = el('div', 'result-main');
      main.appendChild(el('div', 'result-title', u.displayName));
      main.appendChild(el('div', 'result-sub', '@' + u.username));
      btn.appendChild(main);
      btn.onclick = function () { startDirect(u); };
      box.appendChild(btn);
    });
  } catch (e) { toast(e.message, true); }
}

function onUserSearch() {
  clearTimeout(S.userTimer);
  var q = $('#user-search').value.trim();
  S.userTimer = setTimeout(function () { searchUsers(q); }, 220);
}

async function startDirect(user) {
  closeModal();
  var existing = S.conversations.find(function (c) {
    return c.kind === 'direct' && c.members.length === 2 && c.members.some(function (m) { return m.id === user.id; });
  });
  if (existing) { openDm(existing); return; }
  try {
    var conv = await api('/v1/conversations', { method: 'POST', body: { kind: 'direct', memberIds: [user.id], retentionDays: null } });
    S.conversations.push(conv);
    openDm(conv);
  } catch (e) { toast(e.message, true); }
}

function openSearch() {
  $('#search-modal').classList.remove('hidden');
  $('#search-input').value = '';
  renderSearchIdle();
  setTimeout(function () { $('#search-input').focus(); }, 40);
}
function closeSearch() { $('#search-modal').classList.add('hidden'); }

function searchResult(kind, title, sub, onClick, avatarText, avatarBgStyle) {
  var btn = el('button', 'result');
  btn.type = 'button';
  if (avatarText !== undefined) {
    var av = el('div', 'avatar sm', avatarText);
    if (avatarBgStyle) av.style.background = avatarBgStyle;
    btn.appendChild(av);
  }
  var main = el('div', 'result-main');
  var t = el('div', 'result-title');
  t.textContent = title;
  main.appendChild(t);
  main.appendChild(el('div', 'result-sub', sub));
  btn.appendChild(main);
  if (kind) btn.appendChild(el('span', 'result-kind', kind));
  btn.onclick = onClick;
  return btn;
}

function renderSearchIdle() {
  var box = $('#search-results');
  box.innerHTML = '';
  var list = dms();
  if (list.length) {
    box.appendChild(el('div', 'search-section', 'Recent chats'));
    list.slice(0, 5).forEach(function (c) {
      box.appendChild(searchResult('DM', conversationName(c), preview(c.lastMessage), function () { closeSearch(); openDm(c); }, initials(conversationName(c)), avatarBg(conversationName(c))));
    });
  }
  if (!list.length) box.appendChild(el('div', 'search-empty', 'Find a friend or search your direct messages.'));
}

async function runSearch(q) {
  var token = ++S.searchToken;
  q = q.trim();
  if (!q) { renderSearchIdle(); return; }
  var box = $('#search-results');
  var lower = q.toLowerCase();
  var localDms = dms().filter(function (c) { return conversationName(c).toLowerCase().indexOf(lower) >= 0 || (dmOther(c) && dmOther(c).username.indexOf(lower) >= 0); });

  try {
    var requests = [api('/v1/users?q=' + encodeURIComponent(q))];
    if (q.length >= 2) requests.push(api('/v1/search?q=' + encodeURIComponent(q)).catch(function () { return []; }));
    else requests.push(Promise.resolve([]));
    var results = await Promise.all(requests);
    if (token !== S.searchToken) return;
    var people = (results[0] || []).filter(function (u) { return u.id !== S.user.id; });
    var hits = (results[1] || []).filter(function (hit) {
      var conversation = conversationById(hit.conversationId);
      return conversation && conversation.kind === 'direct';
    });

    box.innerHTML = '';
    if (!localDms.length && !people.length && !hits.length) {
      box.appendChild(el('div', 'search-empty', 'Nothing found for "' + q + '".'));
      return;
    }
    if (people.length) {
      box.appendChild(el('div', 'search-section', 'People'));
      people.slice(0, 5).forEach(function (u) {
        box.appendChild(searchResult('Person', u.displayName, '@' + u.username, function () { closeSearch(); startDirect(u); }, initials(u.displayName), avatarBg(u.displayName)));
      });
    }
    if (localDms.length) {
      box.appendChild(el('div', 'search-section', 'Chats'));
      localDms.slice(0, 5).forEach(function (c) {
        box.appendChild(searchResult('DM', conversationName(c), preview(c.lastMessage), function () { closeSearch(); openDm(c); }, initials(conversationName(c)), avatarBg(conversationName(c))));
      });
    }
    if (hits.length) {
      box.appendChild(el('div', 'search-section', 'Messages'));
      hits.slice(0, 12).forEach(function (hit) {
        var where = hit.title || 'Direct message';
        var sub = where + ' · ' + (hit.senderName || 'Someone') + ' · ' + fmtTime(hit.createdAt);
        box.appendChild(searchResult('', hit.text, sub, function () { closeSearch(); openSearchHit(hit); }, '↩', 'linear-gradient(135deg,#0e7490,#155e75)'));
      });
    }
  } catch (e) {
    if (token === S.searchToken) toast(e.message, true);
  }
}

function onSearchInput() {
  clearTimeout(S.searchTimer);
  var q = $('#search-input').value;
  S.searchTimer = setTimeout(function () { runSearch(q); }, 200);
}

async function openSearchHit(hit) {
  var c = conversationById(hit.conversationId);
  if (!c) { toast('Conversation not loaded. Try again.', true); return; }
  var ch = channelForConversation(c.id);
  if (ch) {
    S.server = serverForChannel(ch);
    S.mode = 'server';
    S.channel = ch;
  } else {
    S.mode = 'dms';
    S.channel = null;
    S.server = null;
  }
  renderRail();
  renderSidebar();
  await openConv(c, { aroundSeq: hit.seq, highlightId: hit.id });
}

/* ---------------------------------------------------------------- boot & events */

async function boot() {
  S.session = loadSession();
  if (!S.session) return;
  try {
    S.user = await api('/v1/users/me');
    await enter();
  } catch (e) {
    try { localStorage.removeItem('veil.session'); } catch (err) {}
    S.session = null;
  }
}

$('#auth-form').addEventListener('submit', submitAuth);
$('#tab-login').addEventListener('click', function () { setMode('login'); });
$('#tab-register').addEventListener('click', function () { setMode('register'); });
$('#logout').addEventListener('click', logout);
$('#rail-me').addEventListener('click', logout);
$('#rail-dm').addEventListener('click', enterDmMode);
$('#rail-new').classList.add('hidden');
$('#rail-new').addEventListener('click', openModal);
$('#new-chat').addEventListener('click', openModal);
$('#modal-close').addEventListener('click', closeModal);
$('#user-search').addEventListener('input', onUserSearch);
$('#back').addEventListener('click', function () { document.body.classList.remove('chat-open'); });
$('#composer').addEventListener('submit', function (ev) { ev.preventDefault(); send(); });
$('#text').addEventListener('input', function () { resizeTextarea(); onTyping(); });
$('#text').addEventListener('keydown', function (ev) {
  if (ev.key === 'Enter' && !ev.shiftKey) { ev.preventDefault(); send(); }
});
$('#attach').addEventListener('click', function () { $('#file').click(); });
$('#file').addEventListener('change', function () { uploadAndSend($('#file').files[0]); });
$('#smart-search').addEventListener('click', openSearch);
$('#search-close').addEventListener('click', closeSearch);
$('#search-input').addEventListener('input', onSearchInput);
$('#lightbox-close').addEventListener('click', closeLightbox);
$('#lightbox').addEventListener('click', function (ev) { if (ev.target === $('#lightbox')) closeLightbox(); });
$('#modal').addEventListener('click', function (ev) { if (ev.target === $('#modal')) closeModal(); });
$('#search-modal').addEventListener('click', function (ev) { if (ev.target === $('#search-modal')) closeSearch(); });

document.addEventListener('keydown', function (ev) {
  if ((ev.metaKey || ev.ctrlKey) && ev.key.toLowerCase() === 'k') {
    ev.preventDefault();
    if ($('#app').classList.contains('hidden')) return;
    openSearch();
    return;
  }
  if (ev.key === 'Escape') {
    closeLightbox();
    closeModal();
    closeSearch();
    document.body.classList.remove('chat-open');
  }
});

var chat = $('#chat');
chat.addEventListener('dragover', function (ev) { ev.preventDefault(); chat.classList.add('dragging'); });
chat.addEventListener('dragleave', function (ev) { if (ev.target === chat) chat.classList.remove('dragging'); });
chat.addEventListener('drop', function (ev) {
  ev.preventDefault();
  chat.classList.remove('dragging');
  if (ev.dataTransfer.files && ev.dataTransfer.files.length) uploadAndSend(ev.dataTransfer.files[0]);
});

window.addEventListener('online', function () { if (S.session) connect(); });

boot();