import 'dart:convert';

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
/// This is the only file that knows about Cashfree. It renders Cashfree's JS
/// SDK (v3) inside a WebView and intercepts the MealFleet payment-return URL
/// plus UPI app-switch links. The returned boolean is only a UI hint: the
/// payment screen always verifies the outcome with the MealFleet API.
class CashfreeCheckoutScreen extends StatefulWidget {
  const CashfreeCheckoutScreen({
    super.key,
    required this.paymentSessionId,
    required this.environment,
    required this.returnUrl,
  });

  /// The `payment_session_id` issued by the MealFleet payments API.
  final String paymentSessionId;

  /// `SANDBOX` or `PRODUCTION` — mapped to the JS SDK `mode`.
  final String environment;

  /// The documented MealFleet return URL containing the payment id. The
  /// navigation is intercepted before the server-rendered page is loaded.
  final String returnUrl;

  @override
  State<CashfreeCheckoutScreen> createState() => _CashfreeCheckoutScreenState();
}

class _CashfreeCheckoutScreenState extends State<CashfreeCheckoutScreen> {
  late final WebViewController _controller;
  bool _pageLoaded = false;
  bool _loadFailed = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..addJavaScriptChannel(
        'CashfreeCheckout',
        onMessageReceived: _handleCheckoutMessage,
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _handleNavigation,
          onPageFinished: (_) {
            if (mounted && !_closing) setState(() => _pageLoaded = true);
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
  }

  String get _sdkMode => widget.environment.trim().toUpperCase() == 'PRODUCTION'
      ? 'production'
      : 'sandbox';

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
      if (mounted && !_closing) {
        _closing = true;
        Navigator.of(context).pop(true);
      }
      return;
    }

    if (type == 'error' && mounted && !_closing) {
      // The Cashfree SDK reports user cancellations and checkout errors here.
      // Never treat them as paid — return to the payment screen, which will
      // verify the authoritative server status.
      if (detail.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(detail),
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
      _closing = true;
      Navigator.of(context).pop(false);
      return;
    }
  }

  Future<NavigationDecision> _handleNavigation(
    NavigationRequest request,
  ) async {
    final url = request.url;
    if (_isReturnUrl(url)) {
      if (mounted && !_closing) {
        _closing = true;
        Navigator.of(context).pop(true);
      }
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
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop(false);
  }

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
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(top: BorderSide(color: FoodColors.slate100)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Paying through Cashfree. If you completed the '
                      'payment in another app, tap below — we will verify '
                      'the status for you.',
                      textAlign: TextAlign.center,
                      style: FxText.bodySm(color: FoodColors.slate500),
                    ),
                    const SizedBox(height: 10),
                    FxPrimaryButton(
                      key: const Key('cashfree_checkout_done'),
                      label: "I've completed the payment",
                      gradient: const LinearGradient(
                        colors: [FoodColors.blue600, FoodColors.blue700],
                      ),
                      boxShadow: const [],
                      height: 48,
                      onPressed: () {
                        if (_closing) return;
                        _closing = true;
                        Navigator.of(context).pop(true);
                      },
                    ),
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
