using RentAWeddingDressAPI.DTOs;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Web.Http;

namespace RentAWeddingDressAPI.Controllers
{
    [RoutePrefix("api/bookings")]
    public class BookingController : ApiController
    {
        // Supervisor credit system:
        //  - Cancel within the last 4 days before delivery → 20% of the
        //    booking total is deducted from the customer's credit balance.
        //  - EVERY reschedule → 40% of the ORIGINAL booking total
        //    (deducted from customer credit, credited to the dress owner).
        private const decimal PenaltyRate = 0.20m;
        private const decimal ReschedulePenaltyRate = 0.40m;
        private const int PenaltyThresholdDays = 4;

        // ✅ RIDER: orders become visible to riders this many hours before delivery
        private const int RiderWindowHours = 5;

        RentAWeddingDressEntities2 db = new RentAWeddingDressEntities2();

        // ✅ CHECK AVAILABILITY (multi-size)
        [HttpPost]
        [Route("check")]
        public IHttpActionResult CheckAvailability(CheckAvailabilityDTO model)
        {
            if (model == null || model.Items == null || !model.Items.Any())
                return BadRequest("Select at least one size.");

            if (model.StartDate > model.EndDate)
                return BadRequest("End date must be greater than start date.");

            var dress = db.Dresses.FirstOrDefault(d => d.D_id == model.DressId);
            if (dress == null)
                return NotFound();

            int numberOfDays = (model.EndDate - model.StartDate).Days + 1;
            int totalQty = 0;
            var problems = new List<string>();

            foreach (var item in model.Items)
            {
                if (item.Quantity <= 0) continue;

                var dressSize = db.DressSizes.FirstOrDefault(ds =>
                    ds.D_id == model.DressId && ds.Size_id == item.SizeId);

                if (dressSize == null)
                {
                    problems.Add("Size not found.");
                    continue;
                }

                int totalStock = dressSize.Stock ?? 1;

                int bookedQty = db.BookingDetails
                    .Where(bd => bd.D_id == model.DressId &&
                                 bd.Size_id == item.SizeId &&
                                 bd.BookingRequest.Status != 2 &&
                                 bd.BookingRequest.Status != 3 &&
                                 bd.BookingRequest.StartingDate <= model.EndDate &&
                                 bd.BookingRequest.ReturnDate >= model.StartDate)
                    .Sum(bd => (int?)bd.Quantity) ?? 0;

                int available = totalStock - bookedQty;

                if (item.Quantity > available)
                {
                    string sizeName = db.Sizes
                        .Where(s => s.Size_id == item.SizeId)
                        .Select(s => s.SizeName)
                        .FirstOrDefault() ?? "?";

                    problems.Add($"Only {available} available in size {sizeName}.");
                }

                totalQty += item.Quantity;
            }

            decimal totalCost = dress.RentPrice * numberOfDays * totalQty;

            if (problems.Any())
            {
                return Ok(new AvailabilityResponseDTO
                {
                    IsAvailable = false,
                    NumberOfDays = numberOfDays,
                    RentPerDay = dress.RentPrice,
                    TotalCost = totalCost,
                    Message = string.Join(" ", problems)
                });
            }

            return Ok(new AvailabilityResponseDTO
            {
                IsAvailable = true,
                NumberOfDays = numberOfDays,
                RentPerDay = dress.RentPrice,
                TotalCost = totalCost,
                Message = "Selected sizes are available."
            });
        }

        // ✅ CONFIRM BOOKING (multi-size, one order = many BookingDetails)
        [HttpPost]
        [Route("confirm")]
        public IHttpActionResult ConfirmBooking(ConfirmBookingDTO model)
        {
            if (model == null || model.Items == null || !model.Items.Any(i => i.Quantity > 0))
                return BadRequest("Select at least one size.");

            if (model.StartDate > model.EndDate)
                return BadRequest("Invalid date selection.");

            var dress = db.Dresses.FirstOrDefault(d => d.D_id == model.DressId);
            if (dress == null)
                return NotFound();

            int numberOfDays = (model.EndDate - model.StartDate).Days + 1;
            decimal orderTotal = 0;
            var validatedItems = new List<BookingItemDTO>();

            // ✅ Validate stock for every size line
            foreach (var item in model.Items)
            {
                if (item.Quantity <= 0) continue;

                var dressSize = db.DressSizes.FirstOrDefault(ds =>
                    ds.D_id == model.DressId && ds.Size_id == item.SizeId);

                if (dressSize == null)
                    return BadRequest("Selected size is not available.");

                int totalStock = dressSize.Stock ?? 1;
                int bookedQty = db.BookingDetails
                    .Where(bd => bd.D_id == model.DressId &&
                                 bd.Size_id == item.SizeId &&
                                 bd.BookingRequest.Status != 2 &&
                                 bd.BookingRequest.Status != 3 &&
                                 bd.BookingRequest.StartingDate <= model.EndDate &&
                                 bd.BookingRequest.ReturnDate >= model.StartDate)
                    .Sum(bd => (int?)bd.Quantity) ?? 0;

                int available = totalStock - bookedQty;

                if (item.Quantity > available)
                    return BadRequest($"Only {available} available in the selected size.");

                orderTotal += dress.RentPrice * numberOfDays * item.Quantity;
                validatedItems.Add(item);
            }

            if (!validatedItems.Any())
                return BadRequest("Select at least one size.");

            // ✅ Check credit balance
            var customer = db.Users.Find(model.UserId);
            if (customer == null)
                return BadRequest("User not found.");

            // ✅ Save delivery pin (from Google Maps) onto the chosen address
            var userAddress = db.UserAddresses.Find(model.UserAddressId);
            if (userAddress == null || userAddress.U_id != model.UserId)
                return BadRequest("Address not found.");

            if (model.Latitude.HasValue && model.Longitude.HasValue)
            {
                userAddress.Latitude = (decimal)model.Latitude.Value;
                userAddress.Longitude = (decimal)model.Longitude.Value;
            }

            decimal creditBalance = customer.CreditBalance ?? 0;
            decimal creditPenalty = 0;
            decimal finalTotal = orderTotal;

            if (creditBalance < 0)
            {
                creditPenalty = Math.Abs(creditBalance);
                finalTotal = orderTotal + creditPenalty;
            }

            var bookingRequest = new BookingRequest
            {
                U_id = model.UserId,
                UserAddressID = model.UserAddressId,
                StartingDate = model.StartDate,
                ReturnDate = model.EndDate,
                NoOfDays = numberOfDays,
                Status = 0,
                PenaltyAmount = creditPenalty
            };

            db.BookingRequests.Add(bookingRequest);
            db.SaveChanges();

            // ✅ One BookingDetail per size (2 medium + 1 small + 4 XL = 3 rows)
            foreach (var item in validatedItems)
            {
                db.BookingDetails.Add(new BookingDetail
                {
                    BR_id = bookingRequest.BR_id,
                    D_id = model.DressId,
                    Size_id = item.SizeId,
                    Quantity = item.Quantity,
                    TotalPrice = dress.RentPrice * numberOfDays * item.Quantity
                });
            }

            db.SaveChanges();

            // ✅ Clear credit if penalty was included
            if (creditPenalty > 0)
            {
                customer.CreditBalance = 0;
                db.SaveChanges();
            }

            return Ok(new
            {
                Message = "Booking confirmed successfully.",
                BookingId = bookingRequest.BR_id,
                OrderTotal = orderTotal,
                Penalty = creditPenalty,
                FinalTotal = finalTotal
            });
        }

        // ✅ CANCEL BOOKING (anytime; penalty shown but Rs. 0 for now)
        [HttpPost]
        [Route("cancel")]
        public IHttpActionResult CancelBooking(CancelBookingDTO model)
        {
            var booking = db.BookingRequests
                            .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if (booking.U_id != model.UserId)
                return BadRequest("This booking does not belong to you.");

            if (booking.Status != 0 && booking.Status != 1)
                return BadRequest("Cannot cancel at this stage.");

            int daysBeforeDelivery = (booking.StartingDate - DateTime.Now).Days;
            decimal orderTotal = booking.BookingDetails.Sum(d => d.TotalPrice);

            // 20% of booking total when delivery is 4 days away or less.
            decimal penalty = 0;
            bool hasPenalty = daysBeforeDelivery <= PenaltyThresholdDays;

            if (hasPenalty)
            {
                penalty = orderTotal * PenaltyRate;

                if (penalty > 0)
                {
                    var user = db.Users.Find(model.UserId);
                    user.CreditBalance = (user.CreditBalance ?? 0) - penalty;
                }
            }

            booking.Status = 2;
            booking.CancelledDate = DateTime.Now;
            booking.PenaltyAmount = penalty;

            // No stock restore needed: availability = Stock - active bookings.

            db.SaveChanges();

            return Ok(new
            {
                Message = hasPenalty && penalty > 0
                    ? "Booking cancelled. Rs."
                      + penalty.ToString("0")
                      + " late-cancellation charge (20%) deducted from credit."
                    : "Booking cancelled.",
                Penalty = penalty,
                HasPenalty = hasPenalty,
                DaysBefore = daysBeforeDelivery
            });
        }

        // ✅ RESCHEDULE BOOKING — bill recalculated for the new day count,
        //    plus a flat 40% fee on the original total (goes to the owner)
        [HttpPost]
        [Route("reschedule")]
        public IHttpActionResult RescheduleBooking(RescheduleDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            if (model.StartDate > model.EndDate)
                return BadRequest("End date must be greater than start date.");

            var booking = db.BookingRequests
                            .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if (booking.U_id != model.UserId)
                return BadRequest("This booking does not belong to you.");

            // ✅ Reschedule allowed before delivery (0/1) AND while the
            //    customer already has the dress (4/5) — extends the dates
            if (booking.Status != 0 && booking.Status != 1 &&
                booking.Status != 4 && booking.Status != 5)
                return BadRequest("Cannot reschedule at this stage.");

            int daysBeforeDelivery = (booking.StartingDate - DateTime.Now).Days;

            // ✅ EVERY reschedule costs 40% of the ORIGINAL booking total
            //    (regardless of days remaining or rental stage).

            // ✅ Original booking total — the 20% charge is based on this,
            //    not on the new dates the user is switching to.
            decimal originalTotal = booking.BookingDetails.Sum(d => d.TotalPrice);

            int newNoOfDays = (model.EndDate - model.StartDate).Days + 1;

            // ✅ Re-check stock for new dates on every size line
            foreach (var item in booking.BookingDetails)
            {
                if (item.Size_id == null) continue;

                int totalStock = db.DressSizes
                    .Where(ds => ds.D_id == item.D_id && ds.Size_id == item.Size_id)
                    .Select(ds => (int?)(ds.Stock ?? 1))
                    .FirstOrDefault() ?? 1;

                int bookedQty = db.BookingDetails
                    .Where(bd => bd.D_id == item.D_id &&
                                 bd.Size_id == item.Size_id &&
                                 bd.BR_id != booking.BR_id &&
                                 bd.BookingRequest.Status != 2 &&
                                 bd.BookingRequest.Status != 3 &&
                                 bd.BookingRequest.StartingDate <= model.EndDate &&
                                 bd.BookingRequest.ReturnDate >= model.StartDate)
                    .Sum(bd => (int?)bd.Quantity) ?? 0;

                int available = totalStock - bookedQty;
                int qty = item.Quantity ?? 1;

                if (qty > available)
                {
                    string sizeName = db.Sizes
                        .Where(s => s.Size_id == item.Size_id)
                        .Select(s => s.SizeName)
                        .FirstOrDefault() ?? "?";

                    return BadRequest($"Not enough stock in size {sizeName} for new dates.");
                }

                decimal rentPerDay = db.Dresses
                    .Where(d => d.D_id == item.D_id)
                    .Select(d => d.RentPrice)
                    .FirstOrDefault();

                item.TotalPrice = rentPerDay * newNoOfDays * qty;
            }

            // ✅ Bill already recalculated per line above (rentPerDay × new
            //    days × qty) — so fewer days = smaller bill, more = larger.
            //    Penalty is 40% of the ORIGINAL total, on top of that.
            decimal penalty = originalTotal * ReschedulePenaltyRate;

            if (penalty > 0)
            {
                var user = db.Users.Find(model.UserId);
                user.CreditBalance = (user.CreditBalance ?? 0) - penalty;

                // ✅ The penalty is credited to the DRESS OWNER's balance
                //    (one booking = one dress = one owner; split evenly only
                //     in case a booking ever spans multiple owners)
                var ownerIds = booking.BookingDetails
                    .Select(bd => bd.Dress.U_id)
                    .Distinct()
                    .ToList();

                if (ownerIds.Count > 0)
                {
                    decimal share = penalty / ownerIds.Count;

                    foreach (var ownerId in ownerIds)
                    {
                        var owner = db.Users.Find(ownerId);
                        if (owner != null)
                            owner.CreditBalance = (owner.CreditBalance ?? 0) + share;
                    }
                }
            }

            booking.StartingDate = model.StartDate;
            booking.ReturnDate = model.EndDate;
            booking.NoOfDays = newNoOfDays;
            booking.PenaltyAmount = penalty;
            booking.CancelledDate = null;

            db.SaveChanges();

            return Ok(new
            {
                Message = penalty > 0
                    ? "Booking rescheduled. Rs."
                      + penalty.ToString("0")
                      + " reschedule fee (40% of original total) deducted from your credit"
                      + " and added to the owner's balance."
                    : "Booking rescheduled.",
                Penalty = penalty,
                HasPenalty = penalty > 0,
                DaysBefore = daysBeforeDelivery,
                OwnerCredited = penalty
            });
        }

        // ✅ GET CUSTOMER CREDIT
        [HttpGet]
        [Route("credit/{userId}")]
        public IHttpActionResult GetCredit(int userId)
        {
            var user = db.Users.Find(userId);
            if (user == null)
                return NotFound();

            return Ok(new
            {
                CreditBalance = user.CreditBalance ?? 0
            });
        }

        // ✅ GET BOOKED DATE RANGES FOR A DRESS (blocks calendar days)
        // excludeBookingId: skip this booking's own dates (e.g. when rescheduling it)
        [HttpGet]
        [Route("booked-dates/{dressId}")]
        public IHttpActionResult GetBookedDates(int dressId, int? excludeBookingId = null)
        {
            var query = db.BookingDetails
                .Where(bd => bd.D_id == dressId &&
                             bd.BookingRequest.Status != 2 &&
                             bd.BookingRequest.Status != 3)
                .Select(bd => new
                {
                    bd.BookingRequest.BR_id,
                    Start = bd.BookingRequest.StartingDate,
                    End = bd.BookingRequest.ReturnDate
                });

            if (excludeBookingId.HasValue)
                query = query.Where(x => x.BR_id != excludeBookingId.Value);

            var ranges = query
                .ToList()
                .GroupBy(x => new { x.Start, x.End })
                .Select(g => new
                {
                    Start = g.Key.Start.ToString("yyyy-MM-dd"),
                    End = g.Key.End.ToString("yyyy-MM-dd")
                })
                .ToList();

            return Ok(ranges);
        }

        // ══════════════════════════════════════════════════════════
        //  ✅ RIDER ENDPOINTS
        // ══════════════════════════════════════════════════════════

        // Shared projection: booking → rider order card
        private IQueryable<RiderOrderDTO> ProjectRiderOrders(IQueryable<BookingRequest> query)
        {
            return query.Select(b => new RiderOrderDTO
            {
                BookingId = b.BR_id,
                StartDate = b.StartingDate,
                EndDate = b.ReturnDate,
                NoOfDays = b.NoOfDays,
                Status = b.Status,
                CustomerId = b.U_id,
                CustomerName = b.User.Name,
                CustomerContact = b.User.Contact,
                Address = b.UserAddress.Address,
                DeliveryLat = b.UserAddress.Latitude,
                DeliveryLng = b.UserAddress.Longitude,
                DressTitle = b.BookingDetails.Select(bd => bd.Dress.Dtitle).FirstOrDefault(),
                DressImage = b.BookingDetails
                                .Select(bd => bd.Dress.DressImages
                                    .Select(i => i.ImgPath).FirstOrDefault())
                                .FirstOrDefault(),
                ShopLat = b.BookingDetails.Select(bd => bd.Dress.Latitude).FirstOrDefault(),
                ShopLng = b.BookingDetails.Select(bd => bd.Dress.Longitude).FirstOrDefault(),
                TotalPrice = b.BookingDetails.Sum(bd => (decimal?)bd.TotalPrice) ?? 0
            });
        }

        // ✅ RIDER: nearby orders opening within the rider window
        // GET api/bookings/rider/available?lat=..&lng=..&radiusKm=25
        [HttpGet]
        [Route("rider/available")]
        public IHttpActionResult RiderAvailable(double lat, double lng, double radiusKm = 25)
        {
            var now = DateTime.Now;
            var cutoff = now.AddHours(RiderWindowHours);

            // Owner-accepted, not picked yet, unassigned, delivery starting soon
            var raw = ProjectRiderOrders(db.BookingRequests
                    .Where(b => b.Status == 1 &&
                                b.Rider_id == null &&
                                b.StartingDate <= cutoff))
                .ToList();

            // ✅ Radius check against the DRESS shop lat/lng
            //    (same bounding-box math as the Near-Me dress filter)
            double latDelta = radiusKm / 111.0;
            double lngDelta = radiusKm / (111.0 * Math.Cos(lat * Math.PI / 180.0));

            var result = raw
                .Where(r => r.ShopLat.HasValue && r.ShopLng.HasValue &&
                            (double)r.ShopLat.Value >= lat - latDelta &&
                            (double)r.ShopLat.Value <= lat + latDelta &&
                            (double)r.ShopLng.Value >= lng - lngDelta &&
                            (double)r.ShopLng.Value <= lng + lngDelta)
                .OrderBy(r => r.StartDate)
                .Select(r =>
                {
                    r.HoursUntil = (r.StartDate - now).TotalHours;
                    return r;
                })
                .ToList();

            return Ok(result);
        }

        // ✅ RIDER: orders assigned to this rider (accepted / picked / delivered)
        // GET api/bookings/rider/my/{riderId}
        [HttpGet]
        [Route("rider/my/{riderId}")]
        public IHttpActionResult RiderMyDeliveries(int riderId)
        {
            var now = DateTime.Now;

            var result = ProjectRiderOrders(db.BookingRequests
                    .Where(b => b.Rider_id == riderId &&
                                (b.Status == 1 || b.Status == 4 || b.Status == 5 ||
                                 b.Status == 8 || b.Status == 9)))
                .ToList()
                .OrderBy(r => r.StartDate)
                .Select(r =>
                {
                    r.HoursUntil = (r.StartDate - now).TotalHours;
                    return r;
                })
                .ToList();

            return Ok(result);
        }

        // ✅ RIDER: accept an available order (assigns it to this rider)
        // POST api/bookings/rider/accept  { BookingId, RiderId }
        [HttpPost]
        [Route("rider/accept")]
        public IHttpActionResult RiderAccept(RiderActionDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            var rider = db.Users.Find(model.RiderId);
            if (rider == null ||
                (string.IsNullOrWhiteSpace(rider.Role) ? "customer" : rider.Role).ToLower() != "rider")
                return BadRequest("Only rider accounts can accept deliveries.");

            var booking = db.BookingRequests
                .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if (booking.Status != 1)
                return BadRequest("Order is no longer available.");

            if (booking.Rider_id != null)
                return BadRequest("Order was already accepted by another rider.");

            if (booking.StartingDate > DateTime.Now.AddHours(RiderWindowHours))
                return BadRequest("Delivery is not within the rider window yet.");

            booking.Rider_id = model.RiderId;
            db.SaveChanges();

            return Ok(new
            {
                Message = "Order accepted. It now appears in My Deliveries.",
                BookingId = booking.BR_id
            });
        }

        // ✅ RIDER: advance the delivery status
        // POST api/bookings/rider/action  { BookingId, RiderId, Action: "picked"|"delivered" }
        [HttpPost]
        [Route("rider/action")]
        public IHttpActionResult RiderAction(RiderActionDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            var booking = db.BookingRequests
                .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if (booking.Rider_id != model.RiderId)
                return BadRequest("This order is not assigned to you.");

            string action = (model.Action ?? "").Trim().ToLower();

            if (action == "picked")
            {
                if (booking.Status != 1)
                    return BadRequest("Order must be accepted before pickup.");
                booking.Status = 4; // Picked from shop
            }
            else if (action == "delivered")
            {
                if (booking.Status != 4)
                    return BadRequest("Order must be picked before delivery.");
                booking.Status = 5; // Delivered / PickupConfirmed
            }
            else
            {
                return BadRequest("Unknown action.");
            }

            db.SaveChanges();

            return Ok(new
            {
                Message = action == "picked"
                    ? "Marked as picked from shop."
                    : "Marked as delivered to customer.",
                Status = booking.Status
            });
        }

        // ══════════════════════════════════════════════════════════
        //  ✅ RIDER RETURN TRIPS — customer → shop on the ending date
        //     6 = customer requested return (open for any nearby rider)
        //     8 = rider picked the dress up from the customer
        //     9 = rider delivered the dress back to the shop
        //     7 = owner confirmed the return (unchanged)
        // ══════════════════════════════════════════════════════════

        // ✅ RIDER: return pickups waiting near the rider
        // GET api/bookings/rider/returns?lat=..&lng=..&radiusKm=25
        [HttpGet]
        [Route("rider/returns")]
        public IHttpActionResult RiderReturns(double lat, double lng, double radiusKm = 25)
        {
            var now = DateTime.Now;

            // Customer tapped "Return Dress" — nobody picked it up yet
            var raw = ProjectRiderOrders(db.BookingRequests
                    .Where(b => b.Status == 6))
                .ToList();

            // ✅ Radius check against the CUSTOMER address (the pickup point)
            double latDelta = radiusKm / 111.0;
            double lngDelta = radiusKm / (111.0 * Math.Cos(lat * Math.PI / 180.0));

            var result = raw
                .Where(r => r.DeliveryLat.HasValue && r.DeliveryLng.HasValue &&
                            (double)r.DeliveryLat.Value >= lat - latDelta &&
                            (double)r.DeliveryLat.Value <= lat + latDelta &&
                            (double)r.DeliveryLng.Value >= lng - lngDelta &&
                            (double)r.DeliveryLng.Value <= lng + lngDelta)
                .OrderBy(r => r.EndDate)
                .Select(r =>
                {
                    r.HoursUntil = (r.EndDate - now).TotalHours;
                    return r;
                })
                .ToList();

            return Ok(result);
        }

        // ✅ RIDER: pick the dress up from the customer (6 → 8)
        // POST api/bookings/rider/returns/pick  { BookingId, RiderId }
        [HttpPost]
        [Route("rider/returns/pick")]
        public IHttpActionResult RiderReturnPick(RiderActionDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            var rider = db.Users.Find(model.RiderId);
            if (rider == null ||
                (string.IsNullOrWhiteSpace(rider.Role) ? "customer" : rider.Role).ToLower() != "rider")
                return BadRequest("Only rider accounts can collect returns.");

            var booking = db.BookingRequests
                .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if (booking.Status != 6)
                return BadRequest("Return is no longer available.");

            booking.Status = 8; // Picked up from customer
            booking.Rider_id = model.RiderId;
            db.SaveChanges();

            return Ok(new
            {
                Message = "Return picked up from customer.",
                Status = booking.Status
            });
        }

        // ✅ RIDER: deliver the dress back to the shop (8 → 9)
        // POST api/bookings/rider/returns/deliver  { BookingId, RiderId }
        [HttpPost]
        [Route("rider/returns/deliver")]
        public IHttpActionResult RiderReturnDeliver(RiderActionDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            var booking = db.BookingRequests
                .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if (booking.Status != 8)
                return BadRequest("Return must be picked up first.");

            if (booking.Rider_id != model.RiderId)
                return BadRequest("This return is not assigned to you.");

            booking.Status = 9; // Back at the shop
            db.SaveChanges();

            return Ok(new
            {
                Message = "Return delivered to shop. Waiting for owner confirmation.",
                Status = booking.Status
            });
        }
    }
}
