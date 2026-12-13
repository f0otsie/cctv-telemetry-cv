suppressPackageStartupMessages({
  library(DBI)
  library(jsonlite)
})


# ============================================================
# EVENT ID
# Format:
# EVT-YYYYMMDD-000001
# ============================================================

new_event_id <- function(con) {

  event_date <- format(
    Sys.time(),
    tz = "UTC",
    format = "%Y%m%d"
  )

  # Create today's counter if it does not exist yet
  DBI::dbExecute(
    con,
    paste(
      "INSERT INTO event_counters",
      "(event_date, last_sequence)",
      "VALUES (?, 0)",
      "ON CONFLICT(event_date) DO NOTHING"
    ),
    params = list(event_date)
  )

  # Increment today's counter
  DBI::dbExecute(
    con,
    paste(
      "UPDATE event_counters",
      "SET last_sequence = last_sequence + 1",
      "WHERE event_date = ?"
    ),
    params = list(event_date)
  )

  # Read the new sequence
  result <- DBI::dbGetQuery(
    con,
    paste(
      "SELECT last_sequence",
      "FROM event_counters",
      "WHERE event_date = ?"
    ),
    params = list(event_date)
  )

  sequence <- result$last_sequence[[1]]

  sprintf(
    "EVT-%s-%06d",
    event_date,
    sequence
  )
}


# ============================================================
# DEFAULT EVENT NAME
# ============================================================

default_event_name <- function(event_type) {

  known_names <- c(
    "sensor.raw" = "Raw Sensor Event",
    "beam.triggered" = "Beam Triggered",
    "vision.person_detected" = "Person Detected",
    "vision.object_detected" = "Object Detected",
    "ble.detected" = "BLE Device Detected"
  )

  if (event_type %in% names(known_names)) {
    return(unname(known_names[[event_type]]))
  }

  tools::toTitleCase(
    gsub(
      "[._-]+",
      " ",
      event_type
    )
  )
}


# ============================================================
# PAYLOAD -> JSON
# ============================================================

as_payload_json <- function(payload) {

  if (is.null(payload)) {
    payload <- list()
  }

  jsonlite::toJSON(
    payload,
    auto_unbox = TRUE,
    null = "null",
    digits = NA
  )
}


# ============================================================
# INGEST EVENT
# Used by both HTTP API and MQTT listener
# ============================================================

ingest_event <- function(body) {

  if (is.null(body) || !is.list(body)) {
    validation_stop("JSON body is required")
  }

  device_id <- require_scalar_text(
    body$device_id,
    "device_id"
  )

  event_type <- require_scalar_text(
    body$event_type,
    "event_type"
  )

  source <- normalize_source(
    body$source
  )

  occurred_at <- normalize_timestamp(
    body$occurred_at
  )

  received_at <- utc_now()
  validated_payload <- validate_camera_event(
    source = source,
    event_type = event_type,
    payload = body$payload
  )

  # event_name is optional.
  # If not supplied, derive a readable name from event_type.
  event_name_input <- body$event_name

  if (
    is.null(event_name_input) ||
    length(event_name_input) == 0L ||
    !nzchar(trimws(as.character(event_name_input[[1]])))
  ) {

    event_name <- default_event_name(
      event_type
    )

  } else {

    event_name <- require_scalar_text(
      event_name_input,
      "event_name"
    )
  }

  payload_json <- as_payload_json(
    validated_payload
  )

  con <- get_db()

  on.exit(
    DBI::dbDisconnect(con),
    add = TRUE
  )

  # Counter increment + event insert are one transaction.
  # If event insertion fails, the sequence increment is rolled back too.
  event_id <- DBI::dbWithTransaction(
    con,
    {

      generated_id <- new_event_id(
        con
      )

      DBI::dbExecute(
        con,
        paste(
          "INSERT INTO events",
          "(",
          "id,",
          "device_id,",
          "source,",
          "event_type,",
          "event_name,",
          "occurred_at,",
          "received_at,",
          "payload_json,",
          "status",
          ")",
          "VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'accepted')"
        ),
        params = list(
          generated_id,
          device_id,
          source,
          event_type,
          event_name,
          occurred_at,
          received_at,
          payload_json
        )
      )

      generated_id
    }
  )

  list(
    success = TRUE,
    event = list(
      id = event_id,
      event_name = event_name,
      device_id = device_id,
      source = source,
      event_type = event_type,
      occurred_at = occurred_at,
      received_at = received_at,
      status = "accepted"
    )
  )
}


# ============================================================
# LIST EVENTS
# ============================================================

list_events <- function(
  limit = 100L,
  device_id = NULL,
  event_type = NULL
) {

  con <- get_db()

  on.exit(
    DBI::dbDisconnect(con),
    add = TRUE
  )

  where <- character()
  params <- list()

  if (
    !is.null(device_id) &&
    nzchar(as.character(device_id))
  ) {

    where <- c(
      where,
      "device_id = ?"
    )

    params <- c(
      params,
      list(as.character(device_id))
    )
  }

  if (
    !is.null(event_type) &&
    nzchar(as.character(event_type))
  ) {

    where <- c(
      where,
      "event_type = ?"
    )

    params <- c(
      params,
      list(as.character(event_type))
    )
  }

  sql <- paste(
    "SELECT",
    "id,",
    "device_id,",
    "source,",
    "event_type,",
    "event_name,",
    "occurred_at,",
    "received_at,",
    "payload_json,",
    "status",
    "FROM events"
  )

  if (length(where)) {

    sql <- paste(
      sql,
      "WHERE",
      paste(
        where,
        collapse = " AND "
      )
    )
  }

  sql <- paste(
    sql,
    "ORDER BY occurred_at DESC LIMIT ?"
  )

  params <- c(
    params,
    list(as.integer(limit))
  )

  rows <- DBI::dbGetQuery(
    con,
    sql,
    params = params
  )

  if (!nrow(rows)) {
    return(list())
  }

  lapply(
    seq_len(nrow(rows)),
    function(i) {

      row <- rows[
        i,
        ,
        drop = FALSE
      ]

      stored_event_name <- row$event_name[[1]]

      # Older database records may have NULL/NA event_name
      if (
        is.na(stored_event_name) ||
        !nzchar(stored_event_name)
      ) {

        stored_event_name <- default_event_name(
          row$event_type[[1]]
        )
      }

      list(
        id = row$id[[1]],
        device_id = row$device_id[[1]],
        source = row$source[[1]],
        event_type = row$event_type[[1]],
        event_name = stored_event_name,
        occurred_at = row$occurred_at[[1]],
        received_at = row$received_at[[1]],

        payload = jsonlite::fromJSON(
          row$payload_json[[1]],
          simplifyVector = FALSE
        ),

        status = row$status[[1]]
      )
    }
  )
}


# ============================================================
# DEVICE HEARTBEAT
# ============================================================

upsert_heartbeat <- function(body) {

  if (is.null(body) || !is.list(body)) {
    validation_stop("JSON body is required")
  }

  device_id <- require_scalar_text(
    body$device_id,
    "device_id"
  )

  device_type <- require_scalar_text(
    body$device_type,
    "device_type"
  )

  location <- if (is.null(body$location)) {
    NA_character_
  } else {
    as.character(body$location)
  }

  firmware <- if (is.null(body$firmware)) {
    NA_character_
  } else {
    as.character(body$firmware)
  }

  ip_address <- if (is.null(body$ip_address)) {
    NA_character_
  } else {
    as.character(body$ip_address)
  }

  metadata_json <- as_payload_json(
    body$metadata
  )

  now <- utc_now()

  con <- get_db()

  on.exit(
    DBI::dbDisconnect(con),
    add = TRUE
  )

  DBI::dbExecute(
    con,
    paste(
      "INSERT INTO devices",
      "(",
      "device_id,",
      "device_type,",
      "location,",
      "firmware,",
      "ip_address,",
      "last_seen_at,",
      "metadata_json",
      ")",
      "VALUES (?, ?, ?, ?, ?, ?, ?)",
      "ON CONFLICT(device_id) DO UPDATE SET",
      "device_type=excluded.device_type,",
      "location=excluded.location,",
      "firmware=excluded.firmware,",
      "ip_address=excluded.ip_address,",
      "last_seen_at=excluded.last_seen_at,",
      "metadata_json=excluded.metadata_json"
    ),
    params = list(
      device_id,
      device_type,
      location,
      firmware,
      ip_address,
      now,
      metadata_json
    )
  )

  list(
    success = TRUE,
    device_id = device_id,
    last_seen_at = now
  )
}


# ============================================================
# LIST DEVICES
# ============================================================

list_devices <- function() {

  con <- get_db()

  on.exit(
    DBI::dbDisconnect(con),
    add = TRUE
  )

  rows <- DBI::dbGetQuery(
    con,
    paste(
      "SELECT",
      "device_id,",
      "device_type,",
      "location,",
      "firmware,",
      "ip_address,",
      "last_seen_at,",
      "metadata_json",
      "FROM devices",
      "ORDER BY last_seen_at DESC"
    )
  )

  if (!nrow(rows)) {
    return(list())
  }

  lapply(
    seq_len(nrow(rows)),
    function(i) {

      row <- rows[
        i,
        ,
        drop = FALSE
      ]

      list(
        device_id = row$device_id[[1]],
        device_type = row$device_type[[1]],

        location = if (
          is.na(row$location[[1]])
        ) {
          NULL
        } else {
          row$location[[1]]
        },

        firmware = if (
          is.na(row$firmware[[1]])
        ) {
          NULL
        } else {
          row$firmware[[1]]
        },

        ip_address = if (
          is.na(row$ip_address[[1]])
        ) {
          NULL
        } else {
          row$ip_address[[1]]
        },

        last_seen_at = row$last_seen_at[[1]],

        metadata = jsonlite::fromJSON(
          row$metadata_json[[1]],
          simplifyVector = FALSE
        )
      )
    }
  )
}


# ============================================================
# TODAY SUMMARY
# ============================================================

today_summary <- function() {

  con <- get_db()

  on.exit(
    DBI::dbDisconnect(con),
    add = TRUE
  )

  # UTC day boundary for baseline.
  today <- format(
    Sys.time(),
    tz = "UTC",
    format = "%Y-%m-%d"
  )

  rows <- DBI::dbGetQuery(
    con,
    paste(
      "SELECT source, event_type, COUNT(*) AS total",
      "FROM events",
      "WHERE substr(occurred_at, 1, 10) = ?",
      "GROUP BY source, event_type",
      "ORDER BY total DESC"
    ),
    params = list(today)
  )

  total <- if (nrow(rows)) {
    sum(rows$total)
  } else {
    0L
  }

  breakdown <- if (!nrow(rows)) {

    list()

  } else {

    lapply(
      seq_len(nrow(rows)),
      function(i) {

        list(
          source = rows$source[[i]],
          event_type = rows$event_type[[i]],
          total = as.integer(
            rows$total[[i]]
          )
        )
      }
    )
  }

  list(
    date_utc = today,
    total_events = as.integer(total),
    breakdown = breakdown
  )
}