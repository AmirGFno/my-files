// Local chat host: a lightweight WebSocket server that keeps rooms and
// messages ONLY in memory. Nothing is written to disk; restarting the
// process wipes all state.

const { randomUUID } = require('crypto');
const { WebSocketServer } = require('ws');

const MAX_MESSAGES_PER_ROOM = 100;
const MAX_NAME_LENGTH = 32;
const MAX_ROOM_NAME_LENGTH = 50;
const MAX_MESSAGE_LENGTH = 1000;

/**
 * Creates (but does not start listening on) a chat server.
 * @param {{port?: number, host?: string}} options
 * @returns {WebSocketServer}
 */
function createChatServer({ port = 8080, host = '0.0.0.0' } = {}) {
  // clientId -> { ws, name, roomId }
  const clients = new Map();
  // roomId -> { id, name, createdAt, members: Set<clientId>, messages: [] }
  const rooms = new Map();

  const wss = new WebSocketServer({ port, host });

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

  function broadcastToRoom(room, payload) {
    for (const clientId of room.members) {
      const client = clients.get(clientId);
      if (client) send(client.ws, payload);
    }
  }

  function cleanString(value, maxLength) {
    if (typeof value !== 'string') return '';
    return value.trim().slice(0, maxLength);
  }

  function roomSummary(room) {
    return { id: room.id, name: room.name, memberCount: room.members.size };
  }

  /** Removes a client from its current room, deleting the room if it becomes empty. */
  function leaveCurrentRoom(clientId) {
    const client = clients.get(clientId);
    if (!client || !client.roomId) return;

    const room = rooms.get(client.roomId);
    client.roomId = null;
    if (!room) return;

    room.members.delete(clientId);
    if (room.members.size === 0) {
      rooms.delete(room.id);
      broadcastAll({ type: 'room_deleted', roomId: room.id });
    }
  }

  wss.on('connection', (ws) => {
    const clientId = randomUUID();
    clients.set(clientId, { ws, name: null, roomId: null });

    ws.on('message', (raw) => {
      let data;
      try {
        data = JSON.parse(raw.toString());
      } catch {
        return sendError(ws, 'Invalid JSON');
      }
      if (!data || typeof data !== 'object') {
        return sendError(ws, 'Invalid message');
      }

      const client = clients.get(clientId);

      // Only "join" is allowed before the client has a display name.
      if (data.type === 'join') {
        const name = cleanString(data.name, MAX_NAME_LENGTH);
        if (!name) return sendError(ws, 'Name is required');
        client.name = name;
        return send(ws, { type: 'welcome', clientId });
      }

      if (!client.name) {
        return sendError(ws, 'Join first');
      }

      switch (data.type) {
        case 'list_rooms': {
          const list = [...rooms.values()].map(roomSummary);
          return send(ws, { type: 'rooms', rooms: list });
        }

        case 'create_room': {
          const name = cleanString(data.name, MAX_ROOM_NAME_LENGTH);
          if (!name) return sendError(ws, 'Room name is required');
          const room = {
            id: randomUUID(),
            name,
            createdAt: Date.now(),
            members: new Set(),
            messages: [],
          };
          rooms.set(room.id, room);
          return send(ws, { type: 'room_created', room: { id: room.id, name: room.name } });
        }

        case 'join_room': {
          const room = rooms.get(data.roomId);
          if (!room) return sendError(ws, 'Room not found');
          if (client.roomId !== room.id) {
            leaveCurrentRoom(clientId);
            room.members.add(clientId);
            client.roomId = room.id;
          }
          return send(ws, {
            type: 'room_joined',
            roomId: room.id,
            name: room.name,
            history: room.messages,
          });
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
          const text = cleanString(data.text, MAX_MESSAGE_LENGTH);
          if (!text) return sendError(ws, 'Message is empty');
          const room = rooms.get(client.roomId);
          if (!room) return sendError(ws, 'Room not found');

          const message = {
            id: randomUUID(),
            senderId: clientId,
            senderName: client.name,
            text,
            timestamp: Date.now(),
          };
          room.messages.push(message);
          if (room.messages.length > MAX_MESSAGES_PER_ROOM) {
            room.messages.splice(0, room.messages.length - MAX_MESSAGES_PER_ROOM);
          }
          return broadcastToRoom(room, { type: 'message', roomId: room.id, ...message });
        }

        default:
          return sendError(ws, `Unknown message type: ${data.type}`);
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

  return wss;
}

module.exports = { createChatServer };

if (require.main === module) {
  const port = Number(process.env.PORT) || 8080;
  const host = process.env.HOST || '0.0.0.0';
  createChatServer({ port, host });
  console.log(`Chat server listening on ws://${host}:${port} (in-memory only)`);
}
