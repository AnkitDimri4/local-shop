import 'package:flutter_test/flutter_test.dart';
import 'package:local_shop/core/money.dart';

void main() {
  test('shows paise as rupees, with paise only when there are some', () {
    expect(formatPaise(4000), '₹40');
    expect(formatPaise(4050), '₹40.50');
    expect(formatPaise(5), '₹0.05');
    expect(formatPaise(0), '₹0');
  });

  test('groups thousands the Indian way: lakhs and crores', () {
    expect(formatPaise(125000), '₹1,250');
    expect(formatPaise(12345678), '₹1,23,456.78');
    expect(formatPaise(1000000000), '₹1,00,00,000');
  });

  test('a refund shows with a minus sign', () {
    expect(formatPaise(-4050), '-₹40.50');
  });

  test('reads a price typed in rupees', () {
    expect(parseRupees('40'), 4000);
    expect(parseRupees('40.5'), 4050);
    expect(parseRupees('₹1,250.75'), 125075);
    expect(parseRupees(' 9 '), 900);
    expect(parseRupees(''), isNull);
    expect(parseRupees('forty'), isNull);
    expect(parseRupees('40.505'), isNull);
    expect(parseRupees('-40'), isNull);
  });
}
