import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../constants/app_theme.dart';
import '../constants/error_messages.dart';
import '../providers/auth_provider.dart';
import '../widgets/fx_widgets.dart';

class TenantSwitchScreen extends StatefulWidget {
  const TenantSwitchScreen({super.key});

  @override
  State<TenantSwitchScreen> createState() => _TenantSwitchScreenState();
}

class _TenantSwitchScreenState extends State<TenantSwitchScreen> {
  static const _royalBlue = FxColors.primary;
  static const _navy = FxColors.onSurface;
  static const _secondary = FxColors.onSurfaceVariant;
  static const _pageBg = FxColors.background;

  List<Map<String, dynamic>> _tenants = [];
  bool _isLoading = true;
  String? _loadError;
  String? _switchError;
  String? _switchingTenantId;
  String? _switchingTenantName;
  Map<String, dynamic>? _failedTenant;

  bool get _isSwitching => _switchingTenantId != null;

  @override
  void initState() {
    super.initState();
    _loadTenants();
  }

  Future<void> _loadTenants() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
      _switchError = null;
    });
    try {
      final auth = context.read<AuthProvider>();
      if (auth.user == null) {
        if (mounted) {
          setState(() {
            _tenants = [];
            _loadError = auth.sessionMessage ?? AppErrorMessages.sessionExpired;
          });
        }
        return;
      }
      final tenants = await auth.getSwitchableTenants();
      if (!mounted) return;
      setState(() {
        _tenants = tenants;
        _loadError = auth.tenantListError;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _tenants = [];
          _loadError = 'We couldn\'t load your organizations. Please try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _switchTenant(Map<String, dynamic> tenant) async {
    if (_isSwitching || context.read<AuthProvider>().isLoading) return;
    final id = (tenant['tenant_id'] ?? tenant['id'])?.toString();
    if (id == null || id.isEmpty) return;
    final name = tenant['name']?.toString() ?? id;

    setState(() {
      _switchingTenantId = id;
      _switchingTenantName = name;
      _switchError = null;
      _failedTenant = null;
    });

    final auth = context.read<AuthProvider>();
    bool ok;
    try {
      ok = await auth.switchTenant(id);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;

    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _switchingTenantId = null;
        _switchingTenantName = null;
        _failedTenant = tenant;
        _switchError = auth.error ?? 'Unable to switch organization.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    return Scaffold(
      backgroundColor: _pageBg,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _header(),
                Expanded(
                  child: _isLoading
                      ? const Center(
                          child: CircularProgressIndicator(color: _royalBlue),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _currentOrgCard(user?.tenantName, user?.tenantId),
                              if (_switchError != null) ...[
                                const SizedBox(height: 16),
                                _errorCard(
                                  _switchError!,
                                  onRetry:
                                      (_failedTenant ?? (_tenants.isNotEmpty
                                          ? _tenants.first
                                          : null)) !=
                                      null
                                      ? () => _switchTenant(
                                          _failedTenant ?? _tenants.first,
                                        )
                                      : null,
                                ),
                              ],
                              const SizedBox(height: 20),
                              if (_loadError != null)
                                _errorCard(
                                  _loadError!,
                                  onRetry: _loadTenants,
                                  loginAgain: user == null,
                                )
                              else if (_tenants.isNotEmpty)
                                _tenantsCard()
                              else
                                _emptyState(),
                            ],
                          ),
                        ),
                ),
              ],
            ),
            if (_isSwitching)
              Positioned.fill(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 0.08),
                  child: Center(
                    child: Container(
                      margin: const EdgeInsets.all(32),
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: FxColors.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: FxShadows.soft,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const CircularProgressIndicator(color: _royalBlue),
                          const SizedBox(height: 16),
                          Text(
                            'Switching to ${_switchingTenantName ?? 'organization'}',
                            textAlign: TextAlign.center,
                            style: FxText.headlineSm(),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Loading your rides and profile. This may take a few seconds.',
                            textAlign: TextAlign.center,
                            style: FxText.bodySm(color: _secondary),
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
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
      child: Row(
        children: [
          InkWell(
            onTap: _isSwitching ? null : () => Navigator.pop(context),
            borderRadius: BorderRadius.circular(12),
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.arrow_back_rounded, size: 24, color: _navy),
            ),
          ),
          const SizedBox(width: 8),
          Text('Switch Organization', style: FxText.headlineLg()),
        ],
      ),
    );
  }

  Widget _currentOrgCard(String? tenantName, String? tenantId) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            FxColors.primary.withValues(alpha: 0.07),
            FxColors.primaryContainer.withValues(alpha: 0.25),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: FxColors.surfaceContainerHigh),
      ),
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 54,
            height: 54,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: FxColors.surfaceContainerLow,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.domain_rounded,
              size: 26,
              color: _royalBlue,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tenantName ?? 'Current Organization',
                  style: FxText.headlineMd().copyWith(fontSize: 20),
                ),
                const SizedBox(height: 4),
                Text(tenantId ?? '', style: FxText.bodyLg(color: _secondary)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: FxColors.surfaceContainerLow,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              'Current',
              style: FxText.label(color: _royalBlue).copyWith(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tenantsCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: FxColors.surfaceContainerHigh),
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Available organizations',
            style: FxText.headlineMd().copyWith(fontSize: 19),
          ),
          const SizedBox(height: 8),
          ..._tenants.asMap().entries.map((entry) {
            final tile = _tenantTile(entry.value);
            if (entry.key == 0) return tile;
            return Column(
              children: [
                const Divider(
                  color: FxColors.surfaceContainerHigh,
                  height: 1,
                  thickness: 1,
                ),
                tile,
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _tenantTile(Map<String, dynamic> tenant) {
    final id = (tenant['tenant_id'] ?? tenant['id'])?.toString() ?? '';
    final name = tenant['name']?.toString() ?? id;
    final isSwitching = _switchingTenantId == id;

    return InkWell(
      onTap: _isSwitching ? null : () => _switchTenant(tenant),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                color: FxColors.surfaceContainerLow,
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.apartment_rounded, size: 20, color: _royalBlue),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: FxText.headlineMd().copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    id,
                    style: FxText.body(
                      color: _secondary,
                    ).copyWith(fontSize: 14),
                  ),
                ],
              ),
            ),
            if (isSwitching)
              const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: _royalBlue,
                ),
              )
            else
              const Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: _secondary,
              ),
          ],
        ),
      ),
    );
  }

  Widget _errorCard(
    String message, {
    VoidCallback? onRetry,
    bool loginAgain = false,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: FxColors.error.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: FxColors.error.withValues(alpha: 0.15)),
      ),
      child: Column(
        children: [
          Text(
            message,
            textAlign: TextAlign.center,
            style: FxText.body(color: FxColors.onSurface),
          ),
          const SizedBox(height: 12),
          FxSecondaryButton(
            label: loginAgain ? 'Log in again' : 'Try again',
            icon: loginAgain ? Icons.login_rounded : Icons.refresh_rounded,
            onPressed: loginAgain
                ? () => Navigator.pushNamedAndRemoveUntil(
                    context,
                    '/login',
                    (route) => false,
                  )
                : onRetry,
          ),
        ],
      ),
    );
  }

  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.only(top: 40),
      child: Center(
        child: Column(
          children: [
            const Icon(Icons.business_outlined, size: 48, color: _secondary),
            const SizedBox(height: 12),
            Text(
              'No other organizations available',
              textAlign: TextAlign.center,
              style: FxText.headlineMd().copyWith(
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'You are enrolled in only this organization.',
              textAlign: TextAlign.center,
              style: FxText.bodyLg(color: _secondary),
            ),
          ],
        ),
      ),
    );
  }
}
