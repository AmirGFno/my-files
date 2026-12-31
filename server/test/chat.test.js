const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { randomBytes } = require('crypto');
const WebSocket = require('ws');
const { createChatServer } = require('../index.js');

const PORT = 18080 + Math.floor(Math.random() * 1000);
const URL = `ws://127.0.0.1:${PORT}`;
let server;
const openClients = [];

// Fake but well-formed encrypted fields (the server only validates shape).
const b64 = (n) => randomBytes(n).toString('base64');
const publicKey = () => b64(32);
const envelope = (extra = {}) => ({
  id: randomBytes(8).toString('hex'),
  iv: b64(12),
  ciphertext: b64(40),
  mac: b64(16),
  timestamp: Date.now(),
  ...extra,
});

before(() => {
  server = createChatServer({ port: PORT, host: '127.0.0.1' });
});

after(() => {
  // Terminate leftover sockets so a failing test cannot keep the process alive.
  for (const ws of openClients) ws.terminate();
  server.close();
});

/** Opens a client that buffers every incoming message. */
function connect() {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(URL);
    openClients.push(ws);
    ws.inbox = [];
    ws.waiters = [];
    ws.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      // A message is either handed to a waiting call or kept in the inbox,
      // never both.
      const waiter = ws.waiters.find((w) => w.pred(msg));
      if (waiter) {
        ws.waiters = ws.waiters.filter((w) => w !== waiter);
        waiter.resolve(msg);
        return;
      }
      ws.inbox.push(msg);
    });
    ws.once('open', () => resolve(ws));
    ws.once('error', reject);
  });
}

/** Waits for the next message matching `type` (optionally with a predicate). */
function next(ws, type, pred = () => true) {
  const match = (m) => m.type === type && pred(m);
  const existing = ws.inbox.find(match);
  if (existing) {
    ws.inbox.splice(ws.inbox.indexOf(existing), 1);
    return Promise.resolve(existing);
  }
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error(`timeout waiting for ${type}`)), 2000);
    ws.waiters.push({
      pred: match,
      resolve: (m) => {
        clearTimeout(timer);
        resolve(m);
      },
    });
  });
}

/** Asserts that no message of `type` arrives within a short window. */
async function expectNone(ws, type) {
  await new Promise((r) => setTimeout(r, 150));
  assert.equal(ws.inbox.some((m) => m.type === type), false, `unexpected ${type}`);
}

function send(ws, obj) {
  ws.send(JSON.stringify(obj));
}

async function joinAs(name) {
  const ws = await connect();
  const pk = publicKey();
  send(ws, { type: 'join', name, publicKey: pk });
  const welcome = await next(ws, 'welcome');
  assert.ok(welcome.clientId);
  return { ws, clientId: welcome.clientId, publicKey: pk, name };
}

/** Creates a room with `creator` and returns its id. */
async function createRoom(creator, name = 'room') {
  send(creator.ws, { type: 'create_room', name });
  const { room } = await next(creator.ws, 'room_created');
  return room.id;
}

test('join requires a name and a valid X25519 public key', async () => {
  const ws = await connect();
  send(ws, { type: 'join', name: '   ', publicKey: publicKey() });
  assert.match((await next(ws, 'error')).message, /Name/);

  send(ws, { type: 'join', name: 'Ali', publicKey: 'not-a-key' });
  assert.match((await next(ws, 'error')).message, /public key/);

  send(ws, { type: 'join', name: 'Ali', publicKey: publicKey() });
  const welcome = await next(ws, 'welcome');
  assert.equal(typeof welcome.clientId, 'string');
  ws.close();
});

test('commands before join are rejected', async () => {
  const ws = await connect();
  send(ws, { type: 'list_rooms' });
  assert.match((await next(ws, 'error')).message, /Join first/);
  ws.close();
});

test('join_room returns members with public keys, keyHolderId and member_joined', async () => {
  const a = await joinAs('Ali');
  const roomId = await createRoom(a);

  // The creator is already a member (create_room). Its join_room answers with
  // the current state: alone, so it must create the room key.
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  const joinedA = await next(a.ws, 'room_joined');
  assert.equal(joinedA.keyHolderId, null);
  assert.deepEqual(joinedA.members, [{ clientId: a.clientId, name: 'Ali', publicKey: a.publicKey }]);
  assert.deepEqual(joinedA.history, []);

  const b = await joinAs('Sara');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  const joinedB = await next(b.ws, 'room_joined');
  assert.equal(joinedB.keyHolderId, a.clientId, 'oldest member holds the key');
  assert.equal(joinedB.members.length, 2);

  const joinedMsg = await next(a.ws, 'member_joined');
  assert.equal(joinedMsg.member.clientId, b.clientId);
  assert.equal(joinedMsg.member.publicKey, b.publicKey);
  assert.equal(joinedMsg.keyHolderId, a.clientId);

  // Re-joining the same room returns the current state, not an error.
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  const again = await next(b.ws, 'room_joined');
  assert.equal(again.members.length, 2);

  a.ws.close();
  b.ws.close();
});

test('wrapped_key is routed only to the target member', async () => {
  const a = await joinAs('Holder');
  const roomId = await createRoom(a);
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');

  const b = await joinAs('Newbie');
  const c = await joinAs('Bystander');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  await next(b.ws, 'room_joined');
  send(c.ws, { type: 'join_room', roomId, publicKey: c.publicKey });
  await next(c.ws, 'room_joined');

  const wrapped = { roomId, toId: b.clientId, iv: b64(12), ciphertext: b64(48), mac: b64(16) };
  send(a.ws, { type: 'wrapped_key', ...wrapped });

  const received = await next(b.ws, 'wrapped_key');
  assert.equal(received.fromId, a.clientId);
  assert.equal(received.toId, b.clientId);
  assert.equal(received.ciphertext, wrapped.ciphertext);
  assert.equal(received.iv, wrapped.iv);
  assert.equal(received.mac, wrapped.mac);
  await expectNone(c.ws, 'wrapped_key');

  // Targets outside the room are rejected.
  const outsider = await joinAs('Outsider');
  send(a.ws, { type: 'wrapped_key', ...wrapped, toId: outsider.clientId });
  assert.match((await next(a.ws, 'error')).message, /not a member/);

  [a, b, c, outsider].forEach((x) => x.ws.close());
});

test('messages are relayed as ciphertext and stored as ciphertext in history', async () => {
  const a = await joinAs('Ali');
  const roomId = await createRoom(a);
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');

  const b = await joinAs('Sara');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  await next(b.ws, 'room_joined');

  const env = envelope({ id: 'm-1' });
  send(a.ws, { type: 'message', roomId, ...env });

  const got = await next(b.ws, 'message');
  assert.equal(got.senderId, a.clientId, 'server sets senderId');
  assert.equal(got.senderName, 'Ali');
  assert.equal(got.ciphertext, env.ciphertext);
  assert.equal(got.iv, env.iv);
  assert.equal(got.mac, env.mac);
  assert.equal(got.timestamp, env.timestamp);
  assert.equal('text' in got, false, 'no plaintext field');
  await next(a.ws, 'message'); // sender also receives its own message

  // A late joiner gets the stored envelope as history, still encrypted.
  const c = await joinAs('Reza');
  send(c.ws, { type: 'join_room', roomId, publicKey: c.publicKey });
  const joined = await next(c.ws, 'room_joined');
  assert.equal(joined.history.length, 1);
  assert.equal(joined.history[0].ciphertext, env.ciphertext);
  assert.equal('text' in joined.history[0], false);

  [a, b, c].forEach((x) => x.ws.close());
});

test('plaintext, malformed envelopes and non-members are rejected', async () => {
  const a = await joinAs('Ali');
  const roomId = await createRoom(a);
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');

  send(a.ws, { type: 'message', roomId, id: 'x', text: 'hello', timestamp: Date.now() });
  assert.match((await next(a.ws, 'error')).message, /Plaintext/);

  send(a.ws, { type: 'message', roomId, ...envelope({ iv: 'short' }) });
  assert.match((await next(a.ws, 'error')).message, /Invalid encrypted/);

  const outsider = await joinAs('Nima');
  send(outsider.ws, { type: 'message', roomId, ...envelope() });
  assert.match((await next(outsider.ws, 'error')).message, /not in this room/);

  [a, outsider].forEach((x) => x.ws.close());
});

test('room is deleted only after the last member leaves; member_left is sent', async () => {
  const a = await joinAs('Ali');
  const roomId = await createRoom(a);
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');

  const b = await joinAs('Sara');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  await next(b.ws, 'room_joined');
  await next(a.ws, 'member_joined');

  send(b.ws, { type: 'leave_room', roomId });
  const left = await next(a.ws, 'member_left');
  assert.equal(left.clientId, b.clientId);

  send(a.ws, { type: 'leave_room', roomId });
  await next(a.ws, 'room_deleted', (m) => m.roomId === roomId);

  const watcher = await joinAs('Watcher');
  send(watcher.ws, { type: 'list_rooms' });
  const list = await next(watcher.ws, 'rooms');
  assert.equal(list.rooms.some((r) => r.id === roomId), false);

  [a, b, watcher].forEach((x) => x.ws.close());
});

test('disconnect removes the member and deletes an empty room', async () => {
  const a = await joinAs('Solo');
  const roomId = await createRoom(a, 'tmp');
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');

  const watcher = await joinAs('Watcher');
  a.ws.close();
  await next(watcher.ws, 'room_deleted', (m) => m.roomId === roomId);
  watcher.ws.close();
});

test('history is capped at 100 encrypted messages per room', async () => {
  const a = await joinAs('Spammer');
  const roomId = await createRoom(a, 'cap');
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');

  const ids = [];
  for (let i = 0; i < 105; i++) {
    const env = envelope({ id: `m${i}` });
    ids.push(env.id);
    send(a.ws, { type: 'message', roomId, ...env });
  }
  await next(a.ws, 'message', (m) => m.id === 'm104');

  const b = await joinAs('Reader');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  const joined = await next(b.ws, 'room_joined');
  assert.equal(joined.history.length, 100);
  assert.equal(joined.history[0].id, 'm5');
  assert.equal(joined.history.at(-1).id, 'm104');

  a.ws.close();
  b.ws.close();
});

test('create_room makes the creator the first member with a usable count', async () => {
  const a = await joinAs('Owner');
  send(a.ws, { type: 'create_room', name: 'solo' });
  const created = await next(a.ws, 'room_created');
  assert.equal(created.room.memberCount, 1);
  send(a.ws, { type: 'join_room', roomId: created.room.id, publicKey: a.publicKey });
  const joined = await next(a.ws, 'room_joined');
  assert.equal(joined.members.length, 1);
  assert.equal(joined.keyHolderId, null, 'creator creates the room key');
  a.ws.close();
});

test('key_request is relayed only to the other members of the room', async () => {
  const a = await joinAs('Holder');
  const roomId = await createRoom(a);
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');
  const b = await joinAs('Newcomer');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  await next(b.ws, 'room_joined');
  await next(a.ws, 'member_joined');

  send(b.ws, { type: 'key_request', roomId });
  const req = await next(a.ws, 'key_request');
  assert.equal(req.fromId, b.clientId);
  assert.equal(req.publicKey, b.publicKey);
  a.ws.close();
  b.ws.close();
});

test('welcome carries the protocol version', async () => {
  const ws = await connect();
  send(ws, { type: 'join', name: 'Ver', publicKey: publicKey() });
  const welcome = await next(ws, 'welcome');
  assert.equal(welcome.protocol, 2);
  ws.close();
});

test('a file-sized encrypted envelope (about 1 MB) is relayed; anything larger is rejected', async () => {
  const a = await joinAs('Sender');
  const roomId = await createRoom(a);
  send(a.ws, { type: 'join_room', roomId, publicKey: a.publicKey });
  await next(a.ws, 'room_joined');
  const b = await joinAs('Receiver');
  send(b.ws, { type: 'join_room', roomId, publicKey: b.publicKey });
  await next(b.ws, 'room_joined');
  await next(a.ws, 'member_joined');

  const iv = Buffer.alloc(12, 1).toString('base64');
  const mac = Buffer.alloc(16, 2).toString('base64');
  const big = 'A'.repeat(1900000); // valid base64 alphabet, under the cap
  send(a.ws, { type: 'message', roomId, id: 'big-1', iv, ciphertext: big, mac, timestamp: Date.now() });
  const got = await next(b.ws, 'message');
  assert.equal(got.ciphertext.length, 1900000);

  send(a.ws, { type: 'message', roomId, id: 'big-2', iv, ciphertext: 'A'.repeat(2000004), mac, timestamp: Date.now() });
  assert.match((await next(a.ws, 'error')).message, /Invalid encrypted message/);
  a.ws.close();
  b.ws.close();
});
