import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'main.dart' show RoleGate;
import 'store.dart';
import 'ui.dart';

class AccountPage extends StatefulWidget {
  const AccountPage({super.key, required this.role, required this.displayName});
  final String role;
  final String displayName;

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  final _skills = TextEditingController();
  final _area = TextEditingController();
  final _supabase = Supabase.instance.client;
  bool _loading = true;
  bool _saving = false;
  String _email = '-';
  String _avatarUrl = '';
  String _category = 'lainnya';
  Uint8List? _avatarBytes;
  String? _avatarName;

  bool get _isPartner => widget.role == 'partner';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _address.dispose();
    _skills.dispose();
    _area.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return;
    try {
      final profile = await _supabase.from('profiles').select('name,email,phone,address,avatar_url').eq('id', user.id).maybeSingle();
      if (profile != null) {
        _name.text = profile['name']?.toString() ?? widget.displayName;
        _phone.text = profile['phone']?.toString() ?? '';
        _address.text = profile['address']?.toString() ?? '';
        _avatarUrl = profile['avatar_url']?.toString() ?? '';
        _email = profile['email']?.toString() ?? user.email ?? '-';
      } else {
        _name.text = widget.displayName;
        _email = user.email ?? '-';
      }
      if (_isPartner) {
        final partner = await _supabase.from('partners').select('name,category,skills,area').eq('user_id', user.id).maybeSingle();
        if (partner != null) {
          _name.text = partner['name']?.toString() ?? _name.text;
          _category = partner['category']?.toString() ?? 'lainnya';
          _skills.text = partner['skills']?.toString() ?? '';
          _area.text = partner['area']?.toString() ?? '';
        }
      }
    } catch (e) {
      _message('Gagal memuat profil: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _message(String message, {bool success = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), backgroundColor: success ? Colors.green.shade700 : Colors.red.shade700));
  }

  Future<void> _pickAvatar() async {
    try {
      final file = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 82, maxWidth: 1000);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) {
        _message('Ukuran foto maksimal 5 MB.');
        return;
      }
      setState(() { _avatarBytes = bytes; _avatarName = file.name; });
    } catch (e) {
      _message('Tidak dapat memilih foto: $e');
    }
  }

  Future<String?> _uploadAvatar(String userId) async {
    final bytes = _avatarBytes;
    if (bytes == null) return _avatarUrl.isEmpty ? null : _avatarUrl;
    final extension = (_avatarName?.split('.').last.toLowerCase() ?? 'jpg');
    final safeExt = ['jpg', 'jpeg', 'png', 'webp'].contains(extension) ? extension : 'jpg';
    final path = '$userId/avatar.$safeExt';
    await _supabase.storage.from('profile-photos').uploadBinary(
      path, bytes,
      fileOptions: FileOptions(upsert: true, contentType: 'image/$safeExt'),
    );
    final publicUrl = _supabase.storage.from('profile-photos').getPublicUrl(path);
    // Cache-busting: URL berubah setiap kali foto diganti agar Flutter/Web
    // tidak terus menampilkan gambar lama dari cache.
    return '$publicUrl?v=${DateTime.now().millisecondsSinceEpoch}';
  }

  Future<void> _save() async {
    final user = _supabase.auth.currentUser;
    if (user == null) { _message('Sesi login tidak ditemukan.'); return; }
    if (_name.text.trim().isEmpty) { _message('Nama tidak boleh kosong.'); return; }
    setState(() => _saving = true);
    try {
      final avatar = await _uploadAvatar(user.id);
      await _supabase.from('profiles').update({
        'name': _name.text.trim(),
        'phone': _phone.text.trim(),
        'address': _address.text.trim(),
        if (avatar != null) 'avatar_url': avatar,
        'updated_at': DateTime.now().toIso8601String(),
      }).eq('id', user.id);
      if (_isPartner) {
        await _supabase.from('partners').update({
          'name': _name.text.trim(),
          'category': _category,
          'skills': _skills.text.trim(),
          'area': _area.text.trim(),
        }).eq('user_id', user.id);
        await store.loadCurrentPartner();
      } else {
        store.updateCustomerName(_name.text.trim());
      }
      if (avatar != null) _avatarUrl = avatar;
      _avatarBytes = null;
      if (mounted) _message('Profil berhasil diperbarui.', success: true);
    } catch (e) {
      _message('Gagal menyimpan profil: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logout() async {
    try {
      await _supabase.auth.signOut();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const RoleGate()), (route) => false);
    } catch (e) { _message('Gagal keluar: $e'); }
  }

  @override
  Widget build(BuildContext context) {
    final initial = _name.text.trim().isEmpty ? '?' : _name.text.trim()[0].toUpperCase();
    return Scaffold(
      backgroundColor: const Color(0xFFF6F8FB),
      appBar: AppBar(title: const Text('Akun Saya'), backgroundColor: Colors.white, foregroundColor: kInk, elevation: 0),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(20), children: [
              Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(22), boxShadow: kCardShadow), child: Column(children: [
                GestureDetector(onTap: _pickAvatar, child: Stack(children: [
                  CircleAvatar(radius: 44, backgroundColor: kPrimary, backgroundImage: _avatarBytes != null ? MemoryImage(_avatarBytes!) : (_avatarUrl.isNotEmpty ? NetworkImage(_avatarUrl) : null) as ImageProvider?, child: _avatarBytes == null && _avatarUrl.isEmpty ? Text(initial, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)) : null),
                  Positioned(right: 0, bottom: 0, child: CircleAvatar(radius: 15, backgroundColor: kPrimary, child: const Icon(Icons.camera_alt, size: 16, color: Colors.white))),
                ])),
                const SizedBox(height: 8), const Text('Ketuk foto untuk mengganti', style: TextStyle(color: kMuted, fontSize: 12)),
                const SizedBox(height: 8), Text(_email, style: const TextStyle(color: kMuted)),
              ])),
              const SizedBox(height: 18),
              _field('Nama lengkap', _name, Icons.person_outline),
              _field('Nomor telepon', _phone, Icons.phone_outlined, keyboard: TextInputType.phone),
              _field('Alamat', _address, Icons.location_on_outlined, maxLines: 2),
              if (_isPartner) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(value: _category, decoration: const InputDecoration(labelText: 'Kategori jasa', border: OutlineInputBorder()), items: const [
                  DropdownMenuItem(value: 'pertanian', child: Text('Pertanian')),
                  DropdownMenuItem(value: 'bangunan', child: Text('Bangunan')),
                  DropdownMenuItem(value: 'angkut', child: Text('Angkut')),
                  DropdownMenuItem(value: 'elektronik', child: Text('Servis Elektronik')),
                  DropdownMenuItem(value: 'lainnya', child: Text('Lainnya')),
                ], onChanged: (v) { if (v != null) setState(() => _category = v); }),
                const SizedBox(height: 12),
                _field('Keahlian / deskripsi jasa', _skills, Icons.handyman_outlined, maxLines: 3),
                _field('Area layanan', _area, Icons.map_outlined),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(onPressed: _saving ? null : _save, icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_outlined), label: Text(_saving ? 'Menyimpan...' : 'Simpan Perubahan'), style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 15))),
              const SizedBox(height: 12),
              OutlinedButton.icon(onPressed: _logout, icon: const Icon(Icons.logout_rounded), label: const Text('Keluar dari Akun'), style: OutlinedButton.styleFrom(foregroundColor: Colors.red.shade700, side: BorderSide(color: Colors.red.shade200), padding: const EdgeInsets.symmetric(vertical: 15), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)))),
            ]),
    );
  }

  Widget _field(String label, TextEditingController controller, IconData icon, {TextInputType? keyboard, int maxLines = 1}) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(controller: controller, keyboardType: keyboard, maxLines: maxLines, decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon), border: const OutlineInputBorder(), filled: true, fillColor: Colors.white)),
  );
}
