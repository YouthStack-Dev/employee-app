import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../constants/app_theme.dart';

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  static const String _email = 'admin@mltcorporate.com';

  Future<void> _launchEmail(BuildContext context) async {
    final Uri uri = Uri(
      scheme: 'mailto',
      path: _email,
      query: 'subject=Fleet Employee App - Help Request',
    );
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No email app found. Please install one to send us a message.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: FxColors.background,
      appBar: AppBar(
        title: Text('Help', style: FxText.headlineMd()),
        backgroundColor: FxColors.surfaceContainerLowest,
        foregroundColor: FxColors.onSurface,
        elevation: 0,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 24, 18, 100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: FxColors.surfaceContainerLowest,
                  borderRadius: FxRadii.card,
                  boxShadow: FxShadows.soft,
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: FxColors.primary.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.support_agent_rounded,
                        size: 48,
                        color: FxColors.primary,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      'Need Help?',
                      style: FxText.headlineMd(),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'If you have any questions, issues, or need assistance with the Fleet Employee App, feel free to reach out to our support team.',
                      style: FxText.body(),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: FxColors.surfaceContainerLowest,
                  borderRadius: FxRadii.card,
                  boxShadow: FxShadows.soft,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Contact Support', style: FxText.title()),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                          color: FxColors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.email_outlined,
                            color: FxColors.primary,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Email', style: FxText.label()),
                              const SizedBox(height: 2),
                              Text(_email, style: FxText.bodyLg(color: FxColors.primary)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                height: 52,
                child: ElevatedButton.icon(
                  onPressed: () => _launchEmail(context),
                  icon: const Icon(Icons.mail_outline_rounded, size: 20),
                  label: Text('Send Email', style: FxText.title(color: FxColors.onPrimary)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: FxColors.primary,
                    foregroundColor: FxColors.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: FxRadii.button,
                    ),
                    elevation: 0,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
