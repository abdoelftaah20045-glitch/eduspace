import 'package:flutter/material.dart';

/// One order row, drawn as the receipt the student shares.
///
/// It is a widget of its own because the receipt PDF is a picture of it: the
/// pdf package's built-in font has no Arabic glyphs, so drawing the Arabic
/// labels as PDF text produced a page of empty boxes. Flutter draws them
/// correctly, so the row itself is what gets photographed.
class OrderReceiptCard extends StatelessWidget {
  const OrderReceiptCard({
    super.key,
    required this.course,
    required this.line1,
    required this.line2,
    this.note = '',
    this.status = '',
    this.onReceipt,
    this.receiptTooltip,
  });

  final String course;
  final String line1;
  final String line2;
  final String note;
  final String status;

  /// Null hides the receipt button - the capture does that for its own frame so
  /// the button is not printed on the receipt.
  final VoidCallback? onReceipt;
  final String? receiptTooltip;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: ListTile(
        leading: Icon(
            status == 'approved'
                ? Icons.check_circle_outline
                : Icons.info_outline,
            color: status == 'approved'
                ? Colors.green
                : status == 'rejected'
                    ? Colors.red
                    : null),
        title: Text(course, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text('$line1\n$line2${note.isEmpty ? '' : '\n$note'}'),
        isThreeLine: true,
        trailing: onReceipt == null
            ? null
            : IconButton(
                icon: const Icon(Icons.receipt_long_outlined),
                tooltip: receiptTooltip,
                onPressed: onReceipt,
              ),
      ),
    );
  }
}
