import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

/// Chunked file transfer: sizes and frame layout shared by sender and receiver.
///
/// Each chunk is sealed with the room key (AES-256-GCM) by itself, so the server
/// relays opaque bytes and never sees file contents. One sealed chunk is laid
/// out as: 12-byte nonce, ciphertext, 16-byte tag (see [kFileChunkOverhead]).
///
/// A binary frame carries one sealed chunk:
/// tag 0x46 ('F'), transfer id (16 bytes), chunk index (uint32, big endian), sealed chunk.
const int kFileChunkSize = 256 * 1024;
const int kFileWindow = 8;
const Duration kFileAckTimeout = Duration(seconds: 20);
const int kFileFrameTag = 0x46;
const int kFileFrameHeader = 1 + 16 + 4;
const int kFileChunkOverhead = 12 + 16;

final AesGcm _aes = AesGcm.with256bits();

/// Input for sealing one chunk. Plain data, so it can be sent to a background isolate.
class ChunkSealJob {
  const ChunkSealJob({required this.key, required this.data, required this.aad, required this.nonce});

  final Uint8List key;
  final Uint8List data;
  final Uint8List aad;
  final Uint8List nonce;
}

/// Input for opening one sealed chunk.
class ChunkOpenJob {
  const ChunkOpenJob({required this.key, required this.sealed, required this.aad});

  final Uint8List key;
  final Uint8List sealed;
  final Uint8List aad;
}

/// Seals one chunk. Top-level so it can run under `compute`.
Future<Uint8List> sealChunkJob(ChunkSealJob job) async {
  final box = await _aes.encrypt(
    job.data,
    secretKey: SecretKey(job.key),
    nonce: job.nonce,
    aad: job.aad,
  );
  final out = BytesBuilder(copy: false)
    ..add(box.nonce)
    ..add(box.cipherText)
    ..add(box.mac.bytes);
  return out.takeBytes();
}

/// Opens one sealed chunk. Throws when the key or the position does not match.
Future<Uint8List> openChunkJob(ChunkOpenJob job) async {
  final sealed = job.sealed;
  if (sealed.length < kFileChunkOverhead) throw const FormatException('short chunk');
  final clear = await _aes.decrypt(
    SecretBox(
      sealed.sublist(12, sealed.length - 16),
      nonce: sealed.sublist(0, 12),
      mac: Mac(sealed.sublist(sealed.length - 16)),
    ),
    secretKey: SecretKey(job.key),
    aad: job.aad,
  );
  return Uint8List.fromList(clear);
}
