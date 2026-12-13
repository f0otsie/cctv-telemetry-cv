#!/usr/bin/env Rscript
suppressPackageStartupMessages(library(jsonlite))
source("R/config.R")
source("R/db.R")
source("R/validation.R")
source("R/event_service.R")

config <- load_config()
init_db(config$db_path)

samples <- list(
  list(
    device_id = "sim-iot-01",
    source = "test",
    event_type = "sensor.raw",
    payload = list(sensor = "placeholder", state = TRUE)
  ),
  list(
    device_id = "sim-camera-01",
    source = "camera",
    event_type = "vision.person_detected",
    payload = list(confidence = 0.93, track_id = 27)
  )
)

for (event in samples) print(ingest_event(event))
cat("Seed complete.\n")
