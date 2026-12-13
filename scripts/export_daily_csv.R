#!/usr/bin/env Rscript
suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
})
source("R/config.R")
source("R/db.R")

config <- load_config()
init_db(config$db_path)
con <- get_db()
on.exit(DBI::dbDisconnect(con), add = TRUE)

day <- if (length(commandArgs(trailingOnly = TRUE))) commandArgs(trailingOnly = TRUE)[1] else format(Sys.Date(), "%Y-%m-%d")
dir.create("exports", showWarnings = FALSE)

rows <- DBI::dbGetQuery(
  con,
  "SELECT * FROM events WHERE substr(occurred_at, 1, 10) = ? ORDER BY occurred_at ASC",
  params = list(day)
)

out <- file.path("exports", paste0("events_", day, ".csv"))
write.csv(rows, out, row.names = FALSE, na = "")
cat(sprintf("Exported %s rows to %s\n", nrow(rows), out))
