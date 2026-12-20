import 'package:intl/intl.dart';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import '../../core/disk_cache.dart';
import '../../core/scoped_cache.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n.dart';
import 'order_receipt_card.dart';

/// S28: the student's own payment requests (orders) with status and admin note.
class MyOrdersScreen extends StatefulWidget {
  const MyOrdersScreen({super.key});

  @override
  State<MyOrdersScreen> createState() => _MyOrdersScreenState();
}

class _MyOrdersScreenState extends State<MyOrdersScreen> {
  static final _cache = ScopedCache<List<Map<String, dynamic>>>();
  List<Map<String, dynamic>>? _rows = _cache.get();
  String? _error;

  /// One boundary per row, so the receipt is a picture of the order card the
  /// student is looking at - the same way the certificate screen builds its PDF.
  final Map<int, GlobalKey> _rowKeys = {};

  /// The row being photographed: its receipt button is hidden for that frame so
  /// the button does not end up printed on the receipt.
  int? _capturing;

  @override
  void initState() {
    super.initState();
    _warm();
    if (!_cache.fresh(const Duration(minutes: 2))) _load();
  }

  /// Shows the last saved orders straight away, before the network answers.
  Future<void> _warm() async {
    if (_rows != null) return;
    final saved = await DiskCache.load('my_orders');
    if (!mounted || _rows != null) return;
    if (saved.isNotEmpty) setState(() => _rows = saved);
  }

  Future<void> _load() async {
    try {
      final uid = Supabase.instance.client.auth.currentUser?.id;
      if (uid == null) return;
      final r = await Supabase.instance.client
          .from('payment_requests')
          .select('id, amount, coupon_code, status, admin_note, created_at, courses(title)')
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .limit(200);
      final list = List<Map<String, dynamic>>.from(r as List);
      _cache.set(list);
      DiskCache.save('my_orders', list);
      if (mounted) {
        setState(() {
          _rows = list;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  static String _status(BuildContext context, String status) {
    final s = S.of(context);
    return switch (status) {
      'approved' => s.t('ord_approved'),
      'rejected' => s.t('ord_rejected'),
      _ => s.t('ord_pending'),
    };
  }

  /// The receipt used to be drawn as PDF text in the reader's language, and the
  /// pdf package's built-in Helvetica has no Arabic glyphs: an Arabic reader got
  /// a page of empty boxes with only the numbers legible. It is now a picture of
  /// the order card (Flutter draws the Arabic correctly), with the Latin order
  /// number underneath. If the capture fails the old text page is used instead,
  /// so the worst case is what the app did before.
  Future<Uint8List?> _captureRow(int index) async {
    if (!mounted) return null;
    setState(() => _capturing = index);
    await WidgetsBinding.instance.endOfFrame;
    try {
      final ctx = _rowKeys[index]?.currentContext;
      final boundary = ctx?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    } finally {
      if (mounted) setState(() => _capturing = null);
    }
  }

  /// S28: a receipt the student can keep or send on. Built on the device from
  /// the order row itself; no card data exists to leak.
  Future<void> _shareReceipt(Map<String, dynamic> r, String course, String no,
      String date, String status,
      {int index = -1}) async {
    final s = S.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final png = index >= 0 ? await _captureRow(index) : null;
      final doc = pw.Document();
      if (png != null) {
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat.a5,
          margin: const pw.EdgeInsets.all(20),
          build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: pw.Center(
                    child: pw.Image(pw.MemoryImage(png),
                        fit: pw.BoxFit.contain)),
              ),
              pw.SizedBox(height: 8),
              pw.Text('Order: $no',
                  style: const pw.TextStyle(
                      fontSize: 9, color: PdfColors.grey700)),
            ],
          ),
        ));
      } else {
        doc.addPage(pw.Page(
          pageFormat: PdfPageFormat.a5,
          build: (ctx) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(s.t('receipt_title'),
                  style: const pw.TextStyle(
                      fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 14),
              pw.Text('${s.t('ord_number')}: $no'),
              pw.Text('${s.t('ord_date')}: $date'),
              pw.SizedBox(height: 10),
              pw.Text('${s.t('ord_item')}: $course'),
              pw.Text('${s.t('ord_amount')}: ${r['amount']}'),
              pw.Text('${s.t('ord_status')}: $status'),
              if ('${r['coupon_code'] ?? ''}'.isNotEmpty)
                pw.Text('${s.t('ord_coupon')}: ${r['coupon_code']}'),
            ],
          ),
        ));
      }
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/receipt_$no.pdf');
      await f.writeAsBytes(await doc.save());
      await SharePlus.instance.share(ShareParams(files: [XFile(f.path)]));
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(s.t('generic_error'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: Text(S.of(context).t('ord_title'))),
      body: RefreshIndicator(
        onRefresh: _load,
        child: rows == null
            ? ListView(children: [
                if (_error != null)
                  Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(S.of(context).t('generic_error')))
                else
                  const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator())),
              ])
            : rows.isEmpty
                ? ListView(children: [
                    Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(child: Text(S.of(context).t('ord_empty')))),
                  ])
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final r = rows[i];
                      final course = (r['courses'] is Map) ? '${r['courses']['title']}' : '';
                      final no = '${r['id']}'.substring(0, 8).toUpperCase();
                      final placed = DateTime.tryParse('${r['created_at']}');
                      final date = placed == null
                          ? ''
                          : DateFormat('d MMM y', S.of(context).locale.languageCode)
                              .format(placed.toLocal());
                      final note = '${r['admin_note'] ?? ''}';
                      final coupon = '${r['coupon_code'] ?? ''}';
                      final st = _status(context, '${r['status']}');
                      final noLabel = S.of(context).t('ord_number');
                      final couponLabel = S.of(context).t('ord_coupon');
                      final line1 = '$noLabel #$no · $date';
                      final line2 = '$st · ${r['amount']}'
                          '${coupon.isEmpty ? '' : ' · $couponLabel $coupon'}';
                      return RepaintBoundary(
                        key: _rowKeys.putIfAbsent(i, GlobalKey.new),
                        child: OrderReceiptCard(
                          course: course,
                          line1: line1,
                          line2: line2,
                          note: note,
                          status: '${r['status']}',
                          receiptTooltip: S.of(context).t('ord_receipt'),
                          onReceipt: _capturing == i
                              ? null
                              : () => _shareReceipt(
                                  r, course, no, date, st,
                                  index: i),
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
