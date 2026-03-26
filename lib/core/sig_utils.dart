/// secp256k1 curve order
final BigInt secp256k1N = BigInt.parse(
    'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141',
    radix: 16);

/// Half the curve order — signatures with s > halfN are non-canonical
final BigInt secp256k1HalfN = secp256k1N >> 1;

/// If s > halfN, replace it with N - s (low-S normalization).
/// Required by Cosmos SDK and XRP Ledger for canonical signatures.
BigInt normalizeLowS(BigInt s) {
  return s > secp256k1HalfN ? secp256k1N - s : s;
}
