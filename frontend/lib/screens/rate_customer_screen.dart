import 'package:flutter/material.dart';
import '../models/user_session.dart';
import '../services/rental_service.dart';

// ══════════════════════════════════════════════════════════
//  ✅ OWNER REVIEWS THE CUSTOMER — shown after the dress is
//     returned (status 7). The rating becomes part of the
//     customer's average that OTHER owners see when this
//     customer sends them a booking request.
// ══════════════════════════════════════════════════════════
class RateCustomerScreen extends StatefulWidget {
  final int bookingId;

  const RateCustomerScreen({super.key, required this.bookingId});

  @override
  State<RateCustomerScreen> createState() => _RateCustomerScreenState();
}

class _RateCustomerScreenState extends State<RateCustomerScreen> {
  int selectedRating = 0;
  bool isSubmitting = false;
  final feedbackController = TextEditingController();

  @override
  void dispose() {
    feedbackController.dispose();
    super.dispose();
  }

  Future<void> submitReview() async {
    if (selectedRating == 0 || UserSession.userId == null) return;

    setState(() => isSubmitting = true);

    final comment = feedbackController.text.trim();
    final result = await RentalService.reviewCustomer(
      widget.bookingId,
      UserSession.userId!,
      selectedRating,
      comment.isEmpty ? null : comment,
    );

    if (!mounted) return;
    setState(() => isSubmitting = false);

    if (result != null && result["Message"] != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result["Message"])));

      Navigator.pop(context, true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(result?["Error"] ?? "Failed to submit review")),
      );
    }
  }

  Widget buildStar(int index) {
    return IconButton(
      iconSize: 40,
      icon: Icon(
        index <= selectedRating ? Icons.star : Icons.star_border,
        color: Colors.amber,
      ),
      onPressed: () {
        setState(() => selectedRating = index);
      },
    );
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
        title: const Text(
          "Rate Customer",
          style: TextStyle(color: Colors.black),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 40),

            const Text(
              "How was this customer?",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),

            const SizedBox(height: 6),

            const Text(
              "Your rating helps other owners decide\n"
              "before accepting this customer's requests.",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: Colors.black54),
            ),

            const SizedBox(height: 25),

            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                buildStar(1),
                buildStar(2),
                buildStar(3),
                buildStar(4),
                buildStar(5),
              ],
            ),

            const SizedBox(height: 20),

            TextField(
              controller: feedbackController,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: "Optional comment about this customer",
              ),
            ),

            const SizedBox(height: 40),

            SizedBox(
              width: double.infinity,
              height: 55,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.black,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25),
                  ),
                ),
                onPressed: isSubmitting ? null : submitReview,
                child: isSubmitting
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text("Submit Review"),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
