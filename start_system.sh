#!/bin/bash

echo "Starting People Counter System..."

# 1. Start the R MQTT listener in the background (&)
Rscript scripts/run_mqtt_listener.R &
LISTENER_PID=$!

# 2. Set up a trap to kill the background R listener if you press Ctrl+C
cleanup() {
    echo -e "\nShutting down R listener and Vision service..."
    kill $LISTENER_PID
    exit 0
}
trap cleanup SIGINT SIGTERM

# Give the R listener 2 seconds to boot up and connect to the broker
sleep 2

# 3. Start the Python vision service in the foreground
cd vision_service
source .venv/bin/activate


# 4. Clean up the R listener automatically if the Python video finishes on its own
cleanup
