import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:bs58/bs58.dart';
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
import '../utils/parse_amount.dart';
import '../core/signer.dart';
import '../core/sig_utils.dart';

const _xrpRpcUrl = 'https://s.altnet.rippletest.net:51234';

// ── Base58 alphabet translation (Bitcoin <-> Ripple) ────────────────

const _bitcoinAlphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
const _rippleAlphabet = 'rpshnaf39wBUDNEGHJKLM4PQRST7VWXYZ2bcdeCg65jkm8oFqi1tuvAxyz';

String _bitcoinToRippleBase58(String bitcoinB58) {
  return String.fromCharCodes(bitcoinB58.codeUnits
      .map((ch) => _rippleAlphabet.codeUnitAt(_bitcoinAlphabet.indexOf(String.fromCharCode(ch)))));
}

String _rippleToBitcoinBase58(String rippleB58) {
  return String.fromCharCodes(rippleB58.codeUnits
      .map((ch) => _bitcoinAlphabet.codeUnitAt(_rippleAlphabet.indexOf(String.fromCharCode(ch)))));
}

// ── XRP address encoding/decoding ───────────────────────────────────

String xrpAddressFromPubkey(Uint8List compressedPubkey) {
  final sha = Digest('SHA-256');
  final sha256Hash = sha.process(compressedPubkey);
  final ripemd = Digest('RIPEMD-160');
  final accountId = ripemd.process(sha256Hash);

  final versioned = Uint8List(21);
  versioned[0] = 0x00;
  versioned.setAll(1, accountId);

  final checksum = sha.process(sha.process(versioned)).sublist(0, 4);
  final full = concatBytes([versioned, Uint8List.fromList(checksum)]);

  return _bitcoinToRippleBase58(base58.encode(full));
}

Uint8List _xrpAddressToAccountId(String address) {
  final decoded = base58.decode(_rippleToBitcoinBase58(address));
  if (decoded.length != 25) throw Exception('Invalid XRP address length');

  // Verify checksum
  final payload = Uint8List.fromList(decoded.sublist(0, 21));
  final checksum = decoded.sublist(21);
  final sha = Digest('SHA-256');
  final computed = sha.process(sha.process(payload)).sublist(0, 4);
  for (var i = 0; i < 4; i++) {
    if (checksum[i] != computed[i]) throw Exception('Invalid XRP address checksum');
  }
  return Uint8List.fromList(decoded.sublist(1, 21));
}

// ── JSON-RPC ────────────────────────────────────────────────────────

Future<Map<String, dynamic>> _xrpRpc(String method, [List<dynamic>? params]) async {
  final res = await http.post(
    Uri.parse(_xrpRpcUrl),
    headers: {'Content-Type': 'application/json'},
    body: json.encode({'method': method, 'params': params ?? []}),
  );
  if (res.statusCode != 200) throw Exception('XRP RPC error: ${res.statusCode}');
  final data = json.decode(res.body);
  if (data['result']?['error'] != null) {
    throw Exception('XRP RPC: ${data['result']['error_message'] ?? data['result']['error']}');
  }
  return data['result'];
}

// ── Balance ─────────────────────────────────────────────────────────

Future<String> getXrpBalance(String address) async {
  try {
    final result = await _xrpRpc('account_info', [
      {'account': address, 'ledger_index': 'validated'}
    ]);
    final drops = BigInt.parse(result['account_data']['Balance']);
    return (drops.toDouble() / 1000000).toString();
  } catch (e) {
    if (e.toString().contains('actNotFound')) return '0';
    rethrow;
  }
}

// ── Signing ─────────────────────────────────────────────────────────

/// Sign a message using XRP message prefix.
/// SHA256("\x19XRP Signed Message:\n" + len + message)
String xrpMessageDigest(String message) {
  final messageBytes = utf8.encode(message);
  final prefix = utf8.encode('\x19XRP Signed Message:\n');
  final lengthStr = utf8.encode('${messageBytes.length}');
  final combined = concatBytes([
    Uint8List.fromList(prefix),
    Uint8List.fromList(lengthStr),
    Uint8List.fromList(messageBytes),
  ]);
  final sha = Digest('SHA-256');
  return bytesToHex(sha.process(combined));
}

// ── XRP Binary Serialization ────────────────────────────────────────

Uint8List _encodeFieldId(int typeCode, int fieldCode) {
  if (typeCode < 16 && fieldCode < 16) {
    return Uint8List.fromList([(typeCode << 4) | fieldCode]);
  }
  if (typeCode < 16 && fieldCode >= 16) {
    return Uint8List.fromList([(typeCode << 4), fieldCode]);
  }
  if (typeCode >= 16 && fieldCode < 16) {
    return Uint8List.fromList([fieldCode, typeCode]);
  }
  return Uint8List.fromList([0, typeCode, fieldCode]);
}

Uint8List _encodeUInt16(int value) {
  return Uint8List.fromList([(value >> 8) & 0xff, value & 0xff]);
}

Uint8List _encodeUInt32(int value) {
  return Uint8List.fromList([
    (value >> 24) & 0xff,
    (value >> 16) & 0xff,
    (value >> 8) & 0xff,
    value & 0xff,
  ]);
}

Uint8List _encodeXrpAmount(BigInt drops) {
  var value = BigInt.parse('4000000000000000', radix: 16) | drops;
  final bytes = Uint8List(8);
  for (var i = 7; i >= 0; i--) {
    bytes[i] = (value & BigInt.from(0xff)).toInt();
    value >>= 8;
  }
  return bytes;
}

Uint8List _encodeVL(int length) {
  if (length <= 192) return Uint8List.fromList([length]);
  if (length <= 12480) {
    final l = length - 193;
    return Uint8List.fromList([193 + (l >> 8), l & 0xff]);
  }
  final l = length - 12481;
  return Uint8List.fromList([241 + (l >> 16), (l >> 8) & 0xff, l & 0xff]);
}

/// DER-encode an ECDSA signature from compact r+s hex (128 chars).
/// Normalizes S to low-S form.
Uint8List _sigToDER(String rsHex) {
  final r = hexToBytes(rsHex.substring(0, 64));
  final sBigInt = normalizeLowS(BigInt.parse(rsHex.substring(64), radix: 16));
  final s = hexToBytes(sBigInt.toRadixString(16).padLeft(64, '0'));

  Uint8List intBytes(Uint8List v) {
    var start = 0;
    while (start < v.length - 1 && v[start] == 0) start++;
    final trimmed = v.sublist(start);
    if (trimmed[0] & 0x80 != 0) {
      return Uint8List.fromList([0, ...trimmed]);
    }
    return Uint8List.fromList(trimmed);
  }

  final rDer = intBytes(r);
  final sDer = intBytes(s);
  final contentLen = 2 + rDer.length + 2 + sDer.length;
  final result = Uint8List(2 + contentLen);
  result[0] = 0x30; // SEQUENCE
  result[1] = contentLen;
  result[2] = 0x02; // INTEGER
  result[3] = rDer.length;
  result.setAll(4, rDer);
  result[4 + rDer.length] = 0x02; // INTEGER
  result[5 + rDer.length] = sDer.length;
  result.setAll(6 + rDer.length, sDer);
  return result;
}

Uint8List _serializePayment({
  required Uint8List account,
  required Uint8List destination,
  required BigInt amount,
  required BigInt fee,
  required int sequence,
  required int lastLedgerSequence,
  required Uint8List signingPubKey,
  Uint8List? txnSignature,
}) {
  final parts = <Uint8List>[];

  // TransactionType (UInt16, type=1, field=2) = 0 (Payment)
  parts.add(_encodeFieldId(1, 2));
  parts.add(_encodeUInt16(0));

  // Sequence (UInt32, type=2, field=4)
  parts.add(_encodeFieldId(2, 4));
  parts.add(_encodeUInt32(sequence));

  // LastLedgerSequence (UInt32, type=2, field=27)
  parts.add(_encodeFieldId(2, 27));
  parts.add(_encodeUInt32(lastLedgerSequence));

  // Amount (Amount, type=6, field=1)
  parts.add(_encodeFieldId(6, 1));
  parts.add(_encodeXrpAmount(amount));

  // Fee (Amount, type=6, field=8)
  parts.add(_encodeFieldId(6, 8));
  parts.add(_encodeXrpAmount(fee));

  // SigningPubKey (Blob, type=7, field=3)
  parts.add(_encodeFieldId(7, 3));
  parts.add(_encodeVL(signingPubKey.length));
  parts.add(signingPubKey);

  // TxnSignature (Blob, type=7, field=4) — only in signed tx
  if (txnSignature != null) {
    parts.add(_encodeFieldId(7, 4));
    parts.add(_encodeVL(txnSignature.length));
    parts.add(txnSignature);
  }

  // Account (AccountID, type=8, field=1)
  parts.add(_encodeFieldId(8, 1));
  parts.add(_encodeVL(20));
  parts.add(account);

  // Destination (AccountID, type=8, field=3)
  parts.add(_encodeFieldId(8, 3));
  parts.add(_encodeVL(20));
  parts.add(destination);

  return concatBytes(parts);
}

// ── Transfer ────────────────────────────────────────────────────────

Future<String> sendXrpTransfer({
  required String to,
  required double amount,
  required String xrpAddress,
  required Uint8List compressedPubkey,
  required SignWithEvm signRaw,
}) async {
  final accountId = _xrpAddressToAccountId(xrpAddress);
  final destinationId = _xrpAddressToAccountId(to);
  final drops = parseAmount(amount, 6);

  // Fetch account info and fee info in parallel
  final results = await Future.wait([
    _xrpRpc('account_info', [
      {'account': xrpAddress, 'ledger_index': 'current'}
    ]),
    _xrpRpc('fee'),
  ]);

  final accountInfo = results[0];
  final feeInfo = results[1];

  final sequence = accountInfo['account_data']['Sequence'] as int;
  final openFee = int.parse(feeInfo['drops']?['open_ledger_fee'] ?? '12');
  final fee = BigInt.from(openFee > 12 ? openFee : 12);
  final currentLedger = (feeInfo['ledger_current_index'] ?? 0) as int;
  final lastLedger = currentLedger + 75;

  // Build and serialize the transaction for signing
  final serialized = _serializePayment(
    account: accountId,
    destination: destinationId,
    amount: drops,
    fee: fee,
    sequence: sequence,
    lastLedgerSequence: lastLedger,
    signingPubKey: compressedPubkey,
  );

  // Signing hash: SHA-512 first half of (0x53545800 + serialized)
  final hashPrefix = Uint8List.fromList([0x53, 0x54, 0x58, 0x00]);
  final sha512 = Digest('SHA-512');
  final hash = sha512.process(concatBytes([hashPrefix, serialized])).sublist(0, 32);

  // Sign the hash
  final signature = await signRaw(hash);

  // Parse and DER-encode the signature
  final sigRaw = hexToBytes(strip0x(signature));
  final rsHex = bytesToHex(sigRaw.sublist(0, 64));
  final derSig = _sigToDER(rsHex);

  // Build the signed transaction
  final signedSerialized = _serializePayment(
    account: accountId,
    destination: destinationId,
    amount: drops,
    fee: fee,
    sequence: sequence,
    lastLedgerSequence: lastLedger,
    signingPubKey: compressedPubkey,
    txnSignature: derSig,
  );
  final txBlob = bytesToHex(signedSerialized).toUpperCase();

  // Submit
  final result = await _xrpRpc('submit', [
    {'tx_blob': txBlob}
  ]);

  final code = (result['engine_result'] ?? '') as String;
  if (!code.startsWith('tes') && !code.startsWith('ter')) {
    throw Exception('XRP submit failed [$code]: ${result['engine_result_message'] ?? 'unknown error'}');
  }

  if (result['tx_json']?['hash'] != null) return result['tx_json']['hash'];

  // Compute transaction hash: SHA-512 first half of (0x54584E00 + signedBytes)
  final txHashPrefix = Uint8List.fromList([0x54, 0x58, 0x4e, 0x00]);
  return bytesToHex(
          sha512.process(concatBytes([txHashPrefix, signedSerialized])).sublist(0, 32))
      .toUpperCase();
}
