import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_theme.dart';
import '../providers/auth_provider.dart';
import '../services/tracking_service.dart';
import '../widgets/fx_widgets.dart';
import 'forgot_password_screen.dart';
import 'tenant_select_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _tenantController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _otpEmailController = TextEditingController();
  final _phoneController = TextEditingController();
  final _otpCodeController = TextEditingController();

  bool _showPasswordLogin = true;
  bool _showPhoneOtp = false;
  bool _isPasswordVisible = false;
  bool _isOtpSent = false;
  bool _isSubmitting = false;
  bool _dependenciesInitialized = false;

  String? _tenantError;
  String? _usernameError;
  String? _passwordError;
  String? _formError;
  String? _infoMessage;
  String? _sessionMessage;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeLogin();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_dependenciesInitialized) return;
    _dependenciesInitialized = true;
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final arguments = ModalRoute.of(context)?.settings.arguments;
    _sessionMessage =
        auth.sessionMessage ??
        (arguments is String && arguments.trim().isNotEmpty
            ? arguments.trim()
            : null);
  }

  Future<void> _initializeLogin() async {
    if (!mounted) return;
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.hasPendingPasswordReset) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => ForgotPasswordScreen(
            initialTenantId: auth.pendingPasswordResetTenantId,
            initialEmail: auth.pendingPasswordResetEmail,
            initialStep: 2,
          ),
        ),
      );
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final lastMethod = prefs.getString('last_login_method');
    setState(() {
      _tenantController.text = prefs.getString('last_tenant_id') ?? '';
      final lastUsername = prefs.getString('last_username') ?? '';
      _usernameController.text = lastUsername;
      if (lastUsername.contains('@')) _otpEmailController.text = lastUsername;
      if (!lastUsername.contains('@')) _phoneController.text = lastUsername;
      if (lastMethod == 'email_otp') {
        _showPasswordLogin = false;
        _showPhoneOtp = false;
      } else if (lastMethod == 'phone_otp') {
        _showPasswordLogin = false;
        _showPhoneOtp = true;
      }
    });
  }

  @override
  void dispose() {
    _tenantController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _otpEmailController.dispose();
    _phoneController.dispose();
    _otpCodeController.dispose();
    super.dispose();
  }

  bool get _isBusy => _isSubmitting || context.read<AuthProvider>().isLoading;

  Future<void> _handleLogin() async {
    if (_isBusy) return;
    final tenantId = _tenantController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    setState(() {
      _tenantError = tenantId.isEmpty ? 'Enter your organization ID' : null;
      _usernameError = username.isEmpty ? 'Enter your email or username' : null;
      _passwordError = password.isEmpty ? 'Enter your password' : null;
      _formError = null;
      _infoMessage = null;
    });
    if (_tenantError != null ||
        _usernameError != null ||
        _passwordError != null) {
      return;
    }

    setState(() => _isSubmitting = true);
    final auth = context.read<AuthProvider>();
    try {
      final success = await auth.login(tenantId, username, password);
      if (!mounted) return;
      if (success) {
        _passwordController.clear();
        TrackingService.logEvent('email_login_success');
        Navigator.pushReplacementNamed(context, '/schedules');
      } else {
        setState(() {
          _formError = auth.error ?? 'Unable to log in. Please try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _handleSendOtp({required bool isEmail}) async {
    if (_isBusy) return;
    final username = isEmail
        ? _otpEmailController.text.trim()
        : _phoneController.text.trim();
    if (username.isEmpty) {
      setState(() {
        _formError = isEmail
            ? 'Enter your email address'
            : 'Enter your phone number';
      });
      return;
    }
    if (isEmail && !_isValidEmail(username)) {
      setState(() => _formError = 'Enter a valid email address');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _formError = null;
      _infoMessage = null;
    });
    final auth = context.read<AuthProvider>();
    try {
      final sent = await auth.sendOtp(username);
      if (!mounted) return;
      if (sent) {
        setState(() {
          _isOtpSent = true;
          _infoMessage = isEmail
              ? 'OTP sent. Check your email inbox and spam folder.'
              : 'OTP sent by SMS. It may take a moment to arrive.';
        });
      } else {
        setState(() => _formError = auth.error ?? 'Unable to send OTP.');
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _handleVerifyOtp({required bool isEmail}) async {
    if (_isBusy) return;
    final username = isEmail
        ? _otpEmailController.text.trim()
        : _phoneController.text.trim();
    final otp = _otpCodeController.text.trim();
    if (otp.isEmpty) {
      setState(() => _formError = 'Enter the one-time password');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _formError = null;
      _infoMessage = null;
    });
    final auth = context.read<AuthProvider>();
    try {
      final success = await auth.verifyOtp(username, otp);
      if (!mounted) return;
      if (success) {
        TrackingService.logEvent(
          isEmail ? 'email_otp_login_success' : 'mobile_login_success',
        );
        Navigator.pushReplacementNamed(context, '/schedules');
      } else if (auth.needsTenantSelection) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const TenantSelectScreen()),
        );
      } else {
        setState(() => _formError = auth.error ?? 'Unable to verify OTP.');
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  bool _isValidEmail(String value) {
    return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value);
  }

  void _clearMessages() {
    _formError = null;
    _infoMessage = null;
  }

  void _showPasswordForm() {
    if (_isBusy) return;
    setState(() {
      _showPasswordLogin = true;
      _showPhoneOtp = false;
      _isOtpSent = false;
      _otpCodeController.clear();
      _clearMessages();
    });
  }

  void _showEmailOtpForm() {
    if (_isBusy) return;
    TrackingService.logEvent('email_otp_selected');
    setState(() {
      _showPasswordLogin = false;
      _showPhoneOtp = false;
      _isOtpSent = false;
      _otpCodeController.clear();
      _clearMessages();
    });
  }

  void _showPhoneOtpForm() {
    if (_isBusy) return;
    TrackingService.logEvent('phone_otp_selected');
    setState(() {
      _showPasswordLogin = false;
      _showPhoneOtp = true;
      _isOtpSent = false;
      _otpCodeController.clear();
      _clearMessages();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FxColors.background,
      body: Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: 4,
              decoration: const BoxDecoration(
                gradient: FxGradients.indigoFooter,
              ),
            ),
          ),
          Positioned.fill(
            child: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 24),
                child: Column(
                  children: [
                    const _BrandHeader(),
                    Transform.translate(
                      offset: const Offset(0, -28),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: AutofillGroup(
                          child: FxCard(
                            padding: const EdgeInsets.all(24),
                            borderRadius: BorderRadius.circular(28),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (_sessionMessage != null) ...[
                                  _NoticeCard(
                                    message: _sessionMessage!,
                                    icon: Icons.lock_clock_rounded,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                if (_formError != null) ...[
                                  _NoticeCard(
                                    message: _formError!,
                                    icon: Icons.error_outline_rounded,
                                    error: true,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                if (_infoMessage != null) ...[
                                  _NoticeCard(
                                    message: _infoMessage!,
                                    icon: Icons.check_circle_outline_rounded,
                                    success: true,
                                  ),
                                  const SizedBox(height: 16),
                                ],
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 220),
                                  child: _showPasswordLogin
                                      ? KeyedSubtree(
                                          key: const ValueKey('password'),
                                          child: _buildPasswordForm(),
                                        )
                                      : KeyedSubtree(
                                          key: ValueKey(
                                            _showPhoneOtp
                                                ? 'phone_otp'
                                                : 'email_otp',
                                          ),
                                          child: _buildOtpForm(),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordForm() {
    final loading = context.watch<AuthProvider>().isLoading || _isSubmitting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Welcome back', style: FxText.headlineMd()),
        const SizedBox(height: 6),
        Text(
          'Log in with your organization ID and password.',
          style: FxText.body(color: FxColors.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        FxTextField(
          controller: _tenantController,
          label: 'Organization ID',
          hint: 'e.g. HS001',
          prefixIcon: Icons.domain_rounded,
          autofillHints: const [AutofillHints.organizationName],
          textInputAction: TextInputAction.next,
          readOnly: _isSubmitting,
          errorText: _tenantError,
          onChanged: (_) {
            if (_tenantError != null || _formError != null) {
              setState(() {
                _tenantError = null;
                _formError = null;
              });
            }
          },
          onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        ),
        const SizedBox(height: 16),
        FxTextField(
          controller: _usernameController,
          label: 'Email or username',
          hint: 'your.email@company.com',
          prefixIcon: Icons.badge_outlined,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.username],
          textInputAction: TextInputAction.next,
          readOnly: _isSubmitting,
          errorText: _usernameError,
          onChanged: (_) {
            if (_usernameError != null || _formError != null) {
              setState(() {
                _usernameError = null;
                _formError = null;
              });
            }
          },
          onSubmitted: (_) => FocusScope.of(context).nextFocus(),
        ),
        const SizedBox(height: 16),
        FxTextField(
          controller: _passwordController,
          label: 'Password',
          hint: 'Enter your password',
          prefixIcon: Icons.lock_outline_rounded,
          suffixIcon: _isPasswordVisible
              ? Icons.visibility_off_rounded
              : Icons.visibility_rounded,
          onSuffixTap: () =>
              setState(() => _isPasswordVisible = !_isPasswordVisible),
          obscure: !_isPasswordVisible,
          autofillHints: const [AutofillHints.password],
          textInputAction: TextInputAction.done,
          readOnly: _isSubmitting,
          errorText: _passwordError,
          onChanged: (_) {
            if (_passwordError != null || _formError != null) {
              setState(() {
                _passwordError = null;
                _formError = null;
              });
            }
          },
          onSubmitted: (_) => _handleLogin(),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: _isBusy
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ForgotPasswordScreen(
                        initialTenantId: _tenantController.text.trim().isEmpty
                            ? null
                            : _tenantController.text.trim(),
                        initialEmail:
                            _usernameController.text.trim().contains('@')
                            ? _usernameController.text.trim()
                            : null,
                      ),
                    ),
                  ),
            child: Text(
              'Forgot password?',
              style: FxText.titleSm(color: FxColors.primary),
            ),
          ),
        ),
        const SizedBox(height: 12),
        FxPrimaryButton(
          label: 'Log in',
          trailingIcon: Icons.arrow_forward_rounded,
          onPressed: loading ? null : _handleLogin,
          loading: loading,
        ),
        const SizedBox(height: 24),
        _buildDivider(),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: loading ? null : _showEmailOtpForm,
            icon: const Icon(Icons.email_outlined, color: FxColors.primary),
            label: Text(
              'Log in with email OTP',
              style: FxText.titleSm(color: FxColors.primary),
            ),
            style: _outlinedButtonStyle(),
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: loading ? null : _showPhoneOtpForm,
            icon: const Icon(Icons.phone_rounded, color: FxColors.primary),
            label: Text(
              'Log in with phone OTP',
              style: FxText.titleSm(color: FxColors.primary),
            ),
            style: _outlinedButtonStyle(),
          ),
        ),
      ],
    );
  }

  Widget _buildOtpForm() {
    final isEmail = !_showPhoneOtp;
    final loading = context.watch<AuthProvider>().isLoading || _isSubmitting;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: loading ? null : _showPasswordForm,
              icon: const Icon(
                Icons.arrow_back_rounded,
                color: FxColors.onSurface,
              ),
              tooltip: 'Back to password login',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                isEmail ? 'Email OTP login' : 'Phone OTP login',
                style: FxText.headlineSm(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          isEmail
              ? 'We will email you a one-time code to sign in.'
              : 'We will text you a one-time code to sign in.',
          style: FxText.body(color: FxColors.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        FxTextField(
          controller: isEmail ? _otpEmailController : _phoneController,
          label: isEmail ? 'Email address' : 'Phone number',
          hint: isEmail ? 'your.email@company.com' : '+91 9876543210',
          prefixIcon: isEmail ? Icons.email_outlined : Icons.phone_rounded,
          keyboardType: isEmail
              ? TextInputType.emailAddress
              : TextInputType.phone,
          autofillHints: [
            isEmail ? AutofillHints.email : AutofillHints.telephoneNumber,
          ],
          textInputAction: _isOtpSent
              ? TextInputAction.next
              : TextInputAction.done,
          readOnly: _isOtpSent || loading,
          onChanged: (_) {
            if (_formError != null || _infoMessage != null) {
              setState(_clearMessages);
            }
          },
          onSubmitted: (_) {
            if (_isOtpSent) {
              FocusScope.of(context).nextFocus();
            } else {
              _handleSendOtp(isEmail: isEmail);
            }
          },
        ),
        if (_isOtpSent) ...[
          const SizedBox(height: 16),
          FxTextField(
            controller: _otpCodeController,
            label: 'One-time password',
            hint: 'Enter the 6-digit code',
            prefixIcon: Icons.pin_rounded,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_formError != null) setState(() => _formError = null);
            },
            onSubmitted: (_) => _handleVerifyOtp(isEmail: isEmail),
          ),
        ],
        const SizedBox(height: 24),
        FxPrimaryButton(
          label: _isOtpSent ? 'Verify & log in' : 'Send OTP',
          trailingIcon: Icons.arrow_forward_rounded,
          onPressed: loading
              ? null
              : (_isOtpSent
                    ? () => _handleVerifyOtp(isEmail: isEmail)
                    : () => _handleSendOtp(isEmail: isEmail)),
          loading: loading,
        ),
        if (_isOtpSent) ...[
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: loading
                  ? null
                  : () => _handleSendOtp(isEmail: isEmail),
              child: Text(
                'Resend OTP',
                style: FxText.titleSm(color: FxColors.primary),
              ),
            ),
          ),
        ],
        const SizedBox(height: 16),
        _buildDivider(),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: loading ? null : _showPasswordForm,
            icon: const Icon(
              Icons.lock_outline_rounded,
              color: FxColors.primary,
            ),
            label: Text(
              'Use organization ID & password',
              style: FxText.titleSm(color: FxColors.primary),
            ),
            style: _outlinedButtonStyle(),
          ),
        ),
        if (isEmail) ...[
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: loading ? null : _showPhoneOtpForm,
              icon: const Icon(Icons.phone_rounded, color: FxColors.primary),
              label: Text(
                'Use phone OTP instead',
                style: FxText.titleSm(color: FxColors.primary),
              ),
              style: _outlinedButtonStyle(),
            ),
          ),
        ],
      ],
    );
  }

  ButtonStyle _outlinedButtonStyle() {
    return OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(vertical: 14),
      side: const BorderSide(color: FxColors.primary, width: 1.2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );
  }

  Widget _buildDivider() {
    return Row(
      children: [
        const Expanded(child: _Divider()),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Text(
            'or',
            style: FxText.body(color: FxColors.onSurfaceVariant),
          ),
        ),
        const Expanded(child: _Divider()),
      ],
    );
  }
}

class _NoticeCard extends StatelessWidget {
  final String message;
  final IconData icon;
  final bool error;
  final bool success;

  const _NoticeCard({
    required this.message,
    required this.icon,
    this.error = false,
    this.success = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = error
        ? FxColors.error
        : success
        ? FxColors.success
        : FxColors.primary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: FxText.bodySm(
                color: FxColors.onSurface,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  const _BrandHeader();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 250,
      child: Stack(
        children: [
          const Positioned.fill(
            child: Opacity(opacity: 0.35, child: _DotGrid()),
          ),
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    FxColors.background.withValues(alpha: 0.0),
                    FxColors.background,
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(
              top: MediaQuery.of(context).padding.top + 24,
            ),
            child: Column(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    color: FxColors.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x1F4C40DF),
                        blurRadius: 30,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/images/logo_ui.webp',
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text('Employee', style: FxText.headlineLg()),
                const SizedBox(height: 4),
                Text(
                  'Rides, meals and work essentials in one place',
                  textAlign: TextAlign.center,
                  style: FxText.bodySm(color: FxColors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DotGrid extends StatelessWidget {
  const _DotGrid();

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: _DotGridPainter());
  }
}

class _DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = FxColors.primary.withValues(alpha: 0.25);
    const step = 32.0;
    for (double y = 0; y < size.height; y += step) {
      for (double x = 0; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Container(
    height: 1,
    color: FxColors.outlineVariant.withValues(alpha: 0.2),
  );
}
