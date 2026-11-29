import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'models.dart';

/// State aplikasi (in-memory). Untuk fase lanjut, ganti isi class ini
/// dengan pemanggilan Supabase/PostgreSQL tanpa mengubah UI.
final store = AppStore();

class AppStore extends ChangeNotifier {
  AppStore() {
    _seed();
  }

  bool isLoadingPartners = false;
  String? partnersError;

  bool isLoadingPartnerBookings = false;
  String? partnerBookingsError;

  bool isLoadingCustomerBookings = false;
  String? customerBookingsError;

  /// ID booking yang benar-benar dimiliki akun Customer yang sedang login.
  final Set<String> customerBookingIds = <String>{};

  // ID Supabase dipetakan ke objek agar UI/model tidak perlu menyimpan ID database.
  final Map<Milestone, String> _milestoneIds = {};
  final Map<JobTask, String> _taskIds = {};

  /// Ulasan publik per mitra yang diambil dari tabel reviews.
  final Map<String, List<PartnerReview>> _partnerReviews = {};

  /// Tanggal yang ditandai tidak tersedia oleh mitra, dimuat dari Supabase.
  final Map<String, Map<String, bool>> _dateAvailability = {};

  /// Jadwal rutin per mitra: weekday 1=Senin ... 7=Minggu.
  final Map<String, Map<int, Map<String, dynamic>>> _weeklyAvailability = {};


  /// Mengambil daftar mitra aktif dari Supabase. Data contoh tetap menjadi
  /// fallback jika koneksi gagal, sehingga UI lama tetap dapat digunakan.
  Future<void> loadPartners() async {
    if (isLoadingPartners) return;
    isLoadingPartners = true;
    partnersError = null;
    notifyListeners();

    try {
      final rows = await Supabase.instance.client
          .from('partners')
          .select('id, name, category, skills, area, rate, rate_type, latitude, longitude, members')
          .eq('is_active', true)
          .order('created_at');

      final loaded = (rows as List).map((row) {
        final data = Map<String, dynamic>.from(row as Map);
        return Partner(
          id: data['id'].toString(),
          name: data['name']?.toString() ?? 'Mitra Jasa',
          category: _categoryFromDatabase(data['category']?.toString()),
          skills: data['skills']?.toString() ?? '',
          area: data['area']?.toString() ?? '',
          rate: (data['rate'] as num?)?.toInt() ?? 0,
          rateType: data['rate_type']?.toString() ?? 'per_hari',
          lat: (data['latitude'] as num?)?.toDouble() ?? 0,
          lng: (data['longitude'] as num?)?.toDouble() ?? 0,
          members: (data['members'] as num?)?.toInt() ?? 1,
        );
      }).toList();

      partners
        ..clear()
        ..addAll(loaded);

      // Ambil rating/ulasan untuk ditampilkan pada pencarian dan detail mitra.
      // Jika kebijakan SELECT reviews membatasi akses, data mitra tetap dimuat.
      try {
        final reviewRows = await Supabase.instance.client
            .from('reviews')
            .select('partner_id, rating, review, created_at')
            .order('created_at', ascending: false);

        final grouped = <String, List<PartnerReview>>{};
        for (final rawReview in reviewRows as List) {
          final reviewData = Map<String, dynamic>.from(rawReview as Map);
          final partnerId = reviewData['partner_id']?.toString();
          final rating = (reviewData['rating'] as num?)?.toInt();
          if (partnerId == null || rating == null) continue;

          (grouped[partnerId] ??= <PartnerReview>[]).add(PartnerReview(
            partnerId: partnerId,
            customerName: 'Pelanggan',
            rating: rating,
            review: reviewData['review']?.toString(),
            createdAt: DateTime.tryParse(
                  reviewData['created_at']?.toString() ?? '',
                ) ??
                DateTime.now(),
          ));
        }
        _partnerReviews
          ..clear()
          ..addAll(grouped);
      } catch (e) {
        debugPrint('Gagal memuat rating publik mitra: $e');
      }

      await loadPartnerAvailability();
    } catch (e) {
      partnersError = e.toString();
      debugPrint('Gagal memuat mitra dari Supabase: $e');
    } finally {
      isLoadingPartners = false;
      notifyListeners();
    }
  }

  /// Memuat profil mitra yang terhubung dengan akun Supabase saat ini.
  /// Relasi menggunakan partners.user_id, bukan ID demo seperti p2.
  Future<void> loadCurrentPartner() async {
    isLoadingCurrentPartner = true;
    currentPartnerError = null;
    notifyListeners();

    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) {
        throw Exception('Sesi login tidak ditemukan. Silakan login kembali.');
      }

      final row = await Supabase.instance.client
          .from('partners')
          .select('id, user_id, name, category, skills, area, rate, rate_type, latitude, longitude, members, is_active')
          .eq('user_id', user.id)
          .maybeSingle();

      if (row == null) {
        throw Exception('Data mitra untuk akun ini belum ditemukan.');
      }

      final data = Map<String, dynamic>.from(row);
      if (data['is_active'] != true) {
        throw Exception('Akun mitra belum aktif. Hubungi administrator.');
      }

      final loadedPartner = Partner(
        id: data['id'].toString(),
        name: data['name']?.toString() ?? 'Mitra Jasa',
        category: _categoryFromDatabase(data['category']?.toString()),
        skills: data['skills']?.toString() ?? '',
        area: data['area']?.toString() ?? '',
        rate: (data['rate'] as num?)?.toInt() ?? 0,
        rateType: data['rate_type']?.toString() ?? 'per_hari',
        lat: (data['latitude'] as num?)?.toDouble() ?? 0,
        lng: (data['longitude'] as num?)?.toDouble() ?? 0,
        members: (data['members'] as num?)?.toInt() ?? 1,
      );

      final existingIndex = partners.indexWhere((p) => p.id == loadedPartner.id);
      if (existingIndex >= 0) {
        partners[existingIndex] = loadedPartner;
      } else {
        partners.add(loadedPartner);
      }
      currentPartnerId = loadedPartner.id;
      await loadPartnerAvailability(partnerId: loadedPartner.id);
    } catch (e) {
      currentPartnerError = e.toString().replaceFirst('Exception: ', '');
      debugPrint('Gagal memuat profil mitra: $e');
    } finally {
      isLoadingCurrentPartner = false;
      notifyListeners();
    }
  }


  /// Mengambil seluruh pesanan milik Customer yang sedang login dari Supabase.
  /// Daftar Customer tidak menggunakan customer_name/nama dummy sebagai identitas.
  Future<void> loadCustomerBookings() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;

    if (user == null) {
      customerBookingsError = 'Sesi login tidak ditemukan. Silakan login kembali.';
      customerBookingIds.clear();
      notifyListeners();
      return;
    }
    if (isLoadingCustomerBookings) return;

    isLoadingCustomerBookings = true;
    customerBookingsError = null;
    notifyListeners();

    try {
      final rows = await client
          .from('bookings')
          .select(
            'id, customer_id, partner_id, customer_name, start_date, days, '
            'location_address, latitude, longitude, notes, payment_method, '
            'price, rate_type, start_time, hours, status',
          )
          .eq('customer_id', user.id)
          .order('created_at', ascending: false);

      final loaded = <Booking>[];
      final loadedIds = <String>{};

      for (final raw in rows as List) {
        final data = Map<String, dynamic>.from(raw as Map);
        final bookingId = data['id'].toString();
        loadedIds.add(bookingId);

        final milestoneRows = await client
            .from('milestones')
            .select('id, title, sequence')
            .eq('booking_id', bookingId)
            .order('sequence');

        final milestones = <Milestone>[];
        for (final rawMilestone in milestoneRows as List) {
          final milestoneData = Map<String, dynamic>.from(rawMilestone as Map);
          final milestoneId = milestoneData['id'].toString();

          final taskRows = await client
              .from('job_tasks')
              .select('id, title, assignee, due_date, status')
              .eq('milestone_id', milestoneId)
              .order('created_at');

          final tasks = <JobTask>[];
          for (final rawTask in taskRows as List) {
            final taskData = Map<String, dynamic>.from(rawTask as Map);
            tasks.add(JobTask(
              title: taskData['title']?.toString() ?? '',
              assignee: taskData['assignee']?.toString() ?? '',
              due: DateTime.tryParse(taskData['due_date']?.toString() ?? '') ??
                  DateTime.now(),
              status: _taskStatusFromDatabase(taskData['status']?.toString()),
            ));
          }
          milestones.add(Milestone(
            milestoneData['title']?.toString() ?? '',
            tasks,
          ));
        }

        final booking = Booking(
          id: bookingId,
          customerName: data['customer_name']?.toString() ?? 'Pelanggan',
          partnerId: data['partner_id'].toString(),
          start: DateTime.tryParse(data['start_date']?.toString() ?? '') ??
              DateTime.now(),
          days: (data['days'] as num?)?.toInt() ?? 1,
          location: PickedLocation(
            lat: (data['latitude'] as num?)?.toDouble() ?? 0,
            lng: (data['longitude'] as num?)?.toDouble() ?? 0,
            address: data['location_address']?.toString() ?? '',
          ),
          notes: data['notes']?.toString() ?? '',
          payment: data['payment_method']?.toString().toLowerCase() == 'digital'
              ? PaymentMethod.digital
              : PaymentMethod.tunai,
          price: (data['price'] as num?)?.toInt() ?? 0,
          rateType: data['rate_type']?.toString() ?? 'per_hari',
          startTime: data['start_time']?.toString(),
          hours: (data['hours'] as num?)?.toInt() ?? 0,
          status: _bookingStatusFromDatabase(data['status']?.toString()),
        )..milestones = milestones;

        final reviewRow = await client
            .from('reviews')
            .select('rating, review')
            .eq('booking_id', bookingId)
            .maybeSingle();
        if (reviewRow != null) {
          booking.rating = (reviewRow['rating'] as num?)?.toInt();
          booking.review = reviewRow['review']?.toString();
        }

        final reportRows = await client
            .from('progress_reports')
            .select('id, note, is_final, created_at')
            .eq('booking_id', bookingId)
            .order('created_at');

        for (final rawReport in reportRows as List) {
          final reportData = Map<String, dynamic>.from(rawReport as Map);
          final reportId = reportData['id'].toString();
          final photoRows = await client
              .from('progress_report_photos')
              .select('storage_path')
              .eq('report_id', reportId);

          final photos = <Uint8List>[];
          for (final rawPhoto in photoRows as List) {
            final photoData = Map<String, dynamic>.from(rawPhoto as Map);
            final path = photoData['storage_path']?.toString();
            if (path == null || path.isEmpty) continue;
            try {
              final bytes = await client.storage.from('progress-photos').download(path);
              photos.add(bytes);
            } catch (e) {
              debugPrint('Gagal mengunduh foto laporan Customer $path: $e');
            }
          }

          booking.reports.add(ProgressReport(
            time: DateTime.tryParse(reportData['created_at']?.toString() ?? '') ??
                DateTime.now(),
            note: reportData['note']?.toString() ?? '',
            photos: photos,
            isFinal: reportData['is_final'] == true,
          ));
        }

        final revisionRows = await client
            .from('booking_revisions')
            .select('id, actor_role, description, created_at, revision_type, old_date, new_date, status')
            .eq('booking_id', bookingId)
            .order('created_at');
        for (final rawRevision in revisionRows as List) {
          final revision = Map<String, dynamic>.from(rawRevision as Map);
          final createdAt = DateTime.tryParse(revision['created_at']?.toString() ?? '') ?? DateTime.now();
          booking.revisionMessages.add(RevisionChatMessage(
            id: revision['id'].toString(),
            actorRole: revision['actor_role']?.toString() ?? 'Pengguna',
            description: revision['description']?.toString() ?? '',
            createdAt: createdAt,
            revisionType: revision['revision_type']?.toString() ?? 'system',
            oldDate: DateTime.tryParse(revision['old_date']?.toString() ?? ''),
            newDate: DateTime.tryParse(revision['new_date']?.toString() ?? ''),
            status: revision['status']?.toString(),
          ));
          booking.revisions.add('${fmtDate(dateOnly(createdAt))} · ${revision['actor_role']}: ${revision['description']}');
        }

        loaded.add(booking);
      }

      // Hapus hanya booking Customer sebelumnya, jangan menyentuh booking Mitra/demo lain.
      bookings.removeWhere((b) => customerBookingIds.contains(b.id));
      customerBookingIds
        ..clear()
        ..addAll(loadedIds);
      bookings.addAll(loaded);
    } catch (e) {
      customerBookingsError = e.toString();
      debugPrint('Gagal memuat pesanan Customer dari Supabase: $e');
    } finally {
      isLoadingCustomerBookings = false;
      notifyListeners();
    }
  }

  /// Mengambil pesanan yang ditujukan kepada mitra yang sedang login.
  /// Data demo untuk mitra lain tidak disentuh.
  Future<void> loadPartnerBookings() async {
    final partnerId = currentPartnerId;
    if (partnerId == 'p2' && Supabase.instance.client.auth.currentUser == null) {
      return;
    }

    isLoadingPartnerBookings = true;
    partnerBookingsError = null;
    notifyListeners();

    try {
      final rows = await Supabase.instance.client
          .from('bookings')
          .select(
            'id, customer_id, partner_id, customer_name, start_date, days, '
            'location_address, latitude, longitude, notes, payment_method, '
            'price, rate_type, start_time, hours, status',
          )
          .eq('partner_id', partnerId)
          .order('created_at', ascending: false);

      final loaded = <Booking>[];
      _milestoneIds.clear();
      _taskIds.clear();

      for (final raw in rows as List) {
        final data = Map<String, dynamic>.from(raw as Map);
        final bookingId = data['id'].toString();

        final milestoneRows = await Supabase.instance.client
            .from('milestones')
            .select('id, title, sequence')
            .eq('booking_id', bookingId)
            .order('sequence');

        final milestones = <Milestone>[];
        for (final rawMilestone in milestoneRows as List) {
          final milestoneData = Map<String, dynamic>.from(rawMilestone as Map);
          final milestoneId = milestoneData['id'].toString();
          final taskRows = await Supabase.instance.client
              .from('job_tasks')
              .select('id, title, assignee, due_date, status')
              .eq('milestone_id', milestoneId)
              .order('created_at');

          final tasks = <JobTask>[];
          for (final rawTask in taskRows as List) {
            final taskData = Map<String, dynamic>.from(rawTask as Map);
            final task = JobTask(
              title: taskData['title']?.toString() ?? '',
              assignee: taskData['assignee']?.toString() ?? '',
              due: DateTime.tryParse(taskData['due_date']?.toString() ?? '') ??
                  DateTime.now(),
              status: _taskStatusFromDatabase(taskData['status']?.toString()),
            );
            tasks.add(task);
            _taskIds[task] = taskData['id'].toString();
          }

          final milestone = Milestone(
            milestoneData['title']?.toString() ?? '',
            tasks,
          );
          milestones.add(milestone);
          _milestoneIds[milestone] = milestoneId;
        }

        final booking = Booking(
          id: bookingId,
          customerName: data['customer_name']?.toString() ?? 'Pelanggan',
          partnerId: data['partner_id'].toString(),
          start: DateTime.tryParse(data['start_date']?.toString() ?? '') ??
              DateTime.now(),
          days: (data['days'] as num?)?.toInt() ?? 1,
          location: PickedLocation(
            lat: (data['latitude'] as num?)?.toDouble() ?? 0,
            lng: (data['longitude'] as num?)?.toDouble() ?? 0,
            address: data['location_address']?.toString() ?? '',
          ),
          notes: data['notes']?.toString() ?? '',
          payment: (data['payment_method']?.toString().toLowerCase() == 'digital')
              ? PaymentMethod.digital
              : PaymentMethod.tunai,
          price: (data['price'] as num?)?.toInt() ?? 0,
          rateType: data['rate_type']?.toString() ?? 'per_hari',
          startTime: data['start_time']?.toString(),
          hours: (data['hours'] as num?)?.toInt() ?? 0,
          status: _bookingStatusFromDatabase(data['status']?.toString()),
        )..milestones = milestones;

        // Ambil rating dan ulasan yang sudah dikirim Customer.
        final reviewRow = await Supabase.instance.client
            .from('reviews')
            .select('rating, review')
            .eq('booking_id', bookingId)
            .maybeSingle();
        if (reviewRow != null) {
          booking.rating = (reviewRow['rating'] as num?)?.toInt();
          booking.review = reviewRow['review']?.toString();
        }

        final reportRows = await Supabase.instance.client
            .from('progress_reports')
            .select('id, note, is_final, created_at')
            .eq('booking_id', bookingId)
            .order('created_at');

        for (final rawReport in reportRows as List) {
          final reportData = Map<String, dynamic>.from(rawReport as Map);
          final reportId = reportData['id'].toString();
          final photoRows = await Supabase.instance.client
              .from('progress_report_photos')
              .select('storage_path')
              .eq('report_id', reportId);

          final photos = <Uint8List>[];
          for (final rawPhoto in photoRows as List) {
            final photoData = Map<String, dynamic>.from(rawPhoto as Map);
            final path = photoData['storage_path']?.toString();
            if (path == null || path.isEmpty) continue;
            try {
              final bytes = await Supabase.instance.client.storage
                  .from('progress-photos')
                  .download(path);
              photos.add(bytes);
            } catch (e) {
              debugPrint('Gagal mengunduh foto laporan $path: $e');
            }
          }

          booking.reports.add(ProgressReport(
            time: DateTime.tryParse(reportData['created_at']?.toString() ?? '') ??
                DateTime.now(),
            note: reportData['note']?.toString() ?? '',
            photos: photos,
            isFinal: reportData['is_final'] == true,
          ));
        }

        final revisionRows = await Supabase.instance.client
            .from('booking_revisions')
            .select('id, actor_role, description, created_at, revision_type, old_date, new_date, status')
            .eq('booking_id', bookingId)
            .order('created_at');
        for (final rawRevision in revisionRows as List) {
          final revision = Map<String, dynamic>.from(rawRevision as Map);
          final createdAt = DateTime.tryParse(revision['created_at']?.toString() ?? '') ?? DateTime.now();
          booking.revisionMessages.add(RevisionChatMessage(
            id: revision['id'].toString(), actorRole: revision['actor_role']?.toString() ?? 'Pengguna',
            description: revision['description']?.toString() ?? '', createdAt: createdAt,
            revisionType: revision['revision_type']?.toString() ?? 'system',
            oldDate: DateTime.tryParse(revision['old_date']?.toString() ?? ''),
            newDate: DateTime.tryParse(revision['new_date']?.toString() ?? ''),
            status: revision['status']?.toString(),
          ));
        }
        booking.revisionMessages.sort((a, c) => a.createdAt.compareTo(c.createdAt));
        loaded.add(booking);
      }

      bookings.removeWhere((b) => b.partnerId == partnerId);
      bookings.addAll(loaded);
    } catch (e) {
      partnerBookingsError = e.toString();
      debugPrint('Gagal memuat pesanan mitra: $e');
    } finally {
      isLoadingPartnerBookings = false;
      notifyListeners();
    }
  }

  BookingStatus _bookingStatusFromDatabase(String? value) {
    switch ((value ?? '').toLowerCase()) {
      case 'dikonfirmasi':
      case 'confirmed':
        return BookingStatus.dikonfirmasi;
      case 'berjalan':
      case 'in_progress':
        return BookingStatus.berjalan;
      case 'menunggukonfirmasi':
      case 'menunggu_konfirmasi':
      case 'awaiting_confirmation':
        return BookingStatus.menungguKonfirmasi;
      case 'selesai':
      case 'completed':
        return BookingStatus.selesai;
      case 'ditolak':
      case 'rejected':
        return BookingStatus.ditolak;
      case 'dibatalkan':
      case 'cancelled':
      case 'canceled':
        return BookingStatus.dibatalkan;
      default:
        return BookingStatus.diajukan;
    }
  }

  TaskStatus _taskStatusFromDatabase(String? value) {
    switch ((value ?? '').toLowerCase()) {
      case 'proses':
      case 'in_progress':
        return TaskStatus.proses;
      case 'selesai':
      case 'completed':
        return TaskStatus.selesai;
      default:
        return TaskStatus.belum;
    }
  }

  ServiceCategory _categoryFromDatabase(String? value) {
    switch ((value ?? '').toLowerCase()) {
      case 'pertanian':
        return ServiceCategory.pertanian;
      case 'bangunan':
        return ServiceCategory.bangunan;
      case 'angkut':
        return ServiceCategory.angkut;
      case 'elektronik':
        return ServiceCategory.elektronik;
      default:
        return ServiceCategory.lainnya;
    }
  }

  String customerName = 'Pelanggan';

  /// Memperbarui nama Customer di state aplikasi setelah profil tersimpan.
  /// Pemanggilan notifyListeners tetap berada di dalam Store (ChangeNotifier).
  void updateCustomerName(String value) {
    customerName = value;
    notifyListeners();
  }

  bool isLoadingCustomerProfile = false;
  String? customerProfileError;

  /// Memuat nama Customer dari profiles berdasarkan akun Supabase yang login.
  Future<void> loadCurrentCustomer() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;

    if (user == null) {
      customerProfileError = 'Sesi login tidak ditemukan.';
      notifyListeners();
      return;
    }
    if (isLoadingCustomerProfile) return;

    isLoadingCustomerProfile = true;
    customerProfileError = null;
    notifyListeners();

    try {
      final profile = await client
          .from('profiles')
          .select('name')
          .eq('id', user.id)
          .maybeSingle();

      final profileName = profile?['name']?.toString().trim();
      final metadataName = user.userMetadata?['name']?.toString().trim();
      final emailName = user.email?.split('@').first.trim();

      if (profileName != null && profileName.isNotEmpty) {
        customerName = profileName;
      } else if (metadataName != null && metadataName.isNotEmpty) {
        customerName = metadataName;
      } else if (emailName != null && emailName.isNotEmpty) {
        customerName = emailName;
      } else {
        customerName = 'Pelanggan';
      }

      debugPrint('Nama Customer berhasil dimuat: $customerName');
    } catch (e) {
      customerProfileError = e.toString();
      debugPrint('Gagal memuat profil Customer: $e');
    } finally {
      isLoadingCustomerProfile = false;
      notifyListeners();
    }
  }
  // ID mitra mengikuti akun Supabase yang sedang login.
  String currentPartnerId = 'p2'; // fallback hanya selama pemuatan awal
  bool isLoadingCurrentPartner = false;
  String? currentPartnerError;

  final List<Partner> partners = [];
  final List<Booking> bookings = [];
  

  /// Lokasi pelanggan (dipilih lewat GPS / pencarian). Dipakai untuk jarak mitra.
  PickedLocation? myLocation;

  void setMyLocation(PickedLocation l) {
    myLocation = l;
    notifyListeners();
  }

  double? distanceTo(Partner p) {
    final l = myLocation;
    if (l == null) return null;
    return distanceMeters(l.lat, l.lng, p.lat, p.lng);
  }

  Partner partner(String id) => partners.firstWhere((p) => p.id == id);
  Booking booking(String id) => bookings.firstWhere((b) => b.id == id);

  /// Memperbarui nominal dan jenis tarif mitra yang sedang login.
  Future<String?> updateCurrentPartnerRate({
    required int rate,
    required String rateType,
  }) async {
    if (rate <= 0) return 'Tarif harus lebih dari Rp0.';
    const allowed = {'per_jam', 'per_hari', 'per_proyek'};
    if (!allowed.contains(rateType)) return 'Jenis tarif tidak valid.';

    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return 'Sesi login tidak ditemukan.';

    try {
      final updated = await Supabase.instance.client
          .from('partners')
          .update({'rate': rate, 'rate_type': rateType})
          .eq('user_id', user.id)
          .select('id')
          .maybeSingle();
      if (updated == null) {
        return 'Tarif tidak tersimpan. Pastikan akun memiliki izin memperbarui profil mitra.';
      }

      final index = partners.indexWhere((p) => p.id == currentPartnerId);
      if (index >= 0) {
        final old = partners[index];
        partners[index] = Partner(
          id: old.id, name: old.name, category: old.category,
          skills: old.skills, area: old.area, rate: rate, rateType: rateType,
          lat: old.lat, lng: old.lng, members: old.members,
        )..offDays.addAll(old.offDays);
      }
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal memperbarui tarif: $e';
    }
  }

  // ---------- Ketersediaan ----------

  bool _locks(Booking b) =>
      b.status == BookingStatus.dikonfirmasi ||
      b.status == BookingStatus.berjalan ||
      b.status == BookingStatus.menungguKonfirmasi;

  /// Memuat override ketersediaan tanggal spesifik dan jadwal mingguan mitra.
  /// Nilai tanggal spesifik (true/false) mengesampingkan jadwal mingguan.
  Future<bool> loadPartnerAvailability({String? partnerId}) async {
    try {
      var query = Supabase.instance.client
          .from('partner_availability_dates')
          .select('partner_id, availability_date, is_available');
      if (partnerId != null) query = query.eq('partner_id', partnerId);
      final rows = await query;

      var weeklyQuery = Supabase.instance.client
          .from('partner_weekly_availability')
          .select('partner_id, day_of_week, is_available, start_time, end_time');
      if (partnerId != null) weeklyQuery = weeklyQuery.eq('partner_id', partnerId);
      final weeklyRows = await weeklyQuery;

      if (partnerId != null) {
        _weeklyAvailability[partnerId] = <int, Map<String, dynamic>>{};
        _dateAvailability[partnerId] = <String, bool>{};
      } else {
        _weeklyAvailability.clear();
        _dateAvailability.clear();
      }

      for (final raw in weeklyRows as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        final pid = row['partner_id'].toString();
        final weekday = (row['day_of_week'] as num).toInt();
        (_weeklyAvailability[pid] ??= <int, Map<String, dynamic>>{})[weekday] = row;
      }

      for (final raw in rows as List) {
        final row = Map<String, dynamic>.from(raw as Map);
        final pid = row['partner_id'].toString();
        final key = row['availability_date'].toString().substring(0, 10);
        (_dateAvailability[pid] ??= <String, bool>{})[key] = row['is_available'] == true;
      }

      for (final p in partners) {
        p.offDays
          ..clear()
          ..addAll((_dateAvailability[p.id] ?? const <String, bool>{})
              .entries.where((e) => !e.value).map((e) => e.key));
      }
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Gagal memuat ketersediaan mitra: $e');
      return false;
    }
  }

  Map<String, dynamic>? weeklySchedule(String partnerId, int weekday) =>
      _weeklyAvailability[partnerId]?[weekday];

  /// Simpan jam operasional rutin untuk satu hari (1=Senin ... 7=Minggu).
  Future<String?> saveWeeklyAvailability({
    required String partnerId,
    required int weekday,
    required bool isAvailable,
    required String startTime,
    required String endTime,
  }) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return 'Sesi login tidak ditemukan.';
    if (weekday < 1 || weekday > 7) return 'Hari tidak valid.';
    if (isAvailable && startTime.compareTo(endTime) >= 0) {
      return 'Jam selesai harus setelah jam mulai.';
    }
    try {
      await Supabase.instance.client
          .from('partner_weekly_availability')
          .upsert({
        'partner_id': partnerId,
        'day_of_week': weekday,
        'is_available': isAvailable,
        'start_time': startTime,
        'end_time': endTime,
        'updated_at': DateTime.now().toIso8601String(),
      }, onConflict: 'partner_id,day_of_week');
      (_weeklyAvailability[partnerId] ??= <int, Map<String, dynamic>>{})[weekday] = {
        'partner_id': partnerId,
        'day_of_week': weekday,
        'is_available': isAvailable,
        'start_time': startTime,
        'end_time': endTime,
      };
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal menyimpan jam operasional: $e';
    }
  }

  SlotStatus slotStatus(String partnerId, DateTime d) {
    final booked = bookings.any(
      (b) => b.partnerId == partnerId && _locks(b) && b.covers(d),
    );
    if (booked) return SlotStatus.terjadwal;

    final key = dateKey(d);
    final dateOverride = _dateAvailability[partnerId]?.containsKey(key) == true
        ? _dateAvailability[partnerId]![key]
        : null;
    if (dateOverride != null) {
      return dateOverride ? SlotStatus.tersedia : SlotStatus.tidakTersedia;
    }
    if (partner(partnerId).offDays.contains(key)) return SlotStatus.tidakTersedia;

    final weekly = _weeklyAvailability[partnerId]?[d.weekday];
    if (weekly != null && weekly['is_available'] != true) {
      return SlotStatus.tidakTersedia;
    }
    return SlotStatus.tersedia;
  }

  /// Hari-hari yang bentrok (libur mitra / sudah terjadwal).
  List<DateTime> conflictDays(
    String partnerId,
    DateTime start,
    int days, {
    String? ignoreId,
    bool includeBookings = true,
  }) {
    final res = <DateTime>[];
    for (var i = 0; i < days; i++) {
      final d = DateTime(start.year, start.month, start.day + i);
      final key = dateKey(d);
      final dateOverrides = _dateAvailability[partnerId];
      final hasDateOverride = dateOverrides?.containsKey(key) == true;
      final weekly = _weeklyAvailability[partnerId]?[d.weekday];
      final off = hasDateOverride
          ? dateOverrides![key] != true
          : partner(partnerId).offDays.contains(key) ||
              (weekly != null && weekly['is_available'] != true);
      final booked = includeBookings && bookings.any(
        (b) =>
            b.id != ignoreId &&
            b.partnerId == partnerId &&
            _locks(b) &&
            b.covers(d) &&
            b.rateType != 'per_jam',
      );
      if (off || booked) res.add(d);
    }
    return res;
  }

  /// Toggle ketersediaan tanggal dan simpan permanen ke Supabase.
  Future<String?> toggleOff(String partnerId, DateTime d) async {
    if (slotStatus(partnerId, d) == SlotStatus.terjadwal) {
      return 'Tanggal ini sudah terjadwal, tidak bisa diubah.';
    }
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return 'Sesi login tidak ditemukan.';
    final key = dateKey(d);
    final dates = _dateAvailability.putIfAbsent(partnerId, () => <String, bool>{});

    // Gunakan status efektif kalender sebagai dasar toggle. Jika saat ini hijau,
    // klik akan menyimpan false; jika abu-abu, klik akan menyimpan true.
    final makeAvailable = slotStatus(partnerId, d) == SlotStatus.tidakTersedia;
    try {
      await Supabase.instance.client.from('partner_availability_dates').upsert({
        'partner_id': partnerId,
        'availability_date': key,
        'is_available': makeAvailable,
        'updated_at': DateTime.now().toIso8601String(),
      }, onConflict: 'partner_id,availability_date');
      dates[key] = makeAvailable;
      final pIndex = partners.indexWhere((p) => p.id == partnerId);
      if (pIndex >= 0) {
        if (makeAvailable) {
          partners[pIndex].offDays.remove(key);
        } else {
          partners[pIndex].offDays.add(key);
        }
      }
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal menyimpan ketersediaan: $e';
    }
  }

  // ---------- Pesanan ----------

  String _log(String who, String text) =>
      '${fmtDate(dateOnly(DateTime.now()))} · $who: $text';

  int? _timeToMinutes(String value) {
    final normalized = value.length >= 5 ? value.substring(0, 5) : value;
    final parts = normalized.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      return null;
    }
    return hour * 60 + minute;
  }

  Future<String?> createBooking({
    required String partnerId,
    required DateTime start,
    required int days,
    required PickedLocation location,
    required String notes,
    required PaymentMethod payment,
    String rateType = 'per_hari',
    String? startTime,
    int hours = 0,
  }) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      return 'Sesi login tidak ditemukan. Silakan login kembali.';
    }

    // Ambil ulang aturan mingguan dan override tanggal dari server sebelum validasi.
    final availabilityLoaded = await loadPartnerAvailability(partnerId: partnerId);
    if (!availabilityLoaded) {
      return 'Ketersediaan mitra gagal dimuat. Periksa koneksi lalu coba lagi.';
    }
    final s = dateOnly(start);
    try {
      final p = partner(partnerId);
      final effectiveType = p.rateType;
      if (rateType != effectiveType) {
        return 'Jenis tarif mitra berubah. Muat ulang halaman lalu coba lagi.';
      }

      // Untuk tarif harian/proyek, satu tanggal hanya dapat memiliki satu pekerjaan.
      // Untuk tarif per jam, bentrok dihitung berdasarkan rentang jam, bukan satu hari penuh.
      final c = conflictDays(
        partnerId, s, days, includeBookings: effectiveType != 'per_jam');
      if (c.isNotEmpty) {
        return 'Jadwal bentrok pada ${fmtDate(c.first)}. Pilih tanggal lain.';
      }

      if (effectiveType == 'per_jam') {
        if (startTime == null || hours < 1 || hours > 12) {
          return 'Pilih jam mulai dan durasi 1–12 jam.';
        }
        final startMinute = _timeToMinutes(startTime);
        if (startMinute == null || startMinute + hours * 60 > 24 * 60) {
          return 'Jam mulai atau durasi pekerjaan tidak valid.';
        }

        // Ambil booking aktif langsung dari Supabase agar tidak bergantung pada cache.
        final activeRows = await Supabase.instance.client
            .from('bookings')
            .select('id, start_date, days, rate_type, start_time, hours, status')
            .eq('partner_id', partnerId)
            .inFilter('status', ['dikonfirmasi', 'berjalan', 'menunggu_konfirmasi']);
        for (final raw in activeRows as List) {
          final row = Map<String, dynamic>.from(raw as Map);
          final existingStart = DateTime.tryParse(row['start_date']?.toString() ?? '');
          if (existingStart == null) continue;
          final existingDays = (row['days'] as num?)?.toInt() ?? 1;
          final coversSelectedDate = !s.isBefore(dateOnly(existingStart)) &&
              !s.isAfter(DateTime(existingStart.year, existingStart.month, existingStart.day + existingDays - 1));
          if (!coversSelectedDate) continue;

          if (row['rate_type']?.toString() != 'per_jam') {
            return 'Mitra sudah memiliki pekerjaan pada tanggal ${fmtDate(s)}.';
          }
          final existingTime = row['start_time']?.toString();
          final existingHours = (row['hours'] as num?)?.toInt() ?? 0;
          final existingMinute = existingTime == null ? null : _timeToMinutes(existingTime);
          if (existingMinute == null || existingHours < 1) {
            return 'Mitra sudah memiliki jadwal pada tanggal ${fmtDate(s)}.';
          }
          final overlaps = startMinute < existingMinute + existingHours * 60 &&
              existingMinute < startMinute + hours * 60;
          if (overlaps) {
            return 'Jam tersebut bentrok dengan pesanan lain. Silakan pilih jam berbeda.';
          }
        }
      }

      final profile = await Supabase.instance.client
          .from('profiles')
          .select('name')
          .eq('id', user.id)
          .maybeSingle();

      final name = profile?['name']?.toString().trim();
      final resolvedCustomerName =
          (name == null || name.isEmpty) ? customerName : name;
      if (effectiveType == 'per_jam') {
        final weekly = weeklySchedule(partnerId, s.weekday);
        if (weekly != null && weekly['is_available'] == true) {
          final open = (weekly['start_time'] ?? '00:00').toString().substring(0, 5);
          final close = (weekly['end_time'] ?? '23:59').toString().substring(0, 5);
          int toMin(String t) =>
              int.parse(t.substring(0, 2)) * 60 + int.parse(t.substring(3, 5));
          final selectedStartTime = startTime!;
          if (toMin(selectedStartTime) < toMin(open) ||
              toMin(selectedStartTime) + hours * 60 > toMin(close)) {
            return 'Jam pekerjaan berada di luar jam operasional mitra ($open–$close).';
          }
        }
      }
      final price = effectiveType == 'per_proyek'
          ? p.rate
          : effectiveType == 'per_jam'
              ? p.rate * hours
              : p.rate * days;

      final inserted = await Supabase.instance.client
          .from('bookings')
          .insert({
            'customer_id': user.id,
            'partner_id': partnerId,
            'customer_name': resolvedCustomerName,
            'start_date': dateKey(s),
            'days': days,
            'location_address': location.address,
            'latitude': location.lat,
            'longitude': location.lng,
            'notes': notes,
            'payment_method':
                payment == PaymentMethod.digital ? 'digital' : 'tunai',
            'price': price,
            'rate_type': effectiveType,
            'start_time': startTime,
            'hours': effectiveType == 'per_jam' ? hours : 0,
            'status': 'diajukan',
          })
          .select('id')
          .single();

      final bookingId = inserted['id'].toString();

      await Supabase.instance.client.from('booking_revisions').insert({
        'booking_id': bookingId,
        'actor_role': 'Pelanggan',
        'description':
            'Pesanan diajukan (${fmtDate(s)}, $days hari, ${rupiah(price)}).',
      });

      final booking = Booking(
        id: bookingId,
        customerName: resolvedCustomerName,
        partnerId: partnerId,
        start: s,
        days: days,
        location: location,
        notes: notes,
        payment: payment,
        price: price,
        rateType: effectiveType,
        startTime: startTime,
        hours: effectiveType == 'per_jam' ? hours : 0,
      );
      bookings.add(booking);
      customerBookingIds.add(bookingId);
      notifyListeners();
      return null;
    } catch (e) {
      debugPrint('Gagal membuat pesanan di Supabase: $e');
      return 'Pesanan gagal disimpan: $e';
    }
  }

  Future<String?> accept(String id) async {
    final b = booking(id);
    final c = conflictDays(b.partnerId, b.start, b.days, ignoreId: id);
    if (c.isNotEmpty) {
      return 'Tidak bisa diterima: jadwal bentrok pada ${fmtDate(c.first)}.';
    }

    try {
      final client = Supabase.instance.client;
      await client.from('bookings').update({
        'status': 'dikonfirmasi',
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', id);

      final defaults = _defaultMilestones(b, partner(b.partnerId).name);
      for (var i = 0; i < defaults.length; i++) {
        final milestone = defaults[i];
        final inserted = await client.from('milestones').insert({
          'booking_id': id,
          'title': milestone.title,
          'sequence': i + 1,
        }).select('id').single();

        final milestoneId = inserted['id'].toString();
        for (final task in milestone.tasks) {
          await client.from('job_tasks').insert({
            'milestone_id': milestoneId,
            'title': task.title,
            'assignee': task.assignee,
            'due_date': dateKey(task.due),
            'status': 'belum',
          });
        }
      }

      await client.from('booking_revisions').insert({
        'booking_id': id,
        'actor_role': 'Mitra',
        'description': 'Pesanan diterima, jadwal dikunci.',
      });

      b.status = BookingStatus.dikonfirmasi;
      b.milestones = defaults;
      b.revisions.add(_log('Mitra', 'Pesanan diterima, jadwal dikunci.'));
      notifyListeners();
      await loadPartnerBookings();
      return null;
    } catch (e) {
      return 'Gagal menerima pesanan: $e';
    }
  }

  Future<String?> reject(String id) async {
    final b = booking(id);
    try {
      await Supabase.instance.client.from('bookings').update({
        'status': 'ditolak',
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', id);

      await Supabase.instance.client.from('booking_revisions').insert({
        'booking_id': id,
        'actor_role': 'Mitra',
        'description': 'Pesanan ditolak.',
      });

      b.status = BookingStatus.ditolak;
      b.revisions.add(_log('Mitra', 'Pesanan ditolak.'));
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal menolak pesanan: $e';
    }
  }

  void cancel(String id) {
    final b = booking(id);
    b.status = BookingStatus.dibatalkan;
    b.revisions.add(_log('Pelanggan', 'Pesanan dibatalkan.'));
    notifyListeners();
  }

  Future<String?> start(String id) async {
    try {
      await Supabase.instance.client.from('bookings').update({
        'status': 'berjalan',
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', id);
      booking(id).status = BookingStatus.berjalan;
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal memulai pekerjaan: $e';
    }
  }

  int pendingTasks(String id) => booking(id)
      .milestones
      .expand((m) => m.tasks)
      .where((t) => t.status != TaskStatus.selesai)
      .length;

  String _imageContentType(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 && bytes[1] == 0x50 &&
        bytes[2] == 0x4E && bytes[3] == 0x47) {
      return 'image/png';
    }
    if (bytes.length >= 12 &&
        String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
        String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
      return 'image/webp';
    }
    return 'application/octet-stream';
  }

  /// Menyimpan laporan ke database dan foto ke bucket Storage privat.
  Future<String?> addReport(
    String id,
    String note,
    List<Uint8List> photos,
  ) async {
    try {
      final client = Supabase.instance.client;
      final inserted = await client.from('progress_reports').insert({
        'booking_id': id,
        'note': note,
        'is_final': false,
      }).select('id, created_at').single();

      final reportId = inserted['id'].toString();

      for (var i = 0; i < photos.length; i++) {
        final bytes = photos[i];
        if (bytes.isEmpty) continue;
        final contentType = _imageContentType(bytes);
        if (!contentType.startsWith('image/')) {
          throw Exception('Format foto ke-${i + 1} tidak dikenali. Gunakan JPG, PNG, atau WEBP.');
        }

        final extension = switch (contentType) {
          'image/png' => 'png',
          'image/webp' => 'webp',
          _ => 'jpg',
        };
        final path = '$id/$reportId/${DateTime.now().microsecondsSinceEpoch}_$i.$extension';

        await client.storage.from('progress-photos').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(
            contentType: contentType,
            upsert: false,
          ),
        );

        await client.from('progress_report_photos').insert({
          'report_id': reportId,
          'storage_path': path,
        });
      }

      booking(id).reports.add(ProgressReport(
        time: DateTime.tryParse(inserted['created_at']?.toString() ?? '') ??
            DateTime.now(),
        note: note,
        photos: List.of(photos),
      ));
      notifyListeners();
      return null;
    } catch (e) {
      debugPrint('Gagal menyimpan laporan progres: $e');
      return 'Gagal menyimpan laporan progres: $e';
    }
  }

  /// Mitra menandai selesai: semua tugas harus selesai + minimal 1 foto bukti.
  Future<String?> markDone(
    String id,
    String note,
    List<Uint8List> photos,
  ) async {
    final b = booking(id);
    final pending = pendingTasks(id);
    if (pending > 0) return 'Masih ada $pending tugas yang belum selesai.';
    if (photos.isEmpty) return 'Tambahkan minimal 1 foto bukti penyelesaian.';

    try {
      final client = Supabase.instance.client;
      final inserted = await client.from('progress_reports').insert({
        'booking_id': id,
        'note': note,
        'is_final': true,
      }).select('id, created_at').single();

      final reportId = inserted['id'].toString();
      for (var i = 0; i < photos.length; i++) {
        final bytes = photos[i];
        if (bytes.isEmpty) continue;
        final contentType = _imageContentType(bytes);
        if (!contentType.startsWith('image/')) {
          throw Exception('Format foto ke-${i + 1} tidak dikenali. Gunakan JPG, PNG, atau WEBP.');
        }

        final extension = switch (contentType) {
          'image/png' => 'png',
          'image/webp' => 'webp',
          _ => 'jpg',
        };
        final path = '$id/$reportId/${DateTime.now().microsecondsSinceEpoch}_$i.$extension';

        await client.storage.from('progress-photos').uploadBinary(
          path,
          bytes,
          fileOptions: FileOptions(contentType: contentType, upsert: false),
        );

        await client.from('progress_report_photos').insert({
          'report_id': reportId,
          'storage_path': path,
        });
      }

      await client.from('bookings').update({
        'status': 'menunggu_konfirmasi',
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', id);

      await client.from('booking_revisions').insert({
        'booking_id': id,
        'actor_role': 'Mitra',
        'description': 'Pekerjaan ditandai selesai (disertai bukti foto).',
      });

      b.reports.add(ProgressReport(
        time: DateTime.tryParse(inserted['created_at']?.toString() ?? '') ??
            DateTime.now(),
        note: note,
        photos: List.of(photos),
        isFinal: true,
      ));
      b.status = BookingStatus.menungguKonfirmasi;
      b.revisions.add(_log('Mitra', 'Pekerjaan ditandai selesai (disertai bukti foto).'));
      notifyListeners();
      return null;
    } catch (e) {
      debugPrint('Gagal mengirim bukti penyelesaian: $e');
      return 'Gagal mengirim bukti penyelesaian: $e';
    }
  }

  Future<String?> confirmDone(String id, int rating, String review) async {
    if (rating < 1 || rating > 5) return 'Rating harus antara 1 sampai 5.';

    try {
      final result = await Supabase.instance.client.rpc(
        'confirm_booking_and_review',
        params: {
          'p_booking_id': id,
          'p_rating': rating,
          'p_review': review.trim().isEmpty ? null : review.trim(),
        },
      );

      if (result != true) {
        return 'Konfirmasi belum berhasil. Periksa status pesanan.';
      }

      final b = booking(id);
      b.status = BookingStatus.selesai;
      b.rating = rating;
      b.review = review.trim().isEmpty ? null : review.trim();
      b.revisions.add(_log('Pelanggan', 'Menyelesaikan pesanan (rating $rating/5).'));
      notifyListeners();
      return null;
    } catch (e) {
      debugPrint('Gagal konfirmasi selesai dan menyimpan rating: $e');
      return 'Gagal menyimpan konfirmasi dan rating: $e';
    }
  }

  Future<String?> addRevision(String id, String who, String text) async {
    final b = booking(id);
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return 'Sesi login tidak ditemukan.';
    try {
      final row = await Supabase.instance.client.from('booking_revisions').insert({
        'booking_id': id,
        'actor_role': who,
        'description': text.trim(),
        'revision_type': 'chat',
        'status': 'sent',
      }).select('id, created_at').single();
      final createdAt = DateTime.tryParse(row['created_at']?.toString() ?? '') ?? DateTime.now();
      b.revisionMessages.add(RevisionChatMessage(
        id: row['id'].toString(), actorRole: who, description: text.trim(),
        createdAt: createdAt, revisionType: 'chat', status: 'sent',
      ));
      b.revisionMessages.sort((a, c) => a.createdAt.compareTo(c.createdAt));
      notifyListeners();
      return null;
    } catch (e) { return 'Pesan gagal dikirim: $e'; }
  }

  Future<String?> proposeBookingDate(String id, String who, DateTime newDate) async {
    final b = booking(id);
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return 'Sesi login tidak ditemukan.';
    if (b.status == BookingStatus.selesai || b.status == BookingStatus.dibatalkan || b.status == BookingStatus.ditolak) {
      return 'Pesanan ini tidak dapat direvisi.';
    }
    try {
      final oldDate = DateTime(b.start.year, b.start.month, b.start.day);
      final nextDate = DateTime(newDate.year, newDate.month, newDate.day);
      final row = await Supabase.instance.client.from('booking_revisions').insert({
        'booking_id': id, 'actor_role': who,
        'description': 'Mengajukan perubahan jadwal: ${fmtDate(oldDate)} menjadi ${fmtDate(nextDate)}.',
        'revision_type': 'date', 'old_date': _isoDate(oldDate),
        'new_date': _isoDate(nextDate), 'status': 'pending',
      }).select('id, created_at').single();
      final createdAt = DateTime.tryParse(row['created_at']?.toString() ?? '') ?? DateTime.now();
      b.revisionMessages.add(RevisionChatMessage(
        id: row['id'].toString(), actorRole: who,
        description: 'Mengajukan perubahan jadwal.', createdAt: createdAt,
        revisionType: 'date', oldDate: oldDate, newDate: nextDate, status: 'pending',
      ));
      b.revisionMessages.sort((a, c) => a.createdAt.compareTo(c.createdAt));
      notifyListeners();
      return null;
    } catch (e) { return 'Pengajuan jadwal gagal: $e'; }
  }

  Future<String?> respondBookingDate(String id, RevisionChatMessage request, bool approved, String who) async {
    final b = booking(id);
    if (request.status != 'pending' || request.newDate == null) return 'Pengajuan ini sudah diproses.';
    try {
      final client = Supabase.instance.client;
      if (approved) {
        final conflicts = conflictDays(b.partnerId, request.newDate!, b.days, ignoreId: id);
        if (conflicts.isNotEmpty) return 'Jadwal bentrok pada ${fmtDate(conflicts.first)}. Perubahan tidak dapat disetujui.';
        await client.from('bookings').update({
          'start_date': _isoDate(request.newDate!),
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('id', id);
        b.start = DateTime(request.newDate!.year, request.newDate!.month, request.newDate!.day);
      }
      await client.from('booking_revisions').update({'status': approved ? 'approved' : 'rejected'}).eq('id', request.id);
      final message = approved ? 'Menyetujui perubahan jadwal menjadi ${fmtDate(request.newDate!)}.' : 'Menolak perubahan jadwal.';
      final row = await client.from('booking_revisions').insert({
        'booking_id': id, 'actor_role': who, 'description': message,
        'revision_type': 'chat', 'status': 'sent',
      }).select('id, created_at').single();
      request = RevisionChatMessage(id: request.id, actorRole: request.actorRole,
        description: request.description, createdAt: request.createdAt,
        revisionType: request.revisionType, oldDate: request.oldDate,
        newDate: request.newDate, status: approved ? 'approved' : 'rejected');
      final createdAt = DateTime.tryParse(row['created_at']?.toString() ?? '') ?? DateTime.now();
      b.revisionMessages.removeWhere((m) => m.id == request.id);
      b.revisionMessages.add(request);
      b.revisionMessages.add(RevisionChatMessage(id: row['id'].toString(), actorRole: who,
        description: message, createdAt: createdAt, revisionType: 'chat', status: 'sent'));
      b.revisionMessages.sort((a, c) => a.createdAt.compareTo(c.createdAt));
      notifyListeners();
      return null;
    } catch (e) { return 'Gagal memproses persetujuan: $e'; }
  }


  String _isoDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ---------- Tugas ----------

  Future<String?> setTaskStatus(JobTask task, TaskStatus status) async {
    final taskId = _taskIds[task];
    if (taskId == null) {
      return 'ID tugas tidak ditemukan. Muat ulang halaman pekerjaan.';
    }

    final value = switch (status) {
      TaskStatus.belum => 'belum',
      TaskStatus.proses => 'proses',
      TaskStatus.selesai => 'selesai',
    };

    try {
      await Supabase.instance.client
          .from('job_tasks')
          .update({'status': value})
          .eq('id', taskId);
      task.status = status;
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal memperbarui status tugas: $e';
    }
  }

  Future<String?> addTask(
    Milestone milestone,
    String title,
    String assignee,
    DateTime due,
  ) async {
    final milestoneId = _milestoneIds[milestone];
    if (milestoneId == null) {
      return 'ID tahapan tidak ditemukan. Muat ulang halaman pekerjaan.';
    }

    try {
      final inserted = await Supabase.instance.client
          .from('job_tasks')
          .insert({
            'milestone_id': milestoneId,
            'title': title,
            'assignee': assignee,
            'due_date': dateKey(due),
            'status': 'belum',
          })
          .select('id')
          .single();

      final task = JobTask(
        title: title,
        assignee: assignee,
        due: due,
      );
      milestone.tasks.add(task);
      _taskIds[task] = inserted['id'].toString();
      notifyListeners();
      return null;
    } catch (e) {
      return 'Gagal menambahkan tugas: $e';
    }
  }

  List<Milestone> _defaultMilestones(Booking b, String who) => [
        Milestone('Milestone 1 · Persiapan', [
          JobTask(title: 'Survei lokasi & siapkan alat', assignee: who, due: b.start),
        ]),
        Milestone('Milestone 2 · Pengerjaan', [
          JobTask(title: 'Pengerjaan utama', assignee: who, due: b.end),
        ]),
        Milestone('Milestone 3 · Finalisasi', [
          JobTask(title: 'Rapikan & dokumentasi hasil', assignee: who, due: b.end),
        ]),
      ];

  // ---------- Performa mitra ----------

  List<PartnerReview> reviewsOf(String pid) =>
      List.unmodifiable(_partnerReviews[pid] ?? const <PartnerReview>[]);

  double? avgRating(String pid) {
    final r = reviewsOf(pid);
    if (r.isEmpty) return null;
    return r.fold<int>(0, (sum, review) => sum + review.rating) / r.length;
  }

  int reviewCount(String pid) => reviewsOf(pid).length;

  int completedCount(String pid) => bookings
      .where((b) => b.partnerId == pid && b.status == BookingStatus.selesai)
      .length;

  String badge(String pid) {
    final done = completedCount(pid);
    final avg = avgRating(pid) ?? 0;
    if (done >= 3 && avg >= 4.5) return 'Mitra Terpercaya';
    if (done >= 1) return 'Mitra Aktif';
    return 'Mitra Baru';
  }

  String ratingText(String pid) {
    final avg = avgRating(pid);
    if (avg == null) return 'Baru';
    return avg.toStringAsFixed(1);
  }

  // ---------- Data contoh ----------

  void _seed() {
    final today = dateOnly(DateTime.now());
    DateTime plus(int n) => DateTime(today.year, today.month, today.day + n);

    partners.addAll([
      Partner(id: 'p1', name: 'Pak Slamet', category: ServiceCategory.pertanian,
          skills: 'Buruh tani: tanam, panen, olah lahan', area: 'Sukolilo',
          rate: 150000, lat: -7.2905, lng: 112.7950),
      Partner(id: 'p2', name: 'Tim Karya Bangun', category: ServiceCategory.bangunan,
          skills: 'Tukang bangunan: renovasi, cat, pasang keramik', area: 'Rungkut',
          rate: 350000, lat: -7.3290, lng: 112.7690, members: 2),
      Partner(id: 'p3', name: 'Mas Dimas Angkut', category: ServiceCategory.angkut,
          skills: 'Pindahan rumah, angkut barang (pickup)', area: 'Gubeng',
          rate: 250000, lat: -7.2755, lng: 112.7490),
      Partner(id: 'p4', name: 'Rudi Servis Elektronik', category: ServiceCategory.elektronik,
          skills: 'Servis TV, kulkas, mesin cuci, AC', area: 'Wonokromo',
          rate: 100000, lat: -7.3050, lng: 112.7370),
      Partner(id: 'p5', name: 'Andi Kuli Panggul', category: ServiceCategory.lainnya,
          skills: 'Kuli angkut, bongkar muat', area: 'Tambaksari',
          rate: 120000, lat: -7.2570, lng: 112.7660),
    ]);
    partner('p1').offDays.add(dateKey(plus(1)));

    const home = PickedLocation(
      lat: -7.2467, lng: 112.7889,
      address: 'Jl. Kenjeran No. 12, Surabaya, Jawa Timur',
    );

    final b1 = Booking(
      id: 'b1', customerName: customerName, partnerId: 'p2',
      start: plus(2), days: 3, location: home,
      notes: 'Cat ulang ruang tamu dan teras.',
      payment: PaymentMethod.tunai, price: 350000 * 3,
      status: BookingStatus.dikonfirmasi,
    );
    b1.milestones = _defaultMilestones(b1, 'Tim Karya Bangun');
    b1.revisions.add(_log('Pelanggan', 'Pesanan diajukan.'));
    b1.revisions.add(_log('Mitra', 'Pesanan diterima, jadwal dikunci.'));

    final b2 = Booking(
      id: 'b2', customerName: 'Sari Wulandari', partnerId: 'p2',
      start: plus(7), days: 2,
      location: const PickedLocation(
        lat: -7.3180, lng: 112.7800,
        address: 'Perum Wiguna Blok C5, Rungkut, Surabaya',
      ),
      notes: 'Pasang keramik dapur.',
      payment: PaymentMethod.digital, price: 350000 * 2,
    );
    b2.revisions.add(_log('Pelanggan', 'Pesanan diajukan.'));

    final b3 = Booking(
      id: 'b3', customerName: customerName, partnerId: 'p2',
      start: plus(-10), days: 2, location: home,
      notes: 'Perbaiki pagar.',
      payment: PaymentMethod.digital, price: 350000 * 2,
      status: BookingStatus.selesai,
    )
      ..rating = 5
      ..review = 'Rapi dan tepat waktu.';
    b3.milestones = _defaultMilestones(b3, 'Tim Karya Bangun');
    for (final t in b3.milestones.expand((m) => m.tasks)) {
      t.status = TaskStatus.selesai;
    }
    b3.reports.add(ProgressReport(
      time: plus(-9),
      note: 'Pagar selesai dicat dan dipasang.',
      photos: [],
      isFinal: true,
    ));

    bookings.addAll([b1, b2, b3]);
  }
}
