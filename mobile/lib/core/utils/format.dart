import 'package:intl/intl.dart';

/// Money arrives from the API as exact decimal strings ("1500.00").
String money(Object? value, {String currency = 'INR'}) {
  if (value == null) return '—';
  final n = num.tryParse('$value');
  if (n == null) return '—';
  final symbol = NumberFormat.simpleCurrency(name: currency).currencySymbol;
  final f = NumberFormat.currency(
      locale: 'en_IN', symbol: symbol, decimalDigits: n % 1 == 0 ? 0 : 2);
  return f.format(n);
}

String currencySymbol(String currency) =>
    NumberFormat.simpleCurrency(name: currency).currencySymbol;

num toNum(Object? v) => num.tryParse('${v ?? 0}') ?? 0;

DateTime? parseDate(Object? v) =>
    v == null ? null : DateTime.tryParse('$v')?.toLocal();

String dateLabel(Object? v) {
  final d = parseDate(v);
  return d == null ? '—' : DateFormat('d MMM yyyy').format(d);
}

String timeLabel(Object? v) {
  final d = parseDate(v);
  return d == null ? '—' : DateFormat('h:mm a').format(d);
}

String dateTimeLabel(Object? v) {
  final d = parseDate(v);
  return d == null ? '—' : DateFormat('d MMM, h:mm a').format(d);
}

String isoDate(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

String titleCase(String s) => s
    .replaceAll('_', ' ')
    .split(' ')
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');

String initials(String name) {
  final parts =
      name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  return (parts.first[0] + (parts.length > 1 ? parts.last[0] : ''))
      .toUpperCase();
}

/// Client-side validators mirror server rules; the server remains the authority.
class Validators {
  const Validators._();

  static String? required(String? v, [String label = 'This field']) =>
      (v == null || v.trim().isEmpty) ? '$label is required' : null;

  static String? phone(String? v) {
    final s = (v ?? '').replaceAll(RegExp(r'[\s\-()]'), '');
    return RegExp(r'^\+?[0-9]{7,15}$').hasMatch(s)
        ? null
        : 'Enter a valid phone number';
  }

  static String? optionalPhone(String? v) =>
      (v == null || v.trim().isEmpty) ? null : phone(v);

  static String? email(String? v) => RegExp(r'^\S+@\S+\.\S+$').hasMatch(v ?? '')
      ? null
      : 'Enter a valid email address';

  static String? optionalEmail(String? v) =>
      (v == null || v.trim().isEmpty) ? null : email(v);

  static String? password(String? v) {
    final s = v ?? '';
    if (s.length < 8 ||
        !RegExp('[A-Za-z]').hasMatch(s) ||
        !RegExp('[0-9]').hasMatch(s)) {
      return 'At least 8 characters with letters and numbers';
    }
    return null;
  }

  static String? amount(String? v, {bool allowZero = false}) {
    final n = num.tryParse((v ?? '').trim());
    if (n == null) return 'Enter an amount';
    if (n < 0 || (!allowZero && n == 0))
      return 'Enter an amount greater than zero';
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v!.trim()))
      return 'Use at most 2 decimal places';
    return null;
  }
}
