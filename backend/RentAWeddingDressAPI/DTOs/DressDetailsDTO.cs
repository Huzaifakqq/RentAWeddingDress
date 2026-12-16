using System;
using System.Collections.Generic;
using System.Linq;
using System.Web;

namespace RentAWeddingDressAPI.DTOs
{
    public class DressDetailsDTO
    {
        public int OwnerId { get; set; }

        // ✅ Who owns the dress — shown on details, and to renters on their booking
        public string OwnerName { get; set; }
        public string OwnerContact { get; set; }
        public int D_id { get; set; }
        public string Title { get; set; }
        public decimal RentPrice { get; set; }
        public string Gender { get; set; }
        public string AgeDisplay { get; set; }
        public int Condition { get; set; }
        public string Category { get; set; }
        public string SubCategory { get; set; }
        public string Description { get; set; }

        // ✅ Edit-form support (IDs + numeric age)
        public int CategoryId { get; set; }
        public int SubCategoryId { get; set; }
        public int AgeYears { get; set; }
        public int AgeMonths { get; set; }
        public int AgeDays { get; set; }

        public List<string> Images { get; set; }
        public List<string> Occasions { get; set; }
        public List<string> Sizes { get; set; }
        public List<SizeStockDTO> SizeStocks { get; set; }

        public double AverageRating { get; set; }

        public List<ReviewDTO> Reviews { get; set; }
    }

    public class ReviewDTO
    {
        public string UserName { get; set; }
        public DateTime Date { get; set; }
        public int Rating { get; set; }
        public string Feedback { get; set; }
    }

    public class SizeStockDTO
    {
        public int SizeId { get; set; }
        public string SizeName { get; set; }
        public int Stock { get; set; }
    }
}