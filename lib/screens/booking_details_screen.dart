import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../constants/app_theme.dart';
import '../constants/secure_config.dart';
import '../models/booking_model.dart';
import '../models/co_traveler.dart';
import '../models/review_model.dart';
import '../providers/auth_provider.dart';
import '../providers/time_format_provider.dart';
import '../services/api_service.dart';
import '../services/booking_service.dart';
import '../services/review_service.dart';
import '../utils/time_format.dart';
import '../widgets/fx_widgets.dart';
import '../widgets/skeletons.dart';
import 'edit_booking_screen.dart';
import 'review_screen.dart';
import 'track_driver_screen.dart';
import '../widgets/connectivity_widgets.dart';

class BookingDetailsScreen extends StatefulWidget {
  final int bookingId;
  final bool isReadOnly;
  const BookingDetailsScreen({
    super.key,
    required this.bookingId,
    this.isReadOnly = false,
  });

  @override
  State<BookingDetailsScreen> createState() => _BookingDetailsScreenState();
}

class _BookingDetailsScreenState extends State<BookingDetailsScreen> {
  final BookingService _bookingService = BookingService();
  final ReviewService _reviewService = ReviewService();
  Booking? _booking;
  String? _tenantId;
  RideReview? _existingReview;
  bool _hasReview = false;
  bool _isLoading = false;
  bool _isCancelling = false;
  String? _error;
  CoTravelerConfig _coTravelerConfig = const CoTravelerConfig(
    showCoTravelers: false,
    visibilityScope: 'name_only',
    optOutAllowed: false,
  );

  String _formatTime(String? time) {
    if (time == null || time.isEmpty) return '--:--';
    return formatTimeOfDay(time, is24Hour: context.watch<TimeFormatProvider>().is24Hour);
  }
  GoogleMapController? _mapController;
  Set<Polyline> _polylines = {};

  @override
  void initState() {
    super.initState();
    _loadCoTravelerConfig();
    _fetchBookingDetails();
  }

  Future<void> _loadCoTravelerConfig() async {
    final config = await CoTravelerConfig.load();
    if (mounted) {
      setState(() => _coTravelerConfig = config);
    }
  }

  Future<void> _fetchBookingDetails() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    final result = await _bookingService.getBookingDetails(widget.bookingId);
    final prefs = await SharedPreferences.getInstance();
    final prefsTenantId = prefs.getString('tenant_id');
    if (!mounted) return;
    if (result['success']) {
      final b = result['data'] as Booking;
      final auth = Provider.of<AuthProvider>(context, listen: false);
      String resolvedId =
          b.tenantId?.toString() ??
          prefsTenantId ??
          auth.user?.tenantId ??
          'SAM001';
      if (resolvedId == '1' &&
          (prefsTenantId != null || auth.user?.tenantId != null)) {
        resolvedId = prefsTenantId ?? auth.user!.tenantId!;
      }
      RideReview? reviewData;
      bool reviewExists = false;
      if (b.status == 'Completed') {
        try {
          final r = await _reviewService.getBookingReview(widget.bookingId);
          if (r['success'] && r['data'] != null) {
            reviewData = r['data'];
            reviewExists = true;
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _booking = b;
        _tenantId = resolvedId;
        if (reviewExists) {
          _existingReview = reviewData;
          _hasReview = true;
        }
        _isLoading = false;
      });
      _setPolylines();
    } else {
      setState(() {
        _error = result['error'];
        _isLoading = false;
      });
    }
  }

  Future<void> _handleCancel() async {
    if (_isCancelling) return;
    final reasonController = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Cancel booking?', style: FxText.headlineSm()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Booking #${widget.bookingId} will be cancelled.',
              style: FxText.body(color: FxColors.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            FxTextField(
              controller: reasonController,
              label: 'Reason (optional)',
              hint: 'Why are you cancelling?',
              prefixIcon: Icons.edit_outlined,
              maxLines: 2,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: FxColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Yes, cancel'),
          ),
        ],
      ),
    );
    final reason = reasonController.text.trim();
    reasonController.dispose();
    if (confirm != true) return;
    setState(() => _isCancelling = true);
    try {
      final result = await _bookingService.cancelBooking(
        widget.bookingId,
        reason: reason.isEmpty ? null : reason,
      );
      if (!mounted) return;
      if (result['success']) {
        FxSnackbar.showSuccess(context, 'Booking cancelled');
        Navigator.pop(context, true);
      } else {
        FxSnackbar.showError(context, result['error'] ?? 'Failed');
      }
    } finally {
      if (mounted) setState(() => _isCancelling = false);
    }
  }

  Future<void> _handleEdit() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EditBookingScreen(bookingId: widget.bookingId),
      ),
    );
    if (result == true) _fetchBookingDetails();
  }

  void _handleTrack() {
    if (_booking == null || _tenantId == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TrackDriverScreen(
          booking: {
            'booking_id': _booking!.id,
            'status': _booking!.status,
            'pickup_latitude': _booking!.pickupLatitude,
            'pickup_longitude': _booking!.pickupLongitude,
            'drop_latitude': _booking!.dropLatitude,
            'drop_longitude': _booking!.dropLongitude,
            'pickup_location': _booking!.pickupLocation,
            'drop_location': _booking!.dropLocation,
            'route_details': _booking!.routeDetails,
            'tenant_id': _tenantId,
            'estimated_arrival_time': _booking!.estimatedArrivalTime,
            'current_eta_calculation_status': _booking!.currentEtaCalculationStatus,
            'current_eta_routing_source': _booking!.currentEtaRoutingSource,
          },
          tenantId: _tenantId,
        ),
      ),
    );
  }

  Future<void> _handleReview() async {
    if (_booking == null) return;
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReviewScreen(
          bookingId: widget.bookingId,
          existingReview: _existingReview,
        ),
      ),
    );
    if (result == true) _fetchBookingDetails();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FxColors.background,
      body: SafeArea(
        child: _isLoading
            ? const SingleChildScrollView(
                padding: EdgeInsets.all(20),
                child: SkeletonBookingDetailsCard(),
              )
            : _error != null
            ? _errorView()
            : _booking == null
            ? Center(child: Text('Booking not found', style: FxText.body()))
            : _buildBody(),
      ),
    );
  }

  Future<void> _setPolylines() async {
    final b = _booking;
    if (b == null || b.pickupLatitude == null || b.dropLatitude == null) return;

    final mapsKey = SecureConfig.mapsApiKey;
    if (mapsKey.isEmpty) return;
    PolylinePoints polylinePoints = PolylinePoints(
      apiKey: mapsKey,
    );
    try {
      PolylineResult result = await polylinePoints.getRouteBetweenCoordinates(
        request: PolylineRequest(
          origin: PointLatLng(b.pickupLatitude!, b.pickupLongitude!),
          destination: PointLatLng(b.dropLatitude!, b.dropLongitude!),
          mode: TravelMode.driving,
        ),
      );

      if (result.points.isNotEmpty) {
        List<LatLng> polylineCoordinates = [];
        for (var point in result.points) {
          polylineCoordinates.add(LatLng(point.latitude, point.longitude));
        }
        if (mounted) {
          setState(() {
            _polylines.add(
              Polyline(
                polylineId: const PolylineId('route'),
                color: FxColors.primary,
                width: 4,
                points: polylineCoordinates,
              ),
            );
          });
          _frameMap();
        }
      } else {
        _fallbackStraightLine(b);
      }
    } catch (e) {
      _fallbackStraightLine(b);
    }
  }

  void _fallbackStraightLine(Booking b) {
    if (mounted) {
      setState(() {
        _polylines.add(
          Polyline(
            polylineId: const PolylineId('route_fallback'),
            color: FxColors.primary,
            width: 4,
            points: [
              LatLng(b.pickupLatitude!, b.pickupLongitude!),
              LatLng(b.dropLatitude!, b.dropLongitude!),
            ],
          ),
        );
      });
      _frameMap();
    }
  }

  void _frameMap() {
    if (_mapController == null || _booking == null) return;
    final b = _booking!;
    if (b.pickupLatitude == null || b.dropLatitude == null) return;

    final LatLng pickup = LatLng(b.pickupLatitude!, b.pickupLongitude!);
    final LatLng drop = LatLng(b.dropLatitude!, b.dropLongitude!);

    LatLngBounds bounds;
    if (pickup.latitude > drop.latitude && pickup.longitude > drop.longitude) {
      bounds = LatLngBounds(southwest: drop, northeast: pickup);
    } else if (pickup.longitude > drop.longitude) {
      bounds = LatLngBounds(
        southwest: LatLng(pickup.latitude, drop.longitude),
        northeast: LatLng(drop.latitude, pickup.longitude),
      );
    } else if (pickup.latitude > drop.latitude) {
      bounds = LatLngBounds(
        southwest: LatLng(drop.latitude, pickup.longitude),
        northeast: LatLng(pickup.latitude, drop.longitude),
      );
    } else {
      bounds = LatLngBounds(southwest: pickup, northeast: drop);
    }

    _mapController!.animateCamera(CameraUpdate.newLatLngBounds(bounds, 40));
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: FxColors.error,
              size: 56,
            ),
            const SizedBox(height: 12),
            Text(
              _error ?? '',
              textAlign: TextAlign.center,
              style: FxText.body(color: FxColors.error),
            ),
            const SizedBox(height: 16),
            FxPrimaryButton(label: 'Retry', onPressed: _fetchBookingDetails),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    final b = _booking!;
    final bookingDate = DateTime.tryParse(b.date ?? '');
    final timeLabel = formatTimeOfDay(
      b.shiftTime ?? b.pickupTime,
      is24Hour: context.watch<TimeFormatProvider>().is24Hour,
    );
    final dateLabel = bookingDate != null
        ? '${DateFormat('MMM d, yyyy').format(bookingDate)} • $timeLabel'
        : (b.date ?? '');
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final isFutureOrToday = bookingDate != null && !bookingDate.isBefore(today);
    final isRequest =
        b.status == 'Request';
    final isCancelled = b.status == 'Cancelled';
    final canCancel = !widget.isReadOnly && isRequest;
    final canEdit =
        !widget.isReadOnly &&
        (isRequest || (isCancelled && isFutureOrToday));
    final hasDriver = b.routeDetails?['driver_details'] != null;
    final canTrack = ['Scheduled', 'Ongoing'].contains(b.status) && hasDriver;

    return RefreshIndicator(
      color: FxColors.primary,
      onRefresh: _fetchBookingDetails,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _topNav()),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _mergedCard(b, dateLabel, canTrack),
                if (b.boardingOtp != null || b.deboardingOtp != null) ...[
                const SizedBox(height: 16),
                _otpCard(b),
              ],
              if (_coTravelerConfig.showCoTravelers &&
                  b.coTravelers != null &&
                  b.coTravelers!.isNotEmpty) ...[
                const SizedBox(height: 16),
                _coTravelersCard(b),
              ],
              const SizedBox(height: 16),
              _actionsGrid(b, canCancel: canCancel, canEdit: canEdit),
            ]),
          ),
        ),
      ],
      ),
    );
  }

  Widget _topNav() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 16, 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(
              Icons.arrow_back_rounded,
              color: FxColors.onSurface,
            ),
            onPressed: () => Navigator.pop(context),
          ),
          const SizedBox(width: 4),
          Text('Booking Details', style: FxText.headlineMd()),
        ],
      ),
    );
  }

  Widget _mergedCard(Booking b, String dateLabel, bool canTrack) {
    final isLogin = b.logType == 'IN';
    return FxCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FxMetaLabel('Booking ID'),
                    const SizedBox(height: 4),
                    Text(
                      '#MLT-${b.id ?? '------'}',
                      style: FxText.headlineLg(),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: FxColors.primary.withOpacity(0.1),
                  borderRadius: FxRadii.pill,
                ),
                child: Text(
                  (b.status ?? 'Unknown').toUpperCase(),
                  style: FxText.labelSm(
                    color: FxColors.primary,
                  ).copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Date
          Row(
            children: [
              const Icon(Icons.calendar_month_outlined, size: 16, color: FxColors.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(dateLabel.toString(), style: FxText.title()),
            ],
          ),
          const SizedBox(height: 8),
          // Time and Type
          Row(
            children: [
              const Icon(Icons.schedule_rounded, size: 16, color: FxColors.onSurfaceVariant),
              const SizedBox(width: 6),
              Text(_formatTime(b.shiftTime ?? b.pickupTime), style: FxText.title()),
              const SizedBox(width: 16),
              Icon(
                isLogin ? Icons.login_rounded : Icons.logout_rounded,
                size: 16,
                color: FxColors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                isLogin ? 'Login' : 'Logout',
                style: FxText.title(color: FxColors.onSurfaceVariant),
              ),
            ],
          ),
          if (canTrack) ...[
            const SizedBox(height: 16),
            FxPrimaryButton(
              label: 'Track Driver',
              leadingIcon: Icons.explore_rounded,
              onPressed: _handleTrack,
            ),
          ],
          if (canTrack && b.estimatedArrivalTime != null && b.estimatedArrivalTime!.isNotEmpty) ...[
            const SizedBox(height: 12),
            _buildEtaCard(b),
          ],
          const SizedBox(height: 20),
          // Route Timeline
          FxRouteTimeline(
            pickup: b.pickupLocation ?? 'Pickup point',
            drop: b.dropLocation ?? 'Drop-off',
            pickupLabel: 'PICKUP',
            dropLabel: 'DROP-OFF',
            isActive: b.status == 'Ongoing',
          ),
          // Map
          if ((b.pickupLatitude ?? 0) != 0 && (b.dropLatitude ?? 0) != 0) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: FxRadii.card,
              child: SizedBox(
                height: 160,
                child: GoogleMap(
                  onMapCreated: (controller) {
                    _mapController = controller;
                    _frameMap();
                  },
                  initialCameraPosition: CameraPosition(
                    target: LatLng(
                      ((b.pickupLatitude! + b.dropLatitude!) / 2),
                      ((b.pickupLongitude! + b.dropLongitude!) / 2),
                    ),
                    zoom: 12,
                  ),
                  markers: {
                    Marker(
                      markerId: const MarkerId('pickup'),
                      position: LatLng(b.pickupLatitude!, b.pickupLongitude!),
                      infoWindow: InfoWindow(
                        title: 'Pickup',
                        snippet: b.pickupLocation,
                      ),
                    ),
                    Marker(
                      markerId: const MarkerId('drop'),
                      position: LatLng(b.dropLatitude!, b.dropLongitude!),
                      infoWindow: InfoWindow(
                        title: 'Drop-off',
                        snippet: b.dropLocation,
                      ),
                      icon: BitmapDescriptor.defaultMarkerWithHue(
                        BitmapDescriptor.hueViolet,
                      ),
                    ),
                  },
                  polylines: _polylines,
                  liteModeEnabled: false,
                  zoomControlsEnabled: false,
                  myLocationButtonEnabled: false,
                  mapToolbarEnabled: false,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEtaCard(Booking b) {
    final etaTime = b.estimatedArrivalTime;
    final etaStatus = b.currentEtaCalculationStatus;
    final etaSource = b.currentEtaRoutingSource;

    String label;
    Color labelColor;
    Color bgColor;

    if (etaStatus == 'FAILED') {
      label = 'ETA may be delayed';
      labelColor = const Color(0xFFE65100);
      bgColor = const Color(0xFFFFF3E0);
    } else if (etaSource == 'GEODESIC') {
      label = 'Approximate ETA';
      labelColor = const Color(0xFF1565C0);
      bgColor = const Color(0xFFE3F2FD);
    } else {
      label = 'Estimated Arrival';
      labelColor = const Color(0xFF2E7D32);
      bgColor = const Color(0xFFE8F5E9);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: FxRadii.card,
        border: Border.all(color: labelColor.withOpacity(0.15)),
      ),
      child: Row(
        children: [
          Icon(
            etaStatus == 'FAILED' ? Icons.info_outline_rounded : Icons.access_time_rounded,
            color: labelColor,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: FxText.bodySm(color: labelColor)),
                const SizedBox(height: 2),
                Text(etaTime!, style: FxText.headlineSm(color: labelColor)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _otpCard(Booking b) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFF0EFFF),
        borderRadius: FxRadii.card,
        border: Border.all(color: FxColors.primary.withOpacity(0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Ride Verification',
                style: FxText.headlineSm(color: FxColors.onPrimaryContainer),
              ),
              const Icon(Icons.verified_user_rounded, color: FxColors.primary),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              if (b.boardingOtp != null)
                Expanded(child: _otpBox('Boarding OTP', b.boardingOtp!)),
              if (b.boardingOtp != null && b.deboardingOtp != null)
                const SizedBox(width: 12),
              if (b.deboardingOtp != null)
                Expanded(child: _otpBox('Deboarding OTP', b.deboardingOtp!)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Share these codes only with your verified driver.',
            textAlign: TextAlign.center,
            style: FxText.bodySm(color: FxColors.primary.withOpacity(0.7)),
          ),
        ],
      ),
    );
  }

  Widget _otpBox(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: FxColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          FxMetaLabel(label, color: FxColors.primary.withOpacity(0.7)),
          const SizedBox(height: 8),
          Text(
            value,
            style: FxText.headlineLg(color: FxColors.onPrimaryContainer),
          ),
        ],
      ),
    );
  }

  Widget _coTravelersCard(Booking b) {
    final coTravelers = b.coTravelers!;
    final scope = _coTravelerConfig.visibilityScope;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFFF0F8F0),
        borderRadius: FxRadii.card,
        border: Border.all(color: FxColors.primary.withOpacity(0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Co-Travelers',
                style: FxText.headlineSm(color: FxColors.onPrimaryContainer),
              ),
              FxPill(
                text: '${coTravelers.length}',
                color: FxColors.primary,
                background: FxColors.primary.withOpacity(0.1),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...coTravelers.map((ct) => _coTravelerTile(ct, scope)),
        ],
      ),
    );
  }

  Widget _coTravelerTile(CoTraveler ct, String scope) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: ct.isFemale
                  ? const Color(0xFFFCE4EC)
                  : const Color(0xFFE3F2FD),
              shape: BoxShape.circle,
            ),
            child: Icon(
              ct.isFemale ? Icons.female : Icons.male,
              color: ct.isFemale ? const Color(0xFFE91E63) : const Color(0xFF1976D2),
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ct.name ?? 'Unknown',
                  style: FxText.titleSm(),
                ),
                if (scope == 'name_photo' || scope == 'name_photo_location')
                  Text(
                    ct.gender ?? '',
                    style: FxText.bodySm(color: FxColors.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (scope == 'name_photo_location' && ct.location != null)
            Expanded(
              child: Text(
                ct.location!,
                style: FxText.bodySm(color: FxColors.onSurfaceVariant),
                textAlign: TextAlign.end,
              ),
            ),
        ],
      ),
    );
  }

  Widget _actionsGrid(
    Booking b, {
    required bool canCancel,
    required bool canEdit,
  }) {
    final children = <Widget>[];

    if (canEdit) {
      children.add(
        _bentoAction(
          Icons.edit_calendar_rounded,
          b.status == 'Cancelled' ? 'Rebook Booking' : 'Edit Booking',
          FxColors.primary,
          _handleEdit,
        ),
      );
    }
    if (canCancel) {
      children.add(
        _bentoAction(
          Icons.cancel_outlined,
          _isCancelling ? 'Cancelling...' : 'Cancel Ride',
          FxColors.error,
          _isCancelling ? null : _handleCancel,
        ),
      );
    }

    return Column(
      children: [
        if (children.length == 2)
          Row(
            children: [
              Expanded(child: children[0]),
              const SizedBox(width: 12),
              Expanded(child: children[1]),
            ],
          )
        else
          ...children,
        if (b.status == 'Completed') ...[
          const SizedBox(height: 12),
          _reviewAction(),
        ],
      ],
    );
  }

  Widget _bentoAction(
    IconData icon,
    String label,
    Color color,
    VoidCallback? onTap,
  ) {
    return Material(
      color: FxColors.surfaceContainerLowest,
      borderRadius: FxRadii.card,
      child: InkWell(
        borderRadius: FxRadii.card,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          height: 96,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, color: color, size: 24),
              Text(label, style: FxText.title()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reviewAction() {
    return Material(
      color: FxColors.surfaceContainerLowest,
      borderRadius: FxRadii.card,
      child: InkWell(
        borderRadius: FxRadii.card,
        onTap: _handleReview,
        child: Container(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: FxColors.secondaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.star_rounded,
                  color: FxColors.secondary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _hasReview ? 'View Your Review' : 'Rate this Ride',
                      style: FxText.title(),
                    ),
                    Text(
                      _hasReview
                          ? 'See what you said about this ride'
                          : 'How was your last experience?',
                      style: FxText.bodySm(),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: FxColors.outline),
            ],
          ),
        ),
      ),
    );
  }
}
