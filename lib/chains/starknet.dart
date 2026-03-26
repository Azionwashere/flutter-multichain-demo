import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
// ── Constants ───────────────────────────────────────────────────────

const _starknetRpc = 'https://starknet-sepolia.public.blastapi.io';
const _ozAccountClassHash =
    '0x061dac032f228abef9c6626f995015233097ae253a7f72d68552db02f2971b8f';
const _strkToken =
    '0x04718f5a0fc34cc1af16a1cdee98ffb20c31f5cd61d6ab07201858f4287c938d';
const _snSepoliaChainId = '0x534e5f5345504f4c4941';
final _starkPrime = BigInt.parse(
    '800000000000011000000000000000000000000000000000000000000000001',
    radix: 16);

// ── Helpers ─────────────────────────────────────────────────────────

String _feltToHex(BigInt n) => '0x${n.toRadixString(16)}';

BigInt _hexToFelt(String hex) =>
    BigInt.parse(hex.startsWith('0x') ? hex.substring(2) : hex, radix: 16);

// ── RPC helper ──────────────────────────────────────────────────────

Future<dynamic> _starknetRpcCall(String method, dynamic params) async {
  final res = await http.post(
    Uri.parse(_starknetRpc),
    headers: {'Content-Type': 'application/json'},
    body: json.encode({'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}),
  );
  if (res.statusCode != 200) throw Exception('Starknet RPC error: ${res.statusCode}');
  final data = json.decode(res.body);
  if (data['error'] != null) {
    final err = data['error'];
    final msg = err['message'] ?? '';
    final detail = err['data'] is String ? err['data'] : (err['data'] != null ? json.encode(err['data']) : '');
    final full = '$msg${detail.isNotEmpty ? ' — $detail' : ''}';
    if (full.contains('exceed balance')) {
      throw Exception('Insufficient STRK balance. Fund via Starknet Sepolia faucet.');
    }
    throw Exception('Starknet RPC: $full');
  }
  return data['result'];
}

// ── Balance ─────────────────────────────────────────────────────────

Future<String> getStarknetBalance(String address) async {
  try {
    const balanceOfSelector =
        '0x2e4263afad30923c891518314c3c95dbe830a16874e8abc5777a9a20b54c76e';
    final result = await _starknetRpcCall('starknet_call', [
      {
        'contract_address': _strkToken,
        'entry_point_selector': balanceOfSelector,
        'calldata': [address],
      },
      'latest',
    ]);

    final arr = (result as List).cast<String>();
    if (arr.isEmpty) return '0';

    final low = BigInt.parse(arr[0].startsWith('0x') ? arr[0] : '0x${arr[0]}');
    final high = arr.length > 1
        ? BigInt.parse(arr[1].startsWith('0x') ? arr[1] : '0x${arr[1]}')
        : BigInt.zero;
    final balance = low + (high << 128);

    final whole = balance ~/ BigInt.from(10).pow(18);
    final frac = balance % BigInt.from(10).pow(18);
    if (frac == BigInt.zero) return whole.toString();
    final fracStr = frac.toString().padLeft(18, '0').replaceAll(RegExp(r'0+$'), '');
    return '$whole.$fracStr';
  } catch (_) {
    return '0';
  }
}

// ── Account deployment status ───────────────────────────────────────

Future<bool> isAccountDeployed(String address) async {
  try {
    await _starknetRpcCall('starknet_getClassHashAt', ['latest', address]);
    return true;
  } catch (_) {
    return false;
  }
}

Future<BigInt> _getNonce(String address) async {
  try {
    final result = await _starknetRpcCall('starknet_getNonce', ['latest', address]);
    return BigInt.parse(result as String);
  } catch (_) {
    return BigInt.zero;
  }
}

// ── Starknet operations ─────────────────────────────────────────────
//
// NOTE: Starknet requires the @scure/starknet equivalent in Dart for:
// - grindKey: derive Stark private key from secp256k1 compressed pubkey
// - getStarkKey: derive Stark public key from private key
// - sign/verify: Stark curve ECDSA
// - poseidonHashMany/pedersen: hash functions
//
// These need a Dart Starknet crypto package (e.g., starknet.dart on pub.dev)
// or a manual port. The structure below shows the interface; the actual
// crypto operations use placeholder types that should be replaced with
// the real Starknet Dart package.

/// Placeholder: In production, use a Dart Starknet crypto package.
/// The functions below document the expected interface.

// Address derivation requires: grindKey, getStarkKey, pedersen, computeContractAddress
// These are provided by @scure/starknet in JS; need Dart equivalent.

/// Derive Starknet address, public key, and private key.
/// Requires the compressed secp256k1 pubkey from EVM wallet recovery.
///
/// Steps:
/// 1. privateKey = grindKey(compressedPubkey)
/// 2. publicKey = getStarkKey(privateKey)
/// 3. address = computeContractAddress(ozClassHash, publicKey, [publicKey])
Future<Map<String, String>> deriveStarknetAddress(Uint8List compressedPubkey) async {
  // TODO: Implement with Dart Starknet crypto package
  // For now, this is a placeholder showing the expected interface.
  throw UnimplementedError(
    'Starknet address derivation requires a Dart Starknet crypto package. '
    'Port @scure/starknet grindKey, getStarkKey, and pedersen functions.'
  );
}

/// Sign a message with the Stark private key.
/// SHA-256(message) mod STARK_PRIME → sign with Stark curve
String signStarknetMessage(String message, String privateKey) {
  final messageBytes = Uint8List.fromList(utf8.encode(message));
  final sha = Digest('SHA-256');
  final sha256Hash = sha.process(messageBytes);
  final msgFelt = BigInt.parse(bytesToHex(sha256Hash), radix: 16) % _starkPrime;

  // TODO: sign(feltToHex(msgFelt), privateKey) using Stark curve
  throw UnimplementedError('Starknet signing requires Dart Stark curve implementation');
}

/// Deploy the Starknet account.
Future<String> deployStarknetAccount({
  required String address,
  required String publicKey,
  required String privateKey,
}) async {
  // TODO: Implement with Dart Starknet crypto package
  // Uses poseidonHashMany for tx hash, then sign with Stark curve
  throw UnimplementedError('Starknet deployment requires Dart Stark curve implementation');
}

/// Send STRK transfer.
Future<String> sendStarknetTransfer({
  required String to,
  required double amount,
  required String address,
  required String privateKey,
}) async {
  final deployed = await isAccountDeployed(address);
  if (!deployed) {
    throw Exception('Account not deployed. Deploy first before sending.');
  }

  // TODO: Implement with Dart Starknet crypto package
  // Uses poseidonHashMany for tx hash, then sign with Stark curve
  throw UnimplementedError('Starknet transfer requires Dart Stark curve implementation');
}
