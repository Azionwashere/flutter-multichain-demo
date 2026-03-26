import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:hashlib/hashlib.dart' as hashlib;
import 'package:bs58/bs58.dart';
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
import '../utils/ed25519_utils.dart';
import '../utils/parse_amount.dart';
import '../core/signer.dart';

const _mavrykRpc = 'https://rpc.atlasnet.mavryk.network';

// ── REST helpers ────────────────────────────────────────────────────

Future<dynamic> _mavrykGet(String path) async {
  final res = await http.get(Uri.parse('$_mavrykRpc$path'));
  if (res.statusCode != 200) throw Exception('Mavryk GET $path: ${res.statusCode}');
  return json.decode(res.body);
}

Future<dynamic> _mavrykPost(String path, dynamic body) async {
  final res = await http.post(
    Uri.parse('$_mavrykRpc$path'),
    headers: {'Content-Type': 'application/json'},
    body: json.encode(body),
  );
  if (res.statusCode != 200) {
    throw Exception('Mavryk POST $path: ${res.statusCode} ${res.body}');
  }
  return json.decode(res.body);
}

// ── Base58check encoding ────────────────────────────────────────────

String _base58check(Uint8List payload) {
  final sha = Digest('SHA-256');
  final hash1 = sha.process(payload);
  final hash2 = sha.process(hash1);
  final checksum = hash2.sublist(0, 4);
  return base58.encode(concatBytes([payload, Uint8List.fromList(checksum)]));
}

// ── Address derivation ──────────────────────────────────────────────

/// Derive a Mavryk mv1... address from a Solana address.
/// blake2b(pubkey, 20) -> prefix [0x05, 0xba, 0xc4] -> base58check
String deriveMavrykAddress(String solanaAddress) {
  final pubkey = solanaAddressToPubkey(solanaAddress);
  final hash = hashlib.Blake2b(20).convert(pubkey).bytes;
  final prefix = Uint8List.fromList([0x05, 0xba, 0xc4]);
  final payload = concatBytes([prefix, Uint8List.fromList(hash)]);
  return _base58check(payload);
}

// ── Balance ─────────────────────────────────────────────────────────

Future<String> getMavrykBalance(String address) async {
  try {
    final mutezStr = await _mavrykGet(
      '/chains/main/blocks/head/context/contracts/$address/balance',
    );
    final mutez = BigInt.parse(mutezStr.toString());
    final divisor = BigInt.from(1000000);
    final whole = mutez ~/ divisor;
    final frac = mutez % divisor;
    final fracStr = frac.toString().padLeft(6, '0').replaceAll(RegExp(r'0+$'), '');
    return fracStr.isEmpty ? whole.toString() : '$whole.$fracStr';
  } catch (_) {
    return '0';
  }
}

// ── Signing ─────────────────────────────────────────────────────────

/// Compute the Mavryk message digest for signing.
/// Micheline: 0x05 0x01 + 4-byte BE length + "mavryk signed message: " + message
/// Then blake2b(_, 32)
String mavrykMessageDigest(String message) {
  final msgPrefix = utf8.encode('mavryk signed message: ');
  final msgBytes = utf8.encode(message);
  final content = concatBytes([Uint8List.fromList(msgPrefix), Uint8List.fromList(msgBytes)]);

  final lenBuf = Uint8List(4);
  final byteData = ByteData.sublistView(lenBuf);
  byteData.setUint32(0, content.length, Endian.big);

  final michelineBytes = concatBytes([
    Uint8List.fromList([0x05, 0x01]),
    lenBuf,
    content,
  ]);

  final digest = hashlib.blake2b256.convert(michelineBytes).bytes;
  return bytesToHex(Uint8List.fromList(digest));
}

// ── Transfer ────────────────────────────────────────────────────────

Future<String> sendMavrykTransfer({
  required String to,
  required double amount,
  required String address,
  required String solanaAddress,
  required SignWithSolana signFn,
}) async {
  // Validate recipient
  final validPrefixes = ['mv1', 'mv2', 'mv3', 'tz1', 'tz2', 'tz3', 'KT1'];
  if (to.length != 36 ||
      !validPrefixes.any((p) => to.startsWith(p)) ||
      !RegExp(r'^[123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz]+$')
          .hasMatch(to)) {
    throw Exception('Invalid Mavryk address');
  }
  if (amount <= 0) throw Exception('Invalid amount');

  final pubkey = solanaAddressToPubkey(solanaAddress);
  final mutez = parseAmount(amount, 6).toString();

  // Fetch block hash, counter, and manager_key in parallel
  final results = await Future.wait([
    _mavrykGet('/chains/main/blocks/head/hash'),
    _mavrykGet('/chains/main/blocks/head/context/contracts/$address/counter'),
    _mavrykGet('/chains/main/blocks/head/context/contracts/$address/manager_key')
        .catchError((_) => null),
  ]);

  final blockHash = results[0] as String;
  var counter = int.parse(results[1].toString());
  final managerKey = results[2];
  final contents = <Map<String, dynamic>>[];

  // Encode public key as edpk...
  final edpk = _base58check(
      concatBytes([Uint8List.fromList([0x0d, 0x0f, 0x25, 0xd9]), pubkey]));

  // If manager_key is null, prepend a reveal operation
  if (managerKey == null) {
    counter++;
    contents.add({
      'kind': 'reveal',
      'source': address,
      'fee': '1000',
      'counter': '$counter',
      'gas_limit': '1100',
      'storage_limit': '0',
      'public_key': edpk,
    });
  }

  // Build transaction operation
  counter++;
  contents.add({
    'kind': 'transaction',
    'source': address,
    'fee': '10000',
    'counter': '$counter',
    'gas_limit': '10600',
    'storage_limit': '300',
    'amount': mutez,
    'destination': to,
  });

  // Forge the operation via the node
  final forgedHex = await _mavrykPost(
    '/chains/main/blocks/head/helpers/forge/operations',
    {'branch': blockHash, 'contents': contents},
  );

  // Sign: blake2b(0x03 + forged_bytes, 32)
  final forgedBytes = hexToBytes(forgedHex.toString());
  final watermarked = concatBytes([Uint8List.fromList([0x03]), forgedBytes]);
  final digest = hashlib.blake2b256.convert(watermarked).bytes;
  final hexDigest = bytesToHex(Uint8List.fromList(digest));

  final signResult = await signFn(hexDigest);
  final sigBytes = decodeSig(signResult);
  final sigHex = bytesToHex(sigBytes);

  // Inject: POST the forged hex + signature hex
  final opHash = await _mavrykPost(
    '/injection/operation',
    forgedHex.toString() + sigHex,
  );

  return opHash.toString();
}
