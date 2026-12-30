/// Money is kept in paise (whole numbers), never as decimals, and only turned
/// into rupees to show it: 4000 → "₹40", 4050 → "₹40.50", 125000 → "₹1,250".
String formatPaise(int paise) {
  final negative = paise < 0;
  final abs = paise.abs();
  final rupees = abs ~/ 100;
  final rest = abs % 100;
  final whole = _indianGrouping(rupees);
  final text = rest == 0 ? whole : '$whole.${rest.toString().padLeft(2, '0')}';
  return '${negative ? '-' : ''}₹$text';
}

/// 1234567 → "12,34,567": the last three digits, then pairs.
String _indianGrouping(int value) {
  final digits = value.toString();
  if (digits.length <= 3) return digits;
  final last3 = digits.substring(digits.length - 3);
  var head = digits.substring(0, digits.length - 3);
  final pairs = <String>[];
  while (head.length > 2) {
    pairs.insert(0, head.substring(head.length - 2));
    head = head.substring(0, head.length - 2);
  }
  if (head.isNotEmpty) pairs.insert(0, head);
  return '${pairs.join(',')},$last3';
}

/// What an owner typed as a price in rupees ("40", "40.5", "₹1,250.00") in
/// paise, or null if it isn't one: more than two decimals, or nothing to read.
int? parseRupees(String typed) {
  final text = typed.replaceAll(RegExp(r'[₹,\s]'), '');
  final match = RegExp(r'^(\d+)(?:\.(\d{1,2}))?$').firstMatch(text);
  if (match == null) return null;
  final rupees = int.parse(match.group(1)!);
  final paise = int.parse((match.group(2) ?? '0').padRight(2, '0'));
  return rupees * 100 + paise;
}
