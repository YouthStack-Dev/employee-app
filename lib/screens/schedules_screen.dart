import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_theme.dart';
import '../constants/error_messages.dart';
import '../models/booking_model.dart';
import '../models/shift_model.dart';
import '../providers/announcement_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/booking_provider.dart';
import '../providers/chat_provider.dart';
import '../providers/nodal_provider.dart';
import '../providers/notification_provider.dart';
import '../providers/time_format_provider.dart';
import '../services/api_service.dart' show ApiError, parseActiveModules;
import '../services/dashboard_events.dart';
import '../services/review_service.dart';
import '../services/shift_service.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
import '../utils/time_format.dart';
import 'announcements_screen.dart';
import 'notification_history_screen.dart';
import 'booking_details_screen.dart';
import 'chat_screen.dart';
import 'create_booking_screen.dart';
import 'edit_booking_screen.dart';
import 'food_booking_builder_screen.dart';
import 'my_addresses_screen.dart';
import 'nodal_scan_screen.dart';
import 'personal_details_screen.dart';
import 'review_screen.dart';
import 'settings_screen.dart';
import 'sos_details_screen.dart';
import 'sos_history_screen.dart';
import 'tenant_switch_screen.dart';
import 'track_driver_screen.dart';

class SchedulesScreen extends StatefulWidget {
  const SchedulesScreen({super.key});

  @override
  State<SchedulesScreen> createState() => _SchedulesScreenState();
}

class _SchedulesScreenState extends State<SchedulesScreen> {
  int _bottomIndex = 0; // 0 bookings (default), 1 food, 2 profile
  int _segmentIndex = 0; // 0 upcoming, 1 past
  bool _isActiveCardExpanded = true;
  DateTime _selectedHistoryDate = DateTime.now();
  List<Map<String, dynamic>> _switchableTenants = [];
  String? _bookingSuccessMessage;
  bool _bookingSuccessMessageInitialized = false;
  bool _showOrgSwitchBanner = false;
  String _orgSwitchBannerText = 'Organization switched';
  Timer? _orgSwitchBannerTimer;
  List<String>? _activeModules;
  bool _modulesWereConfigured = false;
  Map<int, String?> _shiftMap = {};
  bool _shiftsLoaded = false;
  bool _shiftsLoading = false;
  String? _shiftsError;
  int _requestGeneration = 0;
  int _bookingRequestGeneration = 0;
  int _historyRequestGeneration = 0;
  int _tenantListGeneration = 0;
  String? _bookingFetchError;
  bool _upcomingRefreshInFlight = false;

  @override
  void initState() {
    super.initState();
    DashboardEvents.current.addListener(_onDashboardMessage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _consumeDashboardMessage();
      _refreshUpcomingData();
      _loadSwitchableTenants();
    });
  }

  @override
  void dispose() {
    DashboardEvents.current.removeListener(_onDashboardMessage);
    _orgSwitchBannerTimer?.cancel();
    _requestGeneration++;
    _bookingRequestGeneration++;
    _historyRequestGeneration++;
    _tenantListGeneration++;
    super.dispose();
  }

  void _onDashboardMessage() {
    if (!mounted || DashboardEvents.current.value == null) return;
    _consumeDashboardMessage();
  }

  void _consumeDashboardMessage() {
    final event = DashboardEvents.consume();
    if (event == null || !mounted) return;
    setState(() => _bookingSuccessMessage = event.text);
    if (event.refreshBookings) {
      final user = Provider.of<AuthProvider>(context, listen: false).user;
      if (user?.employeeId != null) unawaited(_refreshBookings());
    }
  }

  bool _isCurrentShiftRequest(int generation, String? tenantId) {
    if (!mounted || _requestGeneration != generation) return false;
    return Provider.of<AuthProvider>(context, listen: false).user?.tenantId ==
        tenantId;
  }

  Future<void> _loadShiftsAndModules() async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final user = auth.user;
    if (user == null) {
      if (mounted) {
        setState(() {
          _activeModules = null;
          _modulesWereConfigured = false;
          _shiftMap = {};
          _shiftsLoaded = true;
          _shiftsLoading = false;
          _shiftsError = null;
        });
      }
      return;
    }
    final tenantId = user.tenantId;
    final requestGeneration = ++_requestGeneration;
    if (!mounted) return;

    final prefs = await SharedPreferences.getInstance();
    final modules = parseActiveModules(prefs.getString('active_modules'));
    if (!_isCurrentShiftRequest(requestGeneration, tenantId)) return;

    if (modules == null) {
      setState(() {
        _activeModules = null;
        _modulesWereConfigured = false;
        _shiftMap = {};
        _shiftsLoaded = true;
        _shiftsLoading = false;
        _shiftsError = null;
      });
      return;
    }

    if (modules.isEmpty) {
      setState(() {
        _activeModules = modules;
        _modulesWereConfigured = true;
        _shiftsLoaded = true;
        _shiftsLoading = false;
        _shiftsError = null;
        _shiftMap = {};
      });
      return;
    }

    setState(() {
      _activeModules = modules;
      _modulesWereConfigured = true;
      _shiftsLoading = true;
      _shiftsError = null;
    });

    try {
      final result = await ShiftService().fetchShifts();
      if (!_isCurrentShiftRequest(requestGeneration, tenantId)) return;

      if (result['success'] == true && result['shifts'] is Map) {
        final shiftsData = result['shifts'] as Map;
        final all = shiftsData['all'] is List
            ? (shiftsData['all'] as List).whereType<Shift>()
            : const <Shift>[];
        final shiftMap = <int, String>{};
        for (final shift in all) {
          if (shift.shiftId != null) {
            final pickup = (shift.pickupType ?? '')
                .toString()
                .trim()
                .toLowerCase();
            shiftMap[shift.shiftId!] = pickup;
          }
        }
        setState(() {
          _shiftMap = shiftMap;
          _shiftsLoaded = true;
          _shiftsLoading = false;
          _shiftsError = null;
        });
      } else {
        setState(() {
          _shiftsLoaded = true;
          _shiftsLoading = false;
          _shiftsError =
              result['error']?.toString() ?? AppErrorMessages.shiftLoadFailed;
        });
      }
    } on DioException catch (e) {
      if (!_isCurrentShiftRequest(requestGeneration, tenantId)) return;
      setState(() {
        _shiftsLoaded = true;
        _shiftsLoading = false;
        _shiftsError = ApiError.resolve(
          e,
          feature: 'shift',
          fallback: AppErrorMessages.shiftLoadFailed,
        );
      });
    } catch (_) {
      if (!_isCurrentShiftRequest(requestGeneration, tenantId)) return;
      setState(() {
        _shiftsLoaded = true;
        _shiftsLoading = false;
        _shiftsError = AppErrorMessages.shiftLoadFailed;
      });
    }
  }

  List<Booking> _applyModuleFilter(List<Booking> inWindow) {
    // If configuration is missing, fallback to existing behavior (show all)
    if (_activeModules == null || !_modulesWereConfigured) {
      return List<Booking>.from(inWindow);
    }

    // If explicitly empty list, show no bookings
    if ((_activeModules ?? []).isEmpty) {
      return [];
    }

    // If both modules enabled, retain all bookings (including unknown/unmapped)
    if (_activeModules!.contains('d2d') && _activeModules!.contains('nodal')) {
      return List<Booking>.from(inWindow);
    }

    // Single module enabled: filter bookings to only show matching type
    final String? enabledModule = _activeModules!.firstOrNull;
    if (enabledModule == null) {
      return List<Booking>.from(inWindow);
    }

    return inWindow.where((Booking b) {
      if (b.shiftId == null) return false;
      if (!_shiftMap.containsKey(b.shiftId)) return false;
      final pickup = _shiftMap[b.shiftId]!.toString().trim().toLowerCase();
      final isD2D = pickup == 'pickup' || pickup.isEmpty;
      final isNodal = pickup == 'nodal';

      if (enabledModule == 'd2d') return isD2D;
      if (enabledModule == 'nodal') return isNodal;
      return false;
    }).toList();
  }

  bool _classificationRequiresShiftMetadata() {
    if (_activeModules == null || !_modulesWereConfigured) return false;
    if ((_activeModules ?? []).isEmpty) return false;
    return !(_activeModules!.contains('d2d') &&
        _activeModules!.contains('nodal'));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_bookingSuccessMessageInitialized) return;
    _bookingSuccessMessageInitialized = true;
    final arguments = ModalRoute.of(context)?.settings.arguments;
    if (arguments is String && arguments.trim().isNotEmpty) {
      _bookingSuccessMessage = arguments.trim();
    }
  }

  Widget? _bookingSuccessBanner() {
    final message = _bookingSuccessMessage;
    if (message == null || message.isEmpty) return null;
    return FxSuccessBanner(
      message: message,
      onDismissed: _clearBookingSuccessMessage,
    );
  }

  Widget? _shiftsErrorBanner() {
    final message = _shiftsError;
    if (message == null || message.isEmpty) return null;
    return FxTonalCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: FxColors.error,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(message, style: FxText.body(color: FxColors.error)),
          ),
          IconButton(
            tooltip: 'Dismiss',
            icon: const Icon(
              Icons.close_rounded,
              color: FxColors.onSurfaceVariant,
              size: 18,
            ),
            onPressed: _clearShiftsError,
          ),
        ],
      ),
    );
  }

  Widget? _orgSwitchBanner() {
    if (!_showOrgSwitchBanner) return null;
    return Semantics(
      container: true,
      label: 'Organization switched',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: FxColors.primary,
          borderRadius: FxRadii.card,
          boxShadow: FxShadows.soft,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Icon(
              Icons.check_circle_rounded,
              color: FxColors.onPrimary,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _orgSwitchBannerText,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: FxText.body(
                  color: FxColors.onPrimary,
                ).copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _clearShiftsError() {
    if (!mounted) return;
    setState(() => _shiftsError = null);
  }

  void _clearBookingSuccessMessage() {
    if (!mounted) return;
    setState(() => _bookingSuccessMessage = null);
  }

  void _showOrganizationSwitchedMessage() {
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    final tenantName = user?.tenantName?.trim();
    _orgSwitchBannerTimer?.cancel();
    if (mounted) {
      setState(() {
        _orgSwitchBannerText = tenantName == null || tenantName.isEmpty
            ? 'Organization switched'
            : 'Switched to $tenantName';
        _showOrgSwitchBanner = true;
      });
    }
    _orgSwitchBannerTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted) return;
      setState(() => _showOrgSwitchBanner = false);
    });
  }

  Future<void> _loadSwitchableTenants() async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final tenantId = auth.user?.tenantId;
    final generation = ++_tenantListGeneration;
    try {
      final tenants = await auth.getSwitchableTenants();
      if (!mounted ||
          generation != _tenantListGeneration ||
          auth.user?.tenantId != tenantId) {
        return;
      }
      final oldIds = _switchableTenants
          .map((t) => (t['tenant_id'] ?? t['id'] ?? '').toString())
          .join(',');
      final newIds = tenants
          .map((t) => (t['tenant_id'] ?? t['id'] ?? '').toString())
          .join(',');
      if (oldIds != newIds) setState(() => _switchableTenants = tenants);
    } catch (_) {
      // Organization switching is optional; a preference/API problem must not
      // turn the whole dashboard into an error state.
    }
  }

  Future<void> _openTenantSwitch() async {
    final switched = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const TenantSwitchScreen()),
    );
    if (switched != true || !mounted) return;

    final auth = Provider.of<AuthProvider>(context, listen: false);
    setState(() {
      _requestGeneration++;
      _bookingRequestGeneration++;
      _historyRequestGeneration++;
      _bottomIndex = 0;
      _segmentIndex = 0;
      _isActiveCardExpanded = true;
      _switchableTenants = [];
      _activeModules = null;
      _modulesWereConfigured = false;
      _shiftMap = {};
      _shiftsLoaded = false;
      _shiftsLoading = true;
      _shiftsError = null;
      _bookingFetchError = null;
      _bookingSuccessMessage = null;
      _upcomingRefreshInFlight = false;
    });

    // Clear tenant-scoped data so the previous tenant's content never leaks
    // into the newly selected organization.
    Provider.of<BookingProvider>(context, listen: false).clearSessionState();
    Provider.of<AnnouncementProvider>(
      context,
      listen: false,
    ).clearSessionState();
    Provider.of<ChatProvider>(context, listen: false).clearSessionState();
    Provider.of<NodalProvider>(context, listen: false).clearSessionState();
    Provider.of<NotificationProvider>(
      context,
      listen: false,
    ).clearSessionState();

    _showOrganizationSwitchedMessage();
    unawaited(_loadShiftsAndModules());
    unawaited(_loadSwitchableTenants());
    unawaited(_refreshBookings());

    // The Food tab is keyed by tenant and will start with a fresh cart/menu.
    assert(auth.user != null);
  }

  Future<void> _refreshUpcomingData() async {
    if (_upcomingRefreshInFlight) return;
    _upcomingRefreshInFlight = true;
    try {
      await Future.wait<void>([_refreshBookings(), _loadShiftsAndModules()]);
    } finally {
      _upcomingRefreshInFlight = false;
    }
  }

  Future<void> _refreshBookings() async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final user = auth.user;
    if (user?.employeeId == null) {
      if (mounted) setState(() => _bookingFetchError = null);
      return;
    }

    final requestGeneration = ++_bookingRequestGeneration;
    final tenantId = user!.tenantId;
    setState(() => _bookingFetchError = null);
    final announcementProvider = Provider.of<AnnouncementProvider>(
      context,
      listen: false,
    );
    unawaited(announcementProvider.fetchInbox(refresh: true));

    final now = DateTime.now();
    final start = now.subtract(const Duration(days: 1));
    final end = start.add(const Duration(days: 8));
    final fmt = DateFormat('yyyy-MM-dd');
    final bookingProvider = Provider.of<BookingProvider>(
      context,
      listen: false,
    );
    await bookingProvider.fetchBookings(
      user.employeeId!,
      startDate: fmt.format(start),
      endDate: fmt.format(end),
      type: BookingType.home,
    );
    if (!mounted ||
        requestGeneration != _bookingRequestGeneration ||
        auth.user?.tenantId != tenantId) {
      return;
    }
    setState(
      () => _bookingFetchError = bookingProvider.errorFor(BookingType.home),
    );
  }

  Future<void> _fetchHistoryBookings(DateTime date) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final user = auth.user;
    if (user?.employeeId == null) return;
    final requestGeneration = ++_historyRequestGeneration;
    final tenantId = user!.tenantId;
    final fmt = DateFormat('yyyy-MM-dd');
    final bookingProvider = Provider.of<BookingProvider>(
      context,
      listen: false,
    );
    await bookingProvider.fetchBookings(
      user.employeeId!,
      startDate: fmt.format(date),
      endDate: fmt.format(date),
      type: BookingType.history,
    );
    if (!mounted ||
        requestGeneration != _historyRequestGeneration ||
        auth.user?.tenantId != tenantId) {
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    if (auth.user == null && auth.sessionMessage != null) {
      return _buildSignedOutState(auth.sessionMessage);
    }

    final successBanner = _bookingSuccessBanner();
    final orgSwitchBanner = _orgSwitchBanner();
    final canCreateBooking =
        !(_modulesWereConfigured && (_activeModules ?? []).isEmpty);
    return Scaffold(
      backgroundColor: FxColors.background,
      body: SafeArea(
        bottom: false,
        child: _bottomIndex == 2
            ? _buildProfilePage()
            : (_bottomIndex == 1
                  ? FoodBookingBuilderScreen(
                      key: ValueKey('food-${auth.user?.tenantId ?? ''}'),
                      embedded: true,
                    )
                  : (_segmentIndex == 0 ? _buildUpcoming() : _buildPast())),
      ),
      bottomSheet: (successBanner == null && orgSwitchBanner == null)
          ? null
          : Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (orgSwitchBanner != null) orgSwitchBanner,
                    if (orgSwitchBanner != null && successBanner != null)
                      const SizedBox(height: 8),
                    if (successBanner != null) successBanner,
                  ],
                ),
              ),
            ),
      bottomNavigationBar: _appBottomNav(),
      floatingActionButton: _bottomIndex == 0
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Container(
                  margin: EdgeInsets.only(bottom: _segmentIndex == 0 ? 8 : 24),
                  child: Semantics(
                    button: true,
                    label: 'Emergency SOS',
                    child: GestureDetector(
                      onTap: _triggerSOS,
                      child: Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          color: FxColors.error,
                          borderRadius: BorderRadius.circular(20),
                          boxShadow: FxShadows.button,
                        ),
                        child: const Icon(
                          Icons.warning_amber_rounded,
                          color: FxColors.onError,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_segmentIndex == 0 && canCreateBooking)
                  Container(
                    margin: const EdgeInsets.only(bottom: 24),
                    child: Semantics(
                      button: true,
                      label: 'Create new booking',
                      child: GestureDetector(
                        onTap: _openCreateBooking,
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            gradient: FxGradients.indigo,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: FxShadows.button,
                          ),
                          child: const Icon(
                            Icons.add_rounded,
                            color: FxColors.onPrimary,
                            size: 28,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            )
          : null,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  // ------------------ UPCOMING (DASHBOARD) ------------------
  Widget _buildUpcoming() {
    return Consumer<BookingProvider>(
      builder: (context, provider, _) {
        final now = DateTime.now();
        final filteredInWindow = _eligibleUpcomingBookings(
          provider.homeBookings,
          now: now,
        );
        final activeList = _activeRideCandidates(filteredInWindow);
        final activeRide = activeList.isNotEmpty ? activeList.first : null;

        final scheduled =
            filteredInWindow.where((b) {
              if (b.id == activeRide?.id) return false;
              final s = b.status?.toLowerCase() ?? '';
              if (s == 'ongoing' ||
                  s == 'completed' ||
                  s == 'cancelled' ||
                  s == 'no-show' ||
                  s == 'expired') {
                return false;
              }

              if (b.date != null) {
                final d = DateTime.tryParse(b.date!);
                if (d != null) {
                  final dOnly = DateTime(d.year, d.month, d.day);
                  final todayOnly = DateTime(now.year, now.month, now.day);
                  if (dOnly.isBefore(todayOnly)) return false;
                }
              }
              return true;
            }).toList()..sort((a, b) {
              final c = (a.date ?? '').compareTo(b.date ?? '');
              if (c != 0) return c;
              return (a.shiftTime ?? a.pickupTime ?? '').compareTo(
                b.shiftTime ?? b.pickupTime ?? '',
              );
            });

        final todayStr = DateFormat('yyyy-MM-dd').format(now);
        final today = scheduled.where((b) => b.date == todayStr).toList();
        final todayActiveCount = activeList
            .where((b) => b.date == todayStr)
            .length;
        final int todayCount = today.length + todayActiveCount;
        final laterCount = scheduled.length - today.length;
        final moduleDisabled =
            _modulesWereConfigured && (_activeModules ?? []).isEmpty;
        final requiresShiftMetadata = _classificationRequiresShiftMetadata();
        final waitingForShiftMetadata =
            requiresShiftMetadata && (_shiftsLoading || !_shiftsLoaded);
        final loadError =
            _bookingFetchError ?? (requiresShiftMetadata ? _shiftsError : null);
        final shiftsErrorBanner = loadError == _shiftsError
            ? null
            : _shiftsErrorBanner();
        final hasBookings = filteredInWindow.isNotEmpty;
        final showSkeleton =
            loadError == null &&
            !hasBookings &&
            (waitingForShiftMetadata ||
                provider.isLoadingFor(BookingType.home));
        final showInlineError = loadError != null && hasBookings;

        return RefreshIndicator(
          color: FxColors.primary,
          onRefresh: _refreshUpcomingData,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _buildAppHeader()),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    FxSegmented(
                      labels: const ['Upcoming Rides', 'Past Rides'],
                      selectedIndex: _segmentIndex,
                      onChanged: (i) {
                        setState(() => _segmentIndex = i);
                        if (i == 1) {
                          unawaited(
                            _fetchHistoryBookings(_selectedHistoryDate),
                          );
                        }
                      },
                    ),
                    const SizedBox(height: 12),
                    if (provider.isRefreshingHome && hasBookings)
                      const LinearProgressIndicator(
                        minHeight: 2,
                        color: FxColors.primary,
                        backgroundColor: FxColors.surfaceContainerHigh,
                      ),
                    if (shiftsErrorBanner != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: shiftsErrorBanner,
                      ),
                    if (showInlineError)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: _inlineLoadError(
                          loadError,
                          _refreshUpcomingData,
                        ),
                      ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Scheduled for Today', style: FxText.headlineSm()),
                        FxPill(
                          text: '$todayCount Ride${todayCount == 1 ? '' : 's'}',
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (loadError != null && !hasBookings)
                      _loadErrorState(
                        loadError,
                        _refreshUpcomingData,
                        loading: provider.isLoadingFor(BookingType.home),
                      )
                    else if (showSkeleton)
                      _rideLoadingState(
                        message: waitingForShiftMetadata
                            ? 'Loading shift information...'
                            : null,
                      )
                    else ...[
                      if (activeRide != null) _activeRideCard(activeRide),
                      if (activeRide != null) const SizedBox(height: 16),
                      ...today.map(
                        (b) => Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _scheduledRideCard(b, isHistory: false),
                        ),
                      ),
                      if (today.isEmpty && activeRide == null)
                        _emptyState(
                          Icons.directions_car_outlined,
                          moduleDisabled
                              ? 'Ride booking isn\'t enabled'
                              : 'No rides scheduled for today',
                          subtitle: moduleDisabled
                              ? 'Please contact your transport coordinator if you need this module enabled.'
                              : 'New bookings will appear here. You can pull down to refresh.',
                          actionLabel: moduleDisabled ? null : 'Book a ride',
                          onAction: moduleDisabled ? null : _openCreateBooking,
                        ),
                      const SizedBox(height: 12),
                      if (laterCount > 0)
                        Row(
                          children: [
                            Text('Coming Up', style: FxText.headlineSm()),
                            const SizedBox(width: 12),
                            FxPill(
                              text: '$laterCount',
                              color: FxColors.onSurfaceVariant,
                              background: FxColors.surfaceContainerLow,
                            ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      ...scheduled
                          .where((b) => b.date != todayStr)
                          .map(
                            (b) => Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: _scheduledRideCard(b, isHistory: false),
                            ),
                          ),
                      const SizedBox(height: 32),
                    ],
                  ]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAppHeader() {
    final user = context.watch<AuthProvider>().user;
    final tenantName = user?.tenantName?.trim();
    final tenantId = tenantName != null && tenantName.isNotEmpty
        ? tenantName
        : (user?.name?.trim().isNotEmpty ?? false
              ? user!.name!.trim()
              : user?.tenantId ?? 'Welcome');
    final canSwitch = user != null && _switchableTenants.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      child: Row(
        children: [
          Expanded(
            child: canSwitch
                ? InkWell(
                    onTap: _openTenantSwitch,
                    borderRadius: BorderRadius.circular(12),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(tenantId, style: FxText.headlineMd()),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.swap_horiz_rounded,
                          size: 20,
                          color: FxColors.primary,
                        ),
                      ],
                    ),
                  )
                : Text(tenantId, style: FxText.headlineMd()),
          ),

          Consumer<AnnouncementProvider>(
            builder: (_, ap, _) => Stack(
              clipBehavior: Clip.none,
              children: [
                _iconButton(
                  Icons.campaign_outlined,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const AnnouncementsScreen(),
                    ),
                  ),
                ),
                if (ap.unreadCount > 0)
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: FxColors.error,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        ap.unreadCount > 9 ? '9+' : '${ap.unreadCount}',
                        style: FxText.labelSm(
                          color: FxColors.onError,
                        ).copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _iconButton(
            Icons.notifications_outlined,
            semanticLabel: 'Notifications',
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const NotificationHistoryScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _onBottomNavTap(int i) {
    setState(() => _bottomIndex = i);
  }

  List<Booking> _eligibleUpcomingBookings(
    Iterable<Booking> bookings, {
    DateTime? now,
  }) {
    final DateTime current = now ?? DateTime.now();
    final String? currentTenantId = Provider.of<AuthProvider>(
      context,
      listen: false,
    ).user?.tenantId?.toString();
    final windowStart = DateTime(
      current.year,
      current.month,
      current.day,
    ).subtract(const Duration(days: 1));
    final windowEndExclusive = DateTime(
      current.year,
      current.month,
      current.day,
    ).add(const Duration(days: 8));
    final inWindow = bookings.where((b) {
      if (currentTenantId != null && b.tenantId != null) {
        final bookingTenantId = b.tenantId.toString() == '1'
            ? currentTenantId
            : b.tenantId.toString();
        if (bookingTenantId != currentTenantId) return false;
      }
      if (b.date == null) return false;
      final d = DateTime.tryParse(b.date!);
      if (d == null) return false;
      final dOnly = DateTime(d.year, d.month, d.day);
      return !dOnly.isBefore(windowStart) && dOnly.isBefore(windowEndExclusive);
    }).toList();
    return _applyModuleFilter(inWindow);
  }

  List<Booking> _activeRideCandidates(Iterable<Booking> bookings) {
    final candidates =
        bookings.where((b) {
          final s = b.status?.toLowerCase();
          if (s == 'ongoing') return true;
          if (s == 'scheduled') {
            return b.routeDetails?['driver_details']?['driver_id'] != null;
          }
          return false;
        }).toList()..sort((a, b) {
          final sa = a.status?.toLowerCase();
          final sb = b.status?.toLowerCase();
          if (sa == 'ongoing' && sb != 'ongoing') return -1;
          if (sb == 'ongoing' && sa != 'ongoing') return 1;
          return (a.shiftTime ?? a.pickupTime ?? '').compareTo(
            b.shiftTime ?? b.pickupTime ?? '',
          );
        });
    return candidates;
  }

  Booking? _findActiveRide() {
    final provider = Provider.of<BookingProvider>(context, listen: false);
    final candidates = _activeRideCandidates(
      _eligibleUpcomingBookings(provider.homeBookings),
    );
    return candidates.isEmpty ? null : candidates.first;
  }

  Future<String> _resolveTenantId(Booking b) async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final prefs = await SharedPreferences.getInstance();
    final prefsTenantId = prefs.getString('tenant_id');
    String resolved =
        b.tenantId?.toString() ??
        prefsTenantId ??
        auth.user?.tenantId ??
        'SAM001';
    if (resolved == '1' &&
        (prefsTenantId != null || auth.user?.tenantId != null)) {
      resolved = prefsTenantId ?? auth.user!.tenantId!;
    }
    return resolved;
  }

  Future<void> _openTracking() async {
    final active = _findActiveRide();
    if (active == null || active.id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'No active ride to track right now',
            style: FxText.body(color: FxColors.onPrimary),
          ),
          backgroundColor: FxColors.onSurfaceVariant,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 90),
        ),
      );
      return;
    }
    final tenantId = await _resolveTenantId(active);
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TrackDriverScreen(
          booking: {
            'booking_id': active.id,
            'status': active.status,
            'pickup_latitude': active.pickupLatitude,
            'pickup_longitude': active.pickupLongitude,
            'drop_latitude': active.dropLatitude,
            'drop_longitude': active.dropLongitude,
            'pickup_location': active.pickupLocation,
            'drop_location': active.dropLocation,
            'route_details': active.routeDetails,
            'tenant_id': tenantId,
          },
          tenantId: tenantId,
        ),
      ),
    );
  }

  Widget _buildProfilePage() {
    final user = Provider.of<AuthProvider>(context, listen: false).user;
    final name = (user?.name ?? '').trim();
    final displayName = name.isEmpty ? 'Employee' : name;
    final rawData = user?.rawEmployeeData ?? const <String, dynamic>{};
    final empCode =
        rawData['employee_code']?.toString() ??
        user?.employeeId?.toString() ??
        '';

    const divider = FxColors.surfaceContainer;

    final initials = displayName
        .split(' ')
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((s) => s[0].toUpperCase())
        .join();

    void showNote(String message) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: FxColors.primary,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
    }

    return Container(
      color: FxColors.background,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 112),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _profileSummaryCard(
              initials: initials,
              name: displayName,
              empCode: empCode,
            ),
            const SizedBox(height: 16),
            FxCard(
              padding: EdgeInsets.zero,
              borderRadius: BorderRadius.circular(20),
              child: _menuTile(
                icon: Icons.help_outline_rounded,
                label: 'Help',
                onTap: () => showNote('Help is coming soon.'),
              ),
            ),
            const SizedBox(height: 16),
            _sectionCard(
              title: 'Preferences',
              children: [
                _menuTile(
                  icon: Icons.location_on_outlined,
                  label: 'My Address',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const MyAddressesScreen(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _sectionCard(
              title: 'More',
              children: [
                _menuTile(
                  icon: Icons.feedback_outlined,
                  label: 'App Feedback',
                  onTap: () => showNote('App Feedback is coming soon.'),
                ),
                const _RowDivider(color: divider),
                _menuTile(
                  icon: Icons.settings_outlined,
                  label: 'Settings',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                ),
                const _RowDivider(color: divider),
                _menuTile(
                  icon: Icons.description_outlined,
                  label: 'Terms Of Usage',
                  onTap: () => showNote('Terms Of Usage is coming soon.'),
                ),
                const _RowDivider(color: divider),
                _menuTile(
                  icon: Icons.warning_amber_rounded,
                  label: 'SOS History',
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SosHistoryScreen()),
                  ),
                ),
                const _RowDivider(color: divider),
                _menuTile(
                  icon: Icons.logout_rounded,
                  label: 'Logout',
                  onTap: _handleLogout,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _profileSummaryCard({
    required String initials,
    required String name,
    required String empCode,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PersonalDetailsScreen(
              user: Provider.of<AuthProvider>(context, listen: false).user,
            ),
          ),
        ),
        child: Ink(
          decoration: BoxDecoration(
            color: FxColors.primaryContainer.withValues(alpha: 0.22),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: FxColors.primaryContainer.withValues(alpha: 0.35),
            ),
            boxShadow: FxShadows.soft,
          ),
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 58,
                height: 58,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: FxColors.surfaceContainerLowest,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: FxColors.primaryContainer.withValues(alpha: 0.50),
                  ),
                ),
                child: Text(
                  initials.isEmpty ? 'E' : initials,
                  style: FxText.headlineMd().copyWith(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: FxColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FxText.headlineLg().copyWith(
                        fontSize: 23,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Employee ID  ${empCode.isEmpty ? '—' : empCode}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: FxText.bodyLg().copyWith(
                        fontSize: 15,
                        color: FxColors.onSurfaceVariant,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: FxColors.primary.withValues(alpha: 0.10),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: FxColors.primary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionCard({required String title, required List<Widget> children}) {
    return FxCard(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      borderRadius: BorderRadius.circular(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: FxText.headlineMd().copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }

  Widget _menuTile({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: FxColors.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 20, color: FxColors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FxText.bodyLg().copyWith(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: FxColors.primary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _appBottomNav() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        16,
        10 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: FxColors.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: FxShadows.bottomNav,
      ),
      child: Row(
        children: [
          Expanded(
            child: _bottomNavItem(
              index: 0,
              icon: Icons.calendar_month_rounded,
              label: 'Bookings',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _bottomNavItem(
              index: 1,
              icon: Icons.restaurant_rounded,
              label: 'Food',
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _bottomNavItem(
              index: 2,
              icon: Icons.person_rounded,
              label: 'Profile',
            ),
          ),
        ],
      ),
    );
  }

  Widget _bottomNavItem({
    required int index,
    required IconData icon,
    required String label,
  }) {
    final selected = index == _bottomIndex;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: () => _onBottomNavTap(index),
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? FxColors.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: selected ? FxColors.primary : FxColors.outline,
                size: 21,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: FxText.body(
                  color: selected ? FxColors.primary : FxColors.outline,
                ).copyWith(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _handleLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Sign out?', style: FxText.headlineSm()),
        content: Text(
          'You will be returned to the login screen.',
          style: FxText.body(color: FxColors.onSurfaceVariant),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: FxColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await Provider.of<AuthProvider>(context, listen: false).logout();
    if (!mounted) return;
    Navigator.pushNamedAndRemoveUntil(context, '/login', (r) => false);
  }

  Widget _iconButton(
    IconData icon, {
    VoidCallback? onTap,
    Color? color,
    String? semanticLabel,
  }) {
    return Semantics(
      button: true,
      label: semanticLabel,
      child: Material(
        color: FxColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: FxColors.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(14),
              boxShadow: FxShadows.soft,
            ),
            child: Icon(
              icon,
              color: color ?? FxColors.onSurfaceVariant,
              size: 22,
            ),
          ),
        ),
      ),
    );
  }

  Widget _activeRideCard(Booking b) {
    final formattedTime = _formatTime(b);
    final isLogin = b.logType == 'IN';
    final vehicle =
        b.routeDetails?['vehicle_details']?['vehicle_name']?.toString() ??
        'Vehicle assigned';
    final plate =
        b.routeDetails?['vehicle_details']?['plate_number']?.toString() ?? '';
    return FxCard(
      padding: EdgeInsets.zero,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => BookingDetailsScreen(bookingId: b.id!),
        ),
      ),
      child: Column(
        children: [
          // Glossy top accent bar
          Container(
            height: 4,
            decoration: const BoxDecoration(
              gradient: FxGradients.indigoH,
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FxMetaLabel('Ongoing Journey'),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Icon(
                                isLogin
                                    ? Icons.login_rounded
                                    : Icons.logout_rounded,
                                size: 18,
                                color: FxColors.primary,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                formattedTime,
                                style: FxText.headlineMd(
                                  color: FxColors.primary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    FxPill(
                      text: b.status ?? 'Ongoing',
                      color: FxColors.onPrimaryContainer,
                      background: FxColors.primaryContainer.withValues(
                        alpha: 0.25,
                      ),
                      pulse: true,
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isActiveCardExpanded = !_isActiveCardExpanded;
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: FxColors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          _isActiveCardExpanded
                              ? Icons.keyboard_arrow_up_rounded
                              : Icons.keyboard_arrow_down_rounded,
                          color: FxColors.onSurfaceVariant,
                          size: 20,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_isActiveCardExpanded) ...[
                  const SizedBox(height: 20),
                  FxRouteTimeline(
                    pickup: b.pickupLocation ?? 'Pickup point',
                    drop: b.dropLocation ?? 'Drop-off',
                    isActive: true,
                  ),
                  const SizedBox(height: 18),
                  Container(height: 1, color: FxColors.surfaceContainerLow),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: FxColors.surfaceContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(
                        Icons.directions_car_rounded,
                        color: FxColors.onSurfaceVariant,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(vehicle, style: FxText.titleSm()),
                          if (plate.isNotEmpty) FxMetaLabel(plate),
                        ],
                      ),
                    ),
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(
                        color: FxColors.surfaceContainerHigh,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        tooltip: 'Scan QR to board',
                        icon: const Icon(
                          Icons.qr_code_scanner_rounded,
                          color: FxColors.onSurfaceVariant,
                          size: 20,
                        ),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const NodalScanScreen(),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(
                        color: FxColors.surfaceContainerHigh,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        tooltip: 'Chat with driver',
                        icon: const Icon(
                          Icons.chat_bubble_outline_rounded,
                          color: FxColors.onSurfaceVariant,
                          size: 20,
                        ),
                        onPressed: b.id == null
                            ? null
                            : () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => ChatScreen(
                                    bookingId: b.id!,
                                    driverName: b
                                        .routeDetails?['driver_details']?['driver_name']
                                        ?.toString(),
                                  ),
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 44,
                      height: 44,
                      decoration: const BoxDecoration(
                        color: FxColors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: const Icon(
                          Icons.map_rounded,
                          color: FxColors.onPrimary,
                          size: 20,
                        ),
                        onPressed: _openTracking,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _scheduledRideCard(Booking b, {required bool isHistory}) {
    final formattedTime = _formatTime(b);
    final isLogin = b.logType == 'IN';
    final dateLabel = _humanDate(b.date);
    final status = b.status ?? 'Scheduled';
    final statusColor = FxColors.statusColor(status);
    final isLive = status == 'Ongoing';

    return FxTonalCard(
      padding: const EdgeInsets.all(20),
      onTap: () async {
        if (b.id == null) return;
        final result = await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                BookingDetailsScreen(bookingId: b.id!, isReadOnly: isHistory),
          ),
        );
        if (result == true) {
          isHistory
              ? _fetchHistoryBookings(_selectedHistoryDate)
              : _refreshBookings();
        }
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FxMetaLabel(dateLabel),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Icon(
                          isLogin ? Icons.login_rounded : Icons.logout_rounded,
                          size: 18,
                          color: FxColors.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(formattedTime, style: FxText.headlineMd()),
                      ],
                    ),
                  ],
                ),
              ),
              FxPill(
                text: status,
                color: statusColor,
                background: statusColor.withValues(alpha: 0.15),
                pulse: isLive,
              ),
            ],
          ),
          const SizedBox(height: 16),
          FxRouteTimeline(
            pickup: b.pickupLocation ?? 'Pickup point',
            drop: b.dropLocation ?? 'Drop-off',
            isActive: isLive,
          ),
          if (!isHistory && _canActOn(status)) ...[
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FxSecondaryButton(
                  icon: Icons.edit_rounded,
                  label: 'Edit',
                  background: FxColors.surfaceContainerLowest,
                  onPressed: () async {
                    final result = await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => EditBookingScreen(bookingId: b.id!),
                      ),
                    );
                    if (result == true) _refreshBookings();
                  },
                ),
                FxSecondaryButton(
                  icon: Icons.close_rounded,
                  label: 'Cancel',
                  background: FxColors.errorContainer.withValues(alpha: 0.1),
                  foreground: FxColors.error,
                  onPressed: () => _showCancelDialog(b),
                ),
              ],
            ),
          ],
          if (isHistory && status == 'Completed') ...[
            const SizedBox(height: 18),
            FxSecondaryButton(
              icon: Icons.star_rounded,
              label: 'Rate this ride',
              background: FxColors.tertiaryContainer.withValues(alpha: 0.25),
              foreground: FxColors.tertiary,
              onPressed: () => _openReview(b),
            ),
          ],
        ],
      ),
    );
  }

  // ------------------ PAST (HISTORY) ------------------
  Widget _buildPast() {
    return Consumer<BookingProvider>(
      builder: (context, provider, _) {
        final all = List<Booking>.from(provider.historyBookings);
        final selStr = DateFormat('yyyy-MM-dd').format(_selectedHistoryDate);
        final filtered =
            all.where((b) {
              if (b.date == null) return false;
              final d = DateTime.tryParse(b.date!);
              if (d == null) return false;
              return DateFormat('yyyy-MM-dd').format(d) == selStr;
            }).toList()..sort(
              (a, b) => (b.shiftTime ?? b.pickupTime ?? '').compareTo(
                a.shiftTime ?? a.pickupTime ?? '',
              ),
            );
        final historyLoading = provider.isLoadingFor(BookingType.history);
        final historyError = provider.errorFor(BookingType.history);
        final hasHistory = filtered.isNotEmpty;

        return RefreshIndicator(
          color: FxColors.primary,
          onRefresh: () => _fetchHistoryBookings(_selectedHistoryDate),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _buildAppHeader()),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    FxSegmented(
                      labels: const ['Upcoming Rides', 'Past Rides'],
                      selectedIndex: _segmentIndex,
                      onChanged: (i) => setState(() => _segmentIndex = i),
                    ),
                    const SizedBox(height: 12),
                    _historyDateBar(),
                    const SizedBox(height: 20),
                    if (provider.isRefreshingHistory && hasHistory)
                      const LinearProgressIndicator(
                        minHeight: 2,
                        color: FxColors.primary,
                        backgroundColor: FxColors.surfaceContainerHigh,
                      ),
                    if (historyError != null && hasHistory)
                      _inlineLoadError(
                        historyError,
                        () => _fetchHistoryBookings(_selectedHistoryDate),
                      ),
                    const SizedBox(height: 12),
                    if (historyError != null && !hasHistory)
                      _loadErrorState(
                        historyError,
                        () => _fetchHistoryBookings(_selectedHistoryDate),
                        loading: historyLoading,
                      )
                    else if (historyLoading && !hasHistory)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Column(
                          children: [
                            SkeletonRideCard(),
                            SkeletonRideCard(),
                            SkeletonRideCard(),
                          ],
                        ),
                      )
                    else if (filtered.isEmpty)
                      _emptyState(
                        Icons.history_toggle_off,
                        'No rides found for ${DateFormat('MMM d').format(_selectedHistoryDate)}',
                        subtitle: 'Choose another date to look for past rides.',
                      )
                    else
                      ...filtered.map(
                        (b) => Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: _scheduledRideCard(b, isHistory: true),
                        ),
                      ),
                  ]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _historyDateBar() {
    return FxTonalCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          const Icon(
            Icons.calendar_today_rounded,
            color: FxColors.primary,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              DateFormat('EEEE, MMM d, yyyy').format(_selectedHistoryDate),
              style: FxText.titleSm(),
            ),
          ),
          FxSecondaryButton(
            icon: Icons.edit_calendar_rounded,
            label: 'Change',
            background: FxColors.surfaceContainerLowest,
            onPressed: () async {
              final picked = await showDatePicker(
                context: context,
                initialDate: _selectedHistoryDate,
                firstDate: DateTime(2020),
                lastDate: DateTime.now(),
                builder: (ctx, child) => Theme(
                  data: Theme.of(ctx).copyWith(
                    colorScheme: const ColorScheme.light(
                      primary: FxColors.primary,
                    ),
                  ),
                  child: child!,
                ),
              );
              if (picked != null) {
                setState(() => _selectedHistoryDate = picked);
                _fetchHistoryBookings(picked);
              }
            },
          ),
        ],
      ),
    );
  }

  // ------------------ HELPERS ------------------

  Widget _rideLoadingState({String? message}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Column(
        children: [
          if (message != null) ...[
            Text(message, style: FxText.body(color: FxColors.onSurfaceVariant)),
            const SizedBox(height: 12),
          ],
          const SkeletonRideCard(),
          const SkeletonRideCard(),
          const SkeletonRideCard(),
        ],
      ),
    );
  }

  Widget _loadErrorState(
    String message,
    VoidCallback onRetry, {
    bool loading = false,
  }) {
    final isOffline =
        message.toLowerCase().contains('internet') ||
        message.toLowerCase().contains('connection');
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isOffline ? Icons.wifi_off_rounded : Icons.cloud_off_rounded,
              color: FxColors.onSurfaceVariant,
              size: 48,
            ),
            const SizedBox(height: 12),
            Text(
              isOffline
                  ? 'You\'re offline'
                  : 'We couldn\'t load your rides',
              textAlign: TextAlign.center,
              style: FxText.headlineSm(),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: FxText.body(color: FxColors.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            FxPrimaryButton(
              label: 'Try again',
              leadingIcon: Icons.refresh_rounded,
              loading: loading,
              onPressed: loading ? null : onRetry,
            ),
          ],
        ),
      ),
    );
  }

  Widget _inlineLoadError(String message, VoidCallback onRetry) {
    return FxTonalCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            color: FxColors.onSurfaceVariant,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$message Showing your last update.',
              style: FxText.bodySm(color: FxColors.onSurfaceVariant),
            ),
          ),
          IconButton(
            tooltip: 'Try again',
            onPressed: onRetry,
            icon: const Icon(
              Icons.refresh_rounded,
              color: FxColors.primary,
              size: 20,
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState(
    IconData icon,
    String label, {
    String? subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 12),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: FxColors.primaryContainer.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 44,
                color: FxColors.primary.withValues(alpha: 0.6),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              label,
              textAlign: TextAlign.center,
              style: FxText.body(
                color: FxColors.onSurfaceVariant,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: FxText.bodySm(color: FxColors.outline),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 18),
              FxSecondaryButton(
                label: actionLabel,
                icon: Icons.add_rounded,
                onPressed: onAction,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSignedOutState(String? message) {
    return Scaffold(
      key: const Key('dashboard_signed_out'),
      backgroundColor: FxColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: FxColors.primaryContainer.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.lock_outline_rounded,
                      color: FxColors.primary,
                      size: 42,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Please log in to continue',
                    textAlign: TextAlign.center,
                    style: FxText.headlineMd(),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    message ?? 'Please log in to view your rides and bookings.',
                    textAlign: TextAlign.center,
                    style: FxText.body(color: FxColors.onSurfaceVariant),
                  ),
                  const SizedBox(height: 22),
                  FxPrimaryButton(
                    label: 'Log in again',
                    leadingIcon: Icons.login_rounded,
                    onPressed: () => Navigator.pushNamedAndRemoveUntil(
                      context,
                      '/login',
                      (route) => false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openCreateBooking() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateBookingScreen()),
    );
    if (created == true && mounted) unawaited(_refreshBookings());
  }

  String _formatTime(Booking b) {
    final raw = b.shiftTime ?? b.pickupTime ?? '';
    if (raw.isEmpty) return '--:--';
    return formatTimeOfDay(
      raw,
      is24Hour: context.watch<TimeFormatProvider>().is24Hour,
    );
  }

  String _humanDate(String? raw) {
    if (raw == null) return '';
    final d = DateTime.tryParse(raw);
    if (d == null) return raw;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dOnly = DateTime(d.year, d.month, d.day);
    if (dOnly == today) return 'TODAY';
    if (dOnly == today.add(const Duration(days: 1))) return 'TOMORROW';
    return DateFormat('EEE, MMM d').format(d).toUpperCase();
  }

  bool _canActOn(String status) {
    final s = status.toLowerCase();
    return s == 'request' || s == 'scheduled';
  }

  void _showCancelDialog(Booking b) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Cancel ride?', style: FxText.headlineSm()),
        content: Text(
          'Cancel the ride for ${b.date ?? ''}?',
          style: FxText.body(color: FxColors.onSurfaceVariant),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Keep'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: FxColors.error),
            onPressed: () async {
              Navigator.pop(ctx);
              if (b.id == null) return;
              final r = await Provider.of<BookingProvider>(
                context,
                listen: false,
              ).cancelBooking(b.id!);
              if (!mounted) return;
              if (r['success']) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Ride cancelled')));
                _refreshBookings();
              } else {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(r['error'] ?? 'Cancellation failed'),
                    backgroundColor: FxColors.error,
                  ),
                );
              }
            },
            child: const Text('Yes, cancel'),
          ),
        ],
      ),
    );
  }

  Future<void> _openReview(Booking b) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: FxColors.primary),
      ),
    );
    final result = await ReviewService().getBookingReview(b.id!);
    if (!mounted) return;
    Navigator.pop(context);
    if (result['success']) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ReviewScreen(bookingId: b.id!, existingReview: result['data']),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result['error'] ?? 'Error fetching review')),
      );
    }
  }

  Future<void> _triggerSOS() async {
    final provider = Provider.of<BookingProvider>(context, listen: false);
    final bookings = List<Booking>.from(provider.homeBookings);
    Booking? active;
    final potential = bookings.where((b) {
      final s = b.status?.toLowerCase();
      return s == 'ongoing' ||
          (s == 'scheduled' &&
              b.routeDetails?['driver_details']?['driver_id'] != null);
    }).toList();
    if (potential.isNotEmpty) {
      potential.sort((a, b) {
        if (a.status == 'Ongoing' && b.status != 'Ongoing') return -1;
        if (b.status == 'Ongoing' && a.status != 'Ongoing') return 1;
        return (a.shiftTime ?? a.pickupTime ?? '').compareTo(
          b.shiftTime ?? b.pickupTime ?? '',
        );
      });
      active = potential.first;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: FxColors.error),
            const SizedBox(width: 8),
            Text(
              'Trigger SOS?',
              style: FxText.headlineSm(color: FxColors.error),
            ),
          ],
        ),
        content: Text(
          'This sends your location to the transport team immediately.',
          style: FxText.body(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: FxColors.error,
              foregroundColor: FxColors.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('TRIGGER SOS'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Triggering SOS...'),
        duration: Duration(seconds: 1),
      ),
    );
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final result = await auth.triggerGenericSOS(bookingId: active?.id);
    if (!mounted) return;
    if (result['success']) {
      // Try to extract alertId so we can push to SOSDetailsScreen
      final alertId =
          result['data']?['data']?['alert_id'] ?? result['data']?['alert_id'];
      showDialog(
        context: context,
        builder: (_) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Icon(
            Icons.check_circle_rounded,
            color: Color(0xFF00B894),
            size: 56,
          ),
          content: Text(
            'SOS alert sent. Help is on the way.',
            textAlign: TextAlign.center,
            style: FxText.body(),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                if (alertId != null) {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => SOSDetailsScreen(alertId: alertId),
                    ),
                  );
                }
              },
              child: const Text('OK'),
            ),
          ],
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed: ${result['error'] ?? 'Unknown'}'),
          backgroundColor: FxColors.error,
        ),
      );
    }
  }
}

class _RowDivider extends StatelessWidget {
  final Color color;

  const _RowDivider({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1,
      margin: const EdgeInsets.only(left: 58, right: 8),
      color: color,
    );
  }
}
