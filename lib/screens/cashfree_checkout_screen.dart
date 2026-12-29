import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../constants/app_theme.dart';
import '../widgets/fx_widgets.dart';

/// Cashfree hosted checkout for one MealFleet payment, rendered entirely
/// from an inline HTML page that loads Cashfree's JS SDK (v3) and calls
/// `Cashfree({mode}).checkout({paymentSessionId, redirectTarget, returnUrl})`.
///
/// This is the **only** file that knows about Cashfree. The caller passes
/// the `payment_session_id` and `checkout_environment` returned by
/// `POST /api/v1/bookings/{id}/payments` and gets back `true` when the
/// checkout reports completion (return URL reached or the user confirms
/// they have paid), `false` when the user abandons the checkout. The
/// caller should always verify the outcome by polling the payment —
/// the boolean here is only a UI hint, never proof of payment.
class CashfreeCheckoutScreen extends StatefulWidget {
  const CashfreeCheckoutScreen({
    super.key,
    required this.paymentSessionId,
    required this.environment,
    this.returnUrl = defaultReturnUrl,
  });

  /// The `payment_session_id` issued by the MealFleet payments API.
  final String paymentSessionId;

  /// `SANDBOX` or `PRODUCTION` — mapped to the JS SDK `mode`
  /// (`sandbox` / `production`). Anything else falls back to sandbox.
  final String environment;

  /// Where the checkout redirects when it finishes. Intercepted in
  /// [NavigationDelegate] — the page itself is never actually loaded.
  final String returnUrl;

  /// Non-routable placeholder the web view intercepts on navigation.
  static const String defaultReturnUrl =
      'https://payment.return.mealfleet.app/checkout-complete';

  /// Base origin for the inline HTML so the https Cashfree SDK script can
  /// load. Never contacted directly.
  static const String _htmlBaseUrl =
      'https://api.meal.mltcorporatesolutions.com';

  @override
  State<CashfreeCheckoutScreen> createState() => _CashfreeCheckoutScreenState();
}

class _CashfreeCheckoutScreenState extends State<CashfreeCheckoutScreen> {
  late final WebViewController _controller;
  bool _pageLoaded = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            if (request.url.startsWith(widget.returnUrl)) {
              Navigator.of(context).pop(true);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _pageLoaded = true);
          },
          onWebResourceError: (error) {
            if ((error.isForMainFrame ?? true) && mounted) {
              setState(() {
                _loadFailed = true;
                _pageLoaded = true;
              });
            }
          },
        ),
      )
      ..loadHtmlString(
        _checkoutHtml(),
        baseUrl: CashfreeCheckoutScreen._htmlBaseUrl,
      );
  }

  String get _sdkMode => widget.environment.trim().toUpperCase() == 'PRODUCTION'
      ? 'production'
      : 'sandbox';

  String _checkoutHtml() {
    final sessionId = _escapeForJs(widget.paymentSessionId);
    final returnUrl = _escapeForJs(widget.returnUrl);
    return '''
<!DOCTYPE html>
<html>
  <head>
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <script src="https://sdk.cashfree.com/js/v3/cashfree.js"></script>
  </head>
  <body style="margin:0;background:#ffffff;">
    <script>
      try {
        var cf = Cashfree({ mode: "$_sdkMode" });
        cf.checkout({
          paymentSessionId: "$sessionId",
          redirectTarget: "_self",
          returnUrl: "$returnUrl"
        });
      } catch (e) {
        document.body.innerHTML = "<p style=\\"font-family:sans-serif;padding:16px;\\">Unable to start the secure payment page. Please go back and try again.</p>";
      }
    </script>
  </body>
</html>
''';
  }

  /// Minimal escaping for values interpolated into the inline HTML/JS.
  String _escapeForJs(String value) {
    return value
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"')
        .replaceAll('\r', '')
        .replaceAll('\n', '');
  }

  void _retry() {
    setState(() {
      _loadFailed = false;
      _pageLoaded = false;
    });
    _controller.loadHtmlString(
      _checkoutHtml(),
      baseUrl: CashfreeCheckoutScreen._htmlBaseUrl,
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) Navigator.of(context).pop(false);
      },
      child: Scaffold(
        backgroundColor: FxColors.background,
        appBar: AppBar(
          backgroundColor: FxColors.surfaceContainerLowest,
          elevation: 0,
          leading: IconButton(
            key: const Key('cashfree_checkout_close'),
            tooltip: 'Cancel payment',
            icon: const Icon(Icons.close_rounded, color: FxColors.onSurface),
            onPressed: () => Navigator.of(context).pop(false),
          ),
          title: Text('Secure payment', style: FxText.title()),
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (!_pageLoaded)
                const LinearProgressIndicator(
                  color: FxColors.primary,
                  backgroundColor: FxColors.surfaceContainerLow,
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
                            color: FxColors.outline,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            "The payment page couldn't be loaded. "
                            'Check your connection and try again.',
                            textAlign: TextAlign.center,
                            style: FxText.body(),
                          ),
                          const SizedBox(height: 16),
                          FxSecondaryButton(
                            key: const Key('cashfree_checkout_retry'),
                            label: 'Retry',
                            icon: Icons.refresh_rounded,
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
                  color: FxColors.surfaceContainerLowest,
                  border: Border(
                    top: BorderSide(color: FxColors.outlineVariant),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Paying through Cashfree. If you completed the '
                      'payment in another app, tap below — we will verify '
                      'the status for you.',
                      textAlign: TextAlign.center,
                      style: FxText.bodySm(color: FxColors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 10),
                    FxPrimaryButton(
                      key: const Key('cashfree_checkout_done'),
                      label: "I've completed the payment",
                      onPressed: () => Navigator.of(context).pop(true),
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
