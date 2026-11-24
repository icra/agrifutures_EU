analysis_resolution <- 1000
soil_resolution <- 1000
reference_years <- 1971:2000
present_years <- 1991:2020
future_years <- list(`2050` = 2041:2060, `2100` = 2081:2100)

cmip_models <- c("ACCESS-CM2", "CanESM5", "GFDL-ESM4", "MIROC6", "MRI-ESM2-0")
cmip_scenarios <- c("ssp245", "ssp585")
climate_variables <- c("tmin", "tmax", "tminabs", "ppt", "tmit")

eu_members <- c(
  "AT", "BE", "BG", "CY", "CZ", "DE", "DK", "EE", "EL", "ES", "FI", "FR", "HR", "HU",
  "IE", "IT", "LT", "LU", "LV", "MT", "NL", "PL", "PT", "RO", "SE", "SI", "SK"
)

# The crop product distinguishes common and durum wheat but does not record sowing season.
crop_lookup <- data.frame(
  code = c(211L, 212L, 216L, 213L, 232L),
  crop = c("blat", "blat", "blat_de_moro", "ordi", "colza"),
  agrifutures_id = c(21L, 20L, 16L, 106L, 48L),
  source_name = c(
    "Blat tou sembra tardor", "blat dur sembra tardor", "Blat de moro",
    "Ordi sembra tardor", "Colza"
  )
)
