/// A published menu (`PublicationOut`) — a menu made available for one
/// office / service date / meal slot, with its bookable items.
class MenuPublication {
  final String? id;
  final String? tenantId;
  final String? menuId;
  final String? vendorId;
  final String? officeId;
  final String? serviceDate;
  final String? mealType;
  final String? foodType;
  final String? status;
  final String? publishedAt;
  final List<PublicationItem> items;

  const MenuPublication({
    this.id,
    this.tenantId,
    this.menuId,
    this.vendorId,
    this.officeId,
    this.serviceDate,
    this.mealType,
    this.foodType,
    this.status,
    this.publishedAt,
    this.items = const <PublicationItem>[],
  });

  factory MenuPublication.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    return MenuPublication(
      id: json['id']?.toString(),
      tenantId: json['tenant_id']?.toString(),
      menuId: json['menu_id']?.toString(),
      vendorId: json['vendor_id']?.toString(),
      officeId: json['office_id']?.toString(),
      serviceDate: json['service_date']?.toString(),
      mealType: json['meal_type']?.toString(),
      foodType: json['food_type']?.toString(),
      status: json['status']?.toString(),
      publishedAt: json['published_at']?.toString(),
      items: rawItems is List
          ? rawItems
              .whereType<Map>()
              .map((item) =>
                  PublicationItem.fromJson(Map<String, dynamic>.from(item)))
              .toList()
          : const <PublicationItem>[],
    );
  }

  MenuPublication copyWith({
    String? id,
    String? tenantId,
    String? menuId,
    String? vendorId,
    String? officeId,
    String? serviceDate,
    String? mealType,
    String? foodType,
    String? status,
    String? publishedAt,
    List<PublicationItem>? items,
  }) {
    return MenuPublication(
      id: id ?? this.id,
      tenantId: tenantId ?? this.tenantId,
      menuId: menuId ?? this.menuId,
      vendorId: vendorId ?? this.vendorId,
      officeId: officeId ?? this.officeId,
      serviceDate: serviceDate ?? this.serviceDate,
      mealType: mealType ?? this.mealType,
      foodType: foodType ?? this.foodType,
      status: status ?? this.status,
      publishedAt: publishedAt ?? this.publishedAt,
      items: items ?? this.items,
    );
  }
}

/// One bookable line inside a publication (`PublicationItemOut`).
class PublicationItem {
  final String? id;
  final String? menuItemId;
  final String? itemName;
  final String? description;
  final String? price;
  final bool? isAvailable;
  final String? dietaryType;
  final int? sortOrder;

  const PublicationItem({
    this.id,
    this.menuItemId,
    this.itemName,
    this.description,
    this.price,
    this.isAvailable,
    this.dietaryType,
    this.sortOrder,
  });

  factory PublicationItem.fromJson(Map<String, dynamic> json) {
    return PublicationItem(
      id: json['id']?.toString(),
      menuItemId: json['menu_item_id']?.toString(),
      itemName: json['item_name']?.toString(),
      description: json['description']?.toString(),
      price: json['price']?.toString(),
      isAvailable: json['is_available'] is bool
          ? json['is_available'] as bool
          : null,
      dietaryType: json['dietary_type']?.toString(),
      sortOrder: json['sort_order'] is int
          ? json['sort_order'] as int
          : int.tryParse(json['sort_order']?.toString() ?? ''),
    );
  }

  PublicationItem copyWith({
    String? id,
    String? menuItemId,
    String? itemName,
    String? description,
    String? price,
    bool? isAvailable,
    String? dietaryType,
    int? sortOrder,
  }) {
    return PublicationItem(
      id: id ?? this.id,
      menuItemId: menuItemId ?? this.menuItemId,
      itemName: itemName ?? this.itemName,
      description: description ?? this.description,
      price: price ?? this.price,
      isAvailable: isAvailable ?? this.isAvailable,
      dietaryType: dietaryType ?? this.dietaryType,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

/// Calendar availability row (`MenuAvailabilityOut`) — which publication
/// exists for a given service date.
class MenuAvailability {
  final String? serviceDate;
  final String? publicationId;
  final String? menuId;
  final String? menuName;
  final String? officeId;
  final String? officeName;
  final String? mealType;
  final String? foodType;
  final String? status;

  const MenuAvailability({
    this.serviceDate,
    this.publicationId,
    this.menuId,
    this.menuName,
    this.officeId,
    this.officeName,
    this.mealType,
    this.foodType,
    this.status,
  });

  factory MenuAvailability.fromJson(Map<String, dynamic> json) {
    return MenuAvailability(
      serviceDate: json['service_date']?.toString(),
      publicationId: json['publication_id']?.toString(),
      menuId: json['menu_id']?.toString(),
      menuName: json['menu_name']?.toString(),
      officeId: json['office_id']?.toString(),
      officeName: json['office_name']?.toString(),
      mealType: json['meal_type']?.toString(),
      foodType: json['food_type']?.toString(),
      status: json['status']?.toString(),
    );
  }

  MenuAvailability copyWith({
    String? serviceDate,
    String? publicationId,
    String? menuId,
    String? menuName,
    String? officeId,
    String? officeName,
    String? mealType,
    String? foodType,
    String? status,
  }) {
    return MenuAvailability(
      serviceDate: serviceDate ?? this.serviceDate,
      publicationId: publicationId ?? this.publicationId,
      menuId: menuId ?? this.menuId,
      menuName: menuName ?? this.menuName,
      officeId: officeId ?? this.officeId,
      officeName: officeName ?? this.officeName,
      mealType: mealType ?? this.mealType,
      foodType: foodType ?? this.foodType,
      status: status ?? this.status,
    );
  }
}
