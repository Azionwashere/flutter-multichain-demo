# Flutter Multichain Demo

Multichain embedded wallet demo using [Dynamic](https://dynamic.xyz) Flutter SDK. Supports 11 blockchains through two signing primitives: `signRawMessage` (EVM/secp256k1) and `signMessage` (Solana/Ed25519).

## Supported Chains

| Chain | Curve | Derived From | Operations |
|-------|-------|-------------|------------|
| Ethereum | secp256k1 | Native | Balance, sign, transfer |
| Solana | Ed25519 | Native | Balance, sign, transfer |
| Tron | secp256k1 | EVM wallet | Balance, sign, transfer |
| NEAR | Ed25519 | Solana wallet | Balance, sign, transfer |
| Cosmos | secp256k1 | EVM wallet | Balance, sign, transfer |
| Osmosis | secp256k1 | EVM wallet | Balance, sign, transfer |
| Ripple (XRP) | secp256k1 | EVM wallet | Balance, sign, transfer |
| Starknet | Stark curve | EVM wallet | Balance (transfer WIP) |
| Cardano | Ed25519 | Solana wallet | Balance, sign, transfer |
| Aptos | Ed25519 | Solana wallet | Balance, sign, transfer |
| Mavryk | Ed25519 | Solana wallet | Balance, sign, transfer |

## Architecture

All derived chains funnel through **two signing functions** — no signing logic in chain files:

```dart
// secp256k1 chains: Tron, Cosmos, Osmosis, Ripple, Starknet
signWithEvm(Uint8List digest) → sdk.wallets.signRawMessage(wallet: evmWallet, rawMessage: digest)

// Ed25519 chains: NEAR, Cardano, Aptos, Mavryk
signWithSolana(String hexDigest) → sdk.solana.createSigner(wallet: solWallet).signMessage(hexDigest)
```

Chain files only handle address encoding, transaction serialization, digest preparation, and RPC calls.

## Setup

1. Install [Flutter](https://flutter.dev/docs/get-started/install)
2. Clone and install dependencies:
   ```bash
   git clone <repo-url>
   cd flutter_multichain_demo
   flutter pub get
   ```
3. Wire the Dynamic Flutter SDK — replace the three placeholder functions in `lib/screens/dashboard_screen.dart` with actual SDK calls
4. Run:
   ```bash
   flutter run
   ```

## Project Structure

```
lib/
  core/
    signer.dart              # SignWithEvm + SignWithSolana type definitions
    dynamic_client.dart      # SDK wiring documentation
    pubkey_recovery.dart     # One-time secp256k1 pubkey recovery
    sig_utils.dart           # Low-S normalization (Cosmos, XRP)
  chains/
    tron.dart                # Address + TronGrid RPC + keccak256 digest
    near.dart                # Address + Borsh serialization + NEAR RPC
    cosmos.dart              # Bech32 address + Protobuf tx + LCD REST
    ripple.dart              # Ripple Base58 + binary tx + DER sigs
    starknet.dart            # Stark key derivation (WIP)
    cardano.dart             # Bech32 address + CBOR tx + Blockfrost
    aptos.dart               # SHA3-256 address + BCS tx + REST API
    mavryk.dart              # Base58check address + forge tx + RPC
  utils/
    bytes.dart               # Hex/bytes conversion helpers
    ed25519_utils.dart       # Solana address to pubkey, sig decoding
    parse_amount.dart        # Decimal to smallest-unit conversion
  state/
    wallet_provider.dart     # ChangeNotifier with all wallet state
  screens/
    login_screen.dart        # Email OTP authentication
    dashboard_screen.dart    # Tab navigation wiring all chains
  widgets/
    chain_card.dart          # Reusable: address, balance, sign, transfer
```

## Environment

Set your Dynamic environment ID in `lib/core/dynamic_client.dart`.

## References

- [Dynamic Flutter SDK Docs](https://www.dynamic.xyz/docs/flutter/wallets/evm/message-signing#sign-a-raw-message)
- [Web chains-examples](https://github.com/dynamic-labs/chains-examples)
- [RN multichain demo](https://github.com/Azionwashere/rn-multichain-demo)
