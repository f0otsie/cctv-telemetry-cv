import math
import cv2
import numpy as np


# =========================================================
# Rotation & ROI Parsing
# =========================================================

def rotate_frame(frame, rotation):
    if rotation == "90cw":
        return cv2.rotate(frame, cv2.ROTATE_90_CLOCKWISE)
    if rotation == "90ccw":
        return cv2.rotate(frame, cv2.ROTATE_90_COUNTERCLOCKWISE)
    if rotation == "180":
        return cv2.rotate(frame, cv2.ROTATE_180)
    return frame


def parse_roi(value):
    if value is None:
        return None
    parts = [int(x.strip()) for x in value.split(",")]
    if len(parts) != 4:
        raise ValueError("Coordinates must be formatted as x1,y1,x2,y2")
    return tuple(parts)


def clamp_roi(roi, width, height):
    if roi is None:
        return (0, 0, width, height)
    x1, y1, x2, y2 = roi
    x1 = max(0, min(x1, width))
    x2 = max(0, min(x2, width))
    y1 = max(0, min(y1, height))
    y2 = max(0, min(y2, height))
    if x2 <= x1 or y2 <= y1:
        raise ValueError("Invalid ROI dimensions")
    return (x1, y1, x2, y2)


# =========================================================
# Lighting
# =========================================================

CLAHE = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))


def measure_brightness(frame):
    gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
    return float(gray.mean())


def enhance_low_light(frame):
    lab = cv2.cvtColor(frame, cv2.COLOR_BGR2LAB)
    l, a, b = cv2.split(lab)
    l = CLAHE.apply(l)
    enhanced = cv2.merge((l, a, b))
    return cv2.cvtColor(enhanced, cv2.COLOR_LAB2BGR)


# =========================================================
# Geometry & Reflection / Duplicate Filtering
# =========================================================

def bbox_center(box):
    x1, y1, x2, y2 = box
    return ((x1 + x2) / 2.0, (y1 + y2) / 2.0)


def bbox_size(box):
    x1, y1, x2, y2 = box
    return (max(1.0, x2 - x1), max(1.0, y2 - y1))


def center_distance(a, b):
    ax, ay = bbox_center(a)
    bx, by = bbox_center(b)
    return math.hypot(ax - bx, ay - by)


def bbox_iou(a, b):
    ax1, ay1, ax2, ay2 = a
    bx1, by1, bx2, by2 = b

    ix1 = max(ax1, bx1)
    iy1 = max(ay1, by1)
    ix2 = min(ax2, bx2)
    iy2 = min(ay2, by2)

    iw = max(0.0, ix2 - ix1)
    ih = max(0.0, iy2 - iy1)
    intersection = iw * ih

    area_a = max(0.0, ax2 - ax1) * max(0.0, ay2 - ay1)
    area_b = max(0.0, bx2 - bx1) * max(0.0, by2 - by1)
    union = area_a + area_b - intersection

    if union <= 0:
        return 0.0
    return intersection / union


def size_similarity(a, b):
    aw, ah = bbox_size(a)
    bw, bh = bbox_size(b)
    width_score = min(aw, bw) / max(aw, bw)
    height_score = min(ah, bh) / max(ah, bh)
    return (width_score + height_score) / 2.0


def is_likely_reflection_or_duplicate(track, all_tracks):
    x1, y1, x2, y2 = track.bbox
    w, h = x2 - x1, y2 - y1
    aspect_ratio = h / max(1.0, w)
    
    if aspect_ratio < 0.4:
        return True

    for other in all_tracks:
        if other.local_id == track.local_id:
            continue

        ox1, oy1, ox2, oy2 = other.bbox
        o_w, o_h = ox2 - ox1, oy2 - oy1

        # High IoU duplicate box suppression
        if bbox_iou(track.bbox, other.bbox) > 0.4:
            if track.confidence < other.confidence:
                return True

        # Vertical reflection twin suppression
        vertical_alignment_diff = abs(y1 - oy1) + abs(y2 - oy2)
        height_ratio = min(h, o_h) / max(1.0, max(h, o_h))

        if vertical_alignment_diff < 35 and height_ratio > 0.80:
            if track.confidence < other.confidence:
                return True

    return False