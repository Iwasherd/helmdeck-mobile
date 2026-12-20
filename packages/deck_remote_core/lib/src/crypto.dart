import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'models.dart';

final Random _random = Random.secure();

String randomId() {
  final bytes = Uint8List.fromList(
    List<int>.generate(16, (_) => _random.nextInt(256)),
  );
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String base64UrlNoPadding(List<int> bytes) =>
    base64UrlEncode(bytes).replaceAll('=', '');

Uint8List base64UrlNoPaddingDecode(String value) {
  final padded = value.padRight(
    value.length + ((4 - value.length % 4) % 4),
    '=',
  );
  return Uint8List.fromList(base64Url.decode(padded));
}

List<int> keyFor(String secret, String context) {
  return crypto.sha256.convert(utf8.encode('$context:$secret')).bytes;
}

Future<EncryptedBox> encryptJson(
  String secret,
  String context,
  Object? payload,
) async {
  final algorithm = AesGcm.with256bits();
  final nonce = Uint8List.fromList(
    List<int>.generate(12, (_) => _random.nextInt(256)),
  );
  final secretKey = SecretKey(keyFor(secret, context));
  final cleartext = utf8.encode(jsonEncode(payload));
  final encrypted = await algorithm.encrypt(
    cleartext,
    secretKey: secretKey,
    nonce: nonce,
    aad: utf8.encode(context),
  );
  return EncryptedBox(
    alg: 'A256GCM',
    iv: base64UrlNoPadding(encrypted.nonce),
    data: base64UrlNoPadding(encrypted.cipherText),
    tag: base64UrlNoPadding(encrypted.mac.bytes),
  );
}

Future<Object?> decryptJson(
  String secret,
  String context,
  EncryptedBox box,
) async {
  if (box.alg != 'A256GCM') {
    throw const FormatException('Unsupported encrypted payload');
  }
  final algorithm = AesGcm.with256bits();
  final secretKey = SecretKey(keyFor(secret, context));
  final cleartext = await algorithm.decrypt(
    SecretBox(
      base64UrlNoPaddingDecode(box.data),
      nonce: base64UrlNoPaddingDecode(box.iv),
      mac: Mac(base64UrlNoPaddingDecode(box.tag)),
    ),
    secretKey: secretKey,
    aad: utf8.encode(context),
  );
  return jsonDecode(utf8.decode(cleartext));
}

// Protocol v2 (replay protection). Must match src/shared/remote-crypto.js on
// the desktop.
const int remoteProtocolVersion = 2;

/// Fresh random nonce: 24 random bytes as base64url without padding (32 chars).
String randomNonce() =>
    base64UrlNoPadding(List<int>.generate(24, (_) => _random.nextInt(256)));

String sessionContext(
  String deviceId,
  String phoneNonce,
  String desktopNonce,
) => 'session:$deviceId:$phoneNonce:$desktopNonce';
