// Local chat host: a lightweight WebSocket server that keeps rooms and
// messages ONLY in memory. Nothing is written to disk.
//
// End-to-end encryption: the server never sees plaintext. Clients exchange
// public keys through this server, wrap room keys for each other (`toId`
// routing) and send encrypted message envelopes. The server only stores and
// relays those envelopes. It never logs message or key material.

const fs = require('fs');
const path = require('path');
const { randomUUID, randomBytes, timingSafeEqual } = require('crypto');
const http = require('http');
const { WebSocketServer } = require('ws');

const PROTOCOL_VERSION = 3;
// How members see deleted messages. Set per room by its owner, for everyone in it.
// 'placeholder': a "message deleted" line stays; 'hide': the message is not shown.
const DELETED_MESSAGE_MODES = ['placeholder', 'hide'];
const DEFAULT_DELETED_MESSAGE_MODE = 'placeholder';
// Room logos the owner can pick from. The app draws the matching icon.
const ROOM_ICONS = ['chat', 'star', 'bolt', 'heart', 'leaf', 'moon', 'sun', 'rocket', 'shield', 'fire', 'music', 'book'];
const DEFAULT_ROOM_ICON = 'chat';
const MAX_MESSAGES_PER_ROOM = 100;
const MAX_NAME_LENGTH = 32;
const MAX_ROOM_NAME_LENGTH = 50;
// A file up to 10 MB is sent inside one encrypted envelope:
// 10 MB -> base64 (x4/3) -> JSON envelope -> base64 again (x4/3) is about 18.7M chars.
const MAX_CIPHERTEXT_LENGTH = 19000000; // base64 characters
// Memory cap per room: the newest messages are kept up to this many ciphertext
// characters. A few 10 MB files fill it, and the oldest go first.
const MAX_ROOM_CIPHERTEXT_CHARS = 64000000;
const MAX_WS_PAYLOAD_BYTES = 32 * 1024 * 1024;
// A history chunk is a batch of saved records. The client keeps batches small,
// except that one large file record may fill a chunk on its own.
const ROOM_ID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
// A device's permanent user code: "U-" plus 6 to 16 letters or digits.
const USER_CODE_PATTERN = /^U-[A-Za-z0-9]{6,16}$/;
const MAX_HISTORY_CHUNK_CHARS = MAX_CIPHERTEXT_LENGTH + 1024 * 1024;
// A file record in history may carry its saved blob (base64 of sealed chunks).
const MAX_FILE_BLOB_CHARS = 19000000;
const MAX_WRAPPED_KEY_LENGTH = 256; // base64 characters

// Chunked file transfer. A file is cut into chunks, each encrypted separately
// by the sender. The server relays chunk frames as-is and never stores them.
const MAX_FILE_BYTES = 10 * 1024 * 1024;
const FILE_CHUNK_MIN = 256 * 1024;
const FILE_CHUNK_MAX = 512 * 1024;
const FILE_WINDOW = 8; // chunks the sender may have unacknowledged (enforced by the client)
const FILE_FRAME_TAG = 0x46; // 'F'
const FILE_FRAME_HEADER = 1 + 16 + 4; // tag, transfer id bytes, chunk index (uint32 BE)
const FILE_CHUNK_OVERHEAD = 12 + 16; // nonce and tag around each encrypted chunk
const FILE_BUFFER_LIMIT = 16 * 1024 * 1024; // a receiver further behind than this is dropped
const MAX_TRANSFERS_PER_CLIENT = 2;
const MAX_FILE_META_CHARS = 4096; // encrypted name and type of a file
const FILE_ID_PATTERN = /^[0-9a-f]{32}$/;
const X25519_KEY_BYTES = 32;
const AES_GCM_IV_BYTES = 12;
const AES_GCM_MAC_BYTES = 16;

const BASE64_RE = /^[A-Za-z0-9+/]+={0,2}$/;

/** True when `value` is a base64 string that decodes to exactly `bytes` bytes. */
function isBase64OfLength(value, bytes) {
  if (typeof value !== 'string' || value.length === 0 || !BASE64_RE.test(value)) return false;
  return Buffer.from(value, 'base64').length === bytes;
}

/** True when `value` is a base64 string no longer than `maxChars`. */
function isBase64Bounded(value, maxChars) {
  return typeof value === 'string' && value.length > 0 && value.length <= maxChars && BASE64_RE.test(value);
}

/**
 * Creates (but does not start listening on) a chat server.
 * @param {{port?: number, host?: string}} options
 * @returns {WebSocketServer}
 */
/** Reads saved room tombstones. A missing or damaged file means none. */
function loadTombstones(file) {
  if (!file) return [];
  try {
    const list = JSON.parse(fs.readFileSync(file, 'utf8'));
    return Array.isArray(list)
      ? list.filter((id) => typeof id === 'string' && ROOM_ID_PATTERN.test(id))
      : [];
  } catch {
    return [];
  }
}

/** Writes tombstones atomically (temp file, then rename) so a crash never leaves half a file. */
function saveTombstones(file, ids) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify([...ids]));
  fs.renameSync(tmp, file);
}

// Management commands a browser guest may not send (see the guest page).
const GUEST_BLOCKED_TYPES = new Set(['delete_room', 'set_room_settings', 'rename_room', 'kick_member', 'delete_message']);

// The guest page is built from server/web by scripts/build-guest-page.js.
const GUEST_PAGE_HTML = fs.readFileSync(path.join(__dirname, 'web', 'guest.html'), 'utf8');
const GUEST_PAGE_HEADERS = {
  'Content-Type': 'text/html; charset=utf-8',
  'Cache-Control': 'no-store',
  'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy':
    "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self' ws: wss:; img-src 'none'; base-uri 'none'; form-action 'none'",
};

function createChatServer({
  port = 8080,
  host = '0.0.0.0',
  roomCipherBudget = MAX_ROOM_CIPHERTEXT_CHARS,
  tombstoneFile = null,
} = {}) {
  // clientId -> { ws, name, publicKey, roomId }
  const clients = new Map();
  // roomId -> { id, name, createdAt, ownerToken, ownerId, members: Map<clientId, {clientId,name,publicKey}>, messages: [] }
  // ownerId is the owner's clientId: the creator at first, then whichever
  // connection last presented the owner token. It is kept when the owner leaves.
  // ownerToken is a secret given only to the creator. It proves ownership,
  // so a public key alone can never manage a room. Rooms live until the
  // owner deletes them or the server restarts; an empty room is kept.
  const rooms = new Map();
  // Ids of rooms deleted by their owner. Sent to every client on connect and on
  // list_rooms, so members who were offline learn about the deletion. RAM only.
  const deletedRoomIds = new Set(loadTombstones(tombstoneFile));
  const MAX_TOMBSTONES = 5000;
  function rememberDeletedRoom(id) {
    addTombstone(deletedRoomIds, id);
    if (tombstoneFile) {
      try {
        saveTombstones(tombstoneFile, deletedRoomIds);
      } catch (err) {
        // Keep serving: the deletion still holds for this run, it just will not survive a restart.
        console.error('Could not save deleted-room list:', err.message);
      }
    }
  }

  // One HTTP port: plain GET serves the guest web page, and WebSocket upgrades
  // go to the WebSocket server. The two never clash.
  const httpServer = http.createServer(onHttpRequest);
  const wss = new WebSocketServer({ server: httpServer, maxPayload: MAX_WS_PAYLOAD_BYTES });
  httpServer.on('error', (err) => wss.emit('error', err));
  httpServer.listen(port, host);
  // Closing the chat server also closes the HTTP port (the tests and the app rely on it).
  const closeWss = wss.close.bind(wss);
  wss.close = (cb) => {
    closeWss();
    httpServer.close(cb);
  };

  function onHttpRequest(req, res) {
    const route = (req.url || '/').split('?')[0];
    if (req.method === 'GET' && (route === '/' || route === '/guest')) {
      res.writeHead(200, GUEST_PAGE_HEADERS);
      return res.end(GUEST_PAGE_HTML);
    }
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not found');
  }

  function send(ws, payload) {
    if (ws.readyState === ws.OPEN) {
      ws.send(JSON.stringify(payload));
    }
  }

  function sendError(ws, message) {
    send(ws, { type: 'error', message });
  }

  function broadcastAll(payload) {
    for (const client of clients.values()) {
      send(client.ws, payload);
    }
  }

  /// The online member who answers a history request: the owner when online,
  /// otherwise the oldest online member (Map keeps join order). Never the requester.
  function pickHistoryResponder(room, requesterId) {
    const online = (id) => id !== requesterId && room.members.has(id) && clients.has(id);
    if (online(room.ownerId)) return room.ownerId;
    for (const id of room.members.keys()) {
      if (online(id)) return id;
    }
    return null;
  }

  function transfersOf(room) {
    if (!room.transfers) room.transfers = new Map();
    return room.transfers;
  }

  /** Ends a file transfer for everyone in the room. */
  function dropTransfer(room, transferId, reason, exceptClientId = null) {
    if (!transfersOf(room).delete(transferId)) return;
    broadcastToRoom(room, { type: 'file_cancel', roomId: room.id, transferId, reason }, exceptClientId);
  }

  /** One binary chunk frame from the sender: check it, relay it, acknowledge it. */
  function handleFileChunk(ws, clientId, buf) {
    const client = clients.get(clientId);
    if (!client || !client.roomId) return sendError(ws, 'You are not in this room');
    if (buf.length <= FILE_FRAME_HEADER || buf[0] !== FILE_FRAME_TAG) {
      return sendError(ws, 'Invalid file chunk');
    }
    const transferId = buf.subarray(1, 17).toString('hex');
    const index = buf.readUInt32BE(17);
    const room = rooms.get(client.roomId);
    const transfer = room && transfersOf(room).get(transferId);
    if (!transfer || transfer.senderId !== clientId) return sendError(ws, 'Unknown file transfer');
    if (index !== transfer.next || index >= transfer.chunks) return sendError(ws, 'Chunk out of order');
    if (buf.length - FILE_FRAME_HEADER > transfer.chunkSize + FILE_CHUNK_OVERHEAD) {
      return sendError(ws, 'Chunk too large');
    }
    transfer.next += 1;

    // Relay the same bytes to every other member. A receiver that cannot keep up ends the transfer.
    for (const id of room.members.keys()) {
      if (id === clientId) continue;
      const member = clients.get(id);
      if (!member || member.ws.readyState !== member.ws.OPEN) continue;
      if (member.ws.bufferedAmount > FILE_BUFFER_LIMIT) {
        dropTransfer(room, transferId, 'receiver too slow');
        return sendError(ws, 'A member cannot keep up with the file; the transfer was cancelled');
      }
      member.ws.send(buf, { binary: true });
    }
    send(ws, { type: 'file_ack', transferId, index });
  }

  function broadcastToRoom(room, payload, exceptClientId = null) {
    for (const clientId of room.members.keys()) {
      if (clientId === exceptClientId) continue;
      const client = clients.get(clientId);
      if (client) send(client.ws, payload);
    }
  }

  function cleanName(value, maxLength) {
    if (typeof value !== 'string') return '';
    return value.trim().slice(0, maxLength);
  }

  function addTombstone(set, id) {
    set.add(id);
    // Keep the newest tombstones; Sets iterate in insertion order.
    while (set.size > MAX_TOMBSTONES) set.delete(set.values().next().value);
  }

  function roomSummary(room) {
    return {
      id: room.id,
      name: room.name,
      memberCount: room.members.size,
      ownerId: room.ownerId,
      deletedMessageMode: room.deletedMessageMode,
      roomIcon: room.roomIcon,
    };
  }

  function memberPublicView(room, member) {
    return {
      clientId: member.clientId,
      name: member.name,
      publicKey: member.publicKey,
      isOwner: room.ownerId === member.clientId,
      userCode: member.userCode ?? null,
    };
  }

  /** True when `token` is the secret owner token of `room`. */
  function isOwnerToken(room, token) {
    if (typeof token !== 'string' || token.length === 0 || token.length > 128) return false;
    const given = Buffer.from(token);
    const expected = Buffer.from(room.ownerToken);
    return given.length === expected.length && timingSafeEqual(given, expected);
  }

  /** Marks clientId as the connected owner when it presents the owner token. */
  function claimOwnership(room, clientId, token) {
    if (!isOwnerToken(room, token)) return false;
    room.ownerId = clientId;
    return true;
  }

  /**
   * Removes a client from its current room. Remaining members get
   * member_left. The room itself is kept, even when it becomes empty.
   */
  function leaveCurrentRoom(clientId) {
    const client = clients.get(clientId);
    if (!client || !client.roomId) return;

    const room = rooms.get(client.roomId);
    client.roomId = null;
    if (!room) return;

    // A sender who leaves takes their unfinished transfers with them.
    if (room.transfers) {
      for (const [id, transfer] of [...room.transfers]) {
        if (transfer.senderId === clientId) dropTransfer(room, id, 'sender left', clientId);
      }
    }
    room.members.delete(clientId);
    if (room.members.size > 0) {
      broadcastToRoom(room, { type: 'member_left', roomId: room.id, clientId });
    }
  }

  /** The longest-standing remaining member: the one holding the room key. */
  function keyHolderFor(room, exceptClientId) {
    for (const clientId of room.members.keys()) {
      if (clientId !== exceptClientId) return clientId;
    }
    return null;
  }

  /** Parses and validates one incoming message, returning a plain object or null. */
  function parse(raw) {
    let data;
    try {
      data = JSON.parse(raw.toString());
    } catch {
      return null;
    }
    return data && typeof data === 'object' && !Array.isArray(data) ? data : null;
  }

  wss.on('connection', (ws, req) => {
    // Send small frames right away instead of waiting to batch them (Nagle).
    req.socket.setNoDelay(true);
    const clientId = randomUUID();
    // A browser always sends Origin on a WebSocket connection; the app does not.
    // Browser connections are guests: they may chat but not manage rooms.
    const browser = req.headers.origin !== undefined;
    clients.set(clientId, { ws, name: null, publicKey: null, roomId: null, userCode: null, browser });

    ws.on('message', (raw, isBinary) => {
      if (isBinary) return handleFileChunk(ws, clientId, Buffer.from(raw));
      const data = parse(raw);
      if (!data) return sendError(ws, 'Invalid message');

      const client = clients.get(clientId);

      // Only "join" is allowed before the client has a name and public key.
      if (data.type === 'join') {
        const name = cleanName(data.name, MAX_NAME_LENGTH);
        if (!name) return sendError(ws, 'Name is required');
        if (!isBase64OfLength(data.publicKey, X25519_KEY_BYTES)) {
          return sendError(ws, 'Invalid public key');
        }
        client.name = name;
        client.publicKey = data.publicKey;
        // Optional and kept only when well-formed; older apps send no code.
        client.userCode = typeof data.userCode === 'string' && USER_CODE_PATTERN.test(data.userCode)
          ? data.userCode
          : null;
        // protocol lets the app detect an old server still running on the port.
        return send(ws, {
          type: 'welcome',
          clientId,
          protocol: PROTOCOL_VERSION,
          deletedRoomIds: [...deletedRoomIds],
        });
      }

      if (!client.name) {
        return sendError(ws, 'Join first');
      }
      if (client.browser && GUEST_BLOCKED_TYPES.has(data.type)) {
        return sendError(ws, 'Guests cannot manage rooms');
      }

      switch (data.type) {
        case 'list_rooms': {
          const list = [...rooms.values()].map(roomSummary);
          return send(ws, { type: 'rooms', rooms: list, deletedRoomIds: [...deletedRoomIds] });
        }

        case 'create_room': {
          const name = cleanName(data.name, MAX_ROOM_NAME_LENGTH);
          if (!name) return sendError(ws, 'Room name is required');
          // Restoring a room this device still has locally: same id, new owner.
          // Refused when the room is live or was deleted by its owner.
          let roomId = randomUUID();
          const restoring = data.restoreRoomId !== undefined;
          if (restoring) {
            if (typeof data.restoreRoomId !== 'string' || !ROOM_ID_PATTERN.test(data.restoreRoomId)) {
              return sendError(ws, 'Invalid room id');
            }
            if (rooms.has(data.restoreRoomId)) return sendError(ws, 'Room already exists');
            if (deletedRoomIds.has(data.restoreRoomId)) return sendError(ws, 'Room was deleted');
            roomId = data.restoreRoomId;
          }
          // Joining the new room leaves any previous one.
          leaveCurrentRoom(clientId);
          const room = {
            id: roomId,
            name,
            createdAt: Date.now(),
            ownerToken: randomBytes(24).toString('base64url'),
            ownerId: clientId,
            deletedMessageMode: DEFAULT_DELETED_MESSAGE_MODE,
            roomIcon: DEFAULT_ROOM_ICON,
            members: new Map(),
            messages: [],
            deletedMessageIds: new Set(),
          };
          rooms.set(room.id, room);
          room.members.set(clientId, {
            clientId,
            name: client.name,
            publicKey: client.publicKey,
            userCode: client.userCode,
          });
          client.roomId = room.id;
          return send(ws, {
            type: 'room_created',
            room: roomSummary(room),
            // Only the creator ever receives the owner token.
            ownerToken: room.ownerToken,
          });
        }

        case 'join_room': {
          const room = rooms.get(data.roomId);
          if (!room) return sendError(ws, 'Room not found');

          if (!isBase64OfLength(data.publicKey, X25519_KEY_BYTES)) {
            return sendError(ws, 'Invalid public key');
          }

          // Presenting the owner token (e.g. after a reconnect) restores ownership.
          claimOwnership(room, clientId, data.ownerToken);
          const isOwner = room.ownerId === clientId;

          // Already a member (e.g. the creator, added by create_room): answer
          // with the current state instead of an error. Nothing is re-broadcast.
          if (client.roomId === room.id) {
            const member = room.members.get(clientId);
            if (member) member.publicKey = data.publicKey;
            // The creator makes the key when nobody else holds it yet.
            const holder = room.ownerId === clientId && room.members.size === 1
              ? null
              : keyHolderFor(room, clientId);
            return send(ws, roomJoinedPayload(room, holder, isOwner));
          }
          // Joining a room leaves the previous one.
          leaveCurrentRoom(clientId);

          const keyHolderId = keyHolderFor(room, clientId);
          const member = { clientId, name: client.name, publicKey: data.publicKey, userCode: client.userCode };
          room.members.set(clientId, member);
          client.roomId = room.id;

          send(ws, roomJoinedPayload(room, keyHolderId, isOwner));
          broadcastToRoom(
            room,
            { type: 'member_joined', roomId: room.id, member: memberPublicView(room, member), keyHolderId },
            clientId,
          );
          return;
        }

        case 'delete_room': {
          // Owner only. Removes the room, its messages and its members.
          const room = rooms.get(data.roomId);
          if (!room) return sendError(ws, 'Room not found');
          if (!isOwnerToken(room, data.ownerToken)) {
            return sendError(ws, 'Only the room owner can do this');
          }
          for (const memberId of room.members.keys()) {
            const member = clients.get(memberId);
            if (member) member.roomId = null;
          }
          room.members.clear();
          room.messages = [];
          rooms.delete(room.id);
          rememberDeletedRoom(room.id);
          return broadcastAll({ type: 'room_deleted', roomId: room.id });
        }

        case 'set_room_settings': {
          // Owner only. Changes the room's logo and/or how deleted messages show.
          // Applies to every member, and is announced to them with both values.
          const room = rooms.get(data.roomId);
          if (!room) return sendError(ws, 'Room not found');
          if (!isOwnerToken(room, data.ownerToken)) {
            return sendError(ws, 'Only the room owner can do this');
          }
          const hasMode = data.deletedMessageMode !== undefined;
          const hasIcon = data.roomIcon !== undefined;
          if (!hasMode && !hasIcon) return sendError(ws, 'Nothing to change');
          if (hasMode && !DELETED_MESSAGE_MODES.includes(data.deletedMessageMode)) {
            return sendError(ws, 'Invalid deleted message mode');
          }
          if (hasIcon && !ROOM_ICONS.includes(data.roomIcon)) {
            return sendError(ws, 'Invalid room icon');
          }
          if (hasMode) room.deletedMessageMode = data.deletedMessageMode;
          if (hasIcon) room.roomIcon = data.roomIcon;
          return broadcastToRoom(room, {
            type: 'room_settings_updated',
            roomId: room.id,
            deletedMessageMode: room.deletedMessageMode,
            roomIcon: room.roomIcon,
          });
        }

        case 'rename_room': {
          // Owner only. Everyone sees the new name in the room list.
          const room = rooms.get(data.roomId);
          if (!room) return sendError(ws, 'Room not found');
          if (!isOwnerToken(room, data.ownerToken)) {
            return sendError(ws, 'Only the room owner can do this');
          }
          const name = cleanName(data.newName, MAX_ROOM_NAME_LENGTH);
          if (!name) return sendError(ws, 'Room name is required');
          room.name = name;
          return broadcastAll({ type: 'room_renamed', roomId: room.id, name });
        }

        case 'kick_member': {
          // Owner only. The target is removed and told so; others see member_kicked.
          const room = rooms.get(data.roomId);
          if (!room) return sendError(ws, 'Room not found');
          if (!isOwnerToken(room, data.ownerToken)) {
            return sendError(ws, 'Only the room owner can do this');
          }
          const targetId = data.targetClientId;
          if (typeof targetId !== 'string' || !room.members.has(targetId)) {
            return sendError(ws, 'Target is not a member of this room');
          }
          if (targetId === room.ownerId) {
            return sendError(ws, 'The owner cannot be removed');
          }
          // Send before removing so the target gets the notice too.
          broadcastToRoom(room, { type: 'member_kicked', roomId: room.id, clientId: targetId });
          room.members.delete(targetId);
          const target = clients.get(targetId);
          if (target) target.roomId = null;
          return;
        }

        case 'leave_room': {
          if (client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          leaveCurrentRoom(clientId);
          return;
        }

        case 'message': {
          if (client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          // Plaintext is never accepted.
          if (Object.prototype.hasOwnProperty.call(data, 'text')) {
            return sendError(ws, 'Plaintext messages are not accepted');
          }
          if (typeof data.id !== 'string' || data.id.length === 0 || data.id.length > 64) {
            return sendError(ws, 'Invalid message id');
          }
          if (!Number.isSafeInteger(data.timestamp) || data.timestamp <= 0) {
            return sendError(ws, 'Invalid timestamp');
          }
          if (!isBase64OfLength(data.iv, AES_GCM_IV_BYTES)
            || !isBase64OfLength(data.mac, AES_GCM_MAC_BYTES)
            || !isBase64Bounded(data.ciphertext, MAX_CIPHERTEXT_LENGTH)) {
            return sendError(ws, 'Invalid encrypted message');
          }
          const room = rooms.get(client.roomId);
          if (!room) return sendError(ws, 'Room not found');

          const message = {
            id: data.id,
            roomId: room.id,
            senderId: clientId,
            senderName: client.name,
            senderCode: client.userCode,
            timestamp: data.timestamp,
            iv: data.iv,
            ciphertext: data.ciphertext,
            mac: data.mac,
          };
          room.messages.push(message);
          if (room.messages.length > MAX_MESSAGES_PER_ROOM) {
            room.messages.splice(0, room.messages.length - MAX_MESSAGES_PER_ROOM);
          }
          // Keep the room under its memory budget: drop the oldest first, never the new one.
          let total = room.messages.reduce((n, m) => n + m.ciphertext.length, 0);
          while (room.messages.length > 1 && total > roomCipherBudget) {
            total -= room.messages.shift().ciphertext.length;
          }
          return broadcastToRoom(room, { type: 'message', ...message });
        }

        case 'file_start': {
          if (client.roomId !== data.roomId) return sendError(ws, 'You are not in this room');
          const room = rooms.get(client.roomId);
          if (!room) return sendError(ws, 'Room not found');
          if (typeof data.transferId !== 'string' || !FILE_ID_PATTERN.test(data.transferId)) {
            return sendError(ws, 'Invalid transfer id');
          }
          if (!Number.isSafeInteger(data.size) || data.size <= 0 || data.size > MAX_FILE_BYTES) {
            return sendError(ws, 'File is empty or larger than 10 MB');
          }
          if (!Number.isSafeInteger(data.chunkSize)
            || data.chunkSize < FILE_CHUNK_MIN || data.chunkSize > FILE_CHUNK_MAX) {
            return sendError(ws, 'Invalid chunk size');
          }
          const chunks = Math.ceil(data.size / data.chunkSize);
          if (data.chunks !== chunks) return sendError(ws, 'Invalid chunk count');
          const transfers = transfersOf(room);
          if (transfers.has(data.transferId)) return sendError(ws, 'Transfer already exists');
          let active = 0;
          for (const t of transfers.values()) if (t.senderId === clientId) active += 1;
          if (active >= MAX_TRANSFERS_PER_CLIENT) return sendError(ws, 'Too many file transfers at once');
          transfers.set(data.transferId, { senderId: clientId, chunkSize: data.chunkSize, chunks, next: 0 });
          return broadcastToRoom(room, {
            type: 'file_start',
            roomId: room.id,
            transferId: data.transferId,
            fromId: clientId,
            size: data.size,
            chunkSize: data.chunkSize,
            chunks,
          }, clientId);
        }

        case 'file_cancel': {
          if (client.roomId !== data.roomId) return sendError(ws, 'You are not in this room');
          const room = rooms.get(client.roomId);
          const transfer = room && transfersOf(room).get(data.transferId);
          if (!transfer || transfer.senderId !== clientId) return sendError(ws, 'Unknown file transfer');
          return dropTransfer(room, data.transferId, 'cancelled');
        }

        case 'file_end': {
          // The file's chunks are all relayed. This message carries the encrypted
          // file name and type, and is stored like any other message.
          if (client.roomId !== data.roomId) return sendError(ws, 'You are not in this room');
          const room = rooms.get(client.roomId);
          if (!room) return sendError(ws, 'Room not found');
          const transfers = transfersOf(room);
          const transfer = transfers.get(data.transferId);
          if (!transfer || transfer.senderId !== clientId) return sendError(ws, 'Unknown file transfer');
          if (transfer.next !== transfer.chunks) return sendError(ws, 'File is incomplete');
          if (typeof data.id !== 'string' || data.id.length === 0 || data.id.length > 64) {
            return sendError(ws, 'Invalid message id');
          }
          if (!Number.isSafeInteger(data.timestamp) || data.timestamp <= 0) {
            return sendError(ws, 'Invalid timestamp');
          }
          if (!isBase64OfLength(data.iv, AES_GCM_IV_BYTES)
            || !isBase64OfLength(data.mac, AES_GCM_MAC_BYTES)
            || !isBase64Bounded(data.ciphertext, MAX_FILE_META_CHARS)) {
            return sendError(ws, 'Invalid encrypted message');
          }
          transfers.delete(data.transferId);
          const message = {
            id: data.id,
            roomId: room.id,
            senderId: clientId,
            senderName: client.name,
            senderCode: client.userCode,
            timestamp: data.timestamp,
            iv: data.iv,
            ciphertext: data.ciphertext,
            mac: data.mac,
            transferId: data.transferId,
          };
          room.messages.push(message);
          if (room.messages.length > MAX_MESSAGES_PER_ROOM) {
            room.messages.splice(0, room.messages.length - MAX_MESSAGES_PER_ROOM);
          }
          let total = room.messages.reduce((n, m) => n + m.ciphertext.length, 0);
          while (room.messages.length > 1 && total > roomCipherBudget) {
            total -= room.messages.shift().ciphertext.length;
          }
          return broadcastToRoom(room, { type: 'message', ...message });
        }

        case 'delete_message': {
          // The sender may delete their own message. The owner (with the owner
          // token) may delete anyone's. Removed from the host's history and
          // remembered as a tombstone, so members who join later do not get it.
          if (client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          const room = rooms.get(data.roomId);
          if (!room || typeof data.messageId !== 'string') {
            return sendError(ws, 'Invalid message');
          }
          const index = room.messages.findIndex((m) => m.id === data.messageId);
          if (index < 0) return sendError(ws, 'Message not found');
          const isSender = room.messages[index].senderId === clientId;
          if (!isSender && !isOwnerToken(room, data.ownerToken)) {
            return sendError(ws, 'Only the sender or the room owner can delete this message');
          }
          room.messages.splice(index, 1);
          addTombstone(room.deletedMessageIds, data.messageId);
          return broadcastToRoom(room, { type: 'message_deleted', roomId: room.id, messageId: data.messageId });
        }

        case 'wrapped_key': {
          // A room key wrapped for one member. Route it only to that member.
          const room = rooms.get(client.roomId);
          if (!room || client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          if (typeof data.toId !== 'string' || !room.members.has(data.toId) || data.toId === clientId) {
            return sendError(ws, 'Target is not a member of this room');
          }
          if (!isBase64OfLength(data.iv, AES_GCM_IV_BYTES)
            || !isBase64OfLength(data.mac, AES_GCM_MAC_BYTES)
            || !isBase64Bounded(data.ciphertext, MAX_WRAPPED_KEY_LENGTH)) {
            return sendError(ws, 'Invalid wrapped key');
          }
          const target = clients.get(data.toId);
          if (!target) return sendError(ws, 'Target is not connected');
          return send(target.ws, {
            type: 'wrapped_key',
            roomId: room.id,
            fromId: clientId,
            toId: data.toId,
            iv: data.iv,
            ciphertext: data.ciphertext,
            mac: data.mac,
          });
        }

        case 'key_request': {
          // Asks the other members of the room to wrap the room key for us.
          // The server only relays the request; it never sees key material.
          const room = rooms.get(client.roomId);
          if (!room || client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          const member = room.members.get(clientId);
          return broadcastToRoom(room, {
            type: 'key_request',
            roomId: room.id,
            fromId: clientId,
            publicKey: member.publicKey,
          }, clientId);
        }

        case 'history_request': {
          // A new member asks for the room's history. The server picks one online
          // member to answer: the owner if present, otherwise the oldest online member.
          // Only that member sends the encrypted history back (see history_* below).
          const room = rooms.get(client.roomId);
          if (!room || client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          const member = room.members.get(clientId);
          const responder = pickHistoryResponder(room, clientId);
          if (!responder) {
            return send(ws, { type: 'history_unavailable', roomId: room.id });
          }
          return send(clients.get(responder).ws, {
            type: 'history_request',
            roomId: room.id,
            fromId: clientId,
            publicKey: member.publicKey,
          });
        }

        case 'history_start':
        case 'history_chunk':
        case 'history_end': {
          // Encrypted history frames go from the responder to the new member only.
          // The server checks the route and size but never decrypts anything.
          const room = rooms.get(client.roomId);
          if (!room || client.roomId !== data.roomId) {
            return sendError(ws, 'You are not in this room');
          }
          const target = typeof data.toId === 'string' ? clients.get(data.toId) : null;
          if (!target || !room.members.has(data.toId)) {
            return sendError(ws, 'History target is not in this room');
          }
          if (data.type === 'history_chunk') {
            // A chunk carries saved records: { id, senderId, ..., ciphertext, iv, mac }.
            // Each record is checked here, but the content stays encrypted.
            if (!Array.isArray(data.records)) {
              return sendError(ws, 'History chunk is malformed');
            }
            let total = 0;
            for (const record of data.records) {
              if (!record || typeof record.ciphertext !== 'string') {
                return sendError(ws, 'History chunk is malformed');
              }
              if (record.ciphertext.length > MAX_CIPHERTEXT_LENGTH) {
                return sendError(ws, 'History record too large');
              }
              total += record.ciphertext.length;
              if (record.blob !== undefined) {
                if (typeof record.blob !== 'string') return sendError(ws, 'History chunk is malformed');
                if (record.blob.length > MAX_FILE_BLOB_CHARS) return sendError(ws, 'History file too large');
                total += record.blob.length;
              }
            }
            if (total > MAX_HISTORY_CHUNK_CHARS) {
              return sendError(ws, 'History chunk too large');
            }
          }
          const room2 = rooms.get(data.roomId);
          const payload = { ...data, fromId: clientId, toId: undefined };
          if (data.type === 'history_chunk' && room2) {
            // Records deleted for everyone are never passed on.
            payload.records = data.records.filter((r) => !room2.deletedMessageIds.has(r.id));
          }
          return send(target.ws, payload);
        }

        default:
          return sendError(ws, 'Unknown message type');
      }
    });

    ws.on('close', () => {
      leaveCurrentRoom(clientId);
      clients.delete(clientId);
    });

    ws.on('error', () => {
      // Errors are followed by 'close'; cleanup happens there.
    });
  });

  function roomJoinedPayload(room, keyHolderId, isOwner) {
    return {
      type: 'room_joined',
      roomId: room.id,
      name: room.name,
      // Null when the joiner is alone and must create the room key itself.
      keyHolderId,
      isOwner,
      members: [...room.members.values()].map((m) => memberPublicView(room, m)),
      history: room.messages,
      deletedMessageIds: [...room.deletedMessageIds],
      deletedMessageMode: room.deletedMessageMode,
      roomIcon: room.roomIcon,
    };
  }

  return wss;
}

module.exports = { createChatServer };

if (require.main === module) {
  const port = Number(process.env.PORT) || 8080;
  const host = process.env.HOST || '0.0.0.0';
  // Rooms and messages stay in memory. Only the list of deleted room ids is saved,
  // so a restarted server still refuses to restore rooms that were deleted.
  const tombstoneFile = process.env.TOMBSTONE_FILE || path.join(__dirname, 'data', 'deleted-rooms.json');
  createChatServer({ port, host, tombstoneFile });
  console.log(`Chat server listening on ws://${host}:${port} (messages in memory; deleted-room list in ${tombstoneFile})`);
}
