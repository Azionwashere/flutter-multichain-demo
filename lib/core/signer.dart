import 'dart:typed_data';

/// Callback type for signing a raw 32-byte digest with the EVM wallet.
/// Used by ALL secp256k1-derived chains (Tron, Cosmos, Osmosis, Ripple, Starknet).
///
/// In the actual Flutter app, this wraps:
///   sdk.wallets.signRawMessage(wallet: evmWallet, rawMessage: digest)
typedef SignWithEvm = Future<String> Function(Uint8List digest);

/// Callback type for signing a hex digest string with the Solana wallet.
/// Used by ALL Ed25519-derived chains (NEAR, Cardano, Aptos, Mavryk).
///
/// In the actual Flutter app, this wraps:
///   sdk.solana.createSigner(wallet: solWallet).signMessage(hexDigest)
typedef SignWithSolana = Future<String> Function(String hexDigest);

/// Callback type for signing an EIP-191 prefixed message (standard Ethereum signMessage).
/// Used only for public key recovery at startup.
typedef SignEip191 = Future<String> Function(String message);
