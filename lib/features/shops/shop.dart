/// A shop people can order from.
class Shop {
  const Shop({
    required this.id,
    required this.name,
    required this.area,
    this.kind = '',
    this.open = true,
    this.ownerUid = '',
  });

  /// From Firestore's `shops/{id}` or the seed file.
  factory Shop.fromMap(String id, Map<String, Object?> data) {
    return Shop(
      id: id,
      name: data['name'] as String? ?? '',
      area: data['area'] as String? ?? '',
      kind: data['kind'] as String? ?? '',
      open: data['open'] as bool? ?? true,
      ownerUid: data['ownerUid'] as String? ?? '',
    );
  }

  final String id;
  final String name;

  /// Where it is, in words people use: "Rajpur Road".
  final String area;

  /// What it sells, in a word: "Bakery".
  final String kind;

  /// Taking orders now.
  final bool open;

  /// Who runs it: their sign-in's user ID. Only they change its catalogue.
  final String ownerUid;

  /// Whether a search matches its name, area or kind, ignoring case.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) ||
        area.toLowerCase().contains(q) ||
        kind.toLowerCase().contains(q);
  }
}

/// One thing a shop sells. The price is in paise (whole numbers).
class Item {
  const Item({
    required this.id,
    required this.name,
    required this.category,
    required this.pricePaise,
    required this.stock,
  });

  /// From Firestore's `shops/{shopId}/items/{id}` or the seed file.
  factory Item.fromMap(String id, Map<String, Object?> data) {
    return Item(
      id: id,
      name: data['name'] as String? ?? '',
      category: data['category'] as String? ?? '',
      pricePaise: (data['pricePaise'] as num? ?? 0).toInt(),
      stock: (data['stock'] as num? ?? 0).toInt(),
    );
  }

  final String id;
  final String name;
  final String category;
  final int pricePaise;
  final int stock;

  bool get inStock => stock > 0;

  /// The fields Firestore keeps for an item, exactly as the rules check them.
  Map<String, Object?> toMap() => {
    'name': name,
    'category': category,
    'pricePaise': pricePaise,
    'stock': stock,
  };

  Item copyWith({int? pricePaise, int? stock}) => Item(
    id: id,
    name: name,
    category: category,
    pricePaise: pricePaise ?? this.pricePaise,
    stock: stock ?? this.stock,
  );
}
