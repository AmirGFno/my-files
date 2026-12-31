const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const WebSocket = require('ws');
const { createChatServer } = require('../index.js');

const PORT = 18080 + Math.floor(Math.random() * 1000);
const URL = `ws://127.0.0.1:${PORT}`;
let server;

before(() => {
  server = createChatServer({ port: PORT, host: '127.0.0.1' });
});

after(() => {
  server.close();
});

/** Opens a client that buffers every incoming message. */
function connect() {
  return new Promise((resolve, reject) => {
    const ws = new WebSocket(URL);
    ws.inbox = [];
    ws.waiters = [];
    ws.on('message', (raw) => {
      const msg = JSON.parse(raw.toString());
      ws.inbox.push(msg);
      ws.waiters = ws.waiters.filter((w) => {
        if (w.pred(msg)) {
          w.resolve(msg);
          return false;
        }
        return true;
      });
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

function send(ws, obj) {
  ws.send(JSON.stringify(obj));
}

async function joinAs(name) {
  const ws = await connect();
  send(ws, { type: 'join', name });
  const welcome = await next(ws, 'welcome');
  assert.ok(welcome.clientId);
  return { ws, clientId: welcome.clientId };
}

test('join returns welcome with clientId; empty name is rejected', async () => {
  const ws = await connect();
  send(ws, { type: 'join', name: '   ' });
  const err = await next(ws, 'error');
  assert.match(err.message, /Name/);
  send(ws, { type: 'join', name: 'Ali' });
  const welcome = await next(ws, 'welcome');
  assert.equal(typeof welcome.clientId, 'string');
  ws.close();
});

test('commands before join are rejected', async () => {
  const ws = await connect();
  send(ws, { type: 'list_rooms' });
  const err = await next(ws, 'error');
  assert.match(err.message, /Join first/);
  ws.close();
});

test('create, list, join with history, message broadcast and room deletion', async () => {
  const a = await joinAs('Ali');
  const b = await joinAs('Sara');

  send(a.ws, { type: 'create_room', name: 'اتاق ۱' });
  const created = await next(a.ws, 'room_created');
  const roomId = created.room.id;
  assert.equal(created.room.name, 'اتاق ۱');

  send(b.ws, { type: 'list_rooms' });
  const list = await next(b.ws, 'rooms');
  const found = list.rooms.find((r) => r.id === roomId);
  assert.ok(found);
  assert.equal(found.memberCount, 0);

  send(a.ws, { type: 'join_room', roomId });
  const joinedA = await next(a.ws, 'room_joined');
  assert.deepEqual(joinedA.history, []);

  send(b.ws, { type: 'join_room', roomId });
  await next(b.ws, 'room_joined');

  send(a.ws, { type: 'message', roomId, text: 'سلام' });
  const msgB = await next(b.ws, 'message');
  assert.equal(msgB.senderName, 'Ali');
  assert.equal(msgB.text, 'سلام');
  assert.equal(msgB.roomId, roomId);
  await next(a.ws, 'message');

  // A late joiner receives history.
  const c = await joinAs('Reza');
  send(c.ws, { type: 'join_room', roomId });
  const joinedC = await next(c.ws, 'room_joined');
  assert.equal(joinedC.history.length, 1);
  assert.equal(joinedC.history[0].text, 'سلام');

  // Non-members cannot post.
  const d = await joinAs('Nima');
  send(d.ws, { type: 'message', roomId, text: 'hi' });
  const denied = await next(d.ws, 'error');
  assert.match(denied.message, /not in this room/);

  // Room is deleted only after the last member leaves.
  send(a.ws, { type: 'leave_room', roomId });
  send(b.ws, { type: 'leave_room', roomId });
  send(c.ws, { type: 'leave_room', roomId });
  await next(a.ws, 'room_deleted', (m) => m.roomId === roomId);

  send(d.ws, { type: 'list_rooms' });
  const after = await next(d.ws, 'rooms');
  assert.equal(after.rooms.some((r) => r.id === roomId), false);

  for (const x of [a, b, c, d]) x.ws.close();
});

test('disconnect removes the member and deletes an empty room', async () => {
  const a = await joinAs('Solo');
  send(a.ws, { type: 'create_room', name: 'tmp' });
  const { room } = await next(a.ws, 'room_created');
  send(a.ws, { type: 'join_room', roomId: room.id });
  await next(a.ws, 'room_joined');

  const watcher = await joinAs('Watcher');
  a.ws.close();
  await next(watcher.ws, 'room_deleted', (m) => m.roomId === room.id);
  watcher.ws.close();
});

test('history is capped at 100 messages per room', async () => {
  const a = await joinAs('Spammer');
  send(a.ws, { type: 'create_room', name: 'cap' });
  const { room } = await next(a.ws, 'room_created');
  send(a.ws, { type: 'join_room', roomId: room.id });
  await next(a.ws, 'room_joined');

  for (let i = 0; i < 105; i++) {
    send(a.ws, { type: 'message', roomId: room.id, text: `m${i}` });
  }
  await next(a.ws, 'message', (m) => m.text === 'm104');

  const b = await joinAs('Reader');
  send(b.ws, { type: 'join_room', roomId: room.id });
  const joined = await next(b.ws, 'room_joined');
  assert.equal(joined.history.length, 100);
  assert.equal(joined.history[0].text, 'm5');
  assert.equal(joined.history.at(-1).text, 'm104');

  a.ws.close();
  b.ws.close();
});
