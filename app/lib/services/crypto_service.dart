import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Base64 fields of one AES-256-GCM sealed value.
class EncryptedBlob {
  const EncryptedBlob({required this.iv, required this.ciphertext, required this.mac});

  final String iv;
  final String ciphertext;
  final String mac;
}

/// End-to-end encryption primitives.
///
/// - Each device has an X25519 key pair. The private seed stays in secure
///   storage and is never sent anywhere. The public key is shared via the host.
/// - A room key is a random 32-byte AES-256-GCM key, created by the first
///   member. A new member gets it wrapped by an existing member: X25519 ECDH
///   and HKDF-SHA256 derive a wrapping key, then AES-GCM seals the room key.
/// - Messages are AES-256-GCM sealed with a random 12-byte IV. The AAD binds
///   roomId, senderId and timestamp.
class CryptoService {
  CryptoService({FlutterSecureStorage? storage}) : _storage = storage ?? const FlutterSecureStorage();

  static const _privateSeedKey = 'x25519_private_seed';
  static const _ivLength = 12;

  final FlutterSecureStorage _storage;
  final X25519 _x25519 = X25519();
  final AesGcm _aes = AesGcm.with256bits();
  final Random _random = Random.secure();

  SimpleKeyPair? _keyPair;
  String? _publicKeyB64;

  String get publicKeyB64 {
    final key = _publicKeyB64;
    if (key == null) throw StateError('CryptoService.init() has not completed');
    return key;
  }

  SimpleKeyPair get _pair {
    final pair = _keyPair;
    if (pair == null) throw StateError('CryptoService.init() has not completed');
    return pair;
  }

  /// Loads this device's key pair from secure storage, creating it on first use.
  Future<void> init() async {
    if (_keyPair != null) return;
    final stored = await _storage.read(key: _privateSeedKey);
    final SimpleKeyPair pair;
    if (stored != null) {
      pair = await _x25519.newKeyPairFromSeed(base64Decode(stored));
    } else {
      pair = await _x25519.newKeyPair();
      final seed = await pair.extractPrivateKeyBytes();
      await _storage.write(key: _privateSeedKey, value: base64Encode(seed));
    }
    final publicKey = await pair.extractPublicKey();
    _publicKeyB64 = base64Encode(publicKey.bytes);
    _keyPair = pair;
  }

  /// A fresh random room key.
  Future<SecretKey> newRoomKey() => _aes.newSecretKey();

  Uint8List _randomBytes(int length) =>
      Uint8List.fromList(List<int>.generate(length, (_) => _random.nextInt(256)));

  Future<EncryptedBlob> _seal(List<int> plain, SecretKey key, List<int> aad) async {
    final box = await _aes.encrypt(plain, secretKey: key, nonce: _randomBytes(_ivLength), aad: aad);
    return EncryptedBlob(
      iv: base64Encode(box.nonce),
      ciphertext: base64Encode(box.cipherText),
      mac: base64Encode(box.mac.bytes),
    );
  }

  Future<List<int>> _open(EncryptedBlob blob, SecretKey key, List<int> aad) {
    final box = SecretBox(
      base64Decode(blob.ciphertext),
      nonce: base64Decode(blob.iv),
      mac: Mac(base64Decode(blob.mac)),
    );
    return _aes.decrypt(box, secretKey: key, aad: aad);
  }

  List<int> _messageAad(String roomId, String senderId, int timestamp) =>
      utf8.encode('msg|$roomId|$senderId|$timestamp');

  List<int> _wrapAad(String roomId, String fromId, String toId) => utf8.encode('wrap|$roomId|$fromId|$toId');

  Future<EncryptedBlob> encryptMessage({
    required SecretKey roomKey,
    required String roomId,
    required String senderId,
    required int timestamp,
    required String plaintext,
  }) {
    return _seal(utf8.encode(plaintext), roomKey, _messageAad(roomId, senderId, timestamp));
  }

  Future<String> decryptMessage({
    required SecretKey roomKey,
    required String roomId,
    required String senderId,
    required int timestamp,
    required String iv,
    required String ciphertext,
    required String mac,
  }) async {
    final clear = await _open(
      EncryptedBlob(iv: iv, ciphertext: ciphertext, mac: mac),
      roomKey,
      _messageAad(roomId, senderId, timestamp),
    );
    return utf8.decode(clear);
  }

  /// Wrapping key shared with one peer: ECDH(own private, peer public) -> HKDF.
  Future<SecretKey> _wrappingKey(String peerPublicKeyB64, String roomId) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: _pair,
      remotePublicKey: SimplePublicKey(base64Decode(peerPublicKeyB64), type: KeyPairType.x25519),
    );
    return Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
      secretKey: shared,
      info: utf8.encode('local-chat/room-key-wrap/v1|$roomId'),
    );
  }

  /// Seals [roomKey] for one member (run by an existing member).
  Future<EncryptedBlob> wrapRoomKey({
    required SecretKey roomKey,
    required String roomId,
    required String fromId,
    required String toId,
    required String toPublicKey,
  }) async {
    final kek = await _wrappingKey(toPublicKey, roomId);
    final raw = await roomKey.extractBytes();
    return _seal(raw, kek, _wrapAad(roomId, fromId, toId));
  }

  /// Opens a room key sealed by [fromId] for this device (run by the new member).
  Future<SecretKey> unwrapRoomKey({
    required String roomId,
    required String fromId,
    required String toId,
    required String fromPublicKey,
    required String iv,
    required String ciphertext,
    required String mac,
  }) async {
    final kek = await _wrappingKey(fromPublicKey, roomId);
    final raw = await _open(
      EncryptedBlob(iv: iv, ciphertext: ciphertext, mac: mac),
      kek,
      _wrapAad(roomId, fromId, toId),
    );
    return SecretKey(raw);
  }
}
