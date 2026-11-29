import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AdminDashboardPage extends StatefulWidget {
  const AdminDashboardPage({super.key, required this.onLogout});

  final Future<void> Function() onLogout;

  @override
  State<AdminDashboardPage> createState() => _AdminDashboardPageState();
}

class _AdminDashboardPageState extends State<AdminDashboardPage> {
  final _supabase = Supabase.instance.client;
  bool _loading = true;
  bool _working = false;
  String? _error;
  List<Map<String, dynamic>> _pending = [];
  List<Map<String, dynamic>> _recentBookings = [];
  int _customers = 0;
  int _activePartners = 0;
  int _totalBookings = 0;
  int _completedBookings = 0;
  int _bookingValue = 0;

  @override
  void initState() {
    super.initState();
    _loadPending();
  }

  Future<void> _loadPending() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final profiles = await _supabase
          .from('profiles')
          .select('id, name, email, phone, role')
          .eq('role', 'partner_pending')
          .order('created_at', ascending: false);

      final ids = profiles.map((e) => e['id'].toString()).toList();
      List<Map<String, dynamic>> partners = [];
      if (ids.isNotEmpty) {
        final rows = await _supabase
            .from('partners')
            .select('id, user_id, name, category, skills, area, rate, members, is_active')
            .inFilter('user_id', ids);
        partners = List<Map<String, dynamic>>.from(rows);
      }

      final byUser = {for (final p in partners) p['user_id'].toString(): p};
      _pending = profiles.map<Map<String, dynamic>>((profile) {
        return {
          ...Map<String, dynamic>.from(profile),
          'partner': byUser[profile['id'].toString()],
        };
      }).toList();

      final allProfiles = await _supabase.from('profiles').select('id, role');
      final activePartners = await _supabase.from('partners').select('id').eq('is_active', true);
      final bookingRows = await _supabase
          .from('bookings')
          .select('id, status, price, created_at, customer_name')
          .order('created_at', ascending: false);
      final profileList = List<Map<String, dynamic>>.from(allProfiles);
      final bookingList = List<Map<String, dynamic>>.from(bookingRows);
      _customers = profileList.where((e) => e['role'] == 'customer').length;
      _activePartners = (activePartners as List).length;
      _totalBookings = bookingList.length;
      _completedBookings = bookingList.where((e) => e['status'] == 'selesai').length;
      _bookingValue = bookingList
          .where((e) => e['status'] == 'selesai')
          .fold<int>(0, (sum, e) => sum + ((e['price'] as num?)?.toInt() ?? 0));
      _recentBookings = bookingList.take(5).toList();
    } catch (e) {
      _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setDecision(Map<String, dynamic> item, {required bool approve}) async {
    if (_working) return;
    setState(() => _working = true);
    final userId = item['id'].toString();
    try {
      if (approve) {
        await _supabase.from('profiles').update({'role': 'partner'}).eq('id', userId);
        await _supabase.from('partners').update({'is_active': true}).eq('user_id', userId);
      } else {
        await _supabase.from('profiles').update({'role': 'partner_rejected'}).eq('id', userId);
        await _supabase.from('partners').update({'is_active': false}).eq('user_id', userId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(approve ? 'Mitra berhasil disetujui.' : 'Pendaftaran mitra ditolak.')),
      );
      await _loadPending();
    } on PostgrestException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memperbarui data: ${e.message}')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Terjadi kesalahan: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }


  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF2E9E5B);
    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),
      appBar: AppBar(
        title: const Text('Admin JasaKita', style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: Colors.white,
        actions: [
          IconButton(onPressed: _loadPending, tooltip: 'Muat ulang', icon: const Icon(Icons.refresh)),
          IconButton(onPressed: widget.onLogout, tooltip: 'Keluar', icon: const Icon(Icons.logout)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadPending,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text('Gagal memuat data: $_error'))])
                : ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Text('Ringkasan Aplikasi', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.75,
                        children: [
                          _statCard('Customer', '$_customers', Icons.people_alt_outlined, const Color(0xFF2563EB)),
                          _statCard('Mitra aktif', '$_activePartners', Icons.handyman_outlined, const Color(0xFF2E9E5B)),
                          _statCard('Total booking', '$_totalBookings', Icons.receipt_long_outlined, const Color(0xFF8B5CF6)),
                          _statCard('Booking selesai', '$_completedBookings', Icons.task_alt, const Color(0xFF0D9488)),
                        ],
                      ),
                      Card(color: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: Colors.grey.shade200)), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('Nilai booking selesai', style: TextStyle(color: Colors.black54)),
                        const SizedBox(height: 5),
                        Text('Rp ${_bookingValue.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => '.')}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      ]))),
                      const SizedBox(height: 18),
                      const Text('Aktivitas Booking Terbaru', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      if (_recentBookings.isEmpty) const Text('Belum ada booking.'),
                      for (final booking in _recentBookings) ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(child: Icon(Icons.receipt_outlined)),
                        title: Text(booking['customer_name']?.toString().isNotEmpty == true ? booking['customer_name'].toString() : 'Customer'),
                        subtitle: Text('Status: ${booking['status'] ?? '-'}'),
                        trailing: Text('Rp ${booking['price'] ?? 0}'),
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [Color(0xFF176B45), Color(0xFF2E9E5B)]),
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text('Pendaftaran Mitra', style: TextStyle(color: Colors.white70, fontSize: 14)),
                                SizedBox(height: 6),
                                Text('Menunggu Persetujuan', style: TextStyle(color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                              ]),
                            ),
                            Text('${_pending.length}', style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.w800)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      const Text('Daftar Pendaftar', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 12),
                      if (_pending.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
                          child: const Column(children: [
                            Icon(Icons.verified_rounded, color: green, size: 42),
                            SizedBox(height: 10),
                            Text('Tidak ada pendaftaran yang menunggu.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w600)),
                          ]),
                        ),
                      for (final item in _pending) _applicationCard(item, green),
                    ],
                  ),
      ),
    );
  }

  Widget _statCard(String label, String value, IconData icon, Color color) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.grey.shade200)),
    child: Row(children: [
      Container(width: 38, height: 38, decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: color, size: 21)),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(value, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
        Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
      ])),
    ]),
  );

  Widget _applicationCard(Map<String, dynamic> item, Color green) {
    final partner = item['partner'] as Map<String, dynamic>?;
    return Card(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: BorderSide(color: Colors.grey.shade200)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(item['name']?.toString().isNotEmpty == true ? item['name'].toString() : (partner?['name']?.toString() ?? 'Mitra baru'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(item['email']?.toString() ?? '-', style: TextStyle(color: Colors.grey.shade600)),
          const Divider(height: 22),
          _detail('Kategori', partner?['category']?.toString() ?? '-'),
          _detail('Keahlian', partner?['skills']?.toString() ?? '-'),
          _detail('Area layanan', partner?['area']?.toString() ?? '-'),
          _detail('Tarif', 'Rp ${partner?['rate'] ?? '-'}'),
          _detail('Anggota', partner?['members']?.toString() ?? '-'),
          if (partner == null)
            const Padding(padding: EdgeInsets.only(top: 8), child: Text('Data usaha mitra tidak ditemukan.', style: TextStyle(color: Colors.red))),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton.icon(
              onPressed: _working || partner == null ? null : () => _setDecision(item, approve: false),
              icon: const Icon(Icons.close_rounded), label: const Text('Tolak'),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red, side: const BorderSide(color: Colors.redAccent), padding: const EdgeInsets.symmetric(vertical: 12)),
            )),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton.icon(
              onPressed: _working || partner == null ? null : () => _setDecision(item, approve: true),
              icon: const Icon(Icons.check_rounded), label: const Text('Setujui'),
              style: ElevatedButton.styleFrom(backgroundColor: green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 12)),
            )),
          ]),
        ]),
      ),
    );
  }

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(width: 112, child: Text(label, style: TextStyle(color: Colors.grey.shade600))),
      const Text(': '),
      Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w600))),
    ]),
  );
}

