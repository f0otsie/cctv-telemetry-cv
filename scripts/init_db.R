#!/usr/bin/env Rscript
source("R/config.R")
source("R/db.R")
config <- load_config()
init_db(config$db_path)
cat(sprintf("Database initialized: %s\n", config$db_path))
