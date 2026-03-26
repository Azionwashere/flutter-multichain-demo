import 'dart:convert';
import 'dart:typed_data';
import 'package:bs58/bs58.dart';
import 'bytes.dart';

/// Decode a Solana base58 address into a 32-byte Ed25519 public key.
Uint8List solanaAddressToPubkey(String solanaAddress) {
  final decoded = base58.decode(solanaAddress);
  if (decoded.length != 32) {
    throw Exception(
        'Expected 32-byte Ed25519 pubkey, got ${decoded.length} bytes');
  }
  return Uint8List.fromList(decoded);
}

/// Decode an Ed25519 signature from hex, base64, or base58.
/// Tries each encoding and returns the first that yields exactly 64 bytes.
Uint8List decodeSig(String sig) {
  final cleaned = strip0x(sig.trim());

  // Try hex (128 hex chars = 64 bytes)
  if (RegExp(r'^[0-9a-fA-F]+$').hasMatch(cleaned) && cleaned.length == 128) {
    return hexToBytes(cleaned);
  }

  // Try base64
  try {
    final decoded = base64.decode(cleaned);
    if (decoded.length == 64) {
      return Uint8List.fromList(decoded);
    }
  } catch (_) {}

  // Try base58
  try {
    final decoded = base58.decode(cleaned);
    if (decoded.length == 64) {
      return Uint8List.fromList(decoded);
    }
  } catch (_) {}

  throw Exception(
      'Cannot decode signature: expected 64 bytes (hex/base64/base58), got ${cleaned.length} chars');
}
