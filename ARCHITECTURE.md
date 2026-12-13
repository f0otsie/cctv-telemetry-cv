# Architecture v0.1
```text
Simulator / future ESP32 ---- HTTP ----+
                                       |
Simulator / future Camera --- HTTP ----+--> R Plumber API
                                             |
                                             +--> validation
                                             +--> generic event service
                                             +--> SQLite
                                             +--> query / summary / CSV
```


# Architecture v0.1.1
```text
Hikvision Analog DVR --- RTSP Substream (/102) 
    │
    ▼
Python Computer Vision Service
    ├── YOLOv11 Person Detection (Class 0)
    ├── Aspect Ratio & Exclusion Zone Filters
    └── Candidate & Stable ID Tracking
    │
    ▼ (JSON Logs / SQLite / CSV)
R Plumber API
    ├── validation
    ├── generic event service
    └── query / summary / analytics (R)
```

# Architecture v0.1.2
```text
Hikvision Analog DVR --- RTSP Substream (/102) 
    │
    ▼
Python Computer Vision Service
    ├── YOLOv11 Person Detection (Class 0)
    ├── Aspect Ratio & Exclusion Zone Filters
    └── Candidate & Stable ID Tracking
        ├── Global Hungarian Matching (scipy)
        ├── Verify-then-Reassign Buffer (VERIFYING state)
        └── Reflection Sanity Check Heuristic
    │
    ▼ (JSON Logs / SQLite / CSV)
R Plumber API
    ├── validation
    ├── generic event service
    └── query / summary / analytics (R)
```
# Architecure v0.2.0
```text
Hikvision Analog DVR --- RTSP Substream (/102) 
    │
    ▼
Python Computer Vision Service (Headless)
    ├── YOLOv11 Person Detection (Class 0)
    ├── Candidate & Stable ID Tracking (Hungarian Matching, Sanity Checks)
    └── Batch Aggregation (Time-based payload grouping)
    │
    ▼ MQTT Publish (peoplecounter/v1/device/{device_id}/event)
Eclipse Mosquitto (MQTT Broker)
    │
    ▼ MQTT Subscribe
R Backend Services
    ├── Background MQTT Listener (Daemon)
    ├── Validation & Event Ingestion Service
    └── SQLite Database Management & CSV Exports
```
# Upcoming / Next Phase

```text
-Docker containerization for isolated headless deployment
-Lark Suite webhook & SMTP Email automated reporting
```

## Deliberately deferred

- Beam A/B sequencing
- IN/OUT classification
- BLE staff matching
- Camera inference
- Cross-source event correlation
- Shiny dashboard

Those layers can be added without changing the base event contract.