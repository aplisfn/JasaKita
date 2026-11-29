import 'package:flutter/material.dart';
import 'account_page.dart';
import 'models.dart';
import 'order_detail.dart';
import 'shared.dart';
import 'store.dart';
import 'ui.dart';

class PartnerShell extends StatefulWidget {
  const PartnerShell({super.key});

  @override
  State<PartnerShell> createState() => _PartnerShellState();
}

class _PartnerShellState extends State<PartnerShell> {
  int _tab = 0;

  Future<void> _loadPartnerData() async {
    await store.loadCurrentPartner();
    if (store.currentPartnerError == null) {
      await store.loadPartnerBookings();
    }
  }

  @override
  void initState() {
    super.initState();
    _loadPartnerData();
  }

  @override
  Widget build(BuildContext context) {
    const tabs = [_JobsTab(), _ScheduleTab(), _PerformanceTab(), _TariffTab()];
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        if (store.isLoadingCurrentPartner) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (store.currentPartnerError != null) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
                    const SizedBox(height: 12),
                    Text(
                      store.currentPartnerError!,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _loadPartnerData,
                      child: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return Scaffold(
      body: tabs[_tab],
      bottomNavigationBar: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final newReq = store.bookings
              .where((b) =>
                  b.partnerId == store.currentPartnerId &&
                  b.status == BookingStatus.diajukan)
              .length;
          return NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              NavigationDestination(
                icon: Badge(
                  label: Text('$newReq'),
                  isLabelVisible: newReq > 0,
                  child: const Icon(Icons.assignment_outlined),
                ),
                selectedIcon: const Icon(Icons.assignment),
                label: 'Pekerjaan',
              ),
              const NavigationDestination(
                icon: Icon(Icons.calendar_month_outlined),
                selectedIcon: Icon(Icons.calendar_month),
                label: 'Jadwal',
              ),
              const NavigationDestination(
                icon: Icon(Icons.emoji_events_outlined),
                selectedIcon: Icon(Icons.emoji_events),
                label: 'Performa',
              ),
              const NavigationDestination(
                icon: Icon(Icons.payments_outlined),
                selectedIcon: Icon(Icons.payments),
                label: 'Tarif',
              ),
            ],
          );
        },
      ),
    );
      },
    );
  }
}

class _GradientHeader extends StatelessWidget {
  const _GradientHeader({required this.title, required this.subtitle, this.child, this.displayName});
  final String title;
  final String subtitle;
  final Widget? child;
  final String? displayName;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: kGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(8, 8, 20, 22),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(subtitle, style: const TextStyle(color: Colors.white70)),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Akun saya',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => AccountPage(
                        role: 'partner',
                        displayName: displayName ?? title,
                      ),
                    ),
                  ),
                  icon: const Icon(Icons.account_circle_outlined, color: Colors.white, size: 28),
                ),
              ],
            ),
            if (child != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 0, 0),
                child: child,
              ),
          ],
        ),
      ),
    );
  }
}

class _HeaderStat extends StatelessWidget {
  const _HeaderStat(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.16),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

// ---------- Pekerjaan ----------

class _JobsTab extends StatelessWidget {
  const _JobsTab();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final me = store.partner(store.currentPartnerId);
        final mine = store.bookings.where((b) => b.partnerId == me.id).toList()
          ..sort((a, b) => a.start.compareTo(b.start));
        final requests = mine.where((b) => b.status == BookingStatus.diajukan).toList();
        final active = mine
            .where((b) =>
                b.status == BookingStatus.dikonfirmasi ||
                b.status == BookingStatus.berjalan ||
                b.status == BookingStatus.menungguKonfirmasi)
            .toList();
        final history = mine
            .where((b) =>
                b.status == BookingStatus.selesai ||
                b.status == BookingStatus.ditolak ||
                b.status == BookingStatus.dibatalkan)
            .toList();

        Widget empty(String t) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
              child: Text(t, style: const TextStyle(color: kMuted)),
            );

        return ListView(
          padding: EdgeInsets.zero,
          children: [
            _GradientHeader(
              title: 'Halo, ${me.name}',
              subtitle: store.badge(me.id),
              displayName: me.name,
              child: Row(
                children: [
                  _HeaderStat('${requests.length}', 'Permintaan'),
                  _HeaderStat('${active.length}', 'Aktif'),
                  _HeaderStat('${store.completedCount(me.id)}', 'Selesai'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionTitle('Permintaan baru',
                      trailing: requests.isEmpty ? null : Pill('${requests.length}', color: const Color(0xFFF59E0B))),
                  if (requests.isEmpty) empty('Belum ada permintaan baru.'),
                  for (final b in requests) _RequestCard(booking: b),
                  const SectionTitle('Pekerjaan aktif'),
                  if (active.isEmpty) empty('Belum ada pekerjaan aktif.'),
                  for (final b in active) BookingTile(booking: b, asPartner: true),
                  const SectionTitle('Riwayat'),
                  if (history.isEmpty) empty('Belum ada riwayat.'),
                  for (final b in history) BookingTile(booking: b, asPartner: true),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RequestCard extends StatelessWidget {
  const _RequestCard({required this.booking});
  final Booking booking;

  @override
  Widget build(BuildContext context) {
    final b = booking;
    final p = store.partner(b.partnerId);
    final conflict = store.conflictDays(b.partnerId, b.start, b.days, ignoreId: b.id);
    final range = b.days > 1
        ? '${fmtDate(b.start)} – ${fmtDate(b.end)}'
        : fmtDate(b.start);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => OrderDetailPage(bookingId: b.id, asPartner: true),
        )),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CategoryAvatar(p.category, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(b.customerName,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                      Text('${b.days} hari · ${b.payment.label}',
                          style: const TextStyle(color: kMuted, fontSize: 12)),
                    ],
                  ),
                ),
                Text(rupiah(b.price),
                    style: const TextStyle(fontWeight: FontWeight.w800, color: kPrimary)),
              ],
            ),
            const SizedBox(height: 12),
            IconText(Icons.event, range),
            const SizedBox(height: 4),
            IconText(Icons.place_outlined, b.location.address),
            if (b.notes.isNotEmpty) ...[
              const SizedBox(height: 4),
              IconText(Icons.notes, b.notes, maxLines: 2),
            ],
            if (conflict.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Pill('Bentrok dengan jadwal/liburmu',
                  color: Color(0xFFDC2626), icon: Icons.warning_amber_rounded),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      final error = await store.reject(b.id);
                      if (error != null && context.mounted) snack(context, error);
                    },
                    child: const Text('Tolak'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () async {
                      final e = await store.accept(b.id);
                      if (e != null && context.mounted) snack(context, e);
                    },
                    child: const Text('Terima'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Jadwal ----------

class _ScheduleTab extends StatefulWidget {
  const _ScheduleTab();

  @override
  State<_ScheduleTab> createState() => _ScheduleTabState();
}

class _ScheduleTabState extends State<_ScheduleTab> {
  static const _days = [
    'Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'
  ];
  final Map<int, bool> _enabled = {};
  final Map<int, TimeOfDay> _starts = {};
  final Map<int, TimeOfDay> _ends = {};
  bool _initialized = false;

  String _timeValue(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:00';

  TimeOfDay _parseTime(dynamic value, TimeOfDay fallback) {
    if (value == null) return fallback;
    final parts = value.toString().split(':');
    if (parts.length < 2) return fallback;
    return TimeOfDay(hour: int.tryParse(parts[0]) ?? fallback.hour,
        minute: int.tryParse(parts[1]) ?? fallback.minute);
  }

  void _initWeekly(String pid) {
    if (_initialized) return;
    for (var day = 1; day <= 7; day++) {
      final data = store.weeklySchedule(pid, day);
      _enabled[day] = data?['is_available'] == true;
      _starts[day] = _parseTime(data?['start_time'], const TimeOfDay(hour: 8, minute: 0));
      _ends[day] = _parseTime(data?['end_time'], const TimeOfDay(hour: 17, minute: 0));
    }
    _initialized = true;
  }

  Future<void> _pickTime(int day, bool isStart) async {
    final selected = await showTimePicker(
      context: context,
      initialTime: isStart ? _starts[day]! : _ends[day]!,
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (isStart) {
        _starts[day] = selected;
      } else {
        _ends[day] = selected;
      }
    });
  }

  Future<void> _saveDay(String pid, int day) async {
    final err = await store.saveWeeklyAvailability(
      partnerId: pid,
      weekday: day,
      isAvailable: _enabled[day] ?? false,
      startTime: _timeValue(_starts[day]!),
      endTime: _timeValue(_ends[day]!),
    );
    if (!mounted) return;
    snack(context, err ?? 'Jadwal ${_days[day - 1]} berhasil disimpan.');
  }

  @override
  Widget build(BuildContext context) {
    final pid = store.currentPartnerId;
    return SafeArea(
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          _initWeekly(pid);
          final upcoming = store.bookings
              .where((b) =>
                  b.partnerId == pid &&
                  (b.status == BookingStatus.dikonfirmasi ||
                      b.status == BookingStatus.berjalan))
              .toList()
            ..sort((a, b) => a.start.compareTo(b.start));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              const Text('Jadwal & Ketersediaan',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk)),
              const SizedBox(height: 4),
              const Text(
                'Atur jam operasional rutin, lalu ketuk tanggal kalender untuk menandai libur khusus.',
                style: TextStyle(color: kMuted),
              ),
              const SizedBox(height: 14),
              AppCard(
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: const Text('Jam operasional mingguan',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Atur hari dan jam layanan setiap minggu'),
                  children: [
                    for (var day = 1; day <= 7; day++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(_days[day - 1],
                                      style: const TextStyle(fontWeight: FontWeight.w600)),
                                ),
                                Switch(
                                  value: _enabled[day] ?? false,
                                  onChanged: (value) => setState(() => _enabled[day] = value),
                                ),
                                Text((_enabled[day] ?? false) ? 'Buka' : 'Libur',
                                    style: const TextStyle(color: kMuted)),
                              ],
                            ),
                            if (_enabled[day] == true)
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => _pickTime(day, true),
                                      child: Text('Mulai ${_starts[day]!.format(context)}'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => _pickTime(day, false),
                                      child: Text('Selesai ${_ends[day]!.format(context)}'),
                                    ),
                                  ),
                                ],
                              ),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () => _saveDay(pid, day),
                                icon: const Icon(Icons.save_outlined, size: 18),
                                label: const Text('Simpan hari ini'),
                              ),
                            ),
                            if (day != 7) const Divider(height: 12),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              AppCard(
                child: Column(
                  children: [
                    AvailabilityCalendar(
                      statusOf: (d) => store.slotStatus(pid, d),
                      onDayTap: (d) async {
                        final err = await store.toggleOff(pid, d);
                        if (context.mounted && err != null) snack(context, err);
                        if (context.mounted && err == null) {
                          snack(context, 'Ketersediaan tanggal berhasil diperbarui.');
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    const Align(alignment: Alignment.centerLeft, child: SlotLegend()),
                  ],
                ),
              ),
              const SectionTitle('Jadwal terkonfirmasi'),
              if (upcoming.isEmpty)
                const Text('Belum ada.', style: TextStyle(color: kMuted)),
              for (final b in upcoming) BookingTile(booking: b, asPartner: true),
            ],
          );
        },
      ),
    );
  }
}

// ---------- Pengaturan Tarif ----------

class _TariffTab extends StatefulWidget {
  const _TariffTab();

  @override
  State<_TariffTab> createState() => _TariffTabState();
}

class _TariffTabState extends State<_TariffTab> {
  late final TextEditingController _rateController;
  late String _rateType;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final partner = store.partner(store.currentPartnerId);
    _rateController = TextEditingController(text: partner.rate.toString());
    _rateType = partner.rateType;
  }

  @override
  void dispose() {
    _rateController.dispose();
    super.dispose();
  }

  String get _unit => switch (_rateType) {
        'per_jam' => 'jam',
        'per_proyek' => 'proyek',
        _ => 'hari',
      };

  Future<void> _save() async {
    final rate = int.tryParse(_rateController.text.replaceAll('.', '').replaceAll(',', ''));
    if (rate == null || rate <= 0) {
      snack(context, 'Masukkan nominal tarif yang valid.');
      return;
    }
    setState(() => _saving = true);
    final error = await store.updateCurrentPartnerRate(rate: rate, rateType: _rateType);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error != null) {
      snack(context, error);
    } else {
      snack(context, 'Tarif berhasil diperbarui.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final partner = store.partner(store.currentPartnerId);
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
          children: [
            const Text('Pengaturan Tarif',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk)),
            const SizedBox(height: 6),
            const Text('Atur jenis dan nominal tarif jasa yang ditampilkan kepada customer.',
                style: TextStyle(color: kMuted)),
            const SizedBox(height: 18),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Jenis Tarif', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: _rateType,
                    decoration: const InputDecoration(border: OutlineInputBorder()),
                    items: const [
                      DropdownMenuItem(value: 'per_jam', child: Text('Per jam')),
                      DropdownMenuItem(value: 'per_hari', child: Text('Per hari')),
                      DropdownMenuItem(value: 'per_proyek', child: Text('Per proyek')),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => _rateType = value);
                    },
                  ),
                  const SizedBox(height: 16),
                  const Text('Nominal Tarif (Rp)', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _rateController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      prefixText: 'Rp ',
                      hintText: 'Contoh: 150000',
                      border: const OutlineInputBorder(),
                      helperText: 'Tarif dihitung per $_unit.',
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(width: 18, height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.save_outlined),
                      label: Text(_saving ? 'Menyimpan...' : 'Simpan Tarif'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Tarif saat ini', style: TextStyle(color: kMuted)),
                  const SizedBox(height: 4),
                  Text('${rupiah(partner.rate)} / $_unit',
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kPrimary)),
                  const SizedBox(height: 4),
                  const Text('Perubahan tarif hanya berlaku untuk booking baru. Harga booking lama tetap.',
                      style: TextStyle(fontSize: 12, color: kMuted)),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ---------- Performa ----------

class _PerformanceTab extends StatelessWidget {
  const _PerformanceTab();

  Widget _stat(String value, String label) => Expanded(
        child: Column(
          children: [
            Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            Text(label, style: const TextStyle(fontSize: 12, color: kMuted)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final pid = store.currentPartnerId;
    return SafeArea(
      child: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final reviews = store.reviewsOf(pid);
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              const Text('Performa',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kInk)),
              const SizedBox(height: 14),
              AppCard(
                child: Column(
                  children: [
                    const Icon(Icons.military_tech, size: 56, color: Colors.amber),
                    Text(store.badge(pid),
                        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        _stat('${store.completedCount(pid)}', 'Selesai'),
                        _stat(store.ratingText(pid), 'Rating'),
                        _stat('${reviews.length}', 'Ulasan'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Skor bukan hukuman otomatis: penilaian mempertimbangkan konteks '
                'keterlambatan, bukti, dan konfirmasi kedua pihak.',
                style: TextStyle(fontSize: 12, color: kMuted),
              ),
              const SectionTitle('Ulasan pelanggan'),
              if (reviews.isEmpty)
                const Text('Belum ada ulasan.', style: TextStyle(color: kMuted)),
              for (final r in reviews)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            for (var i = 1; i <= 5; i++)
                              Icon(
                                i <= r.rating ? Icons.star_rounded : Icons.star_outline_rounded,
                                color: Colors.amber,
                                size: 18,
                              ),
                            const SizedBox(width: 8),
                            Text(r.customerName,
                                style: const TextStyle(color: kMuted, fontSize: 12)),
                          ],
                        ),
                        if (r.review != null) ...[
                          const SizedBox(height: 6),
                          Text(r.review!),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
