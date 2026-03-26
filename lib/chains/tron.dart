import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:pointycastle/ecc/curves/secp256k1.dart';
import 'package:pointycastle/ecc/ecc_fp.dart' as fp;
import 'package:bs58/bs58.dart';
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
import '../core/signer.dart';

const _tronApi = 'https://nile.trongrid.io';

// ── Address derivation ──────────────────────────────────────────────

/// Derive a Tron address (T...) from an EVM address (0x...).
/// Both chains use secp256k1; the only difference is the address encoding.
/// Tron = base58check( 0x41 + last20bytes(keccak256(pubkey)) )
/// Since the last 20 bytes are the same as the EVM address, we just re-encode.
String deriveTronAddress(String evmAddress) {
  final addressBytes = hexToBytes(strip0x(evmAddress));
  final payload = Uint8List(21);
  payload[0] = 0x41; // TRON mainnet prefix
  payload.setAll(1, addressBytes);
  return _base58CheckEncode(payload);
}

String _base58CheckEncode(Uint8List payload) {
  final sha = Digest('SHA-256');
  final checksum = sha.process(sha.process(payload)).sublist(0, 4);
  return base58.encode(concatBytes([payload, Uint8List.fromList(checksum)]));
}

String _tronAddressToHex(String address) {
  final decoded = base58.decode(address);
  // Remove 4-byte checksum
  return bytesToHex(Uint8List.fromList(decoded.sublist(0, decoded.length - 4)));
}

// ── Message digest ──────────────────────────────────────────────────

/// Compute the TRON message digest for signing.
/// keccak256( "\x19TRON Signed Message:\n" + len(messageBytes) + messageBytes )
/// Returns the 32-byte hex digest to be signed with signRawMessage.
String tronMessageDigest(String message) {
  final messageBytes = utf8.encode(message);
  final prefix = utf8.encode('\x19TRON Signed Message:\n');
  final lengthStr = utf8.encode('${messageBytes.length}');
  final combined = concatBytes([
    Uint8List.fromList(prefix),
    Uint8List.fromList(lengthStr),
    Uint8List.fromList(messageBytes),
  ]);
  final keccak = Digest('Keccak/256');
  return bytesToHex(keccak.process(combined));
}

// ── Balance ─────────────────────────────────────────────────────────

/// Query TRX balance via TronGrid REST API.
/// Returns human-readable string in TRX (SUN / 1e6).
Future<String> getTronBalance(String tronAddress) async {
  try {
    final res = await http.get(
        Uri.parse('$_tronApi/v1/accounts/$tronAddress'));
    if (res.statusCode != 200) return '0';
    final data = json.decode(res.body);
    final accounts = data['data'] as List?;
    if (accounts == null || accounts.isEmpty) return '0';
    final balance = accounts[0]['balance'];
    if (balance == null) return '0';
    return (balance / 1000000).toString();
  } catch (_) {
    return '0';
  }
}

// ── Transfer ────────────────────────────────────────────────────────

/// Send TRX via TronGrid REST API.
/// 1. POST /wallet/createtransaction → unsigned tx with txID
/// 2. Sign txID with signRawMessage
/// 3. POST /wallet/broadcasttransaction
/// Returns transaction ID.
Future<String> sendTronTransfer({
  required String to,
  required double amountTrx,
  required String fromTronAddress,
  required SignWithEvm signRaw,
}) async {
  final amountSun = (amountTrx * 1000000).round();
  final toHex = _tronAddressToHex(to);
  final fromHex = _tronAddressToHex(fromTronAddress);

  // 1. Create unsigned transaction
  final createRes = await http.post(
    Uri.parse('$_tronApi/wallet/createtransaction'),
    headers: {'Content-Type': 'application/json'},
    body: json.encode({
      'to_address': toHex,
      'owner_address': fromHex,
      'amount': amountSun,
      'visible': false,
    }),
  );
  if (createRes.statusCode != 200) {
    throw Exception('Failed to create transaction: ${createRes.statusCode}');
  }
  final unsignedTx = json.decode(createRes.body);
  if (unsignedTx['txID'] == null) {
    throw Exception(unsignedTx['Error'] ?? 'Failed to create transaction');
  }

  // 2. Sign the txID (already 64-char hex = 32 bytes)
  final txIdBytes = hexToBytes(unsignedTx['txID']);
  final signature = await signRaw(txIdBytes);

  // 3. Broadcast
  final broadcastRes = await http.post(
    Uri.parse('$_tronApi/wallet/broadcasttransaction'),
    headers: {'Content-Type': 'application/json'},
    body: json.encode({
      ...unsignedTx,
      'signature': [strip0x(signature)],
    }),
  );
  if (broadcastRes.statusCode != 200) {
    throw Exception('Broadcast failed: ${broadcastRes.statusCode}');
  }
  final result = json.decode(broadcastRes.body);
  if (result['result'] != true) {
    throw Exception(result['message'] ?? 'Broadcast failed');
  }
  return unsignedTx['txID'];
}

// ── Verification ────────────────────────────────────────────────────

/// Verify a Tron message signature by recovering the signer's address.
/// Returns the recovered TRON address (T...).
String verifyTronSignature(String message, String signature) {
  final digestHex = tronMessageDigest(message);
  final digest = hexToBytes(digestHex);

  final sigBytes = hexToBytes(strip0x(signature));
  final r = BigInt.parse(bytesToHex(sigBytes.sublist(0, 32)), radix: 16);
  final s = BigInt.parse(bytesToHex(sigBytes.sublist(32, 64)), radix: 16);
  var v = sigBytes[64];
  if (v >= 27) v -= 27;

  final curve = ECCurve_secp256k1();
  final sig = ECSignature(r, s);

  // Recover public key and derive EVM address
  final recoveredPubkey = _recoverPublicKey(digest, sig, v, curve);
  if (recoveredPubkey == null) throw Exception('Recovery failed');

  final uncompressed = _encodeUncompressed(recoveredPubkey);
  final keccak = Digest('Keccak/256');
  final addressHash = keccak.process(Uint8List.fromList(uncompressed.sublist(1)));
  final evmAddress = '0x${bytesToHex(addressHash.sublist(12))}';

  return deriveTronAddress(evmAddress);
}

ECPoint? _recoverPublicKey(
    Uint8List msgHash, ECSignature sig, int recId, ECCurve_secp256k1 params) {
  final n = params.n;
  final G = params.G;
  final r = sig.r;
  final s = sig.s;
  final fpCurve = params.curve as fp.ECCurve;
  final p = fpCurve.q!;

  final x = r + BigInt.from(recId ~/ 2) * n;
  if (x >= p) return null;

  final R = _decompressPoint(x, recId % 2 == 1, fpCurve, p);
  if (R == null) return null;

  final e = BigInt.parse(bytesToHex(msgHash), radix: 16);
  final rInv = r.modInverse(n);

  final sR = R * s;
  final eG = G * e;
  if (sR == null || eG == null) return null;

  final negEG = fpCurve.createPoint(
    eG.x!.toBigInteger()!,
    (p - eG.y!.toBigInteger()!) % p,
  );

  return (sR + negEG)! * rInv;
}

ECPoint? _decompressPoint(BigInt x, bool yOdd, fp.ECCurve curve, BigInt p) {
  try {
    final a = curve.a!.toBigInteger()!;
    final b = curve.b!.toBigInteger()!;
    final y2 = (x.modPow(BigInt.from(3), p) + a * x + b) % p;
    final y = y2.modPow((p + BigInt.one) >> 2, p);
    final finalY = (y.isOdd == yOdd) ? y : p - y;
    return curve.createPoint(x, finalY);
  } catch (_) {
    return null;
  }
}

Uint8List _encodeUncompressed(ECPoint point) {
  final xHex = point.x!.toBigInteger()!.toRadixString(16).padLeft(64, '0');
  final yHex = point.y!.toBigInteger()!.toRadixString(16).padLeft(64, '0');
  return Uint8List.fromList([0x04, ...hexToBytes(xHex), ...hexToBytes(yHex)]);
}
