import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:rent_a_wedding_dress/models/user_session.dart';

import '../config.dart';
import '../services/rider_service.dart';
import 'login_screen.dart';

// ══════════════════════════════════════════════════════════
//  ✅ RIDER APP — Available | My Deliveries | Returns | Profile
// ══════════════════════════════════════════════════════════
class RiderHomeScreen extends StatefulWidget {
  const RiderHomeScreen({super.key});

  @override
  State<RiderHomeScreen> createState() => _RiderHomeScreenState();
}

class _RiderHomeScreenState extends State<RiderHomeScreen> {
  int _tabIndex = 0;

  // Available tab
  List<dynamic> _available = [];
  bool _loadingAvailable = false;
  String _availableError = "";

  // My Deliveries tab
  List<dynamic> _mine = [];
  bool _loadingMine = false;
  String _mineError = "";

  // Return Pickups tab (customer → shop leg)
  List<dynamic> _returns = [];
  bool _loadingReturns = false;
  String _returnsError = "";

  // GPS
  double? _riderLat;
  double? _riderLng;
  bool _locating = false;

  double _radiusKm = 25; // selectable: 10 / 25 / 50

  // Ticker so countdowns stay live
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {}); // refresh countdown labels
    });
    _acquireLocationThenLoad();
    _loadMyDeliveries();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  // ─────────────────────────────  GPS + data loading  ─────────────────────────

  Future<void> _acquireLocationThenLoad() async {
    setState(() => _locating = true);

    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        _setAvailableError("Turn on GPS to see nearby deliveries.");
        return;
      }

      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _setAvailableError("Location permission denied.");
        return;
      }

      Position pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      _riderLat = pos.latitude;
      _riderLng = pos.longitude;

      await _loadAvailable();
      await _loadReturns();
    } catch (e) {
      _setAvailableError("Location error: $e");
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _setAvailableError(String msg) {
    if (!mounted) return;
    setState(() {
      _availableError = msg;
      _loadingAvailable = false;
    });
  }

  Future<void> _loadAvailable() async {
    if (_riderLat == null || _riderLng == null) {
      await _acquireLocationThenLoad();
      return;
    }

    setState(() {
      _loadingAvailable = true;
      _availableError = "";
    });

    final result = await RiderService.getAvailable(
      lat: _riderLat!,
      lng: _riderLng!,
      radiusKm: _radiusKm,
    );

    if (!mounted) return;
    setState(() {
      _loadingAvailable = false;
      if (result["Success"] == true) {
        _available = result["Orders"];
      } else {
        _availableError = result["Message"] ?? "Could not load orders";
      }
    });
  }

  Future<void> _loadMyDeliveries() async {
    if (UserSession.userId == null) return;

    setState(() {
      _loadingMine = true;
      _mineError = "";
    });

    final result = await RiderService.getMyDeliveries(UserSession.userId!);

    if (!mounted) return;
    setState(() {
      _loadingMine = false;
      if (result["Success"] == true) {
        _mine = result["Orders"];
      } else {
        _mineError = result["Message"] ?? "Could not load deliveries";
      }
    });
  }

  // ✅ Return pickups near the rider (customer → shop leg)
  Future<void> _loadReturns() async {
    if (_riderLat == null || _riderLng == null) return;

    setState(() {
      _loadingReturns = true;
      _returnsError = "";
    });

    final result = await RiderService.getReturns(
      lat: _riderLat!,
      lng: _riderLng!,
      radiusKm: _radiusKm,
    );

    if (!mounted) return;
    setState(() {
      _loadingReturns = false;
      if (result["Success"] == true) {
        _returns = result["Orders"];
      } else {
        _returnsError = result["Message"] ?? "Could not load returns";
      }
    });
  }

  // ─────────────────────────────  Actions  ─────────────────────────

  Future<void> _accept(int bookingId) async {
    final result = await RiderService.accept(bookingId, UserSession.userId!);

    _showMessage(result["Message"] ?? "Done");
    if (result["Success"] == true) {
      await _loadAvailable();
      await _loadMyDeliveries();
    }
  }

  Future<void> _action(int bookingId, String action) async {
    final result = await RiderService.updateAction(
      bookingId,
      UserSession.userId!,
      action,
    );

    _showMessage(result["Message"] ?? "Done");
    if (result["Success"] == true) {
      await _loadMyDeliveries();
      await _loadAvailable();
    }
  }

  // ✅ Pick a return up from the customer (status 6 → 8)
  Future<void> _pickReturn(int bookingId) async {
    final result = await RiderService.pickReturn(
      bookingId,
      UserSession.userId!,
    );

    _showMessage(result["Message"] ?? "Done");
    if (result["Success"] == true) {
      await _loadReturns();
      await _loadMyDeliveries();
    }
  }

  // ✅ Deliver a return back to the shop (status 8 → 9)
  Future<void> _deliverReturn(int bookingId) async {
    final result = await RiderService.deliverReturn(
      bookingId,
      UserSession.userId!,
    );

    _showMessage(result["Message"] ?? "Done");
    if (result["Success"] == true) {
      await _loadReturns();
      await _loadMyDeliveries();
    }
  }

  void _showMessage(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(msg)));
  }

  // Open Google Maps directions for ONE order — origin = rider's GPS,
  // optional intermediate stop (waypoint), then the final destination:
  //   delivery: rider → SHOP (dress owner) → CUSTOMER
  //   return:   rider → CUSTOMER → SHOP
  Future<void> _openMaps({
    double? lat,
    double? lng,
    double? viaLat,
    double? viaLng,
    String address = "",
  }) async {
    if ((lat == null || lng == null) && address.isEmpty) {
      _showMessage("No location available for this order.");
      return;
    }

    final buf = StringBuffer(
      "https://www.google.com/maps/dir/?api=1&travelmode=driving",
    );
    // Origin = rider's current position (Maps falls back to the phone's
    // current location if the GPS fix isn't available yet)
    if (_riderLat != null && _riderLng != null) {
      buf.write("&origin=$_riderLat,$_riderLng");
    }
    if (lat != null && lng != null) {
      buf.write("&destination=$lat,$lng");
    } else {
      buf.write("&destination=${Uri.encodeComponent(address)}");
    }
    // Intermediate stop: dress owner's shop (delivery) / customer (return)
    if (viaLat != null && viaLng != null) {
      buf.write("&waypoints=${Uri.encodeComponent("$viaLat,$viaLng")}");
    }

    final uri = Uri.parse(buf.toString());
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      _showMessage("Could not open maps.");
    }
  }

  // ─────────────────────  COMBINED MULTI-STOP ROUTE  ─────────────────────

  // Build the rider's ordered route from active orders:
  //   1) SHOP stops first  (status 1 = pickup, status 8 = return to shop),
  //      ordered nearest-first from the rider's GPS
  //   2) CUSTOMER drops last (status 4 = deliver)
  // ✅ SAME-CUSTOMER CHECK: two drops for the same customer at the same
  //    address are merged into ONE stop (both dresses delivered together).
  List<_RouteStop> _buildRouteStops() {
    final shopStops = <_RouteStop>[];
    final dropStops = <_RouteStop>[];

    for (final o in _mine) {
      final int? status = o["Status"];
      final int bookingId = o["BookingId"];
      final double? shopLat =
          o["ShopLat"] == null ? null : (o["ShopLat"] as num).toDouble();
      final double? shopLng =
          o["ShopLng"] == null ? null : (o["ShopLng"] as num).toDouble();
      final double? delLat =
          o["DeliveryLat"] == null ? null : (o["DeliveryLat"] as num).toDouble();
      final double? delLng =
          o["DeliveryLng"] == null ? null : (o["DeliveryLng"] as num).toDouble();

      if ((status == 1 || status == 8) && shopLat != null && shopLng != null) {
        shopStops.add(
          _RouteStop(
            type: _RouteStop.shop,
            lat: shopLat,
            lng: shopLng,
            label: o["DressTitle"] ?? "Wedding dress",
            sub: status == 8 ? "Return drop-off at shop" : "Pick up from shop",
            customerKey: "",
            bookingId: bookingId,
          ),
        );
      } else if (status == 4 && delLat != null && delLng != null) {
        dropStops.add(
          _RouteStop(
            type: _RouteStop.customer,
            lat: delLat,
            lng: delLng,
            label: o["CustomerName"] ?? "Customer",
            sub: o["Address"] ?? "Delivery address",
            // key = customer + exact drop point
            customerKey:
                "${o["CustomerId"] ?? o["CustomerContact"] ?? o["CustomerName"]}"
                " @ $delLat,$delLng",
            bookingId: bookingId,
          ),
        );
      }
    }

    // ✅ SAME-CUSTOMER CHECK → merge identical drops into a single stop
    final merged = <String, _RouteStop>{};
    final keys = <String>[];
    for (final d in dropStops) {
      if (merged.containsKey(d.customerKey)) {
        merged[d.customerKey]!.bookingIds.add(d.bookingIds.first);
      } else {
        merged[d.customerKey] = d;
        keys.add(d.customerKey);
      }
    }

    // ✅ Merge shops at the SAME coordinates (same owner = one pickup stop)
    final mergedShops = <String, _RouteStop>{};
    final shopKeys = <String>[];
    for (final s in shopStops) {
      final key = "${s.lat},${s.lng}";
      if (mergedShops.containsKey(key)) {
        mergedShops[key]!.bookingIds.add(s.bookingIds.first);
      } else {
        mergedShops[key] = s;
        shopKeys.add(key);
      }
    }

    return [
      ..._nearestFirst(shopKeys.map((k) => mergedShops[k]!).toList()),
      ..._nearestFirst(keys.map((k) => merged[k]!).toList()),
    ];
  }

  // ✅ Route stops for the Returns tab — status 6 = pick up from the customer.
  // Once picked (8) the order moves to My Deliveries, where the shop
  // drop-off leg already appears in _buildRouteStops().
  List<_RouteStop> _buildReturnRouteStops() {
    final stops = <_RouteStop>[];
    for (final o in _returns) {
      final int? status = o["Status"];
      final double? delLat =
          o["DeliveryLat"] == null ? null : (o["DeliveryLat"] as num).toDouble();
      final double? delLng =
          o["DeliveryLng"] == null ? null : (o["DeliveryLng"] as num).toDouble();
      if (status == 6 && delLat != null && delLng != null) {
        stops.add(
          _RouteStop(
            type: _RouteStop.customer,
            lat: delLat,
            lng: delLng,
            label: o["CustomerName"] ?? "Customer",
            sub: o["Address"] ?? "Pickup address",
            // key = customer + exact pickup point (merges shared addresses)
            customerKey:
                "${o["CustomerId"] ?? o["CustomerContact"] ?? o["CustomerName"]}"
                " @ $delLat,$delLng",
            bookingId: o["BookingId"],
          ),
        );
      }
    }

    // ✅ Merge returns from the same customer at the same address
    final merged = <String, _RouteStop>{};
    final keys = <String>[];
    for (final s in stops) {
      if (merged.containsKey(s.customerKey)) {
        merged[s.customerKey]!.bookingIds.add(s.bookingIds.first);
      } else {
        merged[s.customerKey] = s;
        keys.add(s.customerKey);
      }
    }
    return _nearestFirst(keys.map((k) => merged[k]!).toList());
  }

  // ✅ SAME-CUSTOMER CHECK — message for the route card
  // (null = not applicable, i.e. not enough orders of this kind in the route)
  // kind: "delivery" (My Deliveries tab) or "pickup" (Returns tab)
  String? _sameCustomerMessage(
    int stopCount,
    List<dynamic> orders,
    int status,
    String kind,
  ) {
    final custKeys = <String>{};
    int orderCount = 0;
    for (final o in orders) {
      if (o["Status"] == status) {
        orderCount++;
        custKeys.add(
          "${o["CustomerId"] ?? o["CustomerContact"] ?? o["CustomerName"]}",
        );
      }
    }
    if (orderCount < 2) return null; // check needs ≥2 orders of this kind
    if (custKeys.length >= 2) {
      return "👥 Different customers — $stopCount $kind "
          "stop${stopCount == 1 ? "" : "s"}";
    }
    if (custKeys.length == 1) {
      return stopCount == 1
          ? "✅ Same customer — all $kind orders at ONE stop"
          : "Same customer, different addresses — $stopCount stops";
    }
    return null;
  }

  // Greedy nearest-neighbour ordering from the rider's current GPS
  List<_RouteStop> _nearestFirst(List<_RouteStop> stops) {
    if (stops.length < 2 || _riderLat == null || _riderLng == null) return stops;

    final remaining = List<_RouteStop>.from(stops);
    final ordered = <_RouteStop>[];
    double curLat = _riderLat!;
    double curLng = _riderLng!;

    while (remaining.isNotEmpty) {
      int bestIdx = 0;
      double best = double.infinity;
      for (int i = 0; i < remaining.length; i++) {
        final d = Geolocator.distanceBetween(
          curLat,
          curLng,
          remaining[i].lat,
          remaining[i].lng,
        );
        if (d < best) {
          best = d;
          bestIdx = i;
        }
      }
      final stop = remaining.removeAt(bestIdx);
      ordered.add(stop);
      curLat = stop.lat;
      curLng = stop.lng;
    }
    return ordered;
  }

  // Open the FULL ordered route in Google Maps:
  // origin = rider GPS · waypoints = intermediate stops · destination = last stop
  Future<void> _openRoute(List<_RouteStop> stops) async {
    if (stops.isEmpty) {
      _showMessage("No stops available for a route.");
      return;
    }

    final buf = StringBuffer(
      "https://www.google.com/maps/dir/?api=1"
      "&travelmode=driving"
      "&destination=${stops.last.lat},${stops.last.lng}",
    );
    if (_riderLat != null && _riderLng != null) {
      buf.write("&origin=$_riderLat,$_riderLng");
    }
    if (stops.length > 1) {
      final waypoints = stops
          .sublist(0, stops.length - 1)
          .map((s) => "${s.lat},${s.lng}")
          .join("|");
      buf.write("&waypoints=${Uri.encodeComponent(waypoints)}");
    }

    final uri = Uri.parse(buf.toString());
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } else {
      _showMessage("Could not open maps.");
    }
  }

  // Combined-route card shown at the top of My Deliveries / Returns (≥2 stops)
  // orders/status/kind: which list to run the same-customer check against
  Widget _routeCard(
    List<_RouteStop> stops, {
    List<dynamic>? orders,
    int status = 4,
    String kind = "delivery",
  }) {
    final dropCount = stops.where((s) => s.type == _RouteStop.customer).length;
    final shopCount = stops.where((s) => s.type == _RouteStop.shop).length;
    final checkMsg = _sameCustomerMessage(
      dropCount,
      orders ?? _mine,
      status,
      kind,
    );

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.black),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.06),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.route, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  "Combined Route · ${stops.length} stops",
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (shopCount > 0)
                _chip(
                  Icons.storefront_outlined,
                  "$shopCount shop${shopCount == 1 ? "" : "s"}",
                ),
            ],
          ),
          const SizedBox(height: 6),

          // ✅ SAME-CUSTOMER CHECK result
          if (checkMsg != null)
            Text(
              checkMsg,
              style: checkMsg.startsWith("✅")
                  ? TextStyle(
                      color: Colors.green.shade700,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    )
                  : const TextStyle(
                      color: Colors.black54,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
            ),
          const SizedBox(height: 8),

          // Numbered itinerary
          for (var i = 0; i < stops.length; i++) _routeStopRow(i, stops[i]),
          const SizedBox(height: 10),

          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: () => _openRoute(stops),
              icon: const Icon(Icons.navigation_outlined, size: 18),
              label: const Text("Open Full Route in Maps"),
            ),
          ),
        ],
      ),
    );
  }

  Widget _routeStopRow(int index, _RouteStop stop) {
    final dist = _distanceKm(stop.lat, stop.lng);
    final isShop = stop.type == _RouteStop.shop;
    final sub = stop.sub +
        (stop.bookingIds.length > 1
            ? "  ·  ${stop.bookingIds.length} dresses together"
            : "");

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isShop ? Colors.black : Colors.green.shade700,
              shape: BoxShape.circle,
            ),
            child: Text(
              "${index + 1}",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Icon(
            isShop ? Icons.storefront_outlined : Icons.person_outline,
            size: 16,
            color: Colors.black54,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stop.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
          if (dist != null)
            Text(
              "${dist.toStringAsFixed(1)} km",
              style: const TextStyle(fontSize: 12, color: Colors.black45),
            ),
        ],
      ),
    );
  }

  void logout() {
    UserSession.userId = null;
    UserSession.name = null;
    UserSession.contact = null;
    UserSession.role = "customer";

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  // ─────────────────────────────  Helpers  ─────────────────────────

  DateTime? _parseDate(dynamic raw) {
    if (raw == null) return null;
    try {
      return DateTime.parse(raw.toString());
    } catch (_) {
      return null;
    }
  }

  String _countdown(DateTime? start) {
    if (start == null) return "";
    final diff = start.difference(DateTime.now());
    if (diff.isNegative) return "delivery time now";
    final h = diff.inHours;
    final m = diff.inMinutes % 60;
    if (h >= 1) return "in ${h}h ${m}m";
    return "in ${m}m";
  }

  double? _distanceKm(double? lat, double? lng) {
    if (lat == null || lng == null) return null;
    if (_riderLat == null || _riderLng == null) return null;
    return Geolocator.distanceBetween(
          _riderLat!,
          _riderLng!,
          lat,
          lng,
        ) /
        1000.0;
  }

  String _statusLabel(int? status) {
    switch (status) {
      case 1:
        return "Accepted";
      case 4:
        return "Picked";
      case 5:
        return "Delivered";
      case 6:
        return "Return Needed";
      case 8:
        return "Return Picked";
      case 9:
        return "At Shop";
      default:
        return "Status $status";
    }
  }

  // ─────────────────────────────  Build  ─────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          const [
            "Nearby Deliveries",
            "My Deliveries",
            "Return Pickups",
            "Profile",
          ][_tabIndex],
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: IndexedStack(
        index: _tabIndex,
        children: [
          _buildAvailableTab(),
          _buildMyDeliveriesTab(),
          _buildReturnsTab(),
          _buildProfileTab(),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.08),
              blurRadius: 8,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _tabIndex,
          type: BottomNavigationBarType.fixed,
          selectedItemColor: Colors.black,
          unselectedItemColor: Colors.black45,
          onTap: (i) {
            setState(() => _tabIndex = i);
            if (i == 0 && _available.isEmpty && !_loadingAvailable) {
              _loadAvailable();
            }
            if (i == 1 && !_loadingMine) _loadMyDeliveries();
            if (i == 2 && _riderLat != null && !_loadingReturns) {
              _loadReturns();
            }
          },
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.delivery_dining),
              label: "Available",
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.inventory_2_outlined),
              label: "My Deliveries",
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.assignment_return_outlined),
              label: "Returns",
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.person_outline),
              label: "Profile",
            ),
          ],
        ),
      ),
    );
  }

  // ─────────────────────────  TAB 1: AVAILABLE  ─────────────────────────

  Widget _buildAvailableTab() {
    return Column(
      children: [
        // Location / radius control panel
        Container(
          width: double.infinity,
          color: Colors.black,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.my_location, size: 16, color: Colors.white70),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _riderLat == null
                          ? (_locating ? "Finding your location…" : "Location not set")
                          : "Near ${_riderLat!.toStringAsFixed(4)}, "
                              "${_riderLng!.toStringAsFixed(4)}",
                      style: const TextStyle(color: Colors.white70, fontSize: 13),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _locating ? null : _acquireLocationThenLoad,
                    icon: const Icon(Icons.refresh, size: 16, color: Colors.white),
                    label: const Text(
                      "Refresh",
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              // Radius chips: 10 / 25 / 50 km
              Row(
                children: [
                  const Text(
                    "Radius:",
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(width: 8),
                  for (final r in const [10.0, 25.0, 50.0])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text("${r.toInt()} km"),
                        selected: _radiusKm == r,
                        selectedColor: Colors.white,
                        backgroundColor: Colors.white12,
                        labelStyle: TextStyle(
                          color: _radiusKm == r ? Colors.black : Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                        onSelected: (_) {
                          setState(() => _radiusKm = r);
                          _loadAvailable();
                          _loadReturns();
                        },
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),

        // List
        Expanded(
          child: _loadingAvailable
              ? const Center(child: CircularProgressIndicator())
              : _availableError.isNotEmpty
                  ? _errorBox(_availableError, _acquireLocationThenLoad)
                  : RefreshIndicator(
                      onRefresh: _loadAvailable,
                      child: _available.isEmpty
                          ? ListView(
                              children: const [
                                SizedBox(height: 120),
                                Icon(
                                  Icons.inbox_outlined,
                                  size: 70,
                                  color: Colors.black26,
                                ),
                                SizedBox(height: 12),
                                Center(
                                  child: Text(
                                    "No deliveries open in your area yet.\n"
                                    "Orders appear 5 hours before delivery.",
                                    textAlign: TextAlign.center,
                                    style: TextStyle(color: Colors.black54),
                                  ),
                                ),
                              ],
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(16),
                              itemCount: _available.length,
                              itemBuilder: (_, i) =>
                                  _orderCard(_available[i], available: true),
                            ),
                    ),
        ),
      ],
    );
  }

  // ─────────────────────────  TAB 2: MY DELIVERIES  ─────────────────────────

  Widget _buildMyDeliveriesTab() {
    if (_loadingMine) return const Center(child: CircularProgressIndicator());

    if (_mineError.isNotEmpty) {
      return _errorBox(_mineError, _loadMyDeliveries);
    }

    return RefreshIndicator(
      onRefresh: _loadMyDeliveries,
      child: _mine.isEmpty
          ? ListView(
              children: const [
                SizedBox(height: 120),
                Icon(Icons.local_shipping_outlined, size: 70, color: Colors.black26),
                SizedBox(height: 12),
                Center(
                  child: Text(
                    "No active deliveries.\nAccept an order from the Available tab.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.black54),
                  ),
                ),
              ],
            )
          : Builder(
              builder: (context) {
                final stops = _buildRouteStops();
                final showRoute = stops.length >= 2;
                return ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _mine.length + (showRoute ? 1 : 0),
                  itemBuilder: (_, i) {
                    if (showRoute && i == 0) return _routeCard(stops);
                    return _orderCard(
                      _mine[showRoute ? i - 1 : i],
                      available: false,
                    );
                  },
                );
              },
            ),
    );
  }

  // ─────────────────────────  TAB 3: RETURN PICKUPS  ─────────────────────────

  Widget _buildReturnsTab() {
    return Column(
      children: [
        // Location strip (same look as the Available tab)
        Container(
          width: double.infinity,
          color: Colors.black,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Row(
            children: [
              const Icon(Icons.my_location, size: 16, color: Colors.white70),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _riderLat == null
                      ? (_locating
                          ? "Finding your location…"
                          : "Location not set")
                      : "Near ${_riderLat!.toStringAsFixed(4)}, "
                          "${_riderLng!.toStringAsFixed(4)}",
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                onPressed: _locating ? null : _acquireLocationThenLoad,
                icon: const Icon(Icons.refresh, size: 16, color: Colors.white),
                label: const Text(
                  "Refresh",
                  style: TextStyle(color: Colors.white),
                ),
              ),
            ],
          ),
        ),

        // List
        Expanded(
          child: _riderLat == null
              ? _errorBox(
                  "Set your location to see return pickups.",
                  _acquireLocationThenLoad,
                )
              : _loadingReturns
              ? const Center(child: CircularProgressIndicator())
              : _returnsError.isNotEmpty
              ? _errorBox(_returnsError, _loadReturns)
              : RefreshIndicator(
                  onRefresh: _loadReturns,
                  child: _returns.isEmpty
                      ? ListView(
                          children: const [
                            SizedBox(height: 120),
                            Icon(
                              Icons.assignment_return_outlined,
                              size: 70,
                              color: Colors.black26,
                            ),
                            SizedBox(height: 12),
                            Center(
                              child: Text(
                                "No return pickups in your area.\n"
                                "They appear when customers tap \"Return Dress\".",
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.black54),
                              ),
                            ),
                          ],
                        )
                      : Builder(
                          builder: (context) {
                            final retStops = _buildReturnRouteStops();
                            final showRoute = retStops.length >= 2;
                            return ListView.builder(
                              padding: const EdgeInsets.all(16),
                              itemCount:
                                  _returns.length + (showRoute ? 1 : 0),
                              itemBuilder: (_, i) {
                                if (showRoute && i == 0) {
                                  return _routeCard(
                                    retStops,
                                    orders: _returns,
                                    status: 6,
                                    kind: "pickup",
                                  );
                                }
                                return _orderCard(
                                  _returns[showRoute ? i - 1 : i],
                                  available: false,
                                  isReturn: true,
                                );
                              },
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }

  // ─────────────────────────  TAB 4: PROFILE  ─────────────────────────

  Widget _buildProfileTab() {
    return ListView(
      padding: const EdgeInsets.all(25),
      children: [
        const SizedBox(height: 30),
        const CircleAvatar(
          radius: 45,
          backgroundColor: Colors.black,
          child: Icon(Icons.delivery_dining, size: 50, color: Colors.white),
        ),
        const SizedBox(height: 16),
        Center(
          child: Text(
            UserSession.name ?? "Rider",
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
        ),
        Center(
          child: Text(
            UserSession.contact ?? "",
            style: const TextStyle(color: Colors.black54),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              "RIDERS",
              style: TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
              ),
            ),
          ),
        ),
        const SizedBox(height: 30),

        _profileRow(Icons.radar, "Delivery radius", "${_radiusKm.toInt()} km"),
        _profileRow(
          Icons.timer_outlined,
          "Order window",
          "5 hours before delivery",
        ),
        _profileRow(
          Icons.check_circle_outline,
          "Accepted deliveries",
          "${_mine.length}",
        ),
        const SizedBox(height: 30),

        SizedBox(
          width: double.infinity,
          height: 55,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade600,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            onPressed: logout,
            child: const Text("Logout"),
          ),
        ),
      ],
    );
  }

  Widget _profileRow(IconData icon, String label, String value) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Colors.black54),
          const SizedBox(width: 12),
          Text(label, style: const TextStyle(color: Colors.black54)),
          const Spacer(),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  // ─────────────────────────  Shared widgets  ─────────────────────────

  Widget _errorBox(String message, VoidCallback onRetry) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(25),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 50, color: Colors.black26),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.black54),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.black),
              onPressed: onRetry,
              child: const Text("Try Again", style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
  }

  // One order card — used by both Available and My Deliveries tabs
  Widget _orderCard(dynamic order, {required bool available, bool isReturn = false}) {
    final int bookingId = order["BookingId"];
    final int? status = order["Status"];
    final DateTime? start = _parseDate(order["StartDate"]);
    final DateTime? end = _parseDate(order["EndDate"]);

    final double? shopLat =
        order["ShopLat"] == null ? null : (order["ShopLat"] as num).toDouble();
    final double? shopLng =
        order["ShopLng"] == null ? null : (order["ShopLng"] as num).toDouble();
    final double? delLat = order["DeliveryLat"] == null
        ? null
        : (order["DeliveryLat"] as num).toDouble();
    final double? delLng = order["DeliveryLng"] == null
        ? null
        : (order["DeliveryLng"] as num).toDouble();

    // ✅ Returns: distance to the CUSTOMER until picked, then to the SHOP
    final bool goingToCustomer = status == 4 || (isReturn && status == 6);
    final distKm = goingToCustomer
        ? _distanceKm(delLat, delLng)
        : _distanceKm(shopLat, shopLng);
    // ✅ Distance row: the NEXT stop (shop for deliveries, customer for
    //    returns until picked) — matches the first leg of the Maps route
    final countdown = _countdown(start);
    final image = order["DressImage"] as String?;

    // ✅ Route legs for "Open in Maps" (origin = rider GPS, added inside
    //    _openMaps): delivery not picked yet (status 1) → rider → SHOP →
    //    CUSTOMER; return not picked yet (status 6) → rider → CUSTOMER →
    //    SHOP; once the rider is already carrying it → single leg only.
    double? viaLat, viaLng;
    double? toLat, toLng;
    String destAddress = "";

    if (isReturn) {
      toLat = shopLat;
      toLng = shopLng;
      if (status == 6) {
        viaLat = delLat;
        viaLng = delLng;
        if (toLat == null || toLng == null) {
          // no shop pin → at least route to the customer pickup
          toLat = delLat;
          toLng = delLng;
          viaLat = null;
          viaLng = null;
          destAddress = order["Address"] ?? "";
        }
      }
    } else if (status == 1) {
      toLat = delLat;
      toLng = delLng;
      viaLat = shopLat;
      viaLng = shopLng;
      destAddress = order["Address"] ?? "";
    } else {
      toLat = goingToCustomer ? delLat : shopLat;
      toLng = goingToCustomer ? delLng : shopLng;
      if (goingToCustomer) destAddress = order["Address"] ?? "";
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Dress thumbnail + title + countdown ──
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: image != null && image.isNotEmpty
                        ? Image.network(
                            "${Config.imageBaseUrl}$image",
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                const _FallbackThumb(),
                          )
                        : const _FallbackThumb(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        order["DressTitle"] ?? "Wedding dress",
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        "Rs. ${order["TotalPrice"] ?? 0}",
                        style: const TextStyle(
                          color: Colors.black54,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          _chip(
                            Icons.event,
                            start == null
                                ? "—"
                                : "${start.day}/${start.month}/${start.year}",
                          ),
                          const SizedBox(width: 6),
                          if (countdown.isNotEmpty)
                            _chip(
                              Icons.timer_outlined,
                              countdown,
                              urgent: start != null &&
                                  start.isAfter(DateTime.now()) &&
                                  start.difference(DateTime.now()).inHours < 1,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!available)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: status == 5 || status == 9
                          ? Colors.green.shade50
                          : Colors.black,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _statusLabel(status),
                      style: TextStyle(
                        color: status == 5 || status == 9
                            ? Colors.green.shade800
                            : Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          const Divider(height: 1),

          // ── Delivery details ──
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            child: Column(
              children: [
                _detailRow(
                  Icons.person_outline,
                  "${order["CustomerName"] ?? "Customer"} · ${order["CustomerContact"] ?? ""}",
                ),
                _detailRow(
                  Icons.location_on_outlined,
                  order["Address"] ?? "No address",
                ),
                _detailRow(
                  Icons.calendar_today,
                  end == null
                      ? "${order["NoOfDays"] ?? 0} day(s)"
                      : "Return by ${end.day}/${end.month}/${end.year}",
                ),
                if (distKm != null)
                  _detailRow(
                    Icons.storefront_outlined,
                    goingToCustomer
                        ? "Customer ${distKm.toStringAsFixed(1)} km away"
                        : "Shop ${distKm.toStringAsFixed(1)} km away",
                  ),
              ],
            ),
          ),

          // ── Action buttons ──
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.black,
                      side: const BorderSide(color: Colors.black),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => _openMaps(
                      lat: toLat,
                      lng: toLng,
                      viaLat: viaLat,
                      viaLng: viaLng,
                      address: destAddress,
                    ),
                    icon: const Icon(Icons.map_outlined, size: 18),
                    label: const Text("Open in Maps"),
                  ),
                ),
                const SizedBox(width: 10),
                if (available)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.black,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => _accept(bookingId),
                      child: const Text("Accept"),
                    ),
                  )
                else if (isReturn && status == 6)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.orange.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => _pickReturn(bookingId),
                      child: const Text("Pick Up"),
                    ),
                  )
                else if (status == 1)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.black,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => _action(bookingId, "picked"),
                      child: const Text("Mark Picked"),
                    ),
                  )
                else if (status == 4)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => _action(bookingId, "delivered"),
                      child: const Text("Mark Delivered"),
                    ),
                  )
                else if (status == 8)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade700,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: () => _deliverReturn(bookingId),
                      child: const Text("Deliver to Shop"),
                    ),
                  )
                else if (status == 9)
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.green.shade50,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        "At Shop ✓",
                        style: TextStyle(
                          color: Colors.green.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Colors.green.shade50,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        "Delivered ✓",
                        style: TextStyle(
                          color: Colors.green.shade800,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: Colors.black45),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, color: Colors.black87),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String text, {bool urgent = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: urgent ? Colors.red.shade50 : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 12,
            color: urgent ? Colors.red : Colors.black54,
          ),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              color: urgent ? Colors.red : Colors.black54,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _FallbackThumb extends StatelessWidget {
  const _FallbackThumb();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.grey.shade200,
      child: const Icon(Icons.checkroom, color: Colors.black26),
    );
  }
}

// ✅ One stop on the rider's combined multi-stop route
class _RouteStop {
  static const String shop = "shop";
  static const String customer = "customer";

  final String type;
  final double lat;
  final double lng;
  final String label; // e.g. dress title or customer name
  final String sub; // e.g. "Pick up from shop" / address
  final String customerKey; // customer id + drop point (for merging)
  final List<int> bookingIds; // grows when same-customer stops merge

  _RouteStop({
    required this.type,
    required this.lat,
    required this.lng,
    required this.label,
    required this.sub,
    required this.customerKey,
    required int bookingId,
  }) : bookingIds = [bookingId];
}
