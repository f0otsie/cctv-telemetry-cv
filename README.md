# People Counter R Server v0.1

Server-first baseline for the IoT/camera people-counter project.

## Scope v0.1

This baseline intentionally does **not** implement Beam A -> B / B -> A counting logic yet.
It gives us a stable server contract first:

- R + Plumber HTTP API
- SQLite event storage
- Generic event ingestion
- Device heartbeat/registry
- Recent event query
- Daily generic summary
- Daily CSV export
- Swagger UI
- Simulated IoT/camera events for testing without hardware

## Requirements

- R 4.x
- Packages: `plumber`, `jsonlite`, `DBI`, `RSQLite`

## Windows / VS Code / Git Bash quick start

From the project root:

```bash
Rscript install_packages.R
Rscript scripts/init_db.R
Rscript run.R
```

Server defaults to:

- API: `http://localhost:8000`
- Swagger: `http://localhost:8000/__docs__/`
- Health: `http://localhost:8000/health`

## Acceptance test

### 1. Health

```bash
curl http://localhost:8000/health
```

Expected: `status: ok`.

### 2. Device heartbeat

```bash
curl -X POST http://localhost:8000/api/v1/devices/heartbeat \
  -H "Content-Type: application/json" \
  -d '{
    "device_id":"esp32-entry-001",
    "device_type":"esp32-c3",
    "location":"Anywhere",
    "firmware":"0.1.0",
    "metadata":{"role":"door-sensor-controller"}
  }'
```

### 3. Simulated IoT event

```bash
curl -X POST http://localhost:8000/api/v1/events \
  -H "Content-Type: application/json" \
  -d '{
    "device_id":"esp32-entry-001"",
    "source":"iot",
    "event_type":"sensor.raw",
    "payload":{"sensor":"placeholder","state":true}
  }'
```

### 4. Simulated camera event

```bash
curl -X POST http://localhost:8000/api/v1/events \
  -H "Content-Type: application/json" \
  -d '{
    "device_id":"esp32-entry-001"",
    "source":"camera",
    "event_type":"vision.person_detected",
    "payload":{"track_id":27,"confidence":0.94}
  }'
```

### 5. Inspect persisted events

```bash
curl "http://localhost:8000/api/v1/events?limit=20"
```

### 6. Inspect devices

```bash
curl http://localhost:8000/api/v1/devices
```

### 7. Generic daily summary

```bash
curl http://localhost:8000/api/v1/summary/today
```

## Event contract

All future transports (HTTP now, MQTT later) should normalize into the same object:

```json
{
  "device_id": "esp32-entry-001"",
  "source": "iot",
  "event_type": "sensor.raw",
  "occurred_at": "2026-09-10T03:30:00Z",
  "payload": {}
}
```

The server generates `event.id`, `received_at`, and persistence status.

## Why no Beam logic yet?

We first validate that:

1. Server starts reliably.
2. Devices can identify themselves.
3. Events can be accepted and stored.
4. Camera events and IoT events use one shared schema.
5. Data can be queried/exported.

After this passes, the next server patch can add MQTT transport and only then the event-correlation/state-machine layer for A -> B / B -> A.
