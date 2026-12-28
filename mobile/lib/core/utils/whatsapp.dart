import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../features/authentication/session.dart';
import '../widgets/widgets.dart';

/// Normalizes phone numbers for WhatsApp's `wa.me` deep link (defaults 10-digit numbers to India +91).
String normalizeWhatsAppPhone(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length == 10) return '91$digits';
  if (digits.length == 11 && digits.startsWith('0')) {
    return '91${digits.substring(1)}';
  }
  return digits;
}

/// Opens WhatsApp directly with a pre-filled message (free — no WhatsApp Business API required).
/// Respects the `whatsapp_share` plan feature; shows an upgrade sheet on Basic.
Future<void> openWhatsApp(
  BuildContext context, {
  required ActiveWorkspace ws,
  required String phone,
  required String message,
}) async {
  if (!ws.hasFeature('whatsapp_share')) {
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => const SizedBox(
        height: 360,
        child: LockedFeature(
          title: 'Tap-to-WhatsApp',
          planNeeded: 'Standard',
          description:
              'Send receipts, expiry alerts, dues reminders and follow-ups directly on WhatsApp in one tap.',
        ),
      ),
    );
    return;
  }
  final target = normalizeWhatsAppPhone(phone);
  if (target.length < 10) {
    showError(context, 'No valid WhatsApp number found for this contact.');
    return;
  }
  final uri = Uri.https('wa.me', '/$target', {'text': message});
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  if (!ok && context.mounted) {
    showError(context, 'Could not open WhatsApp on this device.');
  }
}

/// Pre-filled, polite message templates.
class WhatsAppTemplates {
  const WhatsAppTemplates._();

  static String welcome({
    required String gymName,
    required String memberName,
    String? memberCode,
  }) =>
      'Hi $memberName, welcome to $gymName!'
      '${memberCode != null ? ' Your member ID is $memberCode.' : ''}'
      ' We are excited to support your fitness journey. Reply anytime if you need help!';

  static String receipt({
    required String gymName,
    required String memberName,
    required String amount,
    required String method,
    required String receiptNo,
    String? planName,
  }) =>
      'Hi $memberName, thank you for your payment of $amount ($method) at $gymName.'
      ' Receipt: $receiptNo'
      '${planName != null ? ' for $planName' : ''}. See you at the gym!';

  static String dueReminder({
    required String gymName,
    required String memberName,
    required String balance,
    String? planName,
  }) =>
      'Hi $memberName, this is a friendly reminder from $gymName regarding your pending balance of $balance'
      '${planName != null ? ' for $planName' : ''}. Please settle it at the front desk on your next visit. Thank you!';

  static String expiryReminder({
    required String gymName,
    required String memberName,
    required String planName,
    required String endDate,
  }) =>
      'Hi $memberName, your $planName membership at $gymName ends on $endDate.'
      ' Renew early at the front desk to continue your workouts without any break!';

  static String enquiryFollowUp({
    required String gymName,
    required String name,
  }) =>
      'Hi $name, thank you for contacting $gymName!'
      ' Would you like to visit us for a quick gym tour or discuss membership plans? Let us know a convenient time.';
}
