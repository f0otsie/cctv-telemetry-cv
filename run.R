#!/usr/bin/env Rscript
suppressPackageStartupMessages({
  library(plumber)
})

source("R/config.R")
source("R/db.R")
source("R/validation.R")
source("R/event_service.R")

config <- load_config()
init_db(config$db_path)

cat(sprintf("People Counter R Server listening on http://%s:%s\n", config$host, config$port))
cat(sprintf("Database: %s\n", config$db_path))

api <- plumber::plumb("plumber.R")
api$run(host = config$host, port = config$port, swagger = TRUE)
