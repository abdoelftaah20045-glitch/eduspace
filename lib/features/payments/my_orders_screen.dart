import '../../core/scoped_cache.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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

  @override
  void initState() {
    super.initState();
    if (!_cache.fresh(const Duration(minutes: 2))) _load();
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

  static String _status(String s) => switch (s) {
        'approved' => 'تم القبول',
        'rejected' => 'مرفوض',
        _ => 'قيد المراجعة',
      };

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: const Text('طلباتي ومدفوعاتي')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: rows == null
            ? ListView(children: [
                if (_error != null)
                  Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text('تعذّر التحميل، اسحب للتحديث.'))
                else
                  const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator())),
              ])
            : rows.isEmpty
                ? ListView(children: const [
                    Padding(padding: EdgeInsets.all(24), child: Center(child: Text('لا توجد طلبات بعد.')))
                  ])
                : ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final r = rows[i];
                      final course = (r['courses'] is Map) ? '${r['courses']['title']}' : '';
                      final no = '${r['id']}'.substring(0, 8).toUpperCase();
                      final date = '${r['created_at']}'.split('T').first;
                      final note = '${r['admin_note'] ?? ''}';
                      final coupon = '${r['coupon_code'] ?? ''}';
                      return Card(
                        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        child: ListTile(
                          leading: Icon(
                              r['status'] == 'approved'
                                  ? Icons.check_circle_outline
                                  : Icons.info_outline,
                              color: r['status'] == 'approved'
                                  ? Colors.green
                                  : r['status'] == 'rejected'
                                      ? Colors.red
                                      : null),
                          title: Text(course, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('طلب #$no · $date\n'
                              '${_status('${r['status']}')} · ${r['amount']}'
                              '${coupon.isEmpty ? '' : ' · كوبون $coupon'}'
                              '${note.isEmpty ? '' : '\n$note'}'),
                          isThreeLine: true,
                        ),
                      );
                    },
                  ),
      ),
    );
  }
}
