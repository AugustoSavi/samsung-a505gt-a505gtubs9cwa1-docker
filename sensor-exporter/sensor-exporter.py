#!/data/data/com.termux/files/usr/bin/python
"""Expose Termux:API sensor readings in Prometheus text format.

This program must run as the normal Termux user, not through sudo and not in a
container: the Termux:API Android application authorizes calls for that user.
It has no third-party Python dependencies.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import shlex
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


def prometheus_label(value: str) -> str:
    """Escape a Prometheus label value."""
    return value.replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


class SensorStore:
    def __init__(
        self,
        command: list[str],
        inventory_command: list[str],
        battery_command: list[str],
        interval: float,
        timeout: float,
    ) -> None:
        self.command = command
        self.inventory_command = inventory_command
        self.battery_command = battery_command
        self.interval = interval
        self.timeout = timeout
        self.lock = threading.Lock()
        self.values: dict[tuple[str, int], float] = {}
        self.sensor_updates: dict[str, float] = {}
        self.available_sensors: set[str] = set()
        self.last_success = 0.0
        self.last_attempt = 0.0
        self.last_error = "not collected yet"
        self.collector_up = 0
        self.inventory_last_success = 0.0
        self.inventory_up = 0
        self.battery: dict[str, Any] = {}
        self.battery_last_success = 0.0
        self.battery_up = 0

    def refresh_inventory(self) -> None:
        """Read sensor names reported by Termux:API, including event sensors."""
        try:
            completed = subprocess.run(
                self.inventory_command,
                check=True,
                capture_output=True,
                text=True,
                timeout=self.timeout,
            )
            payload = json.loads(completed.stdout)
            sensors = payload.get("sensors") if isinstance(payload, dict) else None
            if not isinstance(sensors, list):
                raise ValueError("Termux:API inventory does not contain a sensors list")
            inventory = {sensor for sensor in sensors if isinstance(sensor, str)}
            if not inventory:
                raise ValueError("Termux:API returned an empty sensor inventory")
            with self.lock:
                self.available_sensors = inventory
                self.inventory_last_success = time.time()
                self.inventory_up = 1
        except (subprocess.SubprocessError, OSError, ValueError, json.JSONDecodeError):
            with self.lock:
                self.inventory_up = 0

    def collect_once(self) -> None:
        self.last_attempt = time.time()
        try:
            completed = subprocess.run(
                self.command,
                check=True,
                capture_output=True,
                text=True,
                timeout=self.timeout,
            )
            payload = json.loads(completed.stdout)
            if not isinstance(payload, dict):
                raise ValueError("Termux:API did not return a JSON object")

            now = time.time()
            current: dict[tuple[str, int], float] = {}
            updates: dict[str, float] = {}
            for sensor_name, data in payload.items():
                if not isinstance(sensor_name, str) or not isinstance(data, dict):
                    continue
                readings = data.get("values")
                if not isinstance(readings, list):
                    continue
                for index, reading in enumerate(readings):
                    if isinstance(reading, bool):
                        continue
                    try:
                        numeric = float(reading)
                    except (TypeError, ValueError):
                        continue
                    if math.isfinite(numeric):
                        current[(sensor_name, index)] = numeric
                        updates[sensor_name] = now

            if not current:
                raise ValueError("Termux:API returned no numeric sensor readings")

            with self.lock:
                # Keep only readings from the most recent complete collection.
                self.values = current
                self.sensor_updates = updates
                self.last_success = now
                self.last_error = ""
                self.collector_up = 1
        except (subprocess.SubprocessError, OSError, ValueError, json.JSONDecodeError) as error:
            with self.lock:
                self.last_error = str(error)
                self.collector_up = 0
        self.collect_battery()

    def collect_battery(self) -> None:
        """Read battery information provided by Termux:API, not SensorManager."""
        try:
            completed = subprocess.run(
                self.battery_command,
                check=True,
                capture_output=True,
                text=True,
                timeout=self.timeout,
            )
            payload = json.loads(completed.stdout)
            if not isinstance(payload, dict):
                raise ValueError("Termux:API battery status is not a JSON object")
            with self.lock:
                self.battery = payload
                self.battery_last_success = time.time()
                self.battery_up = 1
        except (subprocess.SubprocessError, OSError, ValueError, json.JSONDecodeError):
            with self.lock:
                self.battery_up = 0

    def run_forever(self) -> None:
        while True:
            started = time.monotonic()
            self.collect_once()
            remaining = self.interval - (time.monotonic() - started)
            if remaining > 0:
                time.sleep(remaining)

    def render(self) -> bytes:
        now = time.time()
        with self.lock:
            values = dict(self.values)
            sensor_updates = dict(self.sensor_updates)
            available_sensors = set(self.available_sensors)
            last_success = self.last_success
            last_attempt = self.last_attempt
            collector_up = self.collector_up
            inventory_last_success = self.inventory_last_success
            inventory_up = self.inventory_up
            battery = dict(self.battery)
            battery_last_success = self.battery_last_success
            battery_up = self.battery_up

        lines = [
            "# HELP android_sensor_value Raw numeric value returned by Termux:API.",
            "# TYPE android_sensor_value gauge",
        ]
        for (sensor, index), value in sorted(values.items()):
            lines.append(
                'android_sensor_value{sensor="%s",index="%d"} %s'
                % (prometheus_label(sensor), index, value)
            )

        lines.extend(
            [
                "# HELP android_sensor_available Sensors listed by the Android device (1=yes).",
                "# TYPE android_sensor_available gauge",
            ]
        )
        for sensor in sorted(available_sensors):
            lines.append('android_sensor_available{sensor="%s"} 1' % prometheus_label(sensor))

        lines.extend(
            [
                "# HELP android_sensor_reporting Whether a listed sensor returned numeric values in the latest collection (1=yes).",
                "# TYPE android_sensor_reporting gauge",
            ]
        )
        for sensor in sorted(available_sensors | set(sensor_updates)):
            lines.append(
                'android_sensor_reporting{sensor="%s"} %d'
                % (prometheus_label(sensor), int(sensor in sensor_updates))
            )

        lines.extend(
            [
                "# HELP android_sensor_last_update_timestamp_seconds Unix timestamp of the latest reading for a sensor.",
                "# TYPE android_sensor_last_update_timestamp_seconds gauge",
            ]
        )
        for sensor, timestamp in sorted(sensor_updates.items()):
            lines.append(
                'android_sensor_last_update_timestamp_seconds{sensor="%s"} %s'
                % (prometheus_label(sensor), timestamp)
            )

        lines.extend(
            [
                "# HELP android_battery_raw_value Raw numeric values returned by termux-battery-status.",
                "# TYPE android_battery_raw_value gauge",
            ]
        )
        for field, value in sorted(battery.items()):
            if isinstance(value, bool):
                numeric = int(value)
            else:
                try:
                    numeric = float(value)
                except (TypeError, ValueError):
                    continue
            if math.isfinite(numeric):
                lines.append(
                    'android_battery_raw_value{field="%s"} %s'
                    % (prometheus_label(field), numeric)
                )

        # Termux:API reports mV, microamps and microamp-hours for these fields.
        converted_metrics = {
            "percentage": ("android_battery_percentage", 1.0, "Battery charge level in percent."),
            "temperature": ("android_battery_temperature_celsius", 1.0, "Battery temperature in degrees Celsius."),
            "voltage": ("android_battery_voltage_volts", 1e-3, "Battery voltage in volts."),
            "current": ("android_battery_current_amperes", 1e-6, "Instantaneous battery current in amperes."),
            "current_average": ("android_battery_current_average_amperes", 1e-6, "Average battery current in amperes."),
            "charge_counter": ("android_battery_charge_counter_ampere_hours", 1e-6, "Battery charge counter in ampere-hours."),
        }
        for field, (metric, scale, help_text) in converted_metrics.items():
            value = battery.get(field)
            if isinstance(value, bool):
                continue
            try:
                numeric = float(value)
            except (TypeError, ValueError):
                continue
            if math.isfinite(numeric):
                lines.extend(
                    [
                        f"# HELP {metric} {help_text}",
                        f"# TYPE {metric} gauge",
                        f"{metric} {numeric * scale}",
                    ]
                )

        if isinstance(battery.get("present"), bool):
            lines.extend(
                [
                    "# HELP android_battery_present Whether Android reports a battery present (1=yes).",
                    "# TYPE android_battery_present gauge",
                    f"android_battery_present {int(battery['present'])}",
                ]
            )

        lines.extend(
            [
                "# HELP android_battery_state Current categorical battery state reported by Android.",
                "# TYPE android_battery_state gauge",
            ]
        )
        for field in ("status", "health", "plugged"):
            value = battery.get(field)
            if isinstance(value, str):
                lines.append(
                    'android_battery_state{field="%s",value="%s"} 1'
                    % (field, prometheus_label(value))
                )

        age = now - last_success if last_success else float("nan")
        lines.extend(
            [
                "# HELP android_sensor_collector_up Whether the most recent Termux:API collection succeeded (1=yes).",
                "# TYPE android_sensor_collector_up gauge",
                f"android_sensor_collector_up {collector_up}",
                "# HELP android_sensor_collection_age_seconds Age of the newest complete sensor collection.",
                "# TYPE android_sensor_collection_age_seconds gauge",
                f"android_sensor_collection_age_seconds {age}",
                "# HELP android_sensor_last_attempt_timestamp_seconds Unix timestamp of the latest collection attempt.",
                "# TYPE android_sensor_last_attempt_timestamp_seconds gauge",
                f"android_sensor_last_attempt_timestamp_seconds {last_attempt}",
                "# HELP android_sensor_inventory_up Whether the Termux:API sensor inventory was read successfully (1=yes).",
                "# TYPE android_sensor_inventory_up gauge",
                f"android_sensor_inventory_up {inventory_up}",
                "# HELP android_sensor_inventory_timestamp_seconds Unix timestamp of the latest successful sensor inventory read.",
                "# TYPE android_sensor_inventory_timestamp_seconds gauge",
                f"android_sensor_inventory_timestamp_seconds {inventory_last_success}",
                "# HELP android_battery_collector_up Whether the latest termux-battery-status call succeeded (1=yes).",
                "# TYPE android_battery_collector_up gauge",
                f"android_battery_collector_up {battery_up}",
                "# HELP android_battery_last_update_timestamp_seconds Unix timestamp of the latest successful battery read.",
                "# TYPE android_battery_last_update_timestamp_seconds gauge",
                f"android_battery_last_update_timestamp_seconds {battery_last_success}",
                "",
            ]
        )
        return "\n".join(lines).encode("utf-8")


def handler_for(store: SensorStore) -> type[BaseHTTPRequestHandler]:
    class MetricsHandler(BaseHTTPRequestHandler):
        def do_GET(self) -> None:  # noqa: N802 - required by BaseHTTPRequestHandler
            if self.path not in ("/metrics", "/metrics?"):
                self.send_error(404, "Use /metrics")
                return
            body = store.render()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, _format: str, *_args: Any) -> None:
            # Prometheus scrapes are expected; do not fill the Termux log with them.
            return

    return MetricsHandler


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default=os.getenv("SENSOR_EXPORTER_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.getenv("SENSOR_EXPORTER_PORT", "9101")))
    parser.add_argument("--interval", type=float, default=float(os.getenv("SENSOR_EXPORTER_INTERVAL", "5")))
    parser.add_argument("--timeout", type=float, default=float(os.getenv("SENSOR_EXPORTER_TIMEOUT", "20")))
    parser.add_argument(
        "--command",
        default=os.getenv("SENSOR_EXPORTER_COMMAND", "termux-sensor -a -n 1"),
        help="sensor command; defaults to 'termux-sensor -a -n 1'",
    )
    parser.add_argument(
        "--inventory-command",
        default=os.getenv("SENSOR_EXPORTER_INVENTORY_COMMAND", "termux-sensor -l"),
        help="sensor inventory command; defaults to 'termux-sensor -l'",
    )
    parser.add_argument(
        "--battery-command",
        default=os.getenv("SENSOR_EXPORTER_BATTERY_COMMAND", "termux-battery-status"),
        help="battery command; defaults to 'termux-battery-status'",
    )
    args = parser.parse_args()
    if args.interval <= 0 or args.timeout <= 0:
        parser.error("--interval and --timeout must be positive")

    store = SensorStore(
        shlex.split(args.command),
        shlex.split(args.inventory_command),
        shlex.split(args.battery_command),
        args.interval,
        args.timeout,
    )
    store.refresh_inventory()
    thread = threading.Thread(target=store.run_forever, name="sensor-collector", daemon=True)
    thread.start()
    server = ThreadingHTTPServer((args.host, args.port), handler_for(store))
    print(f"sensor exporter listening at http://{args.host}:{args.port}/metrics", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
