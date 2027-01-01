// Guest chat page. Runs in a browser on the same network as the host, over
// plain HTTP. It speaks the same WebSocket protocol as the app (v3) and uses
// the same end-to-end encryption, so messages are readable by app users.
// Guests can list, create, join and chat in rooms. Management commands
// (delete room, rename, settings, kick, delete message) are refused by the
// server for browser connections, and this page never sends them.
(function () {
  'use strict';

  var C = globalThis.LocalChatCrypto;
  var enc = new TextEncoder();
  var dec = new TextDecoder();
  var fa = /^fa/i.test(navigator.language || '');
  var T = fa
    ? {
        title: 'گفتگوی محلی — مهمان', name: 'نام شما', enter: 'ورود', rooms: 'اتاق‌ها', refresh: 'تازه‌سازی',
        newRoom: 'نام اتاق جدید', create: 'ساختن اتاق', join: 'ورود', leave: 'خروج از اتاق',
        send: 'ارسال', type: 'پیام خود را بنویسید', connecting: 'در حال اتصال…', offline: 'قطع ارتباط',
        reconnect: 'اتصال دوباره', noRooms: 'اتاقی نیست. یک اتاق بسازید.', waitingKey: 'در انتظار کلید اتاق…',
        joined: 'وارد شد', left: 'خارج شد', kicked: 'شما از اتاق حذف شدید', deleted: 'این اتاق حذف شد',
        cannotDecrypt: '[این پیام رمزگشایی نشد]', file: '[فایل — در برنامه باز کنید]', members: 'عضو',
        nameNeeded: 'نام را وارد کنید', roomNeeded: 'نام اتاق را وارد کنید', noKey: 'کلید اتاق هنوز نرسیده است'
      }
    : {
        title: 'Local chat — guest', name: 'Your name', enter: 'Enter', rooms: 'Rooms', refresh: 'Refresh',
        newRoom: 'New room name', create: 'Create room', join: 'Join', leave: 'Leave room',
        send: 'Send', type: 'Write a message', connecting: 'Connecting…', offline: 'Disconnected',
        reconnect: 'Reconnect', noRooms: 'No rooms yet. Create one.', waitingKey: 'Waiting for the room key…',
        joined: 'joined', left: 'left', kicked: 'You were removed from the room', deleted: 'This room was deleted',
        cannotDecrypt: '[could not decrypt this message]', file: '[file — open it in the app]', members: 'members',
        nameNeeded: 'Enter your name', roomNeeded: 'Enter a room name', noKey: 'The room key has not arrived yet'
      };

  // ---------------------------------------------------------------- state
  var ws = null;
  var me = null;            // our clientId from welcome
  var myName = '';
  // Key pair for this page load. The private key never leaves the page.
  var priv = C.randomBytes(32);
  var pubB64 = b64(C.x25519.getPublicKey(priv));
  var roomId = null;        // room we are in
  var roomName = '';
  var members = new Map();  // clientId -> { clientId, name, publicKey }
  var keyHolderId = null;
  var keysByRoom = new Map(); // roomId -> [Uint8Array] (kept while the page is open)
  var keyTimer = null;
  var items = [];           // { id, senderId, senderName, timestamp, text, state }
  var seen = new Set();
  var pendingRoomId = null; // join this room after reconnecting
  var wantRooms = false;

  // ---------------------------------------------------------------- base64 / bytes
  function b64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s);
  }
  function unb64(str) {
    var s = atob(str);
    var out = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
    return out;
  }
  function concat(a, b) {
    var out = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }
  function hexId() {
    return Array.prototype.map.call(C.randomBytes(12), function (x) { return ('0' + x.toString(16)).slice(-2); }).join('');
  }

  // ---------------------------------------------------------------- crypto (matches app/lib/services/crypto_service.dart)
  // Wrapping key: X25519(our private, peer public) -> HKDF-SHA256, info "local-chat/room-key-wrap/v1|<roomId>".
  function wrappingKey(peerPubB64, rid) {
    var shared = C.x25519.getSharedSecret(priv, unb64(peerPubB64));
    return C.hkdf(C.sha256, shared, undefined, enc.encode('local-chat/room-key-wrap/v1|' + rid), 32);
  }
  function sealWith(key, plain, aad) {
    var nonce = C.randomBytes(12);
    var out = C.gcm(key, nonce, aad).encrypt(plain); // ciphertext || 16-byte tag
    return { iv: b64(nonce), ciphertext: b64(out.subarray(0, out.length - 16)), mac: b64(out.subarray(out.length - 16)) };
  }
  function openWith(key, blob, aad) {
    var joined = concat(unb64(blob.ciphertext), unb64(blob.mac));
    return C.gcm(key, unb64(blob.iv), aad).decrypt(joined);
  }
  function wrapRoomKey(rid, key, toId, toPub) {
    return sealWith(wrappingKey(toPub, rid), key, enc.encode('wrap|' + rid + '|' + me + '|' + toId));
  }
  function unwrapRoomKey(rid, fromId, fromPub, blob) {
    return openWith(wrappingKey(fromPub, rid), blob, enc.encode('wrap|' + rid + '|' + fromId + '|' + me));
  }
  function encryptText(rid, senderId, timestamp, key, text) {
    var plain = enc.encode(JSON.stringify({ v: 1, text: text }));
    return sealWith(key, plain, enc.encode('msg|' + rid + '|' + senderId + '|' + timestamp));
  }
  function decryptItem(item, keys) {
    for (var i = 0; i < keys.length; i++) {
      try {
        var plain = dec.decode(openWith(keys[i], item, enc.encode('msg|' + roomId + '|' + item.senderId + '|' + item.timestamp)));
        var obj = JSON.parse(plain);
        if (obj && obj.v === 1) {
          if (typeof obj.text === 'string') return { text: obj.text };
          if (obj.file) return { file: true };
          return { text: '' };
        }
        return { text: plain }; // old plain text, shown as it is
      } catch (e) {
        // Not this key: try the next one.
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- DOM helpers
  function $(id) { return document.getElementById(id); }
  function el(tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined && text !== null) n.textContent = String(text);
    return n;
  }
  function show(view) {
    ['name-view', 'rooms-view', 'room-view'].forEach(function (id) {
      $(id).hidden = id !== view;
    });
  }
  function status(text, bad) {
    var s = $('status');
    s.textContent = text;
    s.className = bad ? 'status bad' : 'status';
  }
  // A notice is a line in the conversation (someone joined, left, ...).
  function notice(text) {
    items.push({ kind: 'notice', text: text });
    renderRoom();
  }
  // The key state sits above the messages and clears when the key arrives.
  function setKeyState(text) {
    $('key-state').textContent = text || '';
  }

  function renderRoom() {
    var list = $('messages');
    list.textContent = '';
    items.forEach(function (it) {
      if (it.kind === 'notice') { list.appendChild(el('li', 'notice', it.text)); return; }
      var li = el('li', 'msg ' + (it.senderId === me ? 'mine' : 'other'));
      if (it.senderId !== me) li.appendChild(el('div', 'who', it.senderName));
      var body = it.state === 'ok' ? it.text
        : it.state === 'file' ? T.file
        : it.state === 'pending' ? '…'
        : T.cannotDecrypt;
      li.appendChild(el('div', 'body', body));
      li.appendChild(el('div', 'time', new Date(it.timestamp).toLocaleTimeString(fa ? 'fa-IR' : undefined, { hour: '2-digit', minute: '2-digit' })));
      list.appendChild(li);
    });
    list.scrollTop = list.scrollHeight;
    $('room-title').textContent = roomName;
    $('room-sub').textContent = members.size + ' ' + T.members;
  }

  // ---------------------------------------------------------------- network
  function send(obj) {
    if (ws && ws.readyState === WebSocket.OPEN) { ws.send(JSON.stringify(obj)); return true; }
    return false;
  }

  function connect() {
    if (ws && (ws.readyState === WebSocket.OPEN || ws.readyState === WebSocket.CONNECTING)) return;
    status(T.connecting, false);
    var proto = location.protocol === 'https:' ? 'wss://' : 'ws://';
    ws = new WebSocket(proto + location.host);
    ws.onopen = function () {
      send({ type: 'join', name: myName, publicKey: pubB64 });
    };
    ws.onmessage = function (ev) {
      var msg;
      try { msg = JSON.parse(ev.data); } catch (e) { return; }
      onMessage(msg);
    };
    ws.onclose = function () {
      status(T.offline, true);
      $('reconnect').hidden = false;
      // Keep the room and keys for a reconnect; members are refreshed by room_joined.
      if (roomId) pendingRoomId = roomId;
    };
    ws.onerror = function () { /* onclose follows */ };
  }

  function onMessage(msg) {
    switch (msg.type) {
      case 'welcome':
        me = msg.clientId;
        status('', false);
        $('reconnect').hidden = true;
        if (pendingRoomId) {
          var again = pendingRoomId;
          pendingRoomId = null;
          enterRoom(again);
        } else {
          showRooms();
        }
        return;
      case 'rooms':
        renderRooms(msg.rooms || []);
        return;
      case 'room_created':
        if (msg.room && msg.room.id) enterRoom(msg.room.id);
        return;
      case 'room_joined':
        onRoomJoined(msg);
        return;
      case 'member_joined':
        onMemberJoined(msg);
        return;
      case 'member_left':
        onMemberLeft(msg.clientId);
        return;
      case 'member_kicked':
      case 'kicked':
        if (msg.clientId === me) leftRoom(T.kicked);
        else if (msg.clientId && msg.clientId !== me) onMemberLeft(msg.clientId);
        return;
      case 'room_deleted':
        if (msg.roomId === roomId) leftRoom(T.deleted);
        return;
      case 'room_renamed':
        if (msg.roomId === roomId && typeof msg.name === 'string') {
          roomName = msg.name;
          renderRoom();
        }
        return;
      case 'key_request':
        onKeyRequest(msg);
        return;
      case 'wrapped_key':
        onWrappedKey(msg);
        return;
      case 'message':
        onChatMessage(msg);
        return;
      case 'message_deleted':
        items = items.filter(function (it) { return it.id !== msg.messageId; });
        renderRoom();
        return;
      case 'error':
        status(String(msg.message || 'error'), true);
        return;
      default:
        return;
    }
  }

  // ---------------------------------------------------------------- screens
  function showRooms() {
    roomId = null;
    items = [];
    seen = new Set();
    members = new Map();
    show('rooms-view');
    send({ type: 'list_rooms' });
  }

  function renderRooms(list) {
    var box = $('room-list');
    box.textContent = '';
    if (!list.length) box.appendChild(el('li', 'empty', T.noRooms));
    list.forEach(function (r) {
      var li = el('li', 'room');
      var info = el('div', 'room-info');
      info.appendChild(el('div', 'room-name', r.name));
      info.appendChild(el('div', 'room-meta', (r.memberCount || 0) + ' ' + T.members));
      li.appendChild(info);
      var btn = el('button', 'btn', T.join);
      btn.type = 'button';
      btn.onclick = function () { enterRoom(r.id); };
      li.appendChild(btn);
      box.appendChild(li);
    });
  }

  function enterRoom(id) {
    roomId = id;
    items = [];
    seen = new Set();
    members = new Map();
    keyHolderId = null;
    show('room-view');
    $('messages').textContent = '';
    setKeyState('');
    // Joining (or re-joining after a reconnect) sends our public key. The server
    // answers room_joined, and the room key comes from the key holder.
    send({ type: 'join_room', roomId: id, publicKey: pubB64 });
  }

  function leftRoom(reason) {
    if (reason) status(reason, true);
    if (keyTimer) { clearTimeout(keyTimer); keyTimer = null; }
    showRooms();
  }

  function keysFor(rid) {
    return keysByRoom.get(rid) || [];
  }
  function addKey(rid, key) {
    var keys = keysFor(rid);
    for (var i = 0; i < keys.length; i++) {
      if (keys[i].length === key.length && keys[i].every(function (v, j) { return v === key[j]; })) return false;
    }
    keys.push(key);
    keysByRoom.set(rid, keys);
    return true;
  }

  function onRoomJoined(msg) {
    if (msg.roomId !== roomId) return;
    roomName = typeof msg.name === 'string' ? msg.name : '';
    members = new Map();
    (msg.members || []).forEach(function (m) { members.set(m.clientId, m); });
    keyHolderId = msg.keyHolderId || null;
    // Remember which ids we already showed, so the server echo of our own
    // sends does not repeat them.
    items = [];
    seen = new Set();
    (msg.history || []).forEach(function (h) { addItem(h, false); });
    if (keyHolderId === null) {
      // Nobody else holds the key: create one (the app does the same).
      if (!keysFor(roomId).length) addKey(roomId, C.randomBytes(32));
      setKeyState('');
    } else if (!keysFor(roomId).length) {
      awaitKey();
    } else {
      setKeyState('');
    }
    renderItems();
  }

  function awaitKey() {
    setKeyState(T.waitingKey);
    send({ type: 'key_request', roomId: roomId });
    if (keyTimer) clearTimeout(keyTimer);
    keyTimer = setTimeout(function () {
      keyTimer = null;
      if (!keysFor(roomId).length) setKeyState(T.noKey);
    }, 15000);
  }

  function onMemberJoined(msg) {
    if (msg.roomId !== roomId || !msg.member) return;
    members.set(msg.member.clientId, msg.member);
    notice(msg.member.name + ' ' + T.joined);
    renderRoom();
    // The designated holder shares the keys with the newcomer.
    if (msg.keyHolderId === me && keysFor(roomId).length) {
      shareKeysWith(msg.member);
    }
  }

  function onMemberLeft(clientId) {
    var m = members.get(clientId);
    members.delete(clientId);
    if (m) notice(m.name + ' ' + T.left);
    renderRoom();
    if (!roomId) return;
    if (members.size <= 1 && !keysFor(roomId).length) {
      addKey(roomId, C.randomBytes(32));
      return;
    }
    if (!keysFor(roomId).length) awaitKey();
  }

  function shareKeysWith(member) {
    keysFor(roomId).forEach(function (key) {
      var w = wrapRoomKey(roomId, key, member.clientId, member.publicKey);
      send({ type: 'wrapped_key', roomId: roomId, toId: member.clientId, iv: w.iv, ciphertext: w.ciphertext, mac: w.mac });
    });
  }

  function onKeyRequest(msg) {
    if (!roomId || msg.roomId !== roomId || msg.fromId === me) return;
    if (!keysFor(roomId).length) return;
    var known = members.get(msg.fromId);
    var pub = known ? known.publicKey : msg.publicKey;
    if (!pub) return;
    shareKeysWith({ clientId: msg.fromId, publicKey: pub });
  }

  function onWrappedKey(msg) {
    if (msg.toId !== me || !roomId || msg.roomId !== roomId) return;
    var sender = members.get(msg.fromId);
    if (!sender) return;
    try {
      var raw = unwrapRoomKey(roomId, msg.fromId, sender.publicKey, msg);
      if (!addKey(roomId, raw)) return;
      if (keyTimer) { clearTimeout(keyTimer); keyTimer = null; }
      setKeyState('');
      renderItems();
    } catch (e) {
      // Not valid for us: ignore it.
    }
  }

  function addItem(h, live) {
    if (!h || typeof h.id !== 'string' || seen.has(h.id)) return;
    seen.add(h.id);
    var senderName = (members.get(h.senderId) || {}).name || h.senderName || '';
    var it = {
      id: h.id, senderId: h.senderId, senderName: senderName, timestamp: h.timestamp,
      iv: h.iv, ciphertext: h.ciphertext, mac: h.mac, kind: 'msg', state: 'pending', text: ''
    };
    items.push(it);
    if (live) decryptOne(it);
  }

  function decryptOne(it) {
    var keys = keysFor(roomId);
    var out = keys.length ? decryptItem(it, keys) : null;
    if (!out) { it.state = keys.length ? 'bad' : 'pending'; return; }
    if (out.file) { it.state = 'file'; return; }
    it.state = 'ok';
    it.text = out.text;
  }

  function decryptPending() {
    items.forEach(function (it) { if (it.kind === 'msg' && it.state !== 'ok' && it.state !== 'file') decryptOne(it); });
  }

  function renderItems() {
    decryptPending();
    renderRoom();
  }

  function onChatMessage(msg) {
    if (msg.roomId !== roomId) return;
    if (seen.has(msg.id)) return;
    addItem(msg, true);
    renderRoom();
  }

  // ---------------------------------------------------------------- user actions
  function onEnter(ev) {
    ev.preventDefault();
    var name = $('name').value.trim();
    if (!name) { $('name-error').textContent = T.nameNeeded; return; }
    myName = name.slice(0, 40);
    try { localStorage.setItem('localchat.guestName', myName); } catch (e) { /* private mode */ }
    $('name-error').textContent = '';
    connect();
  }

  function onCreate(ev) {
    ev.preventDefault();
    var name = $('new-room').value.trim();
    if (!name) { status(T.roomNeeded, true); return; }
    $('new-room').value = '';
    send({ type: 'create_room', name: name.slice(0, 60) });
  }

  function onSend(ev) {
    ev.preventDefault();
    var input = $('text');
    var text = input.value.trim();
    if (!text) return;
    var keys = keysFor(roomId);
    if (!keys.length) { setKeyState(T.noKey); return; }
    var id = hexId();
    var ts = Date.now();
    var blob = encryptText(roomId, me, ts, keys[0], text);
    var ok = send({ type: 'message', roomId: roomId, id: id, iv: blob.iv, ciphertext: blob.ciphertext, mac: blob.mac, timestamp: ts });
    if (!ok) { status(T.offline, true); return; }
    input.value = '';
    // Show our own message at once. The server echo with the same id is skipped.
    seen.add(id);
    items.push({ id: id, senderId: me, senderName: myName, timestamp: ts, kind: 'msg', state: 'ok', text: text });
    renderRoom();
  }

  function init() {
    $('name').value = (function () { try { return localStorage.getItem('localchat.guestName') || ''; } catch (e) { return ''; } })();
    $('name-form').addEventListener('submit', onEnter);
    $('create-form').addEventListener('submit', onCreate);
    $('send-form').addEventListener('submit', onSend);
    $('refresh').addEventListener('click', function () { send({ type: 'list_rooms' }); });
    $('leave').addEventListener('click', function () {
      if (roomId) send({ type: 'leave_room' });
      leftRoom('');
    });
    $('reconnect').addEventListener('click', connect);
    applyStrings();
    show('name-view');
  }

  function applyStrings() {
    document.documentElement.lang = fa ? 'fa' : 'en';
    document.documentElement.dir = fa ? 'rtl' : 'ltr';
    document.title = T.title;
    $('title').textContent = T.title;
    $('name-label').textContent = T.name;
    $('enter').textContent = T.enter;
    $('rooms-title').textContent = T.rooms;
    $('refresh').textContent = T.refresh;
    $('new-room').placeholder = T.newRoom;
    $('create').textContent = T.create;
    $('leave').textContent = T.leave;
    $('text').placeholder = T.type;
    $('send').textContent = T.send;
    $('reconnect').textContent = T.reconnect;
    setKeyState('');
  }

  document.addEventListener('DOMContentLoaded', init);
})();
