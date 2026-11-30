import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:cross_file/cross_file.dart';
import '../config.dart';
import '../models/dress_details_model.dart';
import '../models/user_session.dart';
import '../services/dress_service.dart';

// ══════════════════════════════════════════════════════════
//  ✅ EDIT LISTING — pre-filled form for an existing dress.
//     Sizes & stock stay as created (booked size rows must not
//     change); images and occasions are replaced on save.
// ══════════════════════════════════════════════════════════
class EditDressScreen extends StatefulWidget {
  final int dressId;

  const EditDressScreen({super.key, required this.dressId});

  @override
  State<EditDressScreen> createState() => _EditDressScreenState();
}

class _EditDressScreenState extends State<EditDressScreen> {
  bool loading = true;
  bool saving = false;
  String loadError = "";

  final titleController = TextEditingController();
  final priceController = TextEditingController();
  final descriptionController = TextEditingController();
  final yearsController = TextEditingController();
  final monthsController = TextEditingController();
  final daysController = TextEditingController();

  String selectedGender = "Female";
  double conditionValue = 5;
  int? selectedCategoryId;
  int? selectedSubCategoryId;
  List<String> selectedOccasions = [];
  final List<String> occasionOptions = ["Mehndi", "Barat", "Walima", "Nikkah"];

  // ✅ Images already on the server (relative paths) + newly picked ones
  List<String> existingImages = [];
  List<XFile> newImages = [];

  List categories = [];
  List subCategories = [];
  bool loadingSubs = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    titleController.dispose();
    priceController.dispose();
    descriptionController.dispose();
    yearsController.dispose();
    monthsController.dispose();
    daysController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      loadError = "";
    });

    try {
      final results = await Future.wait([
        DressService.getDressDetails(widget.dressId),
        DressService.getCategories(),
      ]);

      final details = results[0] as DressDetailsModel?;
      final cats = results[1] as List;

      if (details == null) {
        setState(() {
          loading = false;
          loadError = "Could not load this dress.";
        });
        return;
      }

      if (UserSession.userId != null && details.ownerId != UserSession.userId) {
        setState(() {
          loading = false;
          loadError = "You can only edit your own listings.";
        });
        return;
      }

      // ✅ Prefill the form
      titleController.text = details.title;
      priceController.text = details.rentPrice.toInt().toString();
      descriptionController.text = details.description;
      yearsController.text = details.ageYears.toString();
      monthsController.text = details.ageMonths.toString();
      daysController.text = details.ageDays.toString();
      selectedGender = details.gender.isEmpty ? "Female" : details.gender;
      conditionValue = details.condition
          .clamp(1, 10)
          .toDouble();
      selectedOccasions = List<String>.from(details.occasions);
      existingImages = List<String>.from(details.images);
      categories = cats;

      if (details.categoryId != 0) {
        selectedCategoryId = details.categoryId;
        loadingSubs = true;
        subCategories = await DressService.getSubCategories(
          details.categoryId,
        );
        loadingSubs = false;
        if (details.subCategoryId != 0 &&
            subCategories.any(
              (s) => s['SubCategory_id'] == details.subCategoryId,
            )) {
          selectedSubCategoryId = details.subCategoryId;
        }
      }

      setState(() => loading = false);
    } catch (e) {
      setState(() {
        loading = false;
        loadError = "Something went wrong: $e";
      });
    }
  }

  Future<void> _loadSubCategories(int categoryId) async {
    setState(() {
      loadingSubs = true;
      selectedSubCategoryId = null;
      subCategories = [];
    });

    final subs = await DressService.getSubCategories(categoryId);

    if (mounted) {
      setState(() {
        subCategories = subs;
        loadingSubs = false;
      });
    }
  }

  Future<void> _pickImages() async {
    final picker = ImagePicker();
    final images = await picker.pickMultiImage(imageQuality: 85);
    if (images.isNotEmpty) {
      setState(() => newImages.addAll(images));
    }
  }

  Future<Uint8List> _thumbBytes(XFile file) => file.readAsBytes();

  Future<void> _save() async {
    if (saving) return;

    if (UserSession.userId == null) {
      _snack("User not logged in");
      return;
    }

    if (titleController.text.trim().isEmpty ||
        priceController.text.trim().isEmpty ||
        selectedCategoryId == null ||
        selectedSubCategoryId == null) {
      _snack("Fill all required fields");
      return;
    }

    final price = double.tryParse(priceController.text.trim());
    if (price == null || price <= 0) {
      _snack("Enter a valid rent price");
      return;
    }

    if (existingImages.isEmpty && newImages.isEmpty) {
      _snack("Keep at least one photo");
      return;
    }

    setState(() => saving = true);

    try {
      // ✅ Upload the newly picked photos
      final uploadedPaths = <String>[];
      for (var image in newImages) {
        final path = await DressService.uploadImage(image);
        if (path != null) uploadedPaths.add(path);
      }

      if (uploadedPaths.length != newImages.length) {
        setState(() => saving = false);
        _snack("Some photos failed to upload. Try again.");
        return;
      }

      final data = <String, dynamic>{
        "DressId": widget.dressId,
        "UserId": UserSession.userId,
        "Dtitle": titleController.text.trim(),
        "CategoryId": selectedCategoryId,
        "SubCategoryId": selectedSubCategoryId,
        "Gender": selectedGender,
        "Condition": conditionValue.toInt(),
        "AgeYears": int.tryParse(yearsController.text) ?? 0,
        "AgeMonths": int.tryParse(monthsController.text) ?? 0,
        "AgeDays": int.tryParse(daysController.text) ?? 0,
        "RentPrice": price,
        "Description": descriptionController.text.trim(),
        "Occasions": selectedOccasions,
        // ✅ Final photo set = kept server photos + newly uploaded ones
        "ImagePaths": [...existingImages, ...uploadedPaths],
      };

      final result = await DressService.updateDress(data);

      if (!mounted) return;

      if (result != null && result["Message"] != null) {
        _snack("Dress updated successfully");
        Navigator.pop(context, true);
      } else {
        setState(() => saving = false);
        _snack(result?["Error"] ?? "Update failed");
      }
    } catch (e) {
      if (mounted) setState(() => saving = false);
      _snack("Update failed: $e");
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F4F6),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF3F4F6),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text("Edit Dress", style: TextStyle(color: Colors.black)),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : loadError.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(25),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 50,
                      color: Colors.black26,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      loadError,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.black54),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.black,
                      ),
                      onPressed: _load,
                      child: const Text(
                        "Try Again",
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ✅ IMAGES — server photos + newly picked, all removable
                  const Text(
                    "Dress Images",
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    height: 130,
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.grey.shade400),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: (existingImages.isEmpty && newImages.isEmpty)
                        ? const Center(child: Text("Tap to add photos"))
                        : ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.all(8),
                            children: [
                              // Server photos
                              for (int i = 0;
                                  i < existingImages.length;
                                  i++)
                                Stack(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: Image.network(
                                          "${Config.imageBaseUrl}${existingImages[i]}",
                                          width: 100,
                                          height: 100,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) =>
                                              Container(
                                                width: 100,
                                                height: 100,
                                                color: Colors.grey.shade200,
                                                child: const Icon(
                                                  Icons.image_not_supported_outlined,
                                                  color: Colors.grey,
                                                ),
                                              ),
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      right: 13,
                                      top: 5,
                                      child: GestureDetector(
                                        onTap: () => setState(
                                          () => existingImages.removeAt(i),
                                        ),
                                        child: const CircleAvatar(
                                          radius: 12,
                                          backgroundColor: Colors.black,
                                          child: Icon(
                                            Icons.close,
                                            size: 14,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              // Newly picked photos
                              for (int i = 0; i < newImages.length; i++)
                                Stack(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(8),
                                        child: buildThumb(newImages[i]),
                                      ),
                                    ),
                                    Positioned(
                                      right: 13,
                                      top: 5,
                                      child: GestureDetector(
                                        onTap: () => setState(
                                          () => newImages.removeAt(i),
                                        ),
                                        child: const CircleAvatar(
                                          radius: 12,
                                          backgroundColor: Colors.black,
                                          child: Icon(
                                            Icons.close,
                                            size: 14,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              // Add more
                              GestureDetector(
                                onTap: _pickImages,
                                child: Container(
                                  width: 100,
                                  height: 100,
                                  margin: const EdgeInsets.only(right: 8),
                                  decoration: BoxDecoration(
                                    border: Border.all(
                                      color: Colors.grey.shade400,
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                    color: Colors.white,
                                  ),
                                  child: const Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(Icons.add_a_photo, size: 26),
                                      SizedBox(height: 4),
                                      Text(
                                        "Add",
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                  GestureDetector(
                    onTap: _pickImages,
                    child: existingImages.isEmpty && newImages.isEmpty
                        ? const SizedBox(height: 60)
                        : const SizedBox.shrink(),
                  ),

                  const SizedBox(height: 25),

                  // ✅ TITLE
                  const Text(
                    "Title",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 5),
                  TextField(
                    controller: titleController,
                    decoration: const InputDecoration(
                      hintText: "Enter dress title",
                    ),
                  ),

                  const SizedBox(height: 25),

                  // ✅ GENDER
                  const Text(
                    "Gender",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _genderButton("Male"),
                      const SizedBox(width: 10),
                      _genderButton("Female"),
                    ],
                  ),

                  const SizedBox(height: 25),

                  // ✅ OCCASION
                  const Text(
                    "Occasion",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    children: occasionOptions
                        .map(
                          (o) => ChoiceChip(
                            label: Text(o),
                            selected: selectedOccasions.contains(o),
                            selectedColor: Colors.black,
                            backgroundColor: Colors.white,
                            labelStyle: TextStyle(
                              color: selectedOccasions.contains(o)
                                  ? Colors.white
                                  : Colors.black,
                            ),
                            side: const BorderSide(color: Colors.black),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(20),
                            ),
                            onSelected: (val) {
                              setState(() {
                                selectedOccasions.contains(o)
                                    ? selectedOccasions.remove(o)
                                    : selectedOccasions.add(o);
                              });
                            },
                          ),
                        )
                        .toList(),
                  ),

                  const SizedBox(height: 25),

                  // ✅ CATEGORY
                  const Text(
                    "Category",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 5),
                  DropdownButtonFormField<int>(
                    isExpanded: true,
                    value: selectedCategoryId,
                    hint: const Text("Select Category"),
                    items: categories.map<DropdownMenuItem<int>>((c) {
                      return DropdownMenuItem<int>(
                        value: c['Category_id'] as int,
                        child: Text(c['Cname'].toString()),
                      );
                    }).toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() => selectedCategoryId = value);
                      _loadSubCategories(value);
                    },
                  ),

                  const SizedBox(height: 25),

                  // ✅ SUBCATEGORY
                  const Text(
                    "Sub Category",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 5),
                  if (selectedCategoryId == null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        "Select category first",
                        style: TextStyle(color: Colors.grey),
                      ),
                    )
                  else if (loadingSubs)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else
                    DropdownButtonFormField<int>(
                      isExpanded: true,
                      value: selectedSubCategoryId,
                      hint: const Text("Select Sub Category"),
                      items: subCategories.map<DropdownMenuItem<int>>((s) {
                        return DropdownMenuItem<int>(
                          value: s['SubCategory_id'] as int,
                          child: Text(s['SCname'].toString()),
                        );
                      }).toList(),
                      onChanged: (value) {
                        setState(() => selectedSubCategoryId = value);
                      },
                    ),

                  const SizedBox(height: 25),

                  // ✅ AGE
                  const Text(
                    "Age",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _ageField(yearsController, "Years"),
                      const SizedBox(width: 10),
                      _ageField(monthsController, "Months"),
                      const SizedBox(width: 10),
                      _ageField(daysController, "Days"),
                    ],
                  ),

                  const SizedBox(height: 25),

                  // ✅ CONDITION
                  Row(
                    children: [
                      const Text(
                        "Condition",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          "${conditionValue.toInt()}/10",
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: conditionValue,
                    min: 1,
                    max: 10,
                    divisions: 9,
                    label: conditionValue.toInt().toString(),
                    activeColor: Colors.black,
                    onChanged: (val) {
                      setState(() => conditionValue = val);
                    },
                  ),

                  const SizedBox(height: 15),

                  // ✅ PRICE
                  const Text(
                    "Rent Price / day",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 5),
                  TextField(
                    controller: priceController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(hintText: "e.g., 3000"),
                  ),

                  const SizedBox(height: 25),

                  // ✅ DESCRIPTION
                  const Text(
                    "Description",
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 5),
                  TextField(
                    controller: descriptionController,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      hintText: "Enter description",
                    ),
                  ),

                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade100,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      "Sizes & stock are set when the listing is created "
                      "and stay unchanged here.",
                      style: TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                  ),

                  const SizedBox(height: 35),

                  SizedBox(
                    width: double.infinity,
                    height: 55,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.black,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      onPressed: saving ? null : _save,
                      child: saving
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              "Save Changes",
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(height: 40),
                ],
              ),
            ),
    );
  }

  Widget _genderButton(String gender) {
    final selected = selectedGender == gender;

    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => selectedGender = gender),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Colors.black : Colors.white,
            border: Border.all(color: Colors.black),
            borderRadius: BorderRadius.circular(25),
          ),
          child: Text(
            gender,
            style: TextStyle(color: selected ? Colors.white : Colors.black),
          ),
        ),
      ),
    );
  }

  Widget _ageField(TextEditingController controller, String hint) {
    return Expanded(
      child: TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(hintText: hint),
      ),
    );
  }

  Widget buildThumb(XFile file) {
    return SizedBox(
      width: 100,
      height: 100,
      child: FutureBuilder<Uint8List>(
        future: _thumbBytes(file),
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          }
          if (snap.hasError || !snap.hasData) {
            return const Icon(Icons.broken_image, color: Colors.black26);
          }
          return Image.memory(snap.data!, fit: BoxFit.cover);
        },
      ),
    );
  }
}
