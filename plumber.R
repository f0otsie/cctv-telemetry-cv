#* @apiTitle People Counter R Server
#* @apiDescription Server-first baseline for IoT/camera people-counter events.

#* Health check
#* @get /health
#* @serializer unboxedJSON
function() {
  list(
    status = "ok",
    service = "people-counter-r-server",
    version = "0.1.0",
    time_utc = utc_now()
  )
}

#* Ingest one generic event
#* @post /api/v1/events
#* @parser json
#* @serializer unboxedJSON
function(req, res) {
  result <- tryCatch(
    ingest_event(req$body),
    validation_error = function(e) {
      res$status <- 400
      list(success = FALSE, error = conditionMessage(e))
    },
    error = function(e) {
      res$status <- 500
      list(success = FALSE, error = "internal_server_error", detail = conditionMessage(e))
    }
  )

  result
}

#* List recent events
#* @param limit:int Maximum rows, 1-500
#* @param device_id Optional device filter
#* @param event_type Optional event type filter
#* @get /api/v1/events
#* @serializer unboxedJSON
function(limit = 100L, device_id = NULL, event_type = NULL, res) {
  limit <- suppressWarnings(as.integer(limit))
  if (is.na(limit)) limit <- 100L
  limit <- max(1L, min(limit, 500L))

  tryCatch(
    list(success = TRUE, data = list_events(limit, device_id, event_type)),
    error = function(e) {
      res$status <- 500
      list(success = FALSE, error = "internal_server_error", detail = conditionMessage(e))
    }
  )
}

#* Register/update a device heartbeat
#* @post /api/v1/devices/heartbeat
#* @parser json
#* @serializer unboxedJSON
function(req, res) {
  tryCatch(
    upsert_heartbeat(req$body),
    validation_error = function(e) {
      res$status <- 400
      list(success = FALSE, error = conditionMessage(e))
    },
    error = function(e) {
      res$status <- 500
      list(success = FALSE, error = "internal_server_error", detail = conditionMessage(e))
    }
  )
}

#* List known devices
#* @get /api/v1/devices
#* @serializer unboxedJSON
function(res) {
  tryCatch(
    list(success = TRUE, data = list_devices()),
    error = function(e) {
      res$status <- 500
      list(success = FALSE, error = "internal_server_error", detail = conditionMessage(e))
    }
  )
}

#* Today's event summary (generic; no A/B beam logic yet)
#* @get /api/v1/summary/today
#* @serializer unboxedJSON
function(res) {
  tryCatch(
    list(success = TRUE, data = today_summary()),
    error = function(e) {
      res$status <- 500
      list(success = FALSE, error = "internal_server_error", detail = conditionMessage(e))
    }
  )
}
