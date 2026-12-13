import argparse
import json
import time
from dataclasses import dataclass
import cv2
import numpy as np
import torch
from ultralytics import YOLO

from .utils import (
    rotate_frame, parse_roi, clamp_roi, measure_brightness, 
    enhance_low_light, bbox_center, is_likely_reflection_or_duplicate
)
from .tracker import StableIdentityManager, TrackProxy
from .mqtt_manager import MQTTManager


# =========================================================
# Runtime Optimization Flags
# =========================================================

torch.backends.nnpack.set_flags(False)
torch.backends.mkldnn.enabled = True
torch.set_num_threads(4)
try:
    torch.set_num_interop_threads(1)
except RuntimeError:
    pass
torch.set_grad_enabled(False)

cv2.setUseOptimized(True)
cv2.setNumThreads(1)


# =========================================================
# CLI Argument Parser
# =========================================================

def parse_args():
    parser = argparse.ArgumentParser(description="Retail Traffic Estimation Service with MQTT")
    parser.add_argument("--video", required=True)
    parser.add_argument("--model", default="yolo26s.pt")
    parser.add_argument("--conf", type=float, default=0.25)
    parser.add_argument("--imgsz", type=int, default=512)
    parser.add_argument("--rotate", choices=["0", "90cw", "90ccw", "180"], default="0")
    parser.add_argument("--roi", default=None)
    parser.add_argument("--exclude-roi", default=None)
    parser.add_argument("--skip-rate", type=int, default=3)
    parser.add_argument("--bootstrap-frames", type=int, default=5)
    parser.add_argument("--low-light-threshold", type=float, default=75.0)
    parser.add_argument("--tracker", default="bytetrack.yaml")
    parser.add_argument("--recovery-seconds", type=float, default=5.0)
    parser.add_argument("--recovery-distance", type=float, default=220.0)
    parser.add_argument("--id-prefix", default="CAM01-P")
    parser.add_argument("--min-confirmation-hits", type=int, default=3)
    parser.add_argument("--spot", default=None, help="Designated check-in box format: xmin,ymin,xmax,ymax")
    parser.add_argument("--mqtt-broker", default="localhost", help="MQTT broker host")
    parser.add_argument("--mqtt-port", type=int, default=1883, help="MQTT broker port")
    parser.add_argument("--batch-interval", type=float, default=300.0, help="Periodic reporting interval in seconds")
    return parser.parse_args()


# =========================================================
# Bootstrap Scene Profile
# =========================================================

@dataclass
class SceneProfile:
    roi: tuple
    exclude_roi: tuple
    brightness: float
    low_light: bool


def bootstrap_scene(cap, model, args):
    brightness_values = []
    first_frame = None
    frames_read = 0

    print("\n[BOOTSTRAP] Scanning scene...")
    while frames_read < args.bootstrap_frames:
        ok, frame = cap.read()
        if not ok:
            break
        frame = rotate_frame(frame, args.rotate)
        if first_frame is None:
            first_frame = frame.copy()

        height, width = frame.shape[:2]
        roi = clamp_roi(parse_roi(args.roi), width, height)
        x1, y1, x2, y2 = roi
        crop = frame[y1:y2, x1:x2]
        if crop.size == 0:
            continue

        brightness_values.append(measure_brightness(crop))
        frames_read += 1

    if first_frame is None or not brightness_values:
        raise RuntimeError("Unable to bootstrap video stream.")

    height, width = first_frame.shape[:2]
    avg_brightness = float(np.mean(brightness_values))

    return SceneProfile(
        roi=clamp_roi(parse_roi(args.roi), width, height),
        exclude_roi=parse_roi(args.exclude_roi),
        brightness=avg_brightness,
        low_light=avg_brightness < args.low_light_threshold,
    )


# =========================================================
# Track Extraction & Counter Handling
# =========================================================

def extract_tracks_from_results(results, offset_x, offset_y, exclude_roi=None):
    boxes = results[0].boxes
    raw_tracks = []

    if boxes is None or len(boxes) == 0:
        return raw_tracks

    xyxy = boxes.xyxy.cpu().tolist()
    confidences = boxes.conf.cpu().tolist()
    classes = boxes.cls.cpu().tolist() if boxes.cls is not None else [0] * len(xyxy)
    track_ids = boxes.id.int().cpu().tolist() if boxes.id is not None else list(range(1, len(xyxy) + 1))

    for coords, confidence, cls_id, track_id in zip(xyxy, confidences, classes, track_ids):
        x1, y1, x2, y2 = [float(v) for v in coords]
        if exclude_roi is not None:
            ex1, ey1, ex2, ey2 = exclude_roi
            anchor_x = (x1 + x2) / 2.0 + offset_x
            anchor_y = y2 + offset_y
            if ex1 <= anchor_x <= ex2 and ey1 <= anchor_y <= ey2:
                continue

        raw_tracks.append(
            TrackProxy(
                local_id=int(track_id),
                bbox=(x1 + offset_x, y1 + offset_y, x2 + offset_x, y2 + offset_y),
                confidence=float(confidence),
                cls_id=int(cls_id),
            )
        )

    return [t for t in raw_tracks if not is_likely_reflection_or_duplicate(t, raw_tracks)]


def process_entrance_counter(tracks, identity_manager, entrance_spot, unique_visitors, zone_entry_times, track_origins, current_time, dwell_threshold=10.0):
    if entrance_spot is None:
        return

    dx1, dy1, dx2, dy2 = entrance_spot

    for track in tracks:
        if track.cls_id != 0:
            continue

        stable_id = identity_manager.stable_id_for_local(track.local_id)
        if stable_id is None:
            continue

        cx, cy = bbox_center(track.bbox)
        
        # 1. DIRECTION FILTER: Record where this person first appeared on camera
        if stable_id not in track_origins:
            track_origins[stable_id] = cy

        # 2. DWELL TIME FILTER: Check if they are standing inside the designated spot
        if dx1 <= cx <= dx2 and dy1 <= cy <= dy2:
            if stable_id not in zone_entry_times:
                zone_entry_times[stable_id] = current_time
            else:
                time_in_zone = current_time - zone_entry_times[stable_id]
                
                if time_in_zone >= dwell_threshold and stable_id not in unique_visitors:
                    # Require them to have moved at least 30 pixels downward to count as "Entering"
                    is_moving_inward = cy > (track_origins[stable_id] + 30)
                    
                    if is_moving_inward:
                        unique_visitors.add(stable_id)
                        print(f"[ENTRANCE FOOTFALL] Counted {stable_id} (Dwell: {time_in_zone:.1f}s, Direction: Inward)")
                    else:
                        pass 
        else:
            if stable_id in zone_entry_times and stable_id not in unique_visitors:
                del zone_entry_times[stable_id]


def draw(frame, tracks, identity_manager, roi, exclude_roi, designated_spot, brightness, class_names, unique_visitors):
    x1, y1, x2, y2 = roi
    cv2.rectangle(frame, (x1, y1), (x2, y2), (255, 255, 0), 2)

    if exclude_roi:
        ex1, ey1, ex2, ey2 = exclude_roi
        cv2.rectangle(frame, (ex1, ey1), (ex2, ey2), (0, 0, 255), 2)

    if designated_spot:
        dx1, dy1, dx2, dy2 = designated_spot
        cv2.rectangle(frame, (dx1, dy1), (dx2, dy2), (0, 255, 255), 2)
        cv2.putText(frame, "FRONT DOOR ENTRY", (dx1 + 5, max(20, dy1 - 7)), cv2.FONT_HERSHEY_SIMPLEX, 0.5, (0, 255, 255), 2)

    for track in tracks:
        bx1, by1, bx2, by2 = [int(v) for v in track.bbox]
        stable_id = identity_manager.stable_id_for_local(track.local_id)
        obj_name = class_names.get(track.cls_id, "Unknown").title()

        if stable_id is None:
            color = (0, 255, 255)
            label = f"WARMING UP ({obj_name})"
        else:
            if track.cls_id == 0:
                color = (0, 255, 0)
            else:
                b = (track.cls_id * 100) % 200 + 55
                g = (track.cls_id * 150) % 200 + 55
                r = (track.cls_id * 200) % 200 + 55
                color = (b, g, r) 
            label = f"{stable_id} ({obj_name})"

        cv2.rectangle(frame, (bx1, by1), (bx2, by2), color, 2)
        cv2.putText(frame, label, (bx1, max(20, by1 - 7)), cv2.FONT_HERSHEY_SIMPLEX, 0.55, color, 2)

    cv2.putText(frame, f"Brightness {brightness:.1f} | Total Visitors: {len(unique_visitors)}", (15, 30), cv2.FONT_HERSHEY_SIMPLEX, 0.58, (255, 255, 0), 2)
    return frame


# =========================================================
# Main Execution Loop
# =========================================================

def main():
    args = parse_args()
    model = YOLO(args.model)
    cap = cv2.VideoCapture(args.video)

    if not cap.isOpened():
        raise RuntimeError(f"Cannot open video: {args.video}")

    source_fps = cap.get(cv2.CAP_PROP_FPS)
    if source_fps <= 0 or source_fps > 240:
        source_fps = 25.0

    scene = bootstrap_scene(cap, model, args)
    cap.set(cv2.CAP_PROP_POS_FRAMES, 0)

    identity_manager = StableIdentityManager(
        prefix=args.id_prefix,
        recovery_seconds=args.recovery_seconds,
        recovery_distance=args.recovery_distance,
        min_confirmation_hits=args.min_confirmation_hits,
    )

    designated_spot = parse_roi(args.spot)
    unique_visitors = set()      
    reported_visitors = set()    # Customers we have ALREADY sent to MQTT
    zone_entry_times = {}        # Timers for dwell tracking
    track_origins = {}

    # Initialize MQTT Manager for background telemetry pushing
    mqtt_mgr = MQTTManager(broker=args.mqtt_broker, port=args.mqtt_port)
    mqtt_mgr.connect()

    last_batch_time = time.time()
    batch_interval = args.batch_interval

    frame_number = 0
    frame_interval = 1.0 / source_fps
    next_frame_time = time.time() + frame_interval
    tracks = []

    current_day = time.localtime().tm_mday
    
    print("\n[SYSTEM] Modular traffic estimation service running. Press Ctrl+C to stop.")

    try:
        while True:
            now_day = time.localtime().tm_mday
            if now_day != current_day:
                print("\n[SYSTEM] Midnight reached. Purging tracking memory to free RAM...")
                unique_visitors.clear()
                reported_visitors.clear()
                zone_entry_times.clear()
                track_origins.clear()
                
                # Delete closed identities from tracker dict to prevent infinite memory leak
                identity_manager.identities = {
                    k: v for k, v in identity_manager.identities.items() 
                    if v.state != "CLOSED"
                }
                current_day = now_day

            # --- Frame Pacing ---
            now_time = time.time()
            if now_time < next_frame_time:
                time.sleep(next_frame_time - now_time)
            next_frame_time = time.time() + frame_interval

            # --- Video Capture ---
            ok, frame = cap.read()
            if not ok:
                break

            frame_number += 1
            frame = rotate_frame(frame, args.rotate)

            x1, y1, x2, y2 = scene.roi
            crop = frame[y1:y2, x1:x2]
            if crop.size == 0:
                continue

            brightness = measure_brightness(crop)
            low_light = brightness < args.low_light_threshold

            if frame_number % args.skip_rate == 0:
                inference_frame = enhance_low_light(crop) if low_light else crop
                device = "cuda" if torch.cuda.is_available() else "cpu"
                with torch.inference_mode():
                    results = model.track(
                        inference_frame, conf=args.conf,
                        imgsz=args.imgsz, tracker=args.tracker, persist=True, verbose=False, device=device
                    )
                    tracks = extract_tracks_from_results(results, offset_x=x1, offset_y=y1, exclude_roi=scene.exclude_roi)

            current_timestamp = frame_number / source_fps
            identity_manager.update(tracks, current_timestamp)
            
            # --- Updated Dwell & Direction Call ---
            process_entrance_counter(
                tracks, identity_manager, designated_spot, 
                unique_visitors, zone_entry_times, track_origins, 
                current_timestamp, dwell_threshold=2.0
            )
    except KeyboardInterrupt:
        print("\n[SYSTEM] Stopped by user.")
    finally:
        print("[SYSTEM] Cleaning up resources...")
        mqtt_mgr.stop()
        cap.release()
        cv2.destroyAllWindows()


if __name__ == "__main__":
    main()