/// Dynamic Flutter SDK integration.
///
/// This file documents how to initialize the Dynamic SDK and wire the signing
/// callbacks used by all derived chains.
///
/// The three signing functions are:
///
/// 1. signWithEvm(Uint8List digest) — calls sdk.wallets.signRawMessage()
///    Used by: Tron, Cosmos, Osmosis, Ripple (all secp256k1-derived chains)
///
/// 2. signWithSolana(String hexDigest) — calls solana signer.signMessage()
///    Used by: NEAR, Cardano, Aptos, Mavryk (all Ed25519-derived chains)
///
/// 3. signEip191(String message) — calls sdk.wallets.signMessage()
///    Used only once at startup for public key recovery
///
/// Example SDK initialization:
///
/// ```dart
/// import 'package:dynamic_sdk/dynamic_sdk.dart';
/// import 'package:dynamic_sdk_web3dart/dynamic_sdk_web3dart.dart';
/// import 'package:dynamic_sdk_solana/dynamic_sdk_solana.dart';
///
/// final sdk = DynamicSdk(
///   environmentId: 'a97642d3-3eab-457e-ad75-a95664c12102',
///   appName: 'Flutter Multichain Demo',
/// );
///
/// // Get wallets after authentication
/// final evmWallet = sdk.wallets.userWallets.firstWhere((w) => w.chain == 'EVM');
/// final solWallet = sdk.wallets.userWallets.firstWhere((w) => w.chain == 'SOL');
///
/// // Wire the signing functions:
/// Future<String> signWithEvm(Uint8List digest) =>
///     sdk.wallets.signRawMessage(wallet: evmWallet, rawMessage: digest);
///
/// Future<String> signWithSolana(String hexDigest) =>
///     sdk.solana.createSigner(wallet: solWallet).signMessage(message: hexDigest);
///
/// Future<String> signEip191(String message) async {
///   final result = await sdk.wallets.signMessage(wallet: evmWallet, message: message);
///   return result.signedMessage;
/// }
/// ```
library;
