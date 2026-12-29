import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../constants/api_constants.dart';
import '../constants/app_theme.dart';
import '../widgets/food_ui.dart';
import '../widgets/fx_widgets.dart';

/// Current Cashfree hosted-checkout SDK. `cf.js` was retired and now returns
/// 404, so keep this URL in one place and cover it with a regression test.
const String cashfreeSdkUrl = 'https://sdk.cashfree.com/js/v3/cashfree.js';

/// Cashfree hosted checkout for one MealFleet payment.
///
/// Cashfree's mobile checkout lets the customer choose UPI, card or net
/// banking. UPI links are handed to the installed payment app. The screen
/// watches the payment in the background, including after returning from a
/// UPI app, and closes automatically when the server reports a terminal
/// payment status — no manual "I've completed the payment" step.
class CashfreeCheckoutScreen extends StatefulWidget {
  const CashfreeCheckoutScreen({
    super.key,
    required this.paymentSessionId,
    required this.environment,
    required this.returnUrl,
    this.verifyPayment,
    this.verifyInterval = const Duration(seconds: 3),
  });

  /// The `payment_session_id` issued by the MealFleet payments API.
  final String paymentSessionId;

  /// `SANDBOX` or `PRODUCTION` — mapped to the JS SDK `mode`.
  final String environment;

  /// The documented MealFleet return URL containing the payment id. The
  /// navigation is intercepted before the server-rendered page is loaded.
  final String returnUrl;

  /// Returns true when the payment reached a terminal state (SUCCEEDED or
  /// FAILED). Used for automatic completion detection.
  final Future<bool> Function()? verifyPayment;

  /// How often the authoritative payment status is checked while checkout is
  /// open.
  final Duration verifyInterval;

  @override
  State<CashfreeCheckoutScreen> createState() => _CashfreeCheckoutScreenState();
}

class _CashfreeCheckoutScreenState extends State<CashfreeCheckoutScreen>
    with WidgetsBindingObserver {
  late final WebViewController _controller;
  bool _pageLoaded = false;
  bool _loadFailed = false;
  bool _closing = false;
  bool _verifyInProgress = false;
  Timer? _verifyTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setUserAgent(_mobileUserAgent)
      ..addJavaScriptChannel(
        'CashfreeCheckout',
        onMessageReceived: _handleCheckoutMessage,
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _handleNavigation,
          onPageFinished: (_) {
            if (!mounted || _closing) return;
            setState(() => _pageLoaded = true);
            _checkPayment();
          },
          onWebResourceError: (error) {
            if ((error.isForMainFrame ?? true) && mounted && !_closing) {
              setState(() {
                _loadFailed = true;
                _pageLoaded = true;
              });
            }
          },
        ),
      )
      ..loadHtmlString(_checkoutHtml(), baseUrl: ApiConstants.foodBaseUrl);
    _startPaymentVerification();
  }

  @override
  void dispose() {
    _verifyTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // The customer may be returning from GPay, PhonePe, Paytm or another
      // UPI app. Check immediately instead of waiting for the next interval.
      _checkPayment();
    }
  }

  String get _mobileUserAgent {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';
    }
    return 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 '
        'Mobile/15E148 Safari/604.1';
  }

  String get _sdkMode => widget.environment.trim().toUpperCase() == 'PRODUCTION'
      ? 'production'
      : 'sandbox';

  void _startPaymentVerification() {
    if (widget.verifyPayment == null) return;
    _verifyTimer?.cancel();
    _verifyTimer = Timer.periodic(widget.verifyInterval, (_) {
      _checkPayment();
    });
  }

  Future<void> _checkPayment() async {
    final verify = widget.verifyPayment;
    if (verify == null || _verifyInProgress || _closing || !mounted) return;

    _verifyInProgress = true;
    try {
      final terminal = await verify();
      if (terminal && mounted && !_closing) {
        _complete(true);
      }
    } finally {
      _verifyInProgress = false;
    }
  }

  void _complete(bool value) {
    if (_closing || !mounted) return;
    _closing = true;
    _verifyTimer?.cancel();
    Navigator.of(context).pop(value);
  }

  bool _isReturnUrl(String url) {
    final requested = Uri.tryParse(url);
    final expected = Uri.tryParse(widget.returnUrl);
    if (requested == null) return url.startsWith(widget.returnUrl);
    if (expected != null &&
        requested.scheme == expected.scheme &&
        requested.host == expected.host &&
        requested.path == expected.path) {
      final expectedPaymentId = expected.queryParameters['payment_id'];
      final requestedPaymentId = requested.queryParameters['payment_id'];
      if (expectedPaymentId != null &&
          requestedPaymentId != null &&
          expectedPaymentId != requestedPaymentId) {
        return false;
      }
      return true;
    }
    return requested.path.toLowerCase().endsWith('/payment/return') &&
        requested.queryParameters.containsKey('payment_id');
  }

  bool _isExternalScheme(String? scheme) {
    final value = (scheme ?? '').toLowerCase();
    return value.isNotEmpty &&
        value != 'http' &&
        value != 'https' &&
        value != 'about' &&
        value != 'data' &&
        value != 'blob' &&
        value != 'javascript';
  }

  void _handleCheckoutMessage(JavaScriptMessage message) {
    final raw = message.message;
    final separator = raw.indexOf(':');
    final type = separator == -1 ? raw : raw.substring(0, separator);
    final detail = separator == -1 ? '' : raw.substring(separator + 1);

    if (type == 'completed') {
      // Cashfree reported a completed attempt. The payment screen still
      // verifies the authoritative server status before confirming anything.
      _complete(true);
      return;
    }

    if (type == 'error') {
      // User cancellation or a checkout error: return to the payment screen,
      // which will show the real pending/failed state and allow a retry.
      if (detail.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(detail),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
      _complete(false);
    }
  }

  Future<NavigationDecision> _handleNavigation(
    NavigationRequest request,
  ) async {
    final url = request.url;
    if (_isReturnUrl(url)) {
      _complete(true);
      return NavigationDecision.prevent;
    }

    final uri = Uri.tryParse(url);
    if (uri != null && _isExternalScheme(uri.scheme)) {
      var launched = false;
      try {
        launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        launched = false;
      }
      if (!launched && mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                "No app is available for this payment link. "
                'Choose another payment method.',
              ),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
      return NavigationDecision.prevent;
    }

    return NavigationDecision.navigate;
  }

  /// JSON-quoted JS string literal, including `</script>` hardening.
  String _jsString(String value) => jsonEncode(value).replaceAll('</', r'<\/');

  String _checkoutHtml() {
    final sessionId = _jsString(widget.paymentSessionId);
    return '''
<!DOCTYPE html>
<html>
  <head>
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <script src="$cashfreeSdkUrl"></script>
  </head>
  <body style="margin:0;background:#ffffff;">
    <script>
      function notify(type, message) {
        try {
          if (window.CashfreeCheckout && window.CashfreeCheckout.postMessage) {
            window.CashfreeCheckout.postMessage(type + ':' + (message || ''));
          }
        } catch (_) {}
      }

      try {
        var cf = Cashfree({ mode: "$_sdkMode" });
        cf.checkout({
          paymentSessionId: $sessionId,
          redirectTarget: "_self"
        }).then(function (result) {
          if (result && result.error) {
            notify('error', result.error.message || 'Payment was not completed');
          } else if (result && result.paymentDetails) {
            notify('completed', result.paymentDetails.paymentMessage || 'Payment completed');
          } else if (result && result.redirect) {
            notify('redirect', 'Payment will be redirected');
          }
        }).catch(function (error) {
          notify('error', error && error.message ? error.message : 'Payment could not be started');
        });
      } catch (e) {
        notify('error', e && e.message ? e.message : 'Unable to start the secure payment page');
        document.body.innerHTML = "<p style=\\"font-family:sans-serif;padding:16px;\\">Unable to start the secure payment page. Please go back and try again.</p>";
      }
    </script>
  </body>
</html>
''';
  }

  void _retry() {
    if (_closing) return;
    setState(() {
      _loadFailed = false;
      _pageLoaded = false;
    });
    _controller.loadHtmlString(
      _checkoutHtml(),
      baseUrl: ApiConstants.foodBaseUrl,
    );
    _checkPayment();
  }

  void _close() => _complete(false);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            key: const Key('cashfree_checkout_close'),
            tooltip: 'Cancel payment',
            icon: const Icon(Icons.close_rounded, color: FoodColors.slate700),
            onPressed: _close,
          ),
          title: Text(
            'Secure payment',
            style: FxText.title(color: FoodColors.slate900),
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (!_pageLoaded)
                const LinearProgressIndicator(
                  color: FoodColors.blue600,
                  backgroundColor: FoodColors.blue50,
                ),
              if (_loadFailed)
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.wifi_off_rounded,
                            size: 48,
                            color: FoodColors.slate400,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            "The payment page couldn't be loaded. "
                            'Check your connection and try again.',
                            textAlign: TextAlign.center,
                            style: FxText.body(color: FoodColors.slate600),
                          ),
                          const SizedBox(height: 16),
                          FxSecondaryButton(
                            key: const Key('cashfree_checkout_retry'),
                            label: 'Retry',
                            icon: Icons.refresh_rounded,
                            background: FoodColors.slate100,
                            foreground: FoodColors.slate700,
                            onPressed: _retry,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                Expanded(child: WebViewWidget(controller: _controller)),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: FoodColors.slate100)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Choose UPI, card or net banking. UPI opens your '
                      'payment app, and this page closes automatically after '
                      'the payment is confirmed.',
                      textAlign: TextAlign.center,
                      style: FxText.bodySm(color: FoodColors.slate500),
                    ),
                    if (widget.verifyPayment != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: FoodColors.blue600,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Checking payment status automatically…',
                            style: FxText.bodySm(color: FoodColors.blue700),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
