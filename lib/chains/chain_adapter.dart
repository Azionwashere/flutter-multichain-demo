/// Abstract interface for chain-specific operations.
///
/// Key principle: signing is NEVER done here. The adapter only handles
/// address encoding, digest preparation, tx serialization, and RPC calls.
/// The dashboard calls signWithEvm(adapter.prepareMessageDigest(msg)) or
/// signWithSolana(adapter.prepareMessageDigest(msg)).
abstract class ChainAdapter {
  /// Chain display name (e.g., "Tron", "NEAR")
  String get chainName;

  /// Native token symbol (e.g., "TRX", "NEAR")
  String get symbol;

  /// Curve type: "secp256k1" or "ed25519" or "stark"
  String get curveType;

  /// Whether this chain is derived from a base wallet
  bool get isDerived;

  /// Testnet explorer URL prefix for transaction hashes
  String get explorerTxUrl;
}
