import 'package:flutter/foundation.dart';
import '../chains/tron.dart' as tron;
import '../chains/near.dart' as near;
import '../chains/cosmos.dart' as cosmos;
import '../chains/ripple.dart' as ripple;
import '../chains/cardano.dart' as cardano;
import '../chains/aptos.dart' as aptos;
import '../chains/mavryk.dart' as mavryk;
import '../core/signer.dart';

/// Holds all wallet state: base wallets, cached pubkey, derived addresses.
class WalletProvider extends ChangeNotifier {
  // Base wallet addresses (from Dynamic SDK)
  String? evmAddress;
  String? solAddress;

  // Cached compressed secp256k1 pubkey (recovered once at login)
  Uint8List? compressedEvmPubkey;

  // Derived addresses
  String? tronAddress;
  String? nearAddress;
  String? cosmosAddress;
  String? cosmosPublicKey;
  String? osmosisAddress;
  String? osmosisPublicKey;
  String? xrpAddress;
  String? xrpPublicKey;
  String? starknetAddress;
  String? starknetPublicKey;
  String? starknetPrivateKey;
  String? cardanoAddress;
  String? aptosAddress;
  String? mavrykAddress;

  // Loading state
  bool isLoading = true;
  String loadingStatus = 'Setting up wallets...';
  String? error;

  /// Initialize all derived addresses from base EVM and Solana wallets.
  Future<void> initWallets({
    required String evmAddr,
    required String solAddr,
    required SignEip191 signEip191,
  }) async {
    try {
      isLoading = true;
      error = null;
      notifyListeners();

      evmAddress = evmAddr;
      solAddress = solAddr;

      // Derive simple addresses first (no async needed)
      loadingStatus = 'Deriving addresses...';
      notifyListeners();

      tronAddress = tron.deriveTronAddress(evmAddr);
      nearAddress = near.deriveNearAddress(solAddr);
      cardanoAddress = cardano.deriveCardanoAddress(solAddr);
      aptosAddress = aptos.deriveAptosAddress(solAddr);
      mavrykAddress = mavryk.deriveMavrykAddress(solAddr);

      notifyListeners();

      // Derive Cosmos/Osmosis addresses (does key recovery internally)
      loadingStatus = 'Recovering public key...';
      notifyListeners();

      final cosmosAddrs = await cosmos.deriveCosmosAddresses(
        [cosmos.cosmosHub, cosmos.osmosisConfig],
        signEip191: signEip191,
        evmAddress: evmAddr,
      );

      cosmosAddress = cosmosAddrs[cosmos.cosmosHub.id]?['address'];
      cosmosPublicKey = cosmosAddrs[cosmos.cosmosHub.id]?['publicKey'];
      osmosisAddress = cosmosAddrs[cosmos.osmosisConfig.id]?['address'];
      osmosisPublicKey = cosmosAddrs[cosmos.osmosisConfig.id]?['publicKey'];

      // Cache the compressed pubkey for other secp256k1 chains
      if (cosmosPublicKey != null) {
        compressedEvmPubkey = Uint8List.fromList(
          List.generate(33, (i) => int.parse(
            cosmosPublicKey!.substring(i * 2, i * 2 + 2), radix: 16)),
        );
      }

      // Derive XRP address
      loadingStatus = 'Deriving XRP address...';
      notifyListeners();

      if (compressedEvmPubkey != null) {
        xrpAddress = ripple.xrpAddressFromPubkey(compressedEvmPubkey!);
        xrpPublicKey = cosmosPublicKey;
      }

      // Derive Starknet address
      loadingStatus = 'Deriving Starknet address...';
      notifyListeners();

      // TODO: Starknet address derivation requires Dart Stark curve package
      // starknetAddress = ...

      notifyListeners();
    } catch (e) {
      error = e.toString();
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }
}
