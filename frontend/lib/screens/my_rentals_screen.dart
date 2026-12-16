import 'package:flutter/material.dart';
import 'package:rent_a_wedding_dress/screens/review_screen.dart';
import 'package:rent_a_wedding_dress/screens/rate_customer_screen.dart';
import 'package:table_calendar/table_calendar.dart';
import '../models/user_session.dart';
import '../services/rental_service.dart';
import '../services/booking_service.dart';
import '../config.dart';

class MyRentalsScreen extends StatefulWidget {
  const MyRentalsScreen({super.key});

  @override
  State<MyRentalsScreen> createState() => _MyRentalsScreenState();
}

class _MyRentalsScreenState extends State<MyRentalsScreen> {
  List<dynamic> customerBookings = [];
  List<dynamic> ownerBookings = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    loadRentals();
  }

  Future<void> loadRentals() async {
    if (UserSession.userId == null) return;

    final customer = await RentalService.getCustomerRentals(
      UserSession.userId!,
    );

    final owner = await RentalService.getOwnerBookings(UserSession.userId!);

    setState(() {
      customerBookings = customer;
      ownerBookings = owner;
      isLoading = false;
    });
  }

  Future<void> updateStatus(int bookingId, int status) async {
    final success = await RentalService.updateBookingStatus(bookingId, status);

    if (success) {
      await loadRentals();
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("Invalid action")));
    }
  }

  // ✅ CANCEL BOOKING — free 5+ days out; within 4 days → 20% of booking total
  Future<void> cancelBooking(dynamic booking) async {
    int bookingId = booking["BookingId"];
    DateTime startDate = DateTime.parse(booking["StartDate"]);
    int daysBefore = startDate.difference(DateTime.now()).inDays;
    double total = ((booking["TotalPrice"] ?? 0) as num).toDouble();

    bool hasPenalty = daysBefore <= 4;
    double penalty = hasPenalty ? total * 0.2 : 0;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Cancel Booking?"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Days until delivery: $daysBefore"),
            const SizedBox(height: 10),
            if (hasPenalty)
              Text(
                "Penalty: Rs.${penalty.toStringAsFixed(0)}\n"
                "(20% of booking total — delivery within 4 days)\n"
                "Deducted from your credit balance",
                style: const TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                ),
              )
            else
              const Text(
                "Free cancellation (5+ days before delivery)",
                style: TextStyle(color: Colors.green),
              ),
            const SizedBox(height: 10),
            const Text(
              "You can cancel or reschedule anytime.",
              style: TextStyle(fontSize: 13, color: Colors.black54),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Keep Booking"),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              Navigator.pop(ctx);
              final result = await BookingService.cancelBooking(
                UserSession.userId!,
                bookingId,
              );
              if (result != null) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(result["Message"] ?? "Cancelled")),
                );
                await loadRentals();
              }
            },
            child: const Text(
              "Cancel Booking",
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  // ✅ RESCHEDULE BOOKING — booked days are greyed out & unselectable
  Future<void> rescheduleBooking(dynamic booking) async {
    int bookingId = booking["BookingId"];
    int dressId = booking["DressId"];
    DateTime currentStart = DateTime.parse(booking["StartDate"]);
    DateTime currentEnd = DateTime.parse(booking["EndDate"]);
    double total = ((booking["TotalPrice"] ?? 0) as num).toDouble();
    int oldDays = currentEnd.difference(currentStart).inDays + 1;
    // ✅ Every reschedule = 40% fee on the ORIGINAL total (matches server)
    double penalty = total * 0.4;

    // ✅ Load other bookings' dates for this dress (exclude this booking)
    final bookedRaw = await BookingService.getBookedDates(
      dressId,
      excludeBookingId: bookingId,
    );

    // Build a set of blocked calendar days (start..end inclusive)
    final blocked = <DateTime>{};
    for (final r in bookedRaw) {
      final s = DateTime.parse(r["Start"] as String);
      final e = DateTime.parse(r["End"] as String);
      for (var d = DateTime(s.year, s.month, s.day);
          !d.isAfter(DateTime(e.year, e.month, e.day));
          d = d.add(const Duration(days: 1))) {
        blocked.add(d);
      }
    }

    final newRange = await _pickRangeWithBlockedDays(
      currentStart: currentStart,
      currentEnd: currentEnd,
      blocked: blocked,
      hasBlockedDates: bookedRaw.isNotEmpty,
    );

    if (newRange == null || !mounted) return;

    // ✅ New bill = per-day rate × new day count (fewer days → smaller bill)
    int newDays = newRange.end.difference(newRange.start).inDays + 1;
    double newBill = oldDays > 0 ? total / oldDays * newDays : total;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Reschedule Booking?"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "New dates: ${newRange.start.toLocal().toString().split(' ')[0]} "
              "- ${newRange.end.toLocal().toString().split(' ')[0]}"
              "  ($newDays day${newDays == 1 ? "" : "s"})",
            ),
            const SizedBox(height: 10),
            Text(
              "New bill: Rs.${newBill.toStringAsFixed(0)}"
              "  (was Rs.${total.toStringAsFixed(0)} for $oldDays days)",
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 10),
            Text(
              "Reschedule fee: Rs.${penalty.toStringAsFixed(0)}\n"
              "(40% of the original booking total)\n"
              "Deducted from your credit, added to the owner's balance",
              style: const TextStyle(
                color: Colors.red,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Back"),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.black),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              "Confirm Reschedule",
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final result = await BookingService.rescheduleBooking(
        UserSession.userId!,
        bookingId,
        newRange.start.toIso8601String(),
        newRange.end.toIso8601String(),
      );

      if (result != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result["Message"] ?? "Rescheduled")),
        );
        await loadRentals();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Reschedule failed")),
        );
      }
    }
  }

  // ✅ Calendar dialog: booked days greyed out & unselectable
  Future<DateTimeRange?> _pickRangeWithBlockedDays({
    required DateTime currentStart,
    required DateTime currentEnd,
    required Set<DateTime> blocked,
    required bool hasBlockedDates,
  }) {
    DateTime? start = DateTime(currentStart.year, currentStart.month, currentStart.day);
    DateTime? end = DateTime(currentEnd.year, currentEnd.month, currentEnd.day);
    DateTime focused = start;

    bool isBlocked(DateTime day) {
      final d = DateTime(day.year, day.month, day.day);
      return blocked.contains(d);
    }

    // A range is invalid if ANY day inside it is blocked
    bool rangeHitsBlocked(DateTime s, DateTime e) {
      for (var d = DateTime(s.year, s.month, s.day);
          !d.isAfter(DateTime(e.year, e.month, e.day));
          d = d.add(const Duration(days: 1))) {
        if (blocked.contains(d)) return true;
      }
      return false;
    }

    return showDialog<DateTimeRange>(
      context: context,
      builder: (ctx) {
        String? errorText;

        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text(
                "Select New Dates",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              ),
              content: SingleChildScrollView(
                child: SizedBox(
                  width: 330,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // ✅ Legend
                      Row(
                        children: [
                          Container(
                            width: 14,
                            height: 14,
                            decoration: BoxDecoration(
                              color: Colors.red.shade100,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Text(
                            "Booked — not available",
                            style: TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      TableCalendar(
                        // ✅ Active rentals started in the past — keep the
                        //    original start day selectable so the range can
                        //    be extended from it (pre-delivery = today)
                        firstDay: currentStart.isBefore(DateTime.now())
                            ? currentStart
                            : DateTime.now(),
                        lastDay: DateTime(2030),
                        focusedDay: focused.isBefore(DateTime.now())
                            ? DateTime.now()
                            : focused,
                        currentDay: DateTime.now(),
                        rangeStartDay: start,
                        rangeEndDay: end,
                        enabledDayPredicate: (day) => !isBlocked(day),
                        onDaySelected: (selectedDay, focusedDay) {
                          setDialogState(() {
                            focused = focusedDay;
                            final d = DateTime(
                              selectedDay.year,
                              selectedDay.month,
                              selectedDay.day,
                            );

                            if (isBlocked(d)) {
                              errorText = "This date is already booked.";
                              return;
                            }

                            if (start == null || end != null) {
                              // begin new range
                              start = d;
                              end = null;
                              errorText = null;
                            } else if (d.isBefore(start!)) {
                              start = d;
                              end = null;
                              errorText = null;
                            } else if (rangeHitsBlocked(start!, d)) {
                              errorText =
                                  "Range includes booked dates. Pick different dates.";
                            } else {
                              end = d;
                              errorText = null;
                            }
                          });
                        },
                        onRangeSelected: (s, e, f) {
                          setDialogState(() {
                            focused = f;
                            start = s;
                            end = e;
                          });
                        },
                        calendarStyle: CalendarStyle(
                          outsideDaysVisible: false,
                          rangeHighlightColor: Colors.black12,
                          todayDecoration: BoxDecoration(
                            color: Colors.grey.shade300,
                            shape: BoxShape.circle,
                          ),
                          defaultDecoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          disabledDecoration: BoxDecoration(
                            color: Colors.red.shade100,
                            shape: BoxShape.circle,
                          ),
                          disabledTextStyle: TextStyle(
                            color: Colors.red.shade400,
                          ),
                        ),
                        headerStyle: const HeaderStyle(
                          titleCentered: true,
                          formatButtonVisible: false,
                          titleTextStyle: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),

                      if (errorText != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          errorText!,
                          style: const TextStyle(
                            color: Colors.red,
                            fontSize: 13,
                          ),
                        ),
                      ],

                      if (hasBlockedDates) ...[
                        const SizedBox(height: 6),
                        const Text(
                          "Grey dates are already booked for this dress.",
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.black54,
                          ),
                        ),
                      ],

                      if (start != null && end != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          "${start!.toLocal().toString().split(' ')[0]} → "
                          "${end!.toLocal().toString().split(' ')[0]}",
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, null),
                  child: const Text("Cancel"),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  onPressed: (start != null && end != null)
                      ? () => Navigator.pop(
                            ctx,
                            DateTimeRange(start: start!, end: end!),
                          )
                      : null,
                  child: const Text(
                    "Select",
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Color getStatusColor(int status) {
    switch (status) {
      case 0:
        return Colors.orange;
      case 1:
      case 4:
      case 5:
        return Colors.blue;
      case 6:
      case 8:
      case 9:
        return Colors.purple;
      case 7:
        return Colors.green;
      case 2:
      case 3:
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  String getStatusText(int status) {
    switch (status) {
      case 0:
        return "Pending";
      case 1:
        return "Accepted";
      case 2:
        return "Cancelled";
      case 3:
        return "Rejected";
      case 4:
        return "Picked";
      case 5:
        return "Active";
      case 6:
        return "Return Requested";
      case 8:
        return "Return Picked";
      case 9:
        return "Return at Shop";
      case 7:
        return "Completed";
      default:
        return "Unknown";
    }
  }

  // ✅ OWNER EARNINGS SUMMARY — per-dress revenue from this screen's data
  //    Earned = completed (7) · Lost = cancelled/rejected (2,3) ·
  //    In Progress = everything else (0,1,4,5,6,8,9)
  Widget buildEarningsSummary() {
    double earned = 0, lost = 0, inProgress = 0;
    final perDress = <String, double>{}; // dressTitle -> earned

    for (final b in ownerBookings) {
      final int status = b["Status"] ?? 0;
      final double amount = ((b["TotalPrice"] ?? 0) as num).toDouble();

      if (status == 7) {
        earned += amount;
        final String title = b["DressTitle"] ?? "Unknown dress";
        perDress[title] = (perDress[title] ?? 0) + amount;
      } else if (status == 2 || status == 3) {
        lost += amount;
      } else {
        inProgress += amount;
      }
    }

    if (ownerBookings.isEmpty) return const SizedBox.shrink();

    final rows = perDress.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "Earnings",
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _earnStat("Earned", earned, Colors.green),
                _earnStat("In Progress", inProgress, Colors.blue),
                _earnStat("Lost", lost, Colors.red),
              ],
            ),
            if (rows.isNotEmpty) ...[
              const Divider(height: 25),
              ...rows.map(
                (e) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          e.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      Text(
                        "Rs.${e.value.toStringAsFixed(0)}",
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _earnStat(String label, double value, Color color) {
    return Expanded(
      child: Column(
        children: [
          Text(
            "Rs.${value.toStringAsFixed(0)}",
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: Colors.black54),
          ),
        ],
      ),
    );
  }

  Widget buildBookingCard(dynamic booking, bool isOwner) {
    int status = booking["Status"];

    DateTime startDate = DateTime.parse(booking["StartDate"]);
    DateTime endDate = DateTime.parse(booking["EndDate"]);
    DateTime today = DateTime.now();

    String? sizeSummary = booking["SizeSummary"];

    return Card(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    "${Config.imageBaseUrl}${booking["Image"]}",
                    height: 70,
                    width: 70,
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 15),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        booking["DressTitle"],
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        "${booking["StartDate"].split("T")[0]} to ${booking["EndDate"].split("T")[0]}",
                        style: const TextStyle(color: Colors.black54),
                      ),
                      if (sizeSummary != null && sizeSummary.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          sizeSummary,
                          style: const TextStyle(
                            color: Colors.black54,
                            fontSize: 12,
                          ),
                        ),
                      ],
                      const SizedBox(height: 5),
                      Text(
                        "Rs.${booking["TotalPrice"]}",
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),

                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: getStatusColor(status),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    getStatusText(status),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ],
            ),

            // ✅ RENTER ONLY — who owns this dress (esp. while rented).
            //    Server fills these only on the customer endpoint.
            if (!isOwner && booking["OwnerName"] != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.storefront_outlined,
                      size: 16,
                      color: Colors.black54,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        "Owner: ${booking["OwnerName"]}"
                        " · ${booking["OwnerContact"] ?? ""}",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.black54,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // ✅ OWNER ONLY — who booked + the customer's rating history
            //    (server only fills these fields on the owner endpoint)
            if (isOwner && booking["CustomerName"] != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.person_outline,
                      size: 16,
                      color: Colors.black54,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        "${booking["CustomerName"]}"
                        " · ${booking["CustomerContact"] ?? ""}",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.black54,
                        ),
                      ),
                    ),
                    if (booking["CustomerRating"] != null)
                      Row(
                        children: [
                          const Icon(Icons.star, size: 14, color: Colors.amber),
                          const SizedBox(width: 3),
                          Text(
                            "${(booking["CustomerRating"] as num).toStringAsFixed(1)}"
                            " (${booking["CustomerReviewCount"]})",
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      )
                    else
                      const Text(
                        "No reviews yet",
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),

            buildActionButtons(
              booking,
              status,
              isOwner,
              startDate,
              endDate,
              today,
            ),
          ],
        ),
      ),
    );
  }

  Widget buildActionButtons(
    dynamic booking,
    int status,
    bool isOwner,
    DateTime startDate,
    DateTime endDate,
    DateTime today,
  ) {
    List<Widget> buttons = [];
    int bookingId = booking["BookingId"];

    if (!isOwner) {
      // ✅ CUSTOMER VIEW — cancel/reschedule anytime (status 0 and 1)
      switch (status) {
        case 0:
        case 1:
          buttons.add(actionButton("Cancel", () => cancelBooking(booking)));
          buttons.add(const SizedBox(width: 10));
          buttons.add(
            actionButton("Reschedule", () => rescheduleBooking(booking)),
          );
          break;

        case 4:
          buttons.add(
            actionButton("Confirm Pickup", () => updateStatus(bookingId, 5)),
          );
          buttons.add(const SizedBox(width: 10));
          buttons.add(
            actionButton("Reschedule", () => rescheduleBooking(booking)),
          );
          break;

        // ✅ Return ANY time while you have the dress (no end-date gate),
        //    and reschedule/extend the dates while it's active (4/5)
        case 5:
          buttons.add(
            actionButton("Return Dress", () => updateStatus(bookingId, 6)),
          );
          buttons.add(const SizedBox(width: 10));
          buttons.add(
            actionButton("Reschedule", () => rescheduleBooking(booking)),
          );
          break;

        // ✅ Return in progress (rider collects it back to the shop)
        case 6:
          buttons.add(
            Expanded(
              child: Text(
                "Waiting for rider to collect the return",
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ),
          );
          break;

        case 8:
          buttons.add(
            Expanded(
              child: Text(
                "Rider collected the dress — returning to shop",
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ),
          );
          break;

        case 9:
          buttons.add(
            Expanded(
              child: Text(
                "Return at shop — awaiting owner confirmation",
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ),
          );
          break;

        case 7:
          var ratingValue = booking["Rating"];

          if (ratingValue != null && ratingValue > 0) {
            // ✅ Already reviewed
            buttons.clear(); // IMPORTANT

            buttons.add(
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        "Reviewed ",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 5),
                      const Icon(Icons.star, color: Colors.amber),
                      const SizedBox(width: 3),
                      Text(
                        ratingValue.toString(),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            );
          } else {
            // ✅ Not reviewed yet
            buttons.clear(); // IMPORTANT

            buttons.add(
              actionButton("Write Review", () async {
                final result = await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReviewScreen(
                      bookingId: booking["BookingId"],
                      dressId: booking["DressId"],
                    ),
                  ),
                );

                if (result == true) {
                  loadRentals();
                }
              }),
            );
          }

          break;
      }
    } else {
      // ✅ OWNER VIEW
      switch (status) {
        case 0:
          buttons.add(actionButton("Accept", () => updateStatus(bookingId, 1)));
          buttons.add(const SizedBox(width: 10));
          buttons.add(actionButton("Reject", () => updateStatus(bookingId, 3)));
          break;

        case 1:
          if (!today.isBefore(startDate)) {
            buttons.add(
              actionButton("Mark Picked", () => updateStatus(bookingId, 4)),
            );
          } else {
            buttons.add(
              Expanded(
                child: Text(
                  "Pickup on ${booking["StartDate"].split("T")[0]}",
                  style: const TextStyle(color: Colors.black54),
                ),
              ),
            );
          }
          break;

        case 6:
          buttons.add(
            actionButton("Confirm Return", () => updateStatus(bookingId, 7)),
          );
          break;

        // ✅ Rider picked the return up — wait until it reaches the shop
        case 8:
          buttons.add(
            Expanded(
              child: Text(
                "Rider picked up — awaiting delivery to shop",
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ),
          );
          break;

        case 9:
          buttons.add(
            actionButton("Confirm Return", () => updateStatus(bookingId, 7)),
          );
          break;

        // ✅ Dress is back — rate the customer (visible to other owners)
        case 7:
          var myRating = booking["MyOwnerRating"];
          if (myRating != null && myRating > 0) {
            buttons.add(
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text(
                        "Reviewed ",
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 5),
                      const Icon(Icons.star, color: Colors.amber, size: 18),
                      const SizedBox(width: 3),
                      Text(
                        "$myRating",
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
            );
          } else {
            buttons.add(
              actionButton("Rate Customer", () async {
                final result = await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => RateCustomerScreen(bookingId: bookingId),
                  ),
                );

                if (result == true) {
                  loadRentals();
                }
              }),
            );
          }
          break;
      }
    }

    return Row(children: buttons);
  }

  Widget actionButton(String text, VoidCallback onTap) {
    return Expanded(
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        onPressed: onTap,
        child: Text(text),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF3F4F6),
      appBar: AppBar(
        backgroundColor: const Color(0xFFF3F4F6),
        elevation: 0,
        title: const Text("My Rentals", style: TextStyle(color: Colors.black)),
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (customerBookings.isNotEmpty)
                    const Text(
                      "My Bookings",
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 18,
                      ),
                    ),

                  ...customerBookings.map((b) => buildBookingCard(b, false)),

                  if (ownerBookings.isNotEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 20),
                      child: Text(
                        "Bookings On My Dresses",
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 18,
                        ),
                      ),
                    ),

                  if (ownerBookings.isNotEmpty) buildEarningsSummary(),

                  ...ownerBookings.map((b) => buildBookingCard(b, true)),
                ],
              ),
            ),
    );
  }
}
