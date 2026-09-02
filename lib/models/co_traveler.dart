class CoTraveler {
  final String? name;
  final String? gender;
  final String? location;

  const CoTraveler({
    this.name,
    this.gender,
    this.location,
  });

  factory CoTraveler.fromJson(Map<String, dynamic> json) {
    return CoTraveler(
      name: json['name']?.toString(),
      gender: json['gender']?.toString(),
      location: json['location']?.toString(),
    );
  }

  /// Whether the co-traveler's profile gender is female (case-insensitive).
  bool get isFemale => (gender ?? '').trim().toLowerCase() == 'female';
}
