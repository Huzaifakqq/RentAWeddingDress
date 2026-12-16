class ReviewModel {
  final String userName;
  final DateTime date;
  final int rating;
  final String? feedback;

  ReviewModel({
    required this.userName,
    required this.date,
    required this.rating,
    this.feedback,
  });

  factory ReviewModel.fromJson(Map<String, dynamic> json) {
    return ReviewModel(
      userName: json['UserName'],
      date: DateTime.parse(json['Date']),
      rating: json['Rating'],
      feedback: json['Feedback'],
    );
  }
}

class SizeStockModel {
  final int sizeId;
  final String sizeName;
  final int stock;

  SizeStockModel({
    required this.sizeId,
    required this.sizeName,
    required this.stock,
  });

  factory SizeStockModel.fromJson(Map<String, dynamic> json) {
    return SizeStockModel(
      sizeId: json['SizeId'],
      sizeName: json['SizeName'],
      stock: json['Stock'],
    );
  }
}

class DressDetailsModel {
  final int id;
  final int ownerId;

  // ✅ Owner identity — shown on the details page
  final String ownerName;
  final String ownerContact;
  final String title;
  final double rentPrice;
  final String gender;
  final int condition;
  final String ageDisplay;
  final String category;
  final String subCategory;
  final String description;
  final List<String> images;
  final List<String> occasions;
  final List<String> sizes;
  final List<SizeStockModel> sizeStocks;
  final double averageRating;
  final List<ReviewModel> reviews;

  // ✅ Edit-form support (numeric age + dropdown IDs)
  final int categoryId;
  final int subCategoryId;
  final int ageYears;
  final int ageMonths;
  final int ageDays;

  DressDetailsModel({
    required this.id,
    required this.ownerId,
    this.ownerName = "",
    this.ownerContact = "",
    required this.title,
    required this.rentPrice,
    required this.gender,
    required this.condition,
    required this.ageDisplay,
    required this.category,
    required this.subCategory,
    required this.description,
    required this.images,
    required this.occasions,
    required this.sizes,
    required this.sizeStocks,
    required this.averageRating,
    required this.reviews,
    this.categoryId = 0,
    this.subCategoryId = 0,
    this.ageYears = 0,
    this.ageMonths = 0,
    this.ageDays = 0,
  });

  factory DressDetailsModel.fromJson(Map<String, dynamic> json) {
    return DressDetailsModel(
      id: json['D_id'],
      ownerId: json['OwnerId'],
      ownerName: json['OwnerName'] ?? "",
      ownerContact: json['OwnerContact'] ?? "",
      title: json['Title'],
      rentPrice: (json['RentPrice'] as num).toDouble(),
      gender: json['Gender'],
      condition: json['Condition'],
      ageDisplay: json['AgeDisplay'],
      category: json['Category'],
      subCategory: json['SubCategory'],
      description: json['Description'] ?? "",
      images: List<String>.from(json['Images']),
      occasions: List<String>.from(json['Occasions']),
      sizes: List<String>.from(json['Sizes']),
      sizeStocks: (json['SizeStocks'] as List)
          .map((e) => SizeStockModel.fromJson(e))
          .toList(),
      averageRating: (json['AverageRating'] as num).toDouble(),
      reviews: (json['Reviews'] as List)
          .map((e) => ReviewModel.fromJson(e))
          .toList(),
      categoryId: json['CategoryId'] ?? 0,
      subCategoryId: json['SubCategoryId'] ?? 0,
      ageYears: json['AgeYears'] ?? 0,
      ageMonths: json['AgeMonths'] ?? 0,
      ageDays: json['AgeDays'] ?? 0,
    );
  }
}
