using System;
using System.Linq;
using System.Web.Http;
using RentAWeddingDressAPI.DTOs;

namespace RentAWeddingDressAPI.Controllers
{
    [RoutePrefix("api/rentals")]
    public class RentalController : ApiController
    {
        RentAWeddingDressEntities2 db = new RentAWeddingDressEntities2();

        // ✅ 1. GET CUSTOMER RENTALS (one row per booking, multi-size combined)
        [HttpGet]
        [Route("user/{userId}")]
        public IHttpActionResult GetMyRentals(int userId)
        {
            var raw = db.BookingRequests
                .Where(b => b.U_id == userId)
                .OrderByDescending(b => b.BR_id)
                .Select(b => new
                {
                    b.BR_id,
                    b.StartingDate,
                    b.ReturnDate,
                    b.Status,
                    Det = b.BookingDetails.Select(d => new
                    {
                        d.D_id,
                        Title = d.Dress.Dtitle,
                        Image = d.Dress.DressImages
                                    .Select(i => i.ImgPath)
                                    .FirstOrDefault(),
                        d.TotalPrice,
                        d.Rating,
                        d.Quantity,
                        d.Size_id,
                        OwnerName = d.Dress.User.Name,
                        OwnerContact = d.Dress.User.Contact
                    })
                })
                .AsEnumerable()
                .Select(x => new
                {
                    x.BR_id,
                    x.StartingDate,
                    x.ReturnDate,
                    x.Status,
                    Det = x.Det.ToList()
                })
                .ToList();

            var rentals = raw.Select(x => new MyRentalDTO
            {
                BookingId = x.BR_id,
                DressId = x.Det.Select(d => d.D_id).FirstOrDefault(),
                DressTitle = x.Det.Select(d => d.Title).FirstOrDefault(),
                Image = x.Det.Select(d => d.Image).FirstOrDefault(),
                StartDate = x.StartingDate,
                EndDate = x.ReturnDate,
                TotalPrice = x.Det.Sum(d => d.TotalPrice),
                Status = x.Status ?? 0,
                Rating = x.Det.Select(d => d.Rating).FirstOrDefault(r => r != null),
                OwnerName = x.Det.Select(d => d.OwnerName).FirstOrDefault(),
                OwnerContact = x.Det.Select(d => d.OwnerContact).FirstOrDefault(),
                SizeSummary = string.Join(", ", x.Det.Select(d =>
                {
                    string name = d.Size_id == null
                        ? "?"
                        : db.Sizes.Where(s => s.Size_id == d.Size_id)
                                  .Select(s => s.SizeName).FirstOrDefault();
                    return name + " x " + (d.Quantity ?? 1);
                }))
            }).ToList();

            return Ok(rentals);
        }

        // ✅ 2. GET OWNER BOOKINGS (one row per booking on owner's dresses)
        [HttpGet]
        [Route("owner/{ownerId}")]
        public IHttpActionResult GetOwnerBookings(int ownerId)
        {
            var raw = db.BookingDetails
                .Where(d => d.Dress.U_id == ownerId)
                .Select(d => new
                {
                    d.BR_id,
                    d.D_id,
                    Title = d.Dress.Dtitle,
                    Image = d.Dress.DressImages
                                .Select(i => i.ImgPath)
                                .FirstOrDefault(),
                    d.TotalPrice,
                    d.Rating,
                    d.Quantity,
                    d.Size_id,
                    d.BookingRequest.StartingDate,
                    d.BookingRequest.ReturnDate,
                    d.BookingRequest.Status,
                    CustomerId = d.BookingRequest.U_id,
                    CustomerName = d.BookingRequest.User.Name,
                    CustomerContact = d.BookingRequest.User.Contact
                })
                .ToList();

            var bookings = raw
                .GroupBy(x => x.BR_id)
                .Select(g => new MyRentalDTO
                {
                    BookingId = g.Key,
                    DressId = g.Select(x => x.D_id).FirstOrDefault(),
                    DressTitle = g.Select(x => x.Title).FirstOrDefault(),
                    Image = g.Select(x => x.Image).FirstOrDefault(),
                    StartDate = g.Select(x => x.StartingDate).FirstOrDefault(),
                    EndDate = g.Select(x => x.ReturnDate).FirstOrDefault(),
                    TotalPrice = g.Sum(x => x.TotalPrice),
                    Status = g.Select(x => x.Status).FirstOrDefault() ?? 0,
                    Rating = g.Select(x => x.Rating).FirstOrDefault(r => r != null),
                    CustomerId = g.Select(x => x.CustomerId).FirstOrDefault(),
                    CustomerName = g.Select(x => x.CustomerName).FirstOrDefault(),
                    CustomerContact = g.Select(x => x.CustomerContact).FirstOrDefault(),
                    SizeSummary = string.Join(", ", g.Select(x =>
                    {
                        string name = x.Size_id == null
                            ? "?"
                            : db.Sizes.Where(s => s.Size_id == x.Size_id)
                                      .Select(s => s.SizeName).FirstOrDefault();
                        return name + " x " + (x.Quantity ?? 1);
                    }))
                })
                .OrderByDescending(x => x.BookingId)
                .ToList();

            // ✅ CUSTOMER RATING HISTORY — sent ONLY from this owner endpoint.
            //    (OwnerRating/OwnerFeedback are raw-SQL columns: not in the EF model.)
            var ratingByCustomer = db.Database.SqlQuery<CustomerRatingRow>(
                    "SELECT U_id AS CustomerId, AVG(CAST(OwnerRating AS FLOAT)) AS AvgRating, " +
                    "COUNT(OwnerRating) AS ReviewCount " +
                    "FROM BookingRequest WHERE OwnerRating IS NOT NULL GROUP BY U_id")
                .ToDictionary(r => r.CustomerId, r => new { r.AvgRating, r.ReviewCount });

            var myRatingByBooking = db.Database.SqlQuery<BookingOwnerRatingRow>(
                    "SELECT BR_id AS BookingId, OwnerRating AS Rating " +
                    "FROM BookingRequest WHERE OwnerRating IS NOT NULL")
                .ToDictionary(r => r.BookingId, r => r.Rating);

            foreach (var b in bookings)
            {
                if (b.CustomerId.HasValue &&
                    ratingByCustomer.TryGetValue(b.CustomerId.Value, out var cr))
                {
                    b.CustomerRating = cr.AvgRating;
                    b.CustomerReviewCount = cr.ReviewCount;
                }

                if (myRatingByBooking.TryGetValue(b.BookingId, out var mine))
                    b.MyOwnerRating = mine;
            }

            return Ok(bookings);
        }

        // ✅ 3. UPDATE BOOKING STATUS
        [HttpPost]
        [Route("update-status")]
        public IHttpActionResult UpdateStatus(UpdateStatusDTO model)
        {
            var booking = db.BookingRequests
                            .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            int currentStatus = booking.Status ?? 0;
            int newStatus = model.Status;

            // ✅ VALID TRANSITIONS
            bool isValid = false;

            switch (currentStatus)
            {
                case 0: // Pending
                    // Cancel goes through /bookings/cancel (penalty logic)
                    if (newStatus == 1 || newStatus == 3)
                        isValid = true;
                    break;

                case 1: // Accepted
                    if (newStatus == 4)
                        isValid = true;
                    break;

                case 4: // Picked by Owner
                    if (newStatus == 5)
                        isValid = true;
                    break;

                case 5: // Pickup Confirmed
                    if (newStatus == 6)
                        isValid = true;
                    break;

                case 6: // Return Requested
                    // Owner can confirm directly (no rider) OR after the
                    // rider finished the return trip (9 → 7)
                    if (newStatus == 7)
                        isValid = true;
                    break;

                case 9: // Return delivered to shop by rider
                    if (newStatus == 7)
                        isValid = true;
                    break;
            }

            if (!isValid)
                return BadRequest("Invalid status transition.");

            booking.Status = newStatus;

            // ✅ Early return — free the remaining dates right away so other
            //    customers can book them (no price change / no refund logic)
            if (newStatus == 6 && DateTime.Now < booking.ReturnDate)
                booking.ReturnDate = DateTime.Now;

            db.SaveChanges();

            return Ok("Booking status updated successfully.");
        }

        // ✅ 4. ADD REVIEW (Only After Completion)
        [HttpPost]
        [Route("add-review")]
        public IHttpActionResult AddReview(AddReviewDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            // ✅ Validate rating range
            if (model.Rating < 1 || model.Rating > 5)
                return BadRequest("Rating must be between 1 and 5.");

            var booking = db.BookingRequests
                            .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            // ✅ Only allow review after completion
            if (booking.Status != 7)
                return BadRequest("Review allowed only after booking is completed.");

            var bookingDetail = db.BookingDetails
                                  .FirstOrDefault(d =>
                                      d.BR_id == model.BookingId &&
                                      d.D_id == model.DressId);

            if (bookingDetail == null)
                return NotFound();

            // ✅ Prevent duplicate review
            if (bookingDetail.Rating != null)
                return BadRequest("Review already submitted.");

            // ✅ Save rating only (no feedback)
            bookingDetail.Rating = model.Rating;

            db.SaveChanges();

            return Ok(new
            {
                Message = "Review submitted successfully."
            });
        }

        // ✅ 6. OWNER REVIEWS THE CUSTOMER — only after the dress is back (status 7).
        //    The rating shows on this owner's booking cards and, as an average,
        //    to EVERY owner who later receives a request from the same customer.
        //    POST api/rentals/review-customer  { BookingId, OwnerId, Rating, Feedback }
        [HttpPost]
        [Route("review-customer")]
        public IHttpActionResult ReviewCustomer(ReviewCustomerDTO model)
        {
            if (model == null)
                return BadRequest("Invalid data.");

            if (model.Rating < 1 || model.Rating > 5)
                return BadRequest("Rating must be between 1 and 5.");

            var booking = db.BookingRequests
                .FirstOrDefault(b => b.BR_id == model.BookingId);

            if (booking == null)
                return NotFound();

            if ((booking.Status ?? 0) != 7)
                return BadRequest("Customer can be reviewed only after the dress is returned.");

            // ✅ Only the owner of the booked dress may review this customer
            bool isDressOwner = db.BookingDetails
                .Any(bd => bd.BR_id == model.BookingId &&
                            bd.Dress.U_id == model.OwnerId);

            if (!isDressOwner)
                return BadRequest("Only the dress owner can review this customer.");

            // ✅ One review per booking (raw SQL: OwnerRating is not in the EF model)
            int alreadyRated = db.Database.SqlQuery<int?>(
                    "SELECT OwnerRating FROM BookingRequest WHERE BR_id = {0}",
                    model.BookingId)
                .FirstOrDefault() ?? 0;

            if (alreadyRated > 0)
                return BadRequest("You have already reviewed this customer.");

            db.Database.ExecuteSqlCommand(
                "UPDATE BookingRequest SET OwnerRating = {0}, OwnerFeedback = {1} " +
                "WHERE BR_id = {2} AND OwnerRating IS NULL",
                model.Rating,
                model.Feedback ?? "",
                model.BookingId);

            return Ok(new
            {
                Message = "Customer reviewed successfully.",
                Rating = model.Rating
            });
        }
    }
}