MQTT_HOST <- "127.0.0.1"
MQTT_PORT <- 1883

MQTT_EVENT_TOPIC <- "peoplecounter/v1/device/+/event"
MQTT_HEARTBEAT_TOPIC <- "peoplecounter/v1/device/+/heartbeat"

suppressPackageStartupMessages({
  library(jsonlite)
})

handle_mqtt_message <- function(topic, payload_text) {
  cat(sprintf("\n[MQTT] Topic: %s\n", topic))

  body <- tryCatch(
    jsonlite::fromJSON(payload_text, simplifyVector = FALSE),
    error = function(e) {
      cat(sprintf("[MQTT] Invalid JSON: %s\n", conditionMessage(e)))
      (NULL)
    }
  )

  if (is.null(body)) {
    return(invisible(FALSE))
  }

  # Extract device id from:
  # peoplecounter/v1/device/{device_id}/event
  parts <- strsplit(topic, "/", fixed = TRUE)[[1]]

  if (length(parts) != 5) {
    cat("[MQTT] Invalid topic structure\n")
    return(invisible(FALSE))
  }

  device_id_from_topic <- parts[[4]]
  message_type <- parts[[5]]

  # Prevent a device from publishing under another device's topic
  if (!is.null(body$device_id) &&
        body$device_id != device_id_from_topic) {

    cat("[MQTT] device_id does not match topic\n")
    return(invisible(FALSE))
  }

  body$device_id <- device_id_from_topic

  tryCatch({

    if (message_type == "event") {

      result <- ingest_event(body)

      cat("[MQTT] Event stored\n")

      cat(sprintf(
        "  Name : %s\n",
        result$event$event_name
      ))

      cat(sprintf(
        "  Type : %s\n",
        result$event$event_type
      ))

      cat(sprintf(
        "  ID   : %s\n",
        result$event$id
      ))

    } else if (message_type == "heartbeat") {

      result <- upsert_heartbeat(body)

      cat(sprintf(
        "[MQTT] Heartbeat updated: %s\n",
        result$device_id
      ))

    } else {

      cat(sprintf(
        "[MQTT] Unsupported message type: %s\n",
        message_type
      ))

      return(invisible(FALSE))
    }

    invisible(TRUE)

  }, error = function(e) {

    cat(sprintf(
      "[MQTT] Processing error: %s\n",
      conditionMessage(e)
    ))

    invisible(FALSE)
  })
}


run_mqtt_listener <- function() {

  cat("People Counter MQTT Listener\n")
  cat(sprintf("Broker: %s:%s\n", MQTT_HOST, MQTT_PORT))
  cat(sprintf("Event topic: %s\n", MQTT_EVENT_TOPIC))
  cat(sprintf("Heartbeat topic: %s\n\n", MQTT_HEARTBEAT_TOPIC))

  command <- sprintf(
    "mosquitto_sub -h %s -p %d -t %s -t %s -v",
    shQuote(MQTT_HOST),
    MQTT_PORT,
    shQuote(MQTT_EVENT_TOPIC),
    shQuote(MQTT_HEARTBEAT_TOPIC)
  )

  connection <- pipe(command, open = "r")

  on.exit(
    close(connection),
    add = TRUE
  )

  repeat {

    line <- readLines(
      connection,
      n = 1,
      warn = FALSE
    )

    if (length(line) == 0) {
      Sys.sleep(0.1)
      next
    }

    # mosquitto_sub -v returns:
    # <topic> <payload>

    separator <- regexpr(" ", line, fixed = TRUE)

    if (separator[[1]] == -1) {
      cat("[MQTT] Could not separate topic and payload\n")
      next
    }

    topic <- substr(
      line,
      1,
      separator[[1]] - 1
    )

    payload <- substr(
      line,
      separator[[1]] + 1,
      nchar(line)
    )

    handle_mqtt_message(
      topic,
      payload
    )
  }
}