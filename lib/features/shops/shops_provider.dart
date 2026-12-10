import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'shop.dart';

/// The shops near the shopper. Empty until Firestore comes in (FIL-150); tests
/// override it with their own list.
final shopsProvider = Provider<List<Shop>>((ref) => const []);
