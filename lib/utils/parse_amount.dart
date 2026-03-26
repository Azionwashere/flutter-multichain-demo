/// Parse a human-readable decimal amount into its smallest unit as a BigInt.
/// E.g. parseAmount(1.5, 6) → 1500000
BigInt parseAmount(num amount, int decimals) {
  final parts = amount.toString().split('.');
  final whole = parts[0];
  final frac = parts.length > 1 ? parts[1] : '';
  final paddedFrac = frac.padRight(decimals, '0').substring(0, decimals);
  return BigInt.parse(whole + paddedFrac);
}
