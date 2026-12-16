class Config {
  // Original ASP.NET Web API 2 backend served by IIS on port 80
  // (SQL Server Express - no Docker required).
  // LAN IP for phone testing on the same Wi-Fi.
  // Local-only demo value - do NOT commit (same rule as the LAN IP / tunnel URL).
  static const String baseUrl = "http://10.67.231.139/RentAWeddingDressAPI/api";

  static const String imageBaseUrl = "http://10.67.231.139/RentAWeddingDressAPI/";
}
