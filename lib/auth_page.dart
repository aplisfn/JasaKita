
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'customer.dart';
import 'admin_dashboard.dart';
import 'partner.dart';

class AuthPage extends StatefulWidget {
  const AuthPage({
    super.key,
    required this.role,
  });

  final String role;

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _formKey = GlobalKey<FormState>();

  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _skillsController = TextEditingController();
  final _areaController = TextEditingController();
  final _rateController = TextEditingController();
  String _selectedCategory = 'pertanian';

  static const List<Map<String, String>> _categories = [
    {'value': 'pertanian', 'label': 'Pertanian'},
    {'value': 'bangunan', 'label': 'Bangunan'},
    {'value': 'angkut', 'label': 'Angkut'},
    {'value': 'elektronik', 'label': 'Elektronik'},
    {'value': 'lainnya', 'label': 'Lainnya'},
  ];

  bool _isRegister = false;
  bool _isLoading = false;
  bool _obscurePassword = true;

  SupabaseClient get _supabase => Supabase.instance.client;

  bool get _isCustomer => widget.role == 'customer';

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _skillsController.dispose();
    _areaController.dispose();
    _rateController.dispose();
    super.dispose();
  }

  void _showMessage(String message, {bool success = false}) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            success ? Colors.green.shade700 : Colors.red.shade700,
      ),
    );
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    try {
      if (_isRegister) {
        await _register();
      } else {
        await _login();
      }
    } on AuthException catch (e) {
      _showMessage(e.message);
    } on PostgrestException catch (e) {
      _showMessage('Kesalahan database: ${e.message}');
    } catch (e) {
      _showMessage('Terjadi kesalahan: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // ==========================================
  // REGISTRASI PELANGGAN
  // ==========================================

  Future<void> _register() async {
    if (_isCustomer) {
      final response = await _supabase.auth.signUp(
        email: _emailController.text.trim(),
        password: _passwordController.text,
        data: {'name': _nameController.text.trim()},
      );

      if (!mounted) return;
      if (response.user == null) {
        _showMessage('Registrasi gagal. Silakan coba kembali.');
        return;
      }

      if (response.session == null) {
        setState(() => _isRegister = false);
        _showMessage(
          'Registrasi berhasil. Silakan cek email untuk verifikasi.',
          success: true,
        );
        return;
      }

      await _openDashboard(response.user!.id);
      return;
    }

    final rate = int.tryParse(_rateController.text.trim());
    if (rate == null || rate <= 0) {
      _showMessage('Masukkan tarif jasa berupa angka lebih dari 0.');
      return;
    }

    final response = await _supabase.auth.signUp(
      email: _emailController.text.trim(),
      password: _passwordController.text,
      data: {
        'name': _nameController.text.trim(),
        'registration_type': 'partner',
        'category': _selectedCategory,
        'skills': _skillsController.text.trim(),
        'area': _areaController.text.trim(),
        'rate': rate,
      },
    );

    if (!mounted) return;
    if (response.user == null) {
      _showMessage('Pendaftaran mitra gagal. Silakan coba kembali.');
      return;
    }

    // Mitra tidak langsung masuk dashboard. Akun menunggu verifikasi admin.
    if (response.session != null) {
      await _supabase.auth.signOut();
    }

    setState(() => _isRegister = false);
    _showMessage(
      response.session == null
          ? 'Pendaftaran berhasil. Verifikasi email, lalu tunggu persetujuan admin.'
          : 'Pendaftaran berhasil. Akun kamu menunggu persetujuan admin.',
      success: true,
    );
  }

  // ==========================================
  // LOGIN PELANGGAN / MITRA
  // ==========================================

  Future<void> _login() async {
    final response = await _supabase.auth.signInWithPassword(
      email: _emailController.text.trim(),
      password: _passwordController.text,
    );

    final user = response.user;

    if (user == null) {
      _showMessage('Login gagal. Pengguna tidak ditemukan.');
      return;
    }

    await _openDashboard(user.id);
  }

  // ==========================================
  // PEMERIKSAAN ROLE PENGGUNA
  // ==========================================

  Future<void> _openDashboard(String userId) async {
    final profile = await _supabase
        .from('profiles')
        .select('name, role')
        .eq('id', userId)
        .maybeSingle();

    if (!mounted) return;

    if (profile == null) {
      await _supabase.auth.signOut();

      _showMessage(
        'Profil pengguna belum ditemukan. Hubungi administrator.',
      );
      return;
    }

    final String actualRole = profile['role'] as String;

    // Admin hanya dapat masuk dashboard admin.
    if (widget.role == 'admin' && actualRole != 'admin') {
      await _supabase.auth.signOut();
      _showMessage('Akun ini bukan akun administrator.');
      return;
    }

    // Pelanggan tidak boleh masuk dashboard mitra.
    if (_isCustomer && actualRole != 'customer') {
      await _supabase.auth.signOut();

      _showMessage(
        'Akun ini bukan akun pelanggan.',
      );
      return;
    }

    // Mitra hanya dapat masuk dengan role partner.
    if (widget.role == 'partner' && actualRole == 'partner_pending') {
      await _supabase.auth.signOut();
      _showMessage('Pendaftaran mitra masih menunggu persetujuan admin.');
      return;
    }

    if (widget.role == 'partner' && actualRole != 'partner') {
      await _supabase.auth.signOut();
      _showMessage('Akun ini belum terdaftar sebagai mitra.');
      return;
    }

    if (widget.role == 'partner') {
      final partner = await _supabase
          .from('partners')
          .select('is_active')
          .eq('user_id', userId)
          .maybeSingle();

      if (partner == null || partner['is_active'] != true) {
        await _supabase.auth.signOut();
        _showMessage('Akun mitra belum diaktifkan oleh administrator.');
        return;
      }
    }

    if (!mounted) return;

    final Widget destination = widget.role == 'admin'
        ? AdminDashboardPage(onLogout: () async {
            await _supabase.auth.signOut();
            if (mounted) {
              Navigator.of(context).pushAndRemoveUntil(
                MaterialPageRoute(builder: (_) => const AuthPage(role: 'admin')),
                (route) => false,
              );
            }
          })
        : _isCustomer
            ? const CustomerShell()
            : const PartnerShell();

    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => destination),
      (route) => false,
    );
  }

  // ==========================================
  // TAMPILAN
  // ==========================================

  @override
  Widget build(BuildContext context) {
    final primaryColor = const Color(0xFF2E9E5B);
    final isCustomer = _isCustomer;

    return Scaffold(
      backgroundColor: const Color(0xFFF7F9F7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF7F9F7),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          color: primaryColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: Icon(
                          isCustomer
                              ? Icons.person_rounded
                              : Icons.engineering_rounded,
                          color: primaryColor,
                          size: 38,
                        ),
                      ),
                    ),

                    const SizedBox(height: 24),

                    Center(
                      child: Text(
                        _isRegister
                            ? (isCustomer ? 'Buat Akun Pelanggan' : 'Daftar Mitra Jasa')
                            : isCustomer
                                ? 'Selamat Datang!'
                                : 'Login Mitra',
                        style: const TextStyle(
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF081C2E),
                        ),
                      ),
                    ),

                    const SizedBox(height: 8),

                    Center(
                      child: Text(
                        _isRegister
                            ? (isCustomer ? 'Daftar untuk mulai menggunakan JasaKita.' : 'Daftarkan jasa kamu dan tunggu verifikasi admin.')
                            : isCustomer
                                ? 'Login untuk menemukan jasa terbaik.'
                                : 'Login untuk mengelola pesanan dan pekerjaan.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 14,
                        ),
                      ),
                    ),

                    const SizedBox(height: 32),

                    if (_isRegister) ...[
                      const Text(
                        'Nama lengkap',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _nameController,
                        textCapitalization: TextCapitalization.words,
                        decoration: _inputDecoration(
                          'Masukkan nama lengkap',
                          Icons.person_outline,
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Nama wajib diisi.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 20),
                      if (!isCustomer) ...[
                        const Text(
                          'Kategori jasa',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          value: _selectedCategory,
                          decoration: _inputDecoration(
                            'Pilih kategori jasa',
                            Icons.category_outlined,
                          ),
                          items: _categories
                              .map((item) => DropdownMenuItem<String>(
                                    value: item['value'],
                                    child: Text(item['label']!),
                                  ))
                              .toList(),
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _selectedCategory = value);
                            }
                          },
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Keahlian',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _skillsController,
                          maxLines: 2,
                          decoration: _inputDecoration(
                            'Contoh: instalasi listrik, perbaikan AC',
                            Icons.handyman_outlined,
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                                  ? 'Keahlian wajib diisi.'
                                  : null,
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Area layanan',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _areaController,
                          decoration: _inputDecoration(
                            'Contoh: Sukolilo, Surabaya',
                            Icons.location_on_outlined,
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                                  ? 'Area layanan wajib diisi.'
                                  : null,
                        ),
                        const SizedBox(height: 20),
                        const Text(
                          'Tarif jasa (Rp)',
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        TextFormField(
                          controller: _rateController,
                          keyboardType: TextInputType.number,
                          decoration: _inputDecoration(
                            'Contoh: 150000',
                            Icons.payments_outlined,
                          ),
                          validator: (value) {
                            final amount = int.tryParse(value?.trim() ?? '');
                            return amount == null || amount <= 0
                                ? 'Masukkan tarif yang valid.'
                                : null;
                          },
                        ),
                        const SizedBox(height: 20),
                      ],
                    ],

                    const Text(
                      'Email',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _emailController,
                      keyboardType: TextInputType.emailAddress,
                      decoration: _inputDecoration(
                        'contoh@email.com',
                        Icons.email_outlined,
                      ),
                      validator: (value) {
                        if (value == null ||
                            !RegExp(r'^[^@]+@[^@]+\.[^@]+$')
                                .hasMatch(value.trim())) {
                          return 'Masukkan email yang valid.';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: 20),

                    const Text(
                      'Password',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      decoration: _inputDecoration(
                        'Masukkan password',
                        Icons.lock_outline,
                      ).copyWith(
                        suffixIcon: IconButton(
                          onPressed: () {
                            setState(() {
                              _obscurePassword = !_obscurePassword;
                            });
                          },
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off
                                : Icons.visibility,
                          ),
                        ),
                      ),
                      validator: (value) {
                        if (value == null || value.length < 6) {
                          return 'Password minimal 6 karakter.';
                        }
                        return null;
                      },
                    ),

                    const SizedBox(height: 28),

                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        onPressed: _isLoading ? null : _submit,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryColor,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: _isLoading
                            ? const SizedBox(
                                height: 22,
                                width: 22,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(
                                _isRegister ? 'Daftar Sekarang' : 'Login',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                      ),
                    ),

                    const SizedBox(height: 20),
                    Center(
                      child: TextButton(
                        onPressed: _isLoading
                            ? null
                            : () {
                                setState(() => _isRegister = !_isRegister);
                              },
                        child: Text(
                          _isRegister
                              ? 'Sudah punya akun? Login'
                              : 'Belum punya akun? Daftar sekarang',
                          style: TextStyle(
                            color: primaryColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (!isCustomer && !_isRegister) ...[
                      const SizedBox(height: 2),
                      Center(
                        child: Text(
                          'Pendaftaran mitra perlu persetujuan administrator.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  InputDecoration _inputDecoration(
    String hint,
    IconData icon,
  ) {
    return InputDecoration(
      hintText: hint,
      prefixIcon: Icon(icon),
      filled: true,
      fillColor: Colors.white,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 16,
        vertical: 16,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: const BorderSide(
          color: Color(0xFF2E9E5B),
          width: 1.5,
        ),
      ),
    );
  }
}
