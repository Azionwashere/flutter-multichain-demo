import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/wallet_provider.dart';
import '../widgets/chain_card.dart';
// Chain imports — only for digest/balance/transfer, NOT for signing
import '../chains/tron.dart' as tron;
import '../chains/near.dart' as near;
import '../chains/cosmos.dart' as cosmos;
import '../chains/ripple.dart' as ripple;
import '../chains/starknet.dart' as starknet;
import '../chains/cardano.dart' as cardano;
import '../chains/aptos.dart' as aptos;
import '../chains/mavryk.dart' as mavryk;
import '../utils/bytes.dart';

class DashboardScreen extends StatefulWidget {
  final VoidCallback onLogout;
  const DashboardScreen({super.key, required this.onLogout});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Tab definitions
  static const _tabs = [
    _TabDef('ETH', 'Ethereum', 'ECDSA'),
    _TabDef('TRX', 'Tron', 'ECDSA'),
    _TabDef('ATOM', 'Cosmos', 'ECDSA'),
    _TabDef('OSMO', 'Osmosis', 'ECDSA'),
    _TabDef('XRP', 'Ripple', 'ECDSA'),
    _TabDef('STRK', 'Starknet', 'Stark'),
    _TabDef('SOL', 'Solana', 'Ed25519'),
    _TabDef('NEAR', 'NEAR', 'Ed25519'),
    _TabDef('ADA', 'Cardano', 'Ed25519'),
    _TabDef('APT', 'Aptos', 'Ed25519'),
    _TabDef('MAV', 'Mavryk', 'Ed25519'),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabs.length, vsync: this);
  }

  // ── Signing callbacks ───────────────────────────────────────────────
  // These are the ONLY two signing functions. All chains use one of these.

  /// Sign raw 32-byte digest with EVM wallet (secp256k1).
  /// TODO: Wire to sdk.wallets.signRawMessage(wallet: evmWallet, rawMessage: digest)
  Future<String> _signWithEvm(Uint8List digest) async {
    // Placeholder — replace with actual Dynamic Flutter SDK call
    throw UnimplementedError(
        'Wire to sdk.wallets.signRawMessage(wallet: evmWallet, rawMessage: digest)');
  }

  /// Sign hex digest string with Solana wallet (Ed25519).
  /// TODO: Wire to sdk.solana.createSigner(wallet: solWallet).signMessage(hexDigest)
  Future<String> _signWithSolana(String hexDigest) async {
    // Placeholder — replace with actual Dynamic Flutter SDK call
    throw UnimplementedError(
        'Wire to sdk.solana.createSigner(wallet: solWallet).signMessage(hexDigest)');
  }

  /// Sign EIP-191 message (standard Ethereum signMessage).
  /// TODO: Wire to sdk.wallets.signMessage(wallet: evmWallet, message: msg)
  Future<String> _signEip191(String message) async {
    // Placeholder — replace with actual Dynamic Flutter SDK call
    throw UnimplementedError(
        'Wire to sdk.wallets.signMessage(wallet: evmWallet, message: message)');
  }

  // ── Build chain cards ───────────────────────────────────────────────

  Widget _buildTabContent(int index, WalletProvider wallet) {
    switch (index) {
      case 0: // Ethereum — native SDK
        return ChainCard(
          chainName: 'Ethereum',
          symbol: 'ETH',
          curve: 'secp256k1',
          address: wallet.evmAddress ?? '',
          explorerTxUrl: 'https://sepolia.etherscan.io/tx/',
          getBalance: () async => '0', // TODO: sdk.wallets.getBalance
          signMessage: (msg) async => '', // TODO: sdk.wallets.signMessage
          sendTransfer: (to, amount) async => '', // TODO: sdk.evm.sendTransaction
        );

      case 1: // Tron — secp256k1 derived
        return ChainCard(
          chainName: 'Tron',
          symbol: 'TRX',
          curve: 'secp256k1 (derived from EVM)',
          address: wallet.tronAddress ?? '',
          explorerTxUrl: 'https://nile.tronscan.org/#/transaction/',
          getBalance: () => tron.getTronBalance(wallet.tronAddress!),
          signMessage: (msg) async {
            final digest = hexToBytes(tron.tronMessageDigest(msg));
            return _signWithEvm(digest);
          },
          verifySignature: (msg, sig) async =>
              'Recovered: ${tron.verifyTronSignature(msg, sig)}',
          sendTransfer: (to, amount) => tron.sendTronTransfer(
            to: to,
            amountTrx: amount,
            fromTronAddress: wallet.tronAddress!,
            signRaw: _signWithEvm,
          ),
        );

      case 2: // Cosmos — secp256k1 derived
        return ChainCard(
          chainName: 'Cosmos',
          symbol: 'ATOM',
          curve: 'secp256k1 (derived from EVM)',
          address: wallet.cosmosAddress ?? '',
          explorerTxUrl: 'https://mintscan.io/cosmos-testnet/tx/',
          getBalance: () => cosmos.getCosmosBalance(wallet.cosmosAddress!),
          signMessage: (msg) async {
            final digest = hexToBytes(cosmos.cosmosMessageDigest(msg));
            return _signWithEvm(digest);
          },
          sendTransfer: wallet.compressedEvmPubkey != null
              ? (to, amount) => cosmos.sendCosmosTransfer(
                    to: to,
                    amount: amount,
                    fromAddress: wallet.cosmosAddress!,
                    compressedPubkey: wallet.compressedEvmPubkey!,
                    signRaw: _signWithEvm,
                  )
              : null,
        );

      case 3: // Osmosis — secp256k1 derived
        return ChainCard(
          chainName: 'Osmosis',
          symbol: 'OSMO',
          curve: 'secp256k1 (derived from EVM)',
          address: wallet.osmosisAddress ?? '',
          explorerTxUrl: 'https://mintscan.io/osmosis-testnet/tx/',
          getBalance: () => cosmos.getCosmosBalance(
              wallet.osmosisAddress!, config: cosmos.osmosisConfig),
          signMessage: (msg) async {
            final digest = hexToBytes(
                cosmos.cosmosMessageDigest(msg, config: cosmos.osmosisConfig));
            return _signWithEvm(digest);
          },
          sendTransfer: wallet.compressedEvmPubkey != null
              ? (to, amount) => cosmos.sendCosmosTransfer(
                    to: to,
                    amount: amount,
                    fromAddress: wallet.osmosisAddress!,
                    compressedPubkey: wallet.compressedEvmPubkey!,
                    signRaw: _signWithEvm,
                    config: cosmos.osmosisConfig,
                  )
              : null,
        );

      case 4: // Ripple — secp256k1 derived
        return ChainCard(
          chainName: 'Ripple',
          symbol: 'XRP',
          curve: 'secp256k1 (derived from EVM)',
          address: wallet.xrpAddress ?? '',
          explorerTxUrl: 'https://testnet.xrpl.org/transactions/',
          getBalance: () => ripple.getXrpBalance(wallet.xrpAddress!),
          signMessage: (msg) async {
            final digest = hexToBytes(ripple.xrpMessageDigest(msg));
            return _signWithEvm(digest);
          },
          sendTransfer: wallet.compressedEvmPubkey != null
              ? (to, amount) => ripple.sendXrpTransfer(
                    to: to,
                    amount: amount,
                    xrpAddress: wallet.xrpAddress!,
                    compressedPubkey: wallet.compressedEvmPubkey!,
                    signRaw: _signWithEvm,
                  )
              : null,
        );

      case 5: // Starknet — Stark curve derived
        return ChainCard(
          chainName: 'Starknet',
          symbol: 'STRK',
          curve: 'Stark (derived from EVM)',
          address: wallet.starknetAddress ?? 'Pending...',
          explorerTxUrl: 'https://sepolia.starkscan.co/tx/',
          getBalance: () => wallet.starknetAddress != null
              ? starknet.getStarknetBalance(wallet.starknetAddress!)
              : Future.value('0'),
          signMessage: (msg) async {
            if (wallet.starknetPrivateKey == null) {
              throw Exception('Starknet not initialized');
            }
            return starknet.signStarknetMessage(msg, wallet.starknetPrivateKey!);
          },
          sendTransfer: wallet.starknetPrivateKey != null
              ? (to, amount) => starknet.sendStarknetTransfer(
                    to: to,
                    amount: amount,
                    address: wallet.starknetAddress!,
                    privateKey: wallet.starknetPrivateKey!,
                  )
              : null,
        );

      case 6: // Solana — native SDK
        return ChainCard(
          chainName: 'Solana',
          symbol: 'SOL',
          curve: 'Ed25519',
          address: wallet.solAddress ?? '',
          explorerTxUrl: 'https://explorer.solana.com/tx/?cluster=devnet&tx=',
          getBalance: () async => '0', // TODO: sdk.wallets.getBalance
          signMessage: (msg) async => '', // TODO: sdk.wallets.signMessage
          sendTransfer: (to, amount) async => '', // TODO: sdk.solana.signAndSendTransaction
        );

      case 7: // NEAR — Ed25519 derived
        return ChainCard(
          chainName: 'NEAR',
          symbol: 'NEAR',
          curve: 'Ed25519 (derived from Solana)',
          address: wallet.nearAddress ?? '',
          explorerTxUrl: 'https://testnet.nearblocks.io/txns/',
          getBalance: () => near.getNearBalance(wallet.nearAddress!),
          signMessage: (msg) {
            final hexDigest = near.nearMessageDigest(msg);
            return _signWithSolana(hexDigest);
          },
          sendTransfer: (to, amount) => near.sendNearTransfer(
            recipient: to,
            amountNear: amount,
            nearAddress: wallet.nearAddress!,
            solanaAddress: wallet.solAddress!,
            signFn: _signWithSolana,
          ),
        );

      case 8: // Cardano — Ed25519 derived
        return ChainCard(
          chainName: 'Cardano',
          symbol: 'ADA',
          curve: 'Ed25519 (derived from Solana)',
          address: wallet.cardanoAddress ?? '',
          explorerTxUrl: 'https://preprod.cardanoscan.io/transaction/',
          getBalance: () => cardano.getCardanoBalance(wallet.cardanoAddress!),
          signMessage: (msg) {
            final hexDigest = cardano.cardanoMessageDigest(msg);
            return _signWithSolana(hexDigest);
          },
          sendTransfer: (to, amount) => cardano.sendCardanoTransfer(
            recipient: to,
            amountAda: amount,
            cardanoAddress: wallet.cardanoAddress!,
            solanaAddress: wallet.solAddress!,
            signFn: _signWithSolana,
          ),
        );

      case 9: // Aptos — Ed25519 derived
        return ChainCard(
          chainName: 'Aptos',
          symbol: 'APT',
          curve: 'Ed25519 (derived from Solana)',
          address: wallet.aptosAddress ?? '',
          explorerTxUrl: 'https://explorer.aptoslabs.com/txn/?network=testnet&txn=',
          getBalance: () => aptos.getAptosBalance(wallet.aptosAddress!),
          signMessage: (msg) {
            final hexDigest = aptos.aptosMessageDigest(msg);
            return _signWithSolana(hexDigest);
          },
          sendTransfer: (to, amount) => aptos.sendAptosTransfer(
            recipient: to,
            amountApt: amount,
            aptosAddress: wallet.aptosAddress!,
            solanaAddress: wallet.solAddress!,
            signFn: _signWithSolana,
          ),
        );

      case 10: // Mavryk — Ed25519 derived
        return ChainCard(
          chainName: 'Mavryk',
          symbol: 'MAV',
          curve: 'Ed25519 (derived from Solana)',
          address: wallet.mavrykAddress ?? '',
          explorerTxUrl: 'https://atlasnet.mavryk.network/',
          getBalance: () => mavryk.getMavrykBalance(wallet.mavrykAddress!),
          signMessage: (msg) {
            final hexDigest = mavryk.mavrykMessageDigest(msg);
            return _signWithSolana(hexDigest);
          },
          sendTransfer: (to, amount) => mavryk.sendMavrykTransfer(
            to: to,
            amount: amount,
            address: wallet.mavrykAddress!,
            solanaAddress: wallet.solAddress!,
            signFn: _signWithSolana,
          ),
        );

      default:
        return const Center(child: Text('Unknown chain'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final wallet = context.watch<WalletProvider>();

    if (wallet.isLoading) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircularProgressIndicator(color: Color(0xFF4A4AF0)),
              const SizedBox(height: 16),
              Text(wallet.loadingStatus,
                  style: const TextStyle(color: Colors.grey)),
            ],
          ),
        ),
      );
    }

    if (wallet.error != null) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Error: ${wallet.error}',
                  style: const TextStyle(color: Colors.redAccent),
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => wallet.initWallets(
                  evmAddr: wallet.evmAddress ?? '',
                  solAddr: wallet.solAddress ?? '',
                  signEip191: _signEip191,
                ),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Multichain',
            style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          TextButton(
            onPressed: widget.onLogout,
            child: const Text('Logout',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          indicatorColor: const Color(0xFF4A4AF0),
          tabs: _tabs.map((t) => Tab(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(t.symbol,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w600)),
                Text(t.curve,
                    style: const TextStyle(fontSize: 8, color: Colors.grey)),
              ],
            ),
          )).toList(),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: List.generate(
          _tabs.length,
          (i) => _buildTabContent(i, wallet),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }
}

class _TabDef {
  final String symbol;
  final String name;
  final String curve;
  const _TabDef(this.symbol, this.name, this.curve);
}
