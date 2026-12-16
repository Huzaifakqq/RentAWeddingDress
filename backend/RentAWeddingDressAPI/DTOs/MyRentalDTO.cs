using System;

namespace RentAWeddingDressAPI.DTOs
{
    public class MyRentalDTO
    {
        public int BookingId { get; set; }
        public int DressId { get; set; }
        public string DressTitle { get; set; }
        public string Image { get; set; }
        public DateTime StartDate { get; set; }
        public DateTime EndDate { get; set; }
        public decimal TotalPrice { get; set; }
        public int Status { get; set; }
        public int? Rating { get; set; }
        public string SizeSummary { get; set; }

        // ✅ RENTER VIEW ONLY — who owns the dress (especially important
        //    while the dress is rented out). Owner endpoint leaves these null.
        public string OwnerName { get; set; }
        public string OwnerContact { get; set; }

        // ✅ OWNER VIEW ONLY — who booked + their rating history
        //    (left null for the customer's own rentals endpoint so
        //     customer ratings are only ever sent to dress owners)
        public int? CustomerId { get; set; }
        public string CustomerName { get; set; }
        public string CustomerContact { get; set; }
        public double? CustomerRating { get; set; }      // avg of all owners' ratings of this customer
        public int CustomerReviewCount { get; set; }
        public int? MyOwnerRating { get; set; }          // rating THIS owner gave on THIS booking
    }

    public class UpdateStatusDTO
    {
        public int BookingId { get; set; }
        public int Status { get; set; }
    }

    public class AddReviewDTO
    {
        public int BookingId { get; set; }
        public int DressId { get; set; }
        public int Rating { get; set; }
        public string Feedback { get; set; }
    }

    // ✅ OWNER REVIEWS THE CUSTOMER (after the dress is returned)
    public class ReviewCustomerDTO
    {
        public int BookingId { get; set; }
        public int OwnerId { get; set; }
        public int Rating { get; set; }
        public string Feedback { get; set; }
    }

    // ✅ Row shapes for the raw-SQL rating queries (OwnerRating lives
    //    outside the EF model, so it is read with SqlQuery)
    public class CustomerRatingRow
    {
        public int CustomerId { get; set; }
        public double AvgRating { get; set; }
        public int ReviewCount { get; set; }
    }

    public class BookingOwnerRatingRow
    {
        public int BookingId { get; set; }
        public int Rating { get; set; }
    }
}
