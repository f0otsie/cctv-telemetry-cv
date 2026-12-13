suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
})

.db_path <- NULL

utc_now <- function() {
  format(Sys.time(), tz = "UTC", format = "%Y-%m-%dT%H:%M:%OS3Z")
}

init_db <- function(db_path) {
  .db_path <<- db_path
  dir.create(dirname(db_path), recursive = TRUE, showWarnings = FALSE)

  con <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(con), add = TRUE)

  DBI::dbExecute(con, "PRAGMA journal_mode=WAL;")
  DBI::dbExecute(con, "PRAGMA busy_timeout=5000;")

  # 1. Create events table
  DBI::dbExecute(con, paste(
    "CREATE TABLE IF NOT EXISTS events (",
    "id TEXT PRIMARY KEY,",
    "device_id TEXT NOT NULL,",
    "source TEXT NOT NULL,",
    "event_type TEXT NOT NULL,",
    "event_name TEXT,",
    "occurred_at TEXT NOT NULL,",
    "received_at TEXT NOT NULL,",
    "payload_json TEXT NOT NULL,",
    "status TEXT NOT NULL DEFAULT 'accepted'",
    ");"
  ))

  # 2. Migration for old databases
  event_columns <- DBI::dbGetQuery(
    con,
    "PRAGMA table_info(events);"
  )$name

  if (!"event_name" %in% event_columns) {
    DBI::dbExecute(
      con,
      "ALTER TABLE events ADD COLUMN event_name TEXT;"
    )
  }

  # 3. Create indexes AFTER table exists
  DBI::dbExecute(
    con,
    "CREATE INDEX IF NOT EXISTS idx_events_occurred_at ON events(occurred_at);"
  )

  DBI::dbExecute(
    con,
    "CREATE INDEX IF NOT EXISTS idx_events_device_id ON events(device_id);"
  )

  DBI::dbExecute(
    con,
    "CREATE INDEX IF NOT EXISTS idx_events_type ON events(event_type);"
  )

  # 4. Daily event sequence
  DBI::dbExecute(con, paste(
    "CREATE TABLE IF NOT EXISTS event_counters (",
    "event_date TEXT PRIMARY KEY,",
    "last_sequence INTEGER NOT NULL DEFAULT 0",
    ");"
  ))

  invisible(TRUE)
}

get_db <- function() {
  if (is.null(.db_path)) stop("Database is not initialized. Call init_db() first.")
  con <- DBI::dbConnect(RSQLite::SQLite(), .db_path)
  DBI::dbExecute(con, "PRAGMA busy_timeout=5000;")
  con
}
