import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Reusable card widget for chain interactions: address, balance, sign, transfer.
class ChainCard extends StatefulWidget {
  final String chainName;
  final String symbol;
  final String curve;
  final String address;
  final String explorerTxUrl;
  final Future<String> Function() getBalance;
  final Future<String> Function(String message) signMessage;
  final Future<String> Function(String message, String signature)? verifySignature;
  final Future<String> Function(String to, double amount)? sendTransfer;

  const ChainCard({
    super.key,
    required this.chainName,
    required this.symbol,
    required this.curve,
    required this.address,
    required this.explorerTxUrl,
    required this.getBalance,
    required this.signMessage,
    this.verifySignature,
    this.sendTransfer,
  });

  @override
  State<ChainCard> createState() => _ChainCardState();
}

class _ChainCardState extends State<ChainCard> {
  String _balance = '...';
  bool _loadingBalance = false;

  final _messageController = TextEditingController(text: 'Hello Dynamic!');
  String? _signature;
  String? _verifyResult;
  bool _signing = false;

  final _recipientController = TextEditingController();
  final _amountController = TextEditingController();
  String? _txHash;
  bool _sending = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refreshBalance();
  }

  Future<void> _refreshBalance() async {
    setState(() => _loadingBalance = true);
    try {
      final balance = await widget.getBalance();
      if (mounted) setState(() => _balance = balance);
    } catch (e) {
      if (mounted) setState(() => _balance = 'Error');
    } finally {
      if (mounted) setState(() => _loadingBalance = false);
    }
  }

  Future<void> _sign() async {
    setState(() {
      _signing = true;
      _error = null;
      _signature = null;
      _verifyResult = null;
    });
    try {
      final sig = await widget.signMessage(_messageController.text);
      if (mounted) setState(() => _signature = sig);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _signing = false);
    }
  }

  Future<void> _verify() async {
    if (_signature == null || widget.verifySignature == null) return;
    try {
      final result = await widget.verifySignature!(
          _messageController.text, _signature!);
      if (mounted) setState(() => _verifyResult = result);
    } catch (e) {
      if (mounted) setState(() => _verifyResult = 'Error: $e');
    }
  }

  Future<void> _send() async {
    if (widget.sendTransfer == null) return;
    final to = _recipientController.text.trim();
    final amount = double.tryParse(_amountController.text.trim());
    if (to.isEmpty || amount == null || amount <= 0) {
      setState(() => _error = 'Invalid recipient or amount');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
      _txHash = null;
    });
    try {
      final hash = await widget.sendTransfer!(to, amount);
      if (mounted) setState(() => _txHash = hash);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Address section
          _sectionHeader('${widget.chainName} Address'),
          _infoRow(widget.address, copyable: true),
          const SizedBox(height: 8),
          _label('Curve: ${widget.curve}'),

          const SizedBox(height: 24),

          // Balance section
          _sectionHeader('Balance'),
          Row(
            children: [
              Text(
                '$_balance ${widget.symbol}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 12),
              if (_loadingBalance)
                const SizedBox(
                    height: 16,
                    width: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              IconButton(
                icon: const Icon(Icons.refresh, size: 20),
                onPressed: _refreshBalance,
              ),
            ],
          ),

          const SizedBox(height: 24),

          // Sign message section
          _sectionHeader('Sign Message'),
          TextField(
            controller: _messageController,
            decoration: _inputDecoration('Message to sign'),
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          ElevatedButton(
            onPressed: _signing ? null : _sign,
            style: _buttonStyle(),
            child: _signing
                ? const SizedBox(
                    height: 18, width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('Sign Message'),
          ),
          if (_signature != null) ...[
            const SizedBox(height: 8),
            _label('Signature:'),
            _infoRow(_signature!, copyable: true),
            if (widget.verifySignature != null) ...[
              const SizedBox(height: 8),
              ElevatedButton(
                onPressed: _verify,
                style: _buttonStyle(secondary: true),
                child: const Text('Verify Signature'),
              ),
            ],
            if (_verifyResult != null) ...[
              const SizedBox(height: 4),
              Text(_verifyResult!,
                  style: TextStyle(
                    color: _verifyResult!.contains('Error')
                        ? Colors.redAccent
                        : Colors.greenAccent,
                    fontSize: 12,
                  )),
            ],
          ],

          if (widget.sendTransfer != null) ...[
            const SizedBox(height: 24),

            // Transfer section
            _sectionHeader('Send ${widget.symbol}'),
            TextField(
              controller: _recipientController,
              decoration: _inputDecoration('Recipient address'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _amountController,
              decoration: _inputDecoration('Amount (${widget.symbol})'),
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: _sending ? null : _send,
              style: _buttonStyle(),
              child: _sending
                  ? const SizedBox(
                      height: 18, width: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : Text('Send ${widget.symbol}'),
            ),
            if (_txHash != null) ...[
              const SizedBox(height: 8),
              _label('Transaction Hash:'),
              _infoRow(_txHash!, copyable: true),
              const SizedBox(height: 4),
              Text(
                '${widget.explorerTxUrl}$_txHash',
                style: const TextStyle(color: Color(0xFF4A4AF0), fontSize: 11),
              ),
            ],
          ],

          // Error display
          if (_error != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_error!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(title,
          style: const TextStyle(
              fontSize: 14, fontWeight: FontWeight.w600, color: Colors.grey)),
    );
  }

  Widget _label(String text) {
    return Text(text, style: const TextStyle(color: Colors.grey, fontSize: 12));
  }

  Widget _infoRow(String text, {bool copyable = false}) {
    return GestureDetector(
      onTap: copyable
          ? () {
              Clipboard.setData(ClipboardData(text: text));
              ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Copied!'), duration: Duration(seconds: 1)));
            }
          : null,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A2E),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(text,
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 2),
            ),
            if (copyable)
              const Icon(Icons.copy, size: 14, color: Colors.grey),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(String hint) {
    return InputDecoration(
      hintText: hint,
      filled: true,
      fillColor: const Color(0xFF1A1A2E),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );
  }

  ButtonStyle _buttonStyle({bool secondary = false}) {
    return ElevatedButton.styleFrom(
      backgroundColor: secondary ? const Color(0xFF2A2A5E) : const Color(0xFF4A4AF0),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
  }

  @override
  void dispose() {
    _messageController.dispose();
    _recipientController.dispose();
    _amountController.dispose();
    super.dispose();
  }
}
