import 'dart:convert';
import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:bech32/bech32.dart';
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
import '../utils/parse_amount.dart';
import '../core/signer.dart';
import '../core/sig_utils.dart';
import '../core/pubkey_recovery.dart';

// ── Chain configs ───────────────────────────────────────────────────

class CosmosChainConfig {
  final String id;
  final String bech32Prefix;
  final String denom;
  final String displayDenom;
  final int decimals;
  final String gasLimit;
  final String feeAmount;
  final String lcdProxy;

  const CosmosChainConfig({
    required this.id,
    required this.bech32Prefix,
    required this.denom,
    required this.displayDenom,
    required this.decimals,
    required this.gasLimit,
    required this.feeAmount,
    required this.lcdProxy,
  });
}

const cosmosHub = CosmosChainConfig(
  id: 'cosmos',
  bech32Prefix: 'cosmos',
  denom: 'uatom',
  displayDenom: 'ATOM',
  decimals: 6,
  gasLimit: '200000',
  feeAmount: '5000',
  lcdProxy: 'https://rest.cosmos.directory/cosmostestnet',
);

const osmosisConfig = CosmosChainConfig(
  id: 'osmosis',
  bech32Prefix: 'osmo',
  denom: 'uosmo',
  displayDenom: 'OSMO',
  decimals: 6,
  gasLimit: '250000',
  feeAmount: '7500',
  lcdProxy: 'https://lcd.testnet.osmosis.zone',
);

// ── Canonical JSON ──────────────────────────────────────────────────

String _sortedJsonStringify(dynamic obj) {
  if (obj == null || obj is! Map && obj is! List) {
    return json.encode(obj);
  }
  if (obj is List) {
    return '[${obj.map(_sortedJsonStringify).join(',')}]';
  }
  final map = obj as Map<String, dynamic>;
  final keys = map.keys.toList()..sort();
  return '{${keys.map((k) => '${json.encode(k)}:${_sortedJsonStringify(map[k])}').join(',')}}';
}

// ── LCD REST helper ─────────────────────────────────────────────────

Future<Map<String, dynamic>> _cosmosLcd(
  CosmosChainConfig config,
  String path, {
  String method = 'GET',
  dynamic body,
}) async {
  final url = '${config.lcdProxy}$path';
  http.Response res;
  if (method == 'POST') {
    res = await http.post(
      Uri.parse(url),
      headers: {'Content-Type': 'application/json'},
      body: body != null ? json.encode(body) : null,
    );
  } else {
    res = await http.get(Uri.parse(url));
  }
  if (res.statusCode != 200) {
    throw Exception('${config.displayDenom} LCD error: ${res.statusCode}');
  }
  return json.decode(res.body);
}

// ── Address derivation ──────────────────────────────────────────────

/// Compute a bech32 address from a compressed secp256k1 pubkey.
String addressFromPubkey(Uint8List compressedPubkey, String prefix) {
  final sha = Digest('SHA-256');
  final sha256Hash = sha.process(compressedPubkey);
  final ripemd = Digest('RIPEMD-160');
  final hash160 = ripemd.process(sha256Hash);
  final codec = Bech32Codec();
  final words = _convertBits(hash160, 8, 5, true);
  return codec.encode(Bech32(prefix, words));
}

List<int> _convertBits(Uint8List data, int fromBits, int toBits, bool pad) {
  var acc = 0;
  var bits = 0;
  final result = <int>[];
  final maxv = (1 << toBits) - 1;
  for (final value in data) {
    acc = (acc << fromBits) | value;
    bits += fromBits;
    while (bits >= toBits) {
      bits -= toBits;
      result.add((acc >> bits) & maxv);
    }
  }
  if (pad) {
    if (bits > 0) {
      result.add((acc << (toBits - bits)) & maxv);
    }
  }
  return result;
}

/// Derive addresses for multiple Cosmos SDK chains at once (single key recovery).
Future<Map<String, Map<String, String>>> deriveCosmosAddresses(
  List<CosmosChainConfig> configs, {
  required SignEip191 signEip191,
  required String evmAddress,
}) async {
  final compressedPubkey = await recoverEvmPublicKey(
    recoveryMessage: 'COSMOS_PUBKEY_RECOVERY',
    signEip191: signEip191,
    evmAddress: evmAddress,
  );
  final publicKeyHex = bytesToHex(compressedPubkey);
  final result = <String, Map<String, String>>{};
  for (final config in configs) {
    result[config.id] = {
      'address': addressFromPubkey(compressedPubkey, config.bech32Prefix),
      'publicKey': publicKeyHex,
    };
  }
  return result;
}

// ── Balance ─────────────────────────────────────────────────────────

Future<String> getCosmosBalance(
  String address, {
  CosmosChainConfig config = cosmosHub,
}) async {
  try {
    final data = await _cosmosLcd(
        config, '/cosmos/bank/v1beta1/balances/$address');
    final balances = data['balances'] as List?;
    if (balances == null) return '0';
    final coin = balances.cast<Map<String, dynamic>>().firstWhere(
          (b) => b['denom'] == config.denom,
          orElse: () => {},
        );
    if (coin.isEmpty) return '0';
    final amount = BigInt.parse(coin['amount']);
    return (amount.toDouble() / BigInt.from(10).pow(config.decimals).toDouble())
        .toString();
  } catch (_) {
    return '0';
  }
}

// ── Signing ─────────────────────────────────────────────────────────

/// Compute the Cosmos message digest for signing.
/// SHA-256( "\x19{DENOM} Signed Message:\n" + len + message )
String cosmosMessageDigest(String message, {CosmosChainConfig config = cosmosHub}) {
  final messageBytes = utf8.encode(message);
  final prefix = utf8.encode('\x19${config.displayDenom} Signed Message:\n');
  final lengthStr = utf8.encode('${messageBytes.length}');
  final combined = concatBytes([
    Uint8List.fromList(prefix),
    Uint8List.fromList(lengthStr),
    Uint8List.fromList(messageBytes),
  ]);
  final sha = Digest('SHA-256');
  return bytesToHex(sha.process(combined));
}

// ── Protobuf encoding helpers ───────────────────────────────────────

Uint8List _pbVarint(int n) {
  final bytes = <int>[];
  var val = n;
  while (val > 0x7f) {
    bytes.add((val & 0x7f) | 0x80);
    val >>= 7;
  }
  bytes.add(val);
  return Uint8List.fromList(bytes);
}

Uint8List _pbLengthDelimited(int fieldNumber, Uint8List data) {
  final tag = _pbVarint((fieldNumber << 3) | 2);
  final len = _pbVarint(data.length);
  return concatBytes([tag, len, data]);
}

Uint8List _pbString(int fieldNumber, String s) {
  return _pbLengthDelimited(fieldNumber, Uint8List.fromList(utf8.encode(s)));
}

Uint8List _pbVarintField(int fieldNumber, int value) {
  final tag = _pbVarint((fieldNumber << 3) | 0);
  return concatBytes([tag, _pbVarint(value)]);
}

// ── Transfer ────────────────────────────────────────────────────────

Future<String> sendCosmosTransfer({
  required String to,
  required double amount,
  required String fromAddress,
  required Uint8List compressedPubkey,
  required SignWithEvm signRaw,
  CosmosChainConfig config = cosmosHub,
}) async {
  final microAmount = parseAmount(amount, config.decimals).toString();

  // Fetch account info and node info in parallel
  final results = await Future.wait([
    _cosmosLcd(config, '/cosmos/auth/v1beta1/accounts/$fromAddress'),
    _cosmosLcd(config, '/cosmos/base/tendermint/v1beta1/node_info'),
  ]);

  final accountData = results[0];
  final nodeData = results[1];

  final account = (accountData['account'] ?? {}) as Map<String, dynamic>;
  final accountNumber = (account['account_number'] ?? '0').toString();
  final sequence = (account['sequence'] ?? '0').toString();
  final nodeInfo = (nodeData['default_node_info'] ?? {}) as Map<String, dynamic>;
  final chainId = (nodeInfo['network'] ?? config.id).toString();

  // Build Amino JSON sign doc
  final signDoc = {
    'account_number': accountNumber,
    'chain_id': chainId,
    'fee': {
      'amount': [
        {'amount': config.feeAmount, 'denom': config.denom}
      ],
      'gas': config.gasLimit,
    },
    'memo': '',
    'msgs': [
      {
        'type': 'cosmos-sdk/MsgSend',
        'value': {
          'amount': [
            {'amount': microAmount, 'denom': config.denom}
          ],
          'from_address': fromAddress,
          'to_address': to,
        },
      },
    ],
    'sequence': sequence,
  };

  final signDocBytes = Uint8List.fromList(utf8.encode(_sortedJsonStringify(signDoc)));
  final sha = Digest('SHA-256');
  final digest = sha.process(signDocBytes);

  final signature = await signRaw(digest);

  // Parse and normalize to low-S
  final sigRaw = hexToBytes(strip0x(signature));
  final rHex = bytesToHex(sigRaw.sublist(0, 32));
  final sNormalized = normalizeLowS(
      BigInt.parse(bytesToHex(sigRaw.sublist(32, 64)), radix: 16));
  final sHex = sNormalized.toRadixString(16).padLeft(64, '0');
  final compactSig = hexToBytes(rHex + sHex);

  // Build protobuf TxRaw
  final msgSend = concatBytes([
    _pbString(1, fromAddress),
    _pbString(2, to),
    _pbLengthDelimited(3, concatBytes([
      _pbString(1, config.denom),
      _pbString(2, microAmount),
    ])),
  ]);

  final anyMsg = concatBytes([
    _pbString(1, '/cosmos.bank.v1beta1.MsgSend'),
    _pbLengthDelimited(2, msgSend),
  ]);

  final txBody = concatBytes([
    _pbLengthDelimited(1, anyMsg),
    _pbString(2, ''),
  ]);

  final pubkeyProto = _pbLengthDelimited(1, compressedPubkey);
  final pubkeyAny = concatBytes([
    _pbString(1, '/cosmos.crypto.secp256k1.PubKey'),
    _pbLengthDelimited(2, pubkeyProto),
  ]);

  final modeInfoSingle = _pbVarintField(1, 127);
  final modeInfo = _pbLengthDelimited(1, modeInfoSingle);

  final signerInfo = concatBytes([
    _pbLengthDelimited(1, pubkeyAny),
    _pbLengthDelimited(2, modeInfo),
    _pbVarintField(3, int.parse(sequence)),
  ]);

  final feeCoin = concatBytes([
    _pbString(1, config.denom),
    _pbString(2, config.feeAmount),
  ]);
  final fee = concatBytes([
    _pbLengthDelimited(1, feeCoin),
    _pbVarintField(2, int.parse(config.gasLimit)),
  ]);

  final authInfo = concatBytes([
    _pbLengthDelimited(1, signerInfo),
    _pbLengthDelimited(2, fee),
  ]);

  final txRaw = concatBytes([
    _pbLengthDelimited(1, txBody),
    _pbLengthDelimited(2, authInfo),
    _pbLengthDelimited(3, compactSig),
  ]);

  final txBase64 = base64.encode(txRaw);

  final broadcastResult = await _cosmosLcd(
    config,
    '/cosmos/tx/v1beta1/txs',
    method: 'POST',
    body: {'tx_bytes': txBase64, 'mode': 'BROADCAST_MODE_SYNC'},
  );

  final txResponse = (broadcastResult['tx_response'] ?? {}) as Map<String, dynamic>;
  if (txResponse['code'] != null && txResponse['code'] != 0) {
    throw Exception(
        '${config.displayDenom} tx failed [${txResponse['code']}]: ${txResponse['raw_log'] ?? 'unknown error'}');
  }

  return (txResponse['txhash'] ?? '').toString();
}
