/// A shop people can order from.
class Shop {
  const Shop({required this.id, required this.name, required this.area});

  final String id;
  final String name;

  /// Where it is, in words people use: "Rajpur Road".
  final String area;
}
