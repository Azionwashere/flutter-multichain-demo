import 'dart:typed_data';
import 'package:pointycastle/pointycastle.dart';
import 'package:pointycastle/ecc/curves/secp256k1.dart';
import 'package:pointycastle/ecc/ecc_fp.dart' as fp;
import '../utils/bytes.dart';
import 'signer.dart';

/// Recover the compressed secp256k1 public key from an EVM wallet by signing
/// a deterministic message and using ecrecover.
///
/// Returns the 33-byte compressed public key.
Future<Uint8List> recoverEvmPublicKey({
  required String recoveryMessage,
  required SignEip191 signEip191,
  required String evmAddress,
}) async {
  final signature = await signEip191(recoveryMessage);

  // EIP-191: the wallet signs keccak256("\x19Ethereum Signed Message:\n" + len + message)
  final prefix = '\x19Ethereum Signed Message:\n${recoveryMessage.length}';
  final prefixBytes = Uint8List.fromList(prefix.codeUnits);
  final messageBytes = Uint8List.fromList(recoveryMessage.codeUnits);
  final combined = concatBytes([prefixBytes, messageBytes]);

  final keccak = Digest('Keccak/256');
  final msgHash = keccak.process(combined);

  final sigBytes = hexToBytes(strip0x(signature));
  final r = BigInt.parse(bytesToHex(sigBytes.sublist(0, 32)), radix: 16);
  final s = BigInt.parse(bytesToHex(sigBytes.sublist(32, 64)), radix: 16);
  var v = sigBytes[64];
  if (v >= 27) v -= 27;

  // Recover public key
  final recovered = _ecRecover(msgHash, r, s, v);
  if (recovered == null) {
    throw Exception('Public key recovery failed');
  }

  // Validate against EVM address
  final uncompressedBytes = _encodePublicKey(recovered, compressed: false);
  final addressHash = keccak.process(Uint8List.fromList(uncompressedBytes.sublist(1)));
  final derivedAddress = '0x${bytesToHex(addressHash.sublist(12))}';

  if (derivedAddress.toLowerCase() != evmAddress.toLowerCase()) {
    throw Exception('Public key recovery validation failed');
  }

  return Uint8List.fromList(_encodePublicKey(recovered, compressed: true));
}

/// Encode an EC public key point as bytes.
Uint8List _encodePublicKey(ECPoint point, {required bool compressed}) {
  if (compressed) {
    final xBytes = _bigIntToBytes(point.x!.toBigInteger()!, 32);
    final prefix = point.y!.toBigInteger()!.isOdd ? 0x03 : 0x02;
    return Uint8List.fromList([prefix, ...xBytes]);
  } else {
    final xBytes = _bigIntToBytes(point.x!.toBigInteger()!, 32);
    final yBytes = _bigIntToBytes(point.y!.toBigInteger()!, 32);
    return Uint8List.fromList([0x04, ...xBytes, ...yBytes]);
  }
}

Uint8List _bigIntToBytes(BigInt n, int length) {
  final hex = n.toRadixString(16).padLeft(length * 2, '0');
  return hexToBytes(hex);
}

/// Recover the public key from an ECDSA signature.
ECPoint? _ecRecover(Uint8List msgHash, BigInt r, BigInt s, int v) {
  final params = ECCurve_secp256k1();
  final n = params.n;
  final G = params.G;
  final fpCurve = params.curve as fp.ECCurve;
  final p = fpCurve.q!;

  // Calculate the recovery point R
  final x = r + BigInt.from(v ~/ 2) * n;
  if (x >= p) return null;

  // Compute y from x
  final R = _decompressPoint(x, v % 2 == 1, fpCurve, p);
  if (R == null) return null;

  // Verify nR = O
  final nR = R * n;
  if (nR != null && !nR.isInfinity) return null;

  final e = BigInt.parse(bytesToHex(msgHash), radix: 16);
  final rInv = r.modInverse(n);

  // Q = r^-1 * (sR - eG)
  final sR = R * s;
  final eG = G * e;
  if (sR == null || eG == null) return null;

  final negEG = fpCurve.createPoint(
    eG.x!.toBigInteger()!,
    (p - eG.y!.toBigInteger()!) % p,
  );

  final candidate = (sR + negEG)! * rInv;
  return candidate;
}

ECPoint? _decompressPoint(BigInt x, bool yOdd, fp.ECCurve curve, BigInt p) {
  try {
    // y^2 = x^3 + ax + b
    final a = curve.a!.toBigInteger()!;
    final b = curve.b!.toBigInteger()!;
    final y2 = (x.modPow(BigInt.from(3), p) + a * x + b) % p;
    final y = y2.modPow((p + BigInt.one) >> 2, p);

    final actualYOdd = y.isOdd;
    final finalY = (actualYOdd == yOdd) ? y : p - y;
    return curve.createPoint(x, finalY);
  } catch (_) {
    return null;
  }
}
