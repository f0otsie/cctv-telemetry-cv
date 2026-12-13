import json
import queue
import threading
import paho.mqtt.client as mqtt

class MQTTManager:
    def __init__(self, broker="localhost", port=1883, topic="peoplecounter/v1/device/+/event"):
        self.broker = broker
        self.port = port
        self.topic = topic
        self.queue = queue.Queue()
        self.is_running = True

        self.client = mqtt.Client()
        self.client.on_connect = self._on_connect
        self.client.on_disconnect = self._on_disconnect

        self.worker_thread = threading.Thread(target=self._publish_worker, daemon=True)
        self.worker_thread.start()

    def _on_connect(self, client, userdata, flags, rc):
        if rc == 0:
            print("[MQTT] Connected to broker successfully.")
        else:
            print(f"[MQTT] Connection failed with code {rc}")

    def _on_disconnect(self, client, userdata, rc):
        print("[MQTT] Disconnected from broker. Reconnecting...")

    def connect(self):
        try:
            self.client.connect(self.broker, self.port, keepalive=60)
            self.client.loop_start()
        except Exception as e:
            print(f"[MQTT] Connection error: {e}")

    def publish_batch(self, payload_dict):
        """Push batch estimation metrics to the background queue instantly."""
        self.queue.put(payload_dict)

    def _publish_worker(self):
        while self.is_running:
            try:
                payload = self.queue.get(timeout=1.0)
                self.client.publish(self.topic, json.dumps(payload), qos=1)
                self.queue.task_done()
            except queue.Empty:
                continue
            except Exception as e:
                print(f"[MQTT] Publish error: {e}")

    def stop(self):
        self.is_running = False
        self.client.loop_stop()
        self.client.disconnect()