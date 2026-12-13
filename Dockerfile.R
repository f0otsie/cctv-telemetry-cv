FROM rocker/r-ver:4.3.1

WORKDIR /app

# Install system dependencies for SQLite database
RUN apt-get update && apt-get install -y \
    libsqlite3-dev \
    && rm -rf /var/lib/apt/lists/*

# Copy your install script and run it
COPY install_packages.R .
RUN Rscript install_packages.R

# Copy the entire R backend (data, R, scripts folders)
COPY . .

# Start the MQTT listener script
CMD ["Rscript", "scripts/run_mqtt_listener.R"]