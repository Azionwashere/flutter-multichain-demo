import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
import '../utils/ed25519_utils.dart';
import '../utils/parse_amount.dart';
import '../core/signer.dart';

const _aptosRpc = 'https://fullnode.testnet.aptoslabs.com/v1';

// ── BCS serialization primitives ────────────────────────────────────

Uint8List _bcsU8(int value) => Uint8List.fromList([value & 0xff]);

Uint8List _bcsU64(BigInt value) {
  final buf = Uint8List(8);
  for (var i = 0; i < 8; i++) {
    buf[i] = ((value >> (i * 8)) & BigInt.from(0xff)).toInt();
  }
  return buf;
}

Uint8List _bcsUleb128(int value) {
  final bytes = <int>[];
  var v = value;
  while (v >= 0x80) {
    bytes.add((v & 0x7f) | 0x80);
    v >>= 7;
  }
  bytes.add(v);
  return Uint8List.fromList(bytes);
}

Uint8List _bcsBytes(Uint8List data) =>
    concatBytes([_bcsUleb128(data.length), data]);

Uint8List _bcsString(String s) =>
    _bcsBytes(Uint8List.fromList(utf8.encode(s)));

Uint8List _bcsAccountAddress(String hex) {
  final clean = strip0x(hex);
  return hexToBytes(clean.padLeft(64, '0'));
}

// ── Address derivation ──────────────────────────────────────────────

/// Derive an Aptos address from a Solana address.
/// Aptos single-key Ed25519: SHA3-256(pubkey || 0x00) -> 0x-prefixed hex
String deriveAptosAddress(String solanaAddress) {
  final pubkey = solanaAddressToPubkey(solanaAddress);
  final payload = Uint8List(33);
  payload.setAll(0, pubkey);
  payload[32] = 0x00; // single-key scheme byte
  final sha3 = Digest('SHA-3/256');
  final hash = sha3.process(payload);
  return '0x${bytesToHex(hash)}';
}

// ── Balance ─────────────────────────────────────────────────────────

Future<String> getAptosBalance(String address) async {
  try {
    final res = await http.post(
      Uri.parse('$_aptosRpc/view'),
      headers: {'Content-Type': 'application/json'},
      body: json.encode({
        'function': '0x1::coin::balance',
        'type_arguments': ['0x1::aptos_coin::AptosCoin'],
        'arguments': [address],
      }),
    );
    if (res.statusCode == 404) return '0';
    if (res.statusCode != 200) {
      if (res.body.contains('ACCOUNT_NOT_FOUND') || res.body.contains('not found')) {
        return '0';
      }
      throw Exception('Aptos REST HTTP error: ${res.statusCode}');
    }
    final data = json.decode(res.body) as List;
    final octas = BigInt.parse(data[0]);
    final divisor = BigInt.from(10).pow(8);
    final whole = octas ~/ divisor;
    final frac = octas % divisor;
    final fracStr = frac.toString().padLeft(8, '0').replaceAll(RegExp(r'0+$'), '');
    if (fracStr.isEmpty) return whole.toString();
    return '$whole.$fracStr';
  } catch (e) {
    if (e.toString().contains('404') || e.toString().contains('not found')) return '0';
    rethrow;
  }
}

// ── Signing ─────────────────────────────────────────────────────────

/// Compute the Aptos message digest for signing.
/// SHA3-256( "\x19Aptos Signed Message:\n" + len + msg )
String aptosMessageDigest(String message) {
  final messageBytes = utf8.encode(message);
  final prefix = utf8.encode('\x19Aptos Signed Message:\n');
  final lengthStr = utf8.encode('${messageBytes.length}');
  final toHash = concatBytes([
    Uint8List.fromList(prefix),
    Uint8List.fromList(lengthStr),
    Uint8List.fromList(messageBytes),
  ]);
  final sha3 = Digest('SHA-3/256');
  return bytesToHex(sha3.process(toHash));
}

// ── Transfer ────────────────────────────────────────────────────────

Future<String> sendAptosTransfer({
  required String recipient,
  required double amountApt,
  required String aptosAddress,
  required String solanaAddress,
  required SignWithSolana signFn,
}) async {
  if (!RegExp(r'^0x[0-9a-fA-F]{1,64}$').hasMatch(recipient)) {
    throw Exception('Invalid Aptos address');
  }
  if (amountApt <= 0) throw Exception('Invalid amount');

  final pubkey = solanaAddressToPubkey(solanaAddress);
  final amountOctas = parseAmount(amountApt, 8);

  // Fetch sequence number and gas estimate in parallel
  final results = await Future.wait([
    http.get(Uri.parse('$_aptosRpc/accounts/$aptosAddress')),
    http.get(Uri.parse('$_aptosRpc/estimate_gas_price')),
  ]);

  final accountRes = results[0];
  final gasRes = results[1];

  if (accountRes.statusCode != 200) {
    throw Exception('Failed to fetch account: ${accountRes.statusCode}');
  }
  if (gasRes.statusCode != 200) {
    throw Exception('Failed to estimate gas: ${gasRes.statusCode}');
  }

  final accountData = json.decode(accountRes.body);
  final gasData = json.decode(gasRes.body);

  final sequenceNumber = BigInt.parse(accountData['sequence_number']);
  final gasUnitPrice = BigInt.parse(gasData['gas_estimate'].toString());
  final maxGasAmount = BigInt.from(10000);
  final expirationTimestamp =
      BigInt.from(DateTime.now().millisecondsSinceEpoch ~/ 1000 + 600);
  const chainId = 2; // testnet

  // BCS-encode EntryFunction payload for 0x1::aptos_account::transfer
  final entryFunctionPayload = concatBytes([
    _bcsAccountAddress('0x1'),
    _bcsString('aptos_account'),
    _bcsString('transfer'),
    _bcsUleb128(0), // no type arguments
    _bcsUleb128(2), // 2 arguments
    _bcsBytes(_bcsAccountAddress(recipient)),
    _bcsBytes(_bcsU64(amountOctas)),
  ]);

  // BCS-encode RawTransaction
  final rawTx = concatBytes([
    _bcsAccountAddress(aptosAddress),
    _bcsU64(sequenceNumber),
    _bcsU8(2), // payload variant: EntryFunction = 2
    entryFunctionPayload,
    _bcsU64(maxGasAmount),
    _bcsU64(gasUnitPrice),
    _bcsU64(expirationTimestamp),
    _bcsU8(chainId),
  ]);

  // Signing message: SHA3-256("APTOS::RawTransaction") prefix hash + raw_tx bytes
  final sha3 = Digest('SHA-3/256');
  final prefixHash = sha3.process(Uint8List.fromList(utf8.encode('APTOS::RawTransaction')));
  final signingMessage = concatBytes([prefixHash, rawTx]);

  // Sign via Ed25519 signFn
  final hexMessage = bytesToHex(signingMessage);
  final signResult = await signFn(hexMessage);
  final sigBytes = decodeSig(signResult);

  // BCS-encode SignedTransaction
  final signedTx = concatBytes([
    rawTx,
    _bcsU8(0), // authenticator variant: Ed25519 = 0
    _bcsUleb128(32), // public key byte length
    pubkey,
    _bcsUleb128(64), // signature byte length
    sigBytes,
  ]);

  // Submit to REST API
  final submitRes = await http.post(
    Uri.parse('$_aptosRpc/transactions'),
    headers: {'Content-Type': 'application/x.aptos.signed_transaction+bcs'},
    body: signedTx,
  );

  if (submitRes.statusCode != 200 && submitRes.statusCode != 202) {
    throw Exception('Aptos transaction failed: ${submitRes.statusCode} ${submitRes.body}');
  }

  final result = json.decode(submitRes.body);
  return result['hash'];
}
