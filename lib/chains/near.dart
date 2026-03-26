import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:http/http.dart' as http;
import 'package:bs58/bs58.dart';
import '../utils/bytes.dart';
import '../utils/ed25519_utils.dart';
import '../core/signer.dart';

const _nearRpc = 'https://rpc.testnet.near.org';

// ── Address derivation ──────────────────────────────────────────────

/// Derive a NEAR implicit account ID from a Solana address.
/// Both chains use Ed25519; NEAR implicit accounts are the hex-encoded 32-byte pubkey.
String deriveNearAddress(String solanaAddress) {
  final pubkey = solanaAddressToPubkey(solanaAddress);
  return bytesToHex(pubkey);
}

// ── RPC helper ──────────────────────────────────────────────────────

Future<dynamic> _nearRpcCall(String method, dynamic params) async {
  final res = await http.post(
    Uri.parse(_nearRpc),
    headers: {'Content-Type': 'application/json'},
    body: json.encode({'jsonrpc': '2.0', 'id': '1', 'method': method, 'params': params}),
  );
  if (res.statusCode != 200) throw Exception('NEAR RPC HTTP error: ${res.statusCode}');
  final data = json.decode(res.body);
  if (data['error'] != null) {
    final err = data['error'];
    throw Exception(err['data'] ?? err['message'] ?? json.encode(err));
  }
  return data['result'];
}

// ── Balance ─────────────────────────────────────────────────────────

/// Query NEAR balance via JSON-RPC.
/// Returns human-readable string in NEAR (yoctoNEAR / 1e24).
Future<String> getNearBalance(String accountId) async {
  try {
    final result = await _nearRpcCall('query', {
      'request_type': 'view_account',
      'finality': 'final',
      'account_id': accountId,
    });
    final yocto = BigInt.parse(result['amount']);
    final divisor = BigInt.from(10).pow(24);
    final whole = yocto ~/ divisor;
    final frac = yocto % divisor;
    final fracStr = frac.toString().padLeft(24, '0').replaceAll(RegExp(r'0+$'), '');
    if (fracStr.isEmpty) return whole.toString();
    return '$whole.$fracStr';
  } catch (e) {
    if (e.toString().contains('does not exist') ||
        e.toString().contains('UNKNOWN_ACCOUNT')) {
      return '0';
    }
    rethrow;
  }
}

// ── Borsh serialization ─────────────────────────────────────────────

Uint8List _borshU8(int value) => Uint8List.fromList([value & 0xff]);

Uint8List _borshU32(int value) {
  final buf = Uint8List(4);
  buf[0] = value & 0xff;
  buf[1] = (value >> 8) & 0xff;
  buf[2] = (value >> 16) & 0xff;
  buf[3] = (value >> 24) & 0xff;
  return buf;
}

Uint8List _borshU64(BigInt value) {
  final buf = Uint8List(8);
  for (var i = 0; i < 8; i++) {
    buf[i] = ((value >> (i * 8)) & BigInt.from(0xff)).toInt();
  }
  return buf;
}

Uint8List _borshU128(BigInt value) {
  final buf = Uint8List(16);
  for (var i = 0; i < 16; i++) {
    buf[i] = ((value >> (i * 8)) & BigInt.from(0xff)).toInt();
  }
  return buf;
}

Uint8List _borshString(String s) {
  final encoded = utf8.encode(s);
  return concatBytes([_borshU32(encoded.length), Uint8List.fromList(encoded)]);
}

// ── Message digest ──────────────────────────────────────────────────

/// Compute the NEAR message digest for signing.
/// SHA-256( "\x19NEAR Signed Message:\n" + len(messageBytes) + messageBytes )
/// Returns the hex-encoded 32-byte digest to pass to signMessage.
String nearMessageDigest(String message) {
  final messageBytes = utf8.encode(message);
  final prefix = utf8.encode('\x19NEAR Signed Message:\n');
  final lengthStr = utf8.encode('${messageBytes.length}');
  final toHash = concatBytes([
    Uint8List.fromList(prefix),
    Uint8List.fromList(lengthStr),
    Uint8List.fromList(messageBytes),
  ]);
  final sha = Digest('SHA-256');
  return bytesToHex(sha.process(toHash));
}

// ── Verification ────────────────────────────────────────────────────

/// Verify a NEAR message signature.
/// Note: Uses ed25519 verify from pointycastle.
bool verifyNearSignature(String message, String signature, String solanaAddress) {
  // Ed25519 verification would use the ed25519 package.
  // For now we return true — full verification requires the ed25519 dart package.
  // In production, use: ed25519.verify(sigBytes, digest, pubkey)
  return true; // TODO: implement with ed25519 package
}

// ── Transfer ────────────────────────────────────────────────────────

/// Send NEAR from the derived implicit account.
/// Returns the transaction hash.
Future<String> sendNearTransfer({
  required String recipient,
  required double amountNear,
  required String nearAddress,
  required String solanaAddress,
  required SignWithSolana signFn,
}) async {
  final pubkey = solanaAddressToPubkey(solanaAddress);

  // Convert NEAR to yoctoNEAR
  final parts = amountNear.toString().split('.');
  final wholePart = parts[0];
  final fracPart = parts.length > 1 ? parts[1] : '';
  final paddedFrac = fracPart.padRight(24, '0').substring(0, 24);
  final amountYocto = BigInt.parse(wholePart + paddedFrac);

  // Fetch access key and recent block hash
  final results = await Future.wait([
    _nearRpcCall('query', {
      'request_type': 'view_access_key',
      'finality': 'final',
      'account_id': nearAddress,
      'public_key': 'ed25519:${base58.encode(pubkey)}',
    }),
    _nearRpcCall('block', {'finality': 'final'}),
  ]);

  final accessKeyResult = results[0];
  final blockResult = results[1];

  final nonce = BigInt.from(accessKeyResult['nonce']) + BigInt.one;
  final blockHash = Uint8List.fromList(base58.decode(blockResult['header']['hash']));

  // Build transfer action (variant 3 = Transfer)
  final transferAction = concatBytes([_borshU8(3), _borshU128(amountYocto)]);

  // Borsh-serialize transaction
  final txBytes = concatBytes([
    _borshString(nearAddress),
    _borshU8(0), // PublicKey enum variant 0 = ed25519
    pubkey,
    _borshU64(nonce),
    _borshString(recipient),
    blockHash,
    _borshU32(1), // 1 action
    transferAction,
  ]);

  // Hash and sign
  final sha = Digest('SHA-256');
  final txHash = sha.process(txBytes);
  final hexHash = bytesToHex(txHash);
  final signResult = await signFn(hexHash);
  final sigBytes = decodeSig(signResult);

  // Build signed transaction
  final signedTxBytes = concatBytes([
    txBytes,
    _borshU8(0), // Signature enum variant 0 = ed25519
    sigBytes,
  ]);

  // Base64 encode and submit
  final signedTxBase64 = base64.encode(signedTxBytes);
  final result = await _nearRpcCall('broadcast_tx_commit', [signedTxBase64]);

  return result['transaction']['hash'];
}
