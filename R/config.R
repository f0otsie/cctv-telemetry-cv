load_config <- function() {
  port <- suppressWarnings(as.integer(Sys.getenv("SERVER_PORT", "8000")))
  if (is.na(port)) port <- 8000L

  db_path <- Sys.getenv("DB_PATH", "data/people_counter.sqlite")
  dir.create(dirname(db_path), recursive = TRUE, showWarnings = FALSE)

  list(
    host = Sys.getenv("SERVER_HOST", "0.0.0.0"),
    port = port,
    db_path = db_path
  )
}
