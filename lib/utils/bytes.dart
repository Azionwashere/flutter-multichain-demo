import 'dart:typed_data';

String strip0x(String hex) {
  return hex.startsWith('0x') ? hex.substring(2) : hex;
}

String bytesToHex(Uint8List bytes) {
  return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

Uint8List hexToBytes(String hex) {
  final clean = strip0x(hex);
  final bytes = Uint8List(clean.length ~/ 2);
  for (var i = 0; i < clean.length; i += 2) {
    bytes[i ~/ 2] = int.parse(clean.substring(i, i + 2), radix: 16);
  }
  return bytes;
}

Uint8List concatBytes(List<Uint8List> arrays) {
  final totalLen = arrays.fold<int>(0, (s, a) => s + a.length);
  final result = Uint8List(totalLen);
  var offset = 0;
  for (final arr in arrays) {
    result.setAll(offset, arr);
    offset += arr.length;
  }
  return result;
}
