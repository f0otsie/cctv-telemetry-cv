validation_stop <- function(message) {
  condition <- structure(
    list(message = message, call = NULL),
    class = c("validation_error", "error", "condition")
  )
  stop(condition)
}

require_scalar_text <- function(x, field) {
  if (is.null(x) || length(x) != 1L || !is.character(x) || !nzchar(trimws(x))) {
    validation_stop(sprintf("'%s' is required and must be a non-empty string", field))
  }
  trimws(x)
}

normalize_source <- function(source) {
  if (is.null(source) || !nzchar(as.character(source))) return("iot")
  source <- tolower(trimws(as.character(source)))
  allowed <- c("iot", "camera", "server", "manual", "test")
  if (!source %in% allowed) {
    validation_stop(sprintf("'source' must be one of: %s", paste(allowed, collapse = ", ")))
  }
  source
}

normalize_timestamp <- function(x) {
  if (is.null(x) || !nzchar(as.character(x))) return(utc_now())
  x <- as.character(x)

  parsed <- as.POSIXct(x, tz = "UTC", tryFormats = c(
    "%Y-%m-%dT%H:%M:%OSZ",
    "%Y-%m-%dT%H:%M:%OS",
    "%Y-%m-%d %H:%M:%OS"
  ))

  if (is.na(parsed)) validation_stop("'occurred_at' must be an ISO-8601 timestamp")
  format(parsed, tz = "UTC", format = "%Y-%m-%dT%H:%M:%OS3Z")
}

# ============================================================
# CAMERA EVENT VALIDATION
# ============================================================

require_scalar_number <- function(value, field_name) {

  if (
    is.null(value) ||
    length(value) != 1L ||
    !is.numeric(value) ||
    is.na(value) ||
    !is.finite(value)
  ) {
    validation_stop(
      sprintf(
        "%s must be a valid number",
        field_name
      )
    )
  }

  as.numeric(value)
}


require_confidence <- function(value) {

  confidence <- require_scalar_number(
    value,
    "payload.confidence"
  )

  if (
    confidence < 0 ||
    confidence > 1
  ) {
    validation_stop(
      "payload.confidence must be between 0 and 1"
    )
  }

  confidence
}


require_track_id <- function(value) {

  track_id <- require_scalar_number(
    value,
    "payload.track_id"
  )

  if (
    track_id < 0 ||
    track_id != floor(track_id)
  ) {
    validation_stop(
      "payload.track_id must be a non-negative integer"
    )
  }

  as.integer(track_id)
}


validate_camera_event <- function(
  source,
  event_type,
  payload
) {

  # Only handle camera/vision events here
  if (!startsWith(event_type, "vision.")) {
    return(payload)
  }

  # Vision events must originate from a camera
  if (source != "camera") {
    validation_stop(
      "vision events must use source='camera'"
    )
  }

  if (
    is.null(payload) ||
    !is.list(payload)
  ) {
    validation_stop(
      "camera event payload must be a JSON object"
    )
  }


  # ----------------------------------------------------------
  # PERSON DETECTED
  # ----------------------------------------------------------

  if (event_type == "vision.person_detected") {

    track_id <- require_track_id(
      payload$track_id
    )

    confidence <- require_confidence(
      payload$confidence
    )

    return(list(
      track_id = track_id,
      confidence = confidence
    ))
  }


  # ----------------------------------------------------------
  # OBJECT DETECTED
  # ----------------------------------------------------------

  if (event_type == "vision.object_detected") {

    object_class <- require_scalar_text(
      payload$class,
      "payload.class"
    )

    confidence <- require_confidence(
      payload$confidence
    )

    result <- list(
      class = object_class,
      confidence = confidence
    )

    # track_id is optional for generic objects
    if (!is.null(payload$track_id)) {
      result$track_id <- require_track_id(
        payload$track_id
      )
    }

    return(result)
  }


  # Reject unsupported vision event types
  validation_stop(
    sprintf(
      "unsupported camera event_type: %s",
      event_type
    )
  )
}