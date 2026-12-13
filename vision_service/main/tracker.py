import json
from dataclasses import dataclass
from typing import Tuple, Optional
from pathlib import Path
from .utils import center_distance, bbox_iou, size_similarity


@dataclass
class TrackProxy:
    local_id: int
    bbox: tuple [float, float, float, float]
    confidence: float
    cls_id: int = 0


@dataclass
class StableIdentity:
    stable_id: str
    local_id: int
    bbox: tuple [float, float, float, float]
    state: str
    last_seen: float
    lost_since: float = None
    pending_frames: int = 0


@dataclass
class TentativeTrack:
    local_id: int
    hit_count: int
    last_seen: float
    bbox: tuple [float, float, float, float]


class StableIdentityManager:
    def __init__(self, prefix, recovery_seconds, recovery_distance, min_confirmation_hits):
        self.prefix = prefix
        self.recovery_seconds = recovery_seconds
        self.recovery_distance = recovery_distance
        self.min_confirmation_hits = min_confirmation_hits

        self.identities = {}
        self.local_to_stable = {}
        self.tentative_tracks = {}

        self.state_file = (
            Path(__file__).resolve().parent.parent.parent
            / "data"
            / "person_identity_state.json"
        )
        self.state_file.parent.mkdir(parents=True, exist_ok=True)
        self.next_sequence = self.load_sequence()

    def load_sequence(self):
        if not self.state_file.exists():
            return 1
        try:
            data = json.loads(self.state_file.read_text())
            return int(data.get("next_sequence", 1))
        except Exception:
            return 1

    def save_sequence(self):
        try:
            self.state_file.write_text(
                json.dumps({"next_sequence": self.next_sequence}, indent=2)
            )
        except Exception as e:
            print(f"[WARNING] Failed to save sequence state: {e}")

    def create_stable_id(self):
        stable_id = f"{self.prefix}{self.next_sequence:06d}"
        self.next_sequence += 1
        self.save_sequence()
        return stable_id

    def recovery_score(self, identity, track):
        distance = center_distance(identity.bbox, track.bbox)
        if distance > self.recovery_distance:
            return None

        distance_score = max(0.0, 1.0 - (distance / self.recovery_distance))
        size_score = size_similarity(identity.bbox, track.bbox)
        iou_score = bbox_iou(identity.bbox, track.bbox)

        return distance_score * 0.55 + size_score * 0.30 + iou_score * 0.15

    def attach(self, track, now):
        if track.local_id in self.local_to_stable:
            return self.local_to_stable[track.local_id]

        candidates = []
        for stable_id, identity in self.identities.items():
            if identity.state not in ["LOST", "VERIFYING"]:
                continue
            if identity.lost_since is None and identity.state == "LOST":
                continue
            if identity.lost_since is not None and now - identity.lost_since > self.recovery_seconds:
                continue

            score = self.recovery_score(identity, track)
            if score is None or score < 0.25:
                continue

            candidates.append((score, stable_id))

        if candidates:
            candidates.sort(reverse=True, key=lambda item: item[0])
            score, stable_id = candidates[0]
            identity = self.identities[stable_id]

            identity.pending_frames = getattr(identity, "pending_frames", 0) + 1
            if identity.pending_frames < 2:
                identity.state = "VERIFYING"
                return None

            old_local_id = identity.local_id
            self.local_to_stable.pop(old_local_id, None)

            identity.local_id = track.local_id
            identity.bbox = track.bbox
            identity.state = "ACTIVE"
            identity.last_seen = now
            identity.lost_since = None
            identity.pending_frames = 0

            self.local_to_stable[track.local_id] = stable_id
            self.tentative_tracks.pop(track.local_id, None)
            return stable_id

        if track.local_id not in self.tentative_tracks:
            self.tentative_tracks[track.local_id] = TentativeTrack(
                local_id=track.local_id,
                hit_count=1,
                last_seen=now,
                bbox=track.bbox,
            )
            return None

        tentative = self.tentative_tracks[track.local_id]
        tentative.hit_count += 1
        tentative.last_seen = now
        tentative.bbox = track.bbox

        if tentative.hit_count >= self.min_confirmation_hits:
            self.tentative_tracks.pop(track.local_id, None)
            stable_id = self.create_stable_id()
            self.identities[stable_id] = StableIdentity(
                stable_id=stable_id,
                local_id=track.local_id,
                bbox=track.bbox,
                state="ACTIVE",
                last_seen=now,
            )
            self.local_to_stable[track.local_id] = stable_id
            print(f"[ABSENSI REGISTRATION] New stable ID locked: {stable_id} (local={track.local_id})")
            return stable_id

        return None

    def update(self, tracks, now):
        live_local_ids = {track.local_id for track in tracks}

        for track in tracks:
            self.attach(track, now)

        stale_tentatives = [
            lid for lid, tent in self.tentative_tracks.items()
            if now - tent.last_seen > 1.5
        ]
        for lid in stale_tentatives:
            self.tentative_tracks.pop(lid, None)

        for local_id, stable_id in list(self.local_to_stable.items()):
            if local_id in live_local_ids:
                continue

            identity = self.identities[stable_id]
            if identity.state == "ACTIVE":
                identity.state = "LOST"
                identity.lost_since = now

        for identity in self.identities.values():
            if identity.state not in ["LOST", "VERIFYING"]:
                continue
            if identity.lost_since is None:
                continue
            if now - identity.lost_since > self.recovery_seconds:
                identity.state = "CLOSED"

    def stable_id_for_local(self, local_id):
        return self.local_to_stable.get(local_id)