import 'dart:convert';
import 'dart:typed_data';
import 'package:bech32/bech32.dart';
import 'package:hashlib/hashlib.dart' as hashlib;
import 'package:http/http.dart' as http;
import '../utils/bytes.dart';
import '../utils/ed25519_utils.dart';
import '../utils/parse_amount.dart';
import '../core/signer.dart';

// ── Config ──────────────────────────────────────────────────────────

const _blockfrostBase = 'https://cardano-preprod.blockfrost.io/api/v0';
const _blockfrostApiKey = ''; // TODO: set your Blockfrost API key

Map<String, String> _blockfrostHeaders() => {'project_id': _blockfrostApiKey};

// ── Manual CBOR encoding ────────────────────────────────────────────

Uint8List _cborHeader(int majorType, int value) {
  final mt = majorType << 5;
  if (value < 24) return Uint8List.fromList([mt | value]);
  if (value < 0x100) return Uint8List.fromList([mt | 24, value]);
  if (value < 0x10000) {
    return Uint8List.fromList([mt | 25, (value >> 8) & 0xff, value & 0xff]);
  }
  if (value < 0x100000000) {
    return Uint8List.fromList([
      mt | 26,
      (value >> 24) & 0xff,
      (value >> 16) & 0xff,
      (value >> 8) & 0xff,
      value & 0xff,
    ]);
  }
  final high = value ~/ 0x100000000;
  final low = value % 0x100000000;
  return Uint8List.fromList([
    mt | 27,
    (high >> 24) & 0xff,
    (high >> 16) & 0xff,
    (high >> 8) & 0xff,
    high & 0xff,
    (low >> 24) & 0xff,
    (low >> 16) & 0xff,
    (low >> 8) & 0xff,
    low & 0xff,
  ]);
}

Uint8List _cborUint(int n) => _cborHeader(0, n);
Uint8List _cborBytes(Uint8List data) =>
    concatBytes([_cborHeader(2, data.length), data]);
Uint8List _cborArray(List<Uint8List> items) =>
    concatBytes([_cborHeader(4, items.length), ...items]);
Uint8List _cborMap(List<List<Uint8List>> entries) {
  final parts = <Uint8List>[_cborHeader(5, entries.length)];
  for (final entry in entries) {
    parts.addAll(entry);
  }
  return concatBytes(parts);
}

Uint8List _cborTag258(Uint8List inner) =>
    concatBytes([Uint8List.fromList([0xd9, 0x01, 0x02]), inner]);

final _cborTrue = Uint8List.fromList([0xf5]);
final _cborNull = Uint8List.fromList([0xf6]);

// ── Address derivation ──────────────────────────────────────────────

/// Derive a Cardano enterprise address (preprod testnet) from a Solana address.
String deriveCardanoAddress(String solanaAddress) {
  final pubkey = solanaAddressToPubkey(solanaAddress);
  final keyHash = hashlib.Blake2b(28).convert(pubkey).bytes;
  final payload = Uint8List(29);
  payload[0] = 0x60; // enterprise address, preprod testnet
  payload.setAll(1, keyHash);
  final codec = Bech32Codec();
  final words = _convertBits(payload, 8, 5, true);
  return codec.encode(Bech32('addr_test', words), 108);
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
  if (pad && bits > 0) {
    result.add((acc << (toBits - bits)) & maxv);
  }
  return result;
}

// ── Balance ─────────────────────────────────────────────────────────

Future<String> getCardanoBalance(String cardanoAddress) async {
  final res = await http.get(
    Uri.parse('$_blockfrostBase/addresses/$cardanoAddress'),
    headers: _blockfrostHeaders(),
  );
  if (res.statusCode == 404) return '0';
  if (res.statusCode != 200) throw Exception('Blockfrost error: ${res.statusCode}');

  final data = json.decode(res.body);
  final amounts = data['amount'] as List?;
  if (amounts == null) return '0';
  final lovelace = amounts.cast<Map<String, dynamic>>().firstWhere(
        (a) => a['unit'] == 'lovelace',
        orElse: () => {},
      );
  if (lovelace.isEmpty) return '0';
  return (int.parse(lovelace['quantity']) / 1000000).toString();
}

// ── Signing ─────────────────────────────────────────────────────────

/// Compute the Cardano message digest for signing.
/// blake2b-256( "\x19Cardano Signed Message:\n" + len + message )
String cardanoMessageDigest(String message) {
  final messageBytes = utf8.encode(message);
  final prefix = utf8.encode('\x19Cardano Signed Message:\n');
  final lengthStr = utf8.encode('${messageBytes.length}');
  final toHash = concatBytes([
    Uint8List.fromList(prefix),
    Uint8List.fromList(lengthStr),
    Uint8List.fromList(messageBytes),
  ]);
  final digest = hashlib.blake2b256.convert(toHash).bytes;
  return bytesToHex(Uint8List.fromList(digest));
}

// ── Blockfrost fetchers ─────────────────────────────────────────────

Future<List<dynamic>> _fetchUtxos(String addr) async {
  final res = await http.get(
    Uri.parse('$_blockfrostBase/addresses/$addr/utxos'),
    headers: _blockfrostHeaders(),
  );
  if (res.statusCode == 404) return [];
  if (res.statusCode != 200) throw Exception('Blockfrost UTXOs error: ${res.statusCode}');
  return json.decode(res.body);
}

Future<Map<String, dynamic>> _fetchProtocolParams() async {
  final res = await http.get(
    Uri.parse('$_blockfrostBase/epochs/latest/parameters'),
    headers: _blockfrostHeaders(),
  );
  if (res.statusCode != 200) throw Exception('Blockfrost params error: ${res.statusCode}');
  return json.decode(res.body);
}

Future<int> _fetchLatestSlot() async {
  final res = await http.get(
    Uri.parse('$_blockfrostBase/blocks/latest'),
    headers: _blockfrostHeaders(),
  );
  if (res.statusCode != 200) throw Exception('Blockfrost blocks error: ${res.statusCode}');
  final data = json.decode(res.body);
  return data['slot'] as int;
}

// ── Helpers ─────────────────────────────────────────────────────────

BigInt _calculateFee(int txSizeBytes, Map<String, dynamic> params) {
  return BigInt.from(params['min_fee_a']) * BigInt.from(txSizeBytes) +
      BigInt.from(params['min_fee_b']);
}

int _estimateTxSize(int numInputs, int numOutputs) {
  return 10 + numInputs * 44 + numOutputs * 43 + 10 + 110;
}

Uint8List _addressToBytes(String bech32Addr) {
  final codec = Bech32Codec();
  final decoded = codec.decode(bech32Addr, 108);
  final data = _convertBitsReverse(decoded.data, 5, 8, false);
  return Uint8List.fromList(data);
}

List<int> _convertBitsReverse(List<int> data, int fromBits, int toBits, bool pad) {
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
  if (pad && bits > 0) {
    result.add((acc << (toBits - bits)) & maxv);
  }
  return result;
}

Uint8List _buildTxBodyCbor({
  required List<Map<String, dynamic>> inputs,
  required List<Map<String, dynamic>> outputs,
  required BigInt fee,
  required int ttl,
}) {
  final encodedInputs = _cborTag258(_cborArray(
    inputs
        .map((inp) => _cborArray(
            [_cborBytes(inp['txHash'] as Uint8List), _cborUint(inp['index'] as int)]))
        .toList(),
  ));

  final encodedOutputs = _cborArray(
    outputs
        .map((out) => _cborArray([
              _cborBytes(out['address'] as Uint8List),
              _cborUint((out['lovelace'] as BigInt).toInt()),
            ]))
        .toList(),
  );

  return _cborMap([
    [_cborUint(0), encodedInputs],
    [_cborUint(1), encodedOutputs],
    [_cborUint(2), _cborUint(fee.toInt())],
    [_cborUint(3), _cborUint(ttl)],
  ]);
}

// ── Transfer ────────────────────────────────────────────────────────

Future<String> sendCardanoTransfer({
  required String recipient,
  required double amountAda,
  required String cardanoAddress,
  required String solanaAddress,
  required SignWithSolana signFn,
}) async {
  // Validate recipient
  try {
    final codec = Bech32Codec();
    final decoded = codec.decode(recipient, 108);
    if (!decoded.hrp.startsWith('addr')) {
      throw Exception("Invalid recipient address: must start with 'addr'");
    }
  } catch (e) {
    if (e is Exception && e.toString().contains('Invalid recipient')) rethrow;
    throw Exception('Invalid recipient address: not valid bech32');
  }

  final amountLovelace = parseAmount(amountAda, 6);

  // Fetch UTXOs, protocol params, and latest slot in parallel
  final results = await Future.wait([
    _fetchUtxos(cardanoAddress),
    _fetchProtocolParams(),
    _fetchLatestSlot(),
  ]);

  final utxos = results[0] as List<dynamic>;
  final params = results[1] as Map<String, dynamic>;
  final currentSlot = results[2] as int;

  if (utxos.isEmpty) throw Exception('No UTXOs found for this address');

  final ttl = currentSlot + 7200;
  final senderBytes = _addressToBytes(cardanoAddress);
  final recipientBytes = _addressToBytes(recipient);

  // First pass: estimate fee
  final estimatedFee = _calculateFee(_estimateTxSize(1, 2), params);

  // Select UTXOs
  final selected = <Map<String, dynamic>>[];
  var totalLovelace = BigInt.zero;
  for (final utxo in utxos) {
    selected.add(utxo as Map<String, dynamic>);
    final lovelace = (utxo['amount'] as List).cast<Map<String, dynamic>>().firstWhere(
          (a) => a['unit'] == 'lovelace',
          orElse: () => {},
        );
    if (lovelace.isNotEmpty) totalLovelace += BigInt.parse(lovelace['quantity']);
    if (totalLovelace >= amountLovelace + estimatedFee) break;
  }
  if (totalLovelace < amountLovelace + estimatedFee) {
    throw Exception('Insufficient balance');
  }

  final inputs = selected
      .map((u) => {
            'txHash': hexToBytes(u['tx_hash']),
            'index': u['output_index'],
          })
      .toList();

  Uint8List buildTx(BigInt fee) {
    final change = totalLovelace - amountLovelace - fee;
    final outputs = <Map<String, dynamic>>[
      {'address': recipientBytes, 'lovelace': amountLovelace},
    ];
    if (change >= BigInt.from(1000000)) {
      outputs.add({'address': senderBytes, 'lovelace': change});
    }
    return _buildTxBodyCbor(inputs: inputs, outputs: outputs, fee: fee, ttl: ttl);
  }

  var txBody = buildTx(estimatedFee);

  // Second pass: recalculate fee
  final actualFee = _calculateFee(txBody.length + 110, params);
  if (actualFee != estimatedFee) {
    final change = totalLovelace - amountLovelace - actualFee;
    if (change < BigInt.zero) {
      throw Exception('Insufficient balance after fee');
    }
    txBody = buildTx(actualFee);
  }

  // Hash the tx body (blake2b-256)
  final txBodyHash = hashlib.blake2b256.convert(txBody).bytes;
  final hexHash = bytesToHex(Uint8List.fromList(txBodyHash));

  // Sign via Ed25519 signFn
  final signResult = await signFn(hexHash);
  final sigBytes = decodeSig(signResult);

  // Build witness
  final pubkey = solanaAddressToPubkey(solanaAddress);
  final witnessCbor = _cborMap([
    [
      _cborUint(0),
      _cborTag258(_cborArray([_cborArray([_cborBytes(pubkey), _cborBytes(sigBytes)])])),
    ],
  ]);

  // Assemble full transaction: [body, witness, true, null]
  final fullTx = _cborArray([txBody, witnessCbor, _cborTrue, _cborNull]);

  // Submit
  final submitRes = await http.post(
    Uri.parse('$_blockfrostBase/tx/submit'),
    headers: {
      'Content-Type': 'application/cbor',
      ..._blockfrostHeaders(),
    },
    body: fullTx,
  );

  if (submitRes.statusCode != 200) {
    throw Exception('Tx submission failed (${submitRes.statusCode}): ${submitRes.body}');
  }

  return json.decode(submitRes.body);
}
