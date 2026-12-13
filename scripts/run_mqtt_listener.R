source("R/config.R")
source("R/db.R")
source("R/validation.R")
source("R/event_service.R")
source("R/mqtt_listener.R")

config <- load_config()

init_db(config$db_path)

run_mqtt_listener() 