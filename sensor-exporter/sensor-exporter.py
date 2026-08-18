#!/data/data/com.termux/files/usr/bin/python
"""Expose Termux:API sensor readings in Prometheus text format.

This program must run as the normal Termux user, not through sudo and not in a
container: the Termux:API Android application authorizes calls for that user.
It has no third-party Python dependencies.
"""

from __future__ import annotations

import argparse
import calendar
import glob
import json
import math
import os
import platform
import re
import shlex
import subprocess
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.error import URLError
from urllib.request import Request, urlopen


def prometheus_label(value: str) -> str:
    """Escape a Prometheus label value."""
    return value.replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


_BYTE_UNITS = {
    "b": 1,
    "kb": 1_000,
    "mb": 1_000_000,
    "gb": 1_000_000_000,
    "tb": 1_000_000_000_000,
    "kib": 1024,
    "mib": 1024**2,
    "gib": 1024**3,
    "tib": 1024**4,
}
_PSEUDO_FILESYSTEMS = {
    "autofs", "bpf", "cgroup", "cgroup2", "configfs", "debugfs", "devpts",
    "devtmpfs", "fusectl", "mqueue", "nsfs", "overlay", "proc", "pstore",
    "ramfs", "securityfs", "squashfs", "sysfs", "tmpfs", "tracefs",
}


def read_text(path: str) -> str:
    """Read a small Linux pseudo-file, returning an empty string when unavailable."""
    try:
        with open(path, encoding="utf-8", errors="replace") as file:
            return file.read()
    except OSError:
        return ""


def parse_number(value: str) -> float | None:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number if math.isfinite(number) else None


def parse_human_bytes(value: str) -> float | None:
    """Parse Docker CLI quantities such as 12.4MiB, accepting SI and IEC units."""
    match = re.match(r"^\s*([0-9]+(?:\.[0-9]+)?)\s*([kmgt]?i?b)?\s*$", value, re.I)
    if not match:
        return None
    number = float(match.group(1))
    unit = (match.group(2) or "b").lower()
    return number * _BYTE_UNITS.get(unit, 1)


def docker_pair(value: str) -> tuple[float | None, float | None]:
    parts = value.split("/")
    if len(parts) != 2:
        return None, None
    return parse_human_bytes(parts[0].strip()), parse_human_bytes(parts[1].strip())


class SensorStore:
    def __init__(
        self,
        command: list[str],
        inventory_command: list[str],
        battery_command: list[str],
        interval: float,
        timeout: float,
        docker_command: list[str] | None,
        service_urls: dict[str, str],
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
        self.docker_command = docker_command
        self.service_urls = service_urls
        self.previous_cpu_times: dict[str, dict[str, int]] = {}
        self.previous_diskstats: dict[str, dict[str, int]] = {}
        self.host: dict[str, Any] = {}
        self.host_last_success = 0.0
        self.host_up = 0
        self.docker: dict[str, Any] = {}
        self.docker_last_success = 0.0
        self.docker_up = 0
        self.services: dict[str, dict[str, float]] = {}
        self.services_last_success = 0.0
        self.host_info = self.read_host_info()

    def read_host_info(self) -> dict[str, str]:
        """Static identity labels. getprop is optional on non-Android Linux hosts."""
        model = platform.machine() or "unknown"
        try:
            completed = subprocess.run(
                ["getprop", "ro.product.model"], capture_output=True, text=True, timeout=2
            )
            if completed.returncode == 0 and completed.stdout.strip():
                model = completed.stdout.strip()
        except (OSError, subprocess.SubprocessError):
            pass
        uname = platform.uname()
        return {
            "hostname": uname.node or "unknown",
            "kernel": uname.release or "unknown",
            "machine": uname.machine or "unknown",
            "model": model,
            "system": uname.system or "Linux",
        }

    @staticmethod
    def read_cpu_times() -> dict[str, dict[str, int]]:
        results: dict[str, dict[str, int]] = {}
        for line in read_text("/proc/stat").splitlines():
            fields = line.split()
            if not fields or not re.fullmatch(r"cpu(?:[0-9]+)?", fields[0]):
                continue
            values = [int(value) for value in fields[1:] if value.isdigit()]
            if not values:
                continue
            modes = ("user", "nice", "system", "idle", "iowait", "irq", "softirq", "steal")
            results[fields[0][3:] or "all"] = {
                mode: values[index] if index < len(values) else 0
                for index, mode in enumerate(modes)
            }
        return results

    @staticmethod
    def read_memory() -> dict[str, float]:
        raw: dict[str, float] = {}
        for line in read_text("/proc/meminfo").splitlines():
            match = re.match(r"^(\w+):\s+(\d+)\s*(kB)?", line)
            if match:
                raw[match.group(1)] = float(match.group(2)) * (1024 if match.group(3) else 1)
        total = raw.get("MemTotal", 0.0)
        available = raw.get("MemAvailable", raw.get("MemFree", 0.0))
        cached = raw.get("Cached", 0.0) + raw.get("SReclaimable", 0.0) - raw.get("Shmem", 0.0)
        return {
            "total": total,
            "available": available,
            "used": max(total - available, 0.0),
            "buffers": raw.get("Buffers", 0.0),
            "cached": max(cached, 0.0),
            "swap_total": raw.get("SwapTotal", 0.0),
            "swap_free": raw.get("SwapFree", 0.0),
            "swap_used": max(raw.get("SwapTotal", 0.0) - raw.get("SwapFree", 0.0), 0.0),
        }

    @staticmethod
    def read_psi() -> dict[tuple[str, str, str], float]:
        values: dict[tuple[str, str, str], float] = {}
        for line in read_text("/proc/pressure/memory").splitlines():
            parts = line.split()
            if not parts:
                continue
            stall = parts[0]
            for item in parts[1:]:
                if "=" not in item:
                    continue
                name, raw = item.split("=", 1)
                number = parse_number(raw)
                if number is None:
                    continue
                # Kernel PSI total is reported in microseconds.
                values[(stall, "seconds_total" if name == "total" else "avg", name)] = (
                    number / 1_000_000 if name == "total" else number
                )
        return values

    @staticmethod
    def read_filesystems() -> list[dict[str, Any]]:
        filesystems: list[dict[str, Any]] = []
        seen: set[tuple[str, str]] = set()
        for line in read_text("/proc/mounts").splitlines():
            fields = line.split()
            if len(fields) < 3:
                continue
            device, mountpoint, fstype = fields[:3]
            mountpoint = mountpoint.replace("\\040", " ").replace("\\011", "\t")
            key = (device, mountpoint)
            if key in seen or fstype in _PSEUDO_FILESYSTEMS:
                continue
            seen.add(key)
            try:
                stat = os.statvfs(mountpoint)
            except OSError:
                continue
            block_size = stat.f_frsize or stat.f_bsize
            total = stat.f_blocks * block_size
            free = stat.f_bfree * block_size
            available = stat.f_bavail * block_size
            filesystems.append({
                "device": device, "mountpoint": mountpoint, "fstype": fstype,
                "total": total, "free": free, "available": available,
                "used": max(total - free, 0),
            })
        return filesystems

    @staticmethod
    def read_diskstats() -> dict[str, dict[str, int]]:
        disks: dict[str, dict[str, int]] = {}
        for line in read_text("/proc/diskstats").splitlines():
            fields = line.split()
            if len(fields) < 14:
                continue
            try:
                disks[fields[2]] = {
                    "read_ops": int(fields[3]), "read_bytes": int(fields[5]) * 512,
                    "write_ops": int(fields[7]), "write_bytes": int(fields[9]) * 512,
                    "io_time_ms": int(fields[12]), "weighted_io_time_ms": int(fields[13]),
                }
            except ValueError:
                continue
        return disks

    @staticmethod
    def read_network() -> dict[str, dict[str, int]]:
        interfaces: dict[str, dict[str, int]] = {}
        for line in read_text("/proc/net/dev").splitlines()[2:]:
            if ":" not in line:
                continue
            name, raw = line.split(":", 1)
            values = raw.split()
            if len(values) < 16:
                continue
            try:
                interfaces[name.strip()] = {
                    "receive_bytes": int(values[0]), "receive_packets": int(values[1]),
                    "receive_errors": int(values[2]), "receive_dropped": int(values[3]),
                    "transmit_bytes": int(values[8]), "transmit_packets": int(values[9]),
                    "transmit_errors": int(values[10]), "transmit_dropped": int(values[11]),
                }
            except ValueError:
                continue
        return interfaces

    @staticmethod
    def read_processes() -> dict[str, int]:
        counts = {"total": 0, "running": 0, "sleeping": 0, "zombie": 0}
        try:
            entries = os.listdir("/proc")
        except OSError:
            return counts
        for pid in entries:
            if not pid.isdigit():
                continue
            # The command may contain spaces and parentheses; state is after the final ')'.
            stat = read_text(f"/proc/{pid}/stat")
            end = stat.rfind(")")
            if end < 0 or len(stat) <= end + 2:
                continue
            counts["total"] += 1
            state = stat[end + 2]
            if state == "R":
                counts["running"] += 1
            elif state == "Z":
                counts["zombie"] += 1
            elif state in {"S", "D", "I"}:
                counts["sleeping"] += 1
        return counts

    def collect_host(self) -> None:
        """Collect Linux/Android host metrics. Missing optional /sys files are harmless."""
        try:
            current_cpu = self.read_cpu_times()
            cpu_percent: dict[tuple[str, str], float] = {}
            for cpu, times in current_cpu.items():
                previous = self.previous_cpu_times.get(cpu)
                if previous:
                    delta = {mode: max(times[mode] - previous.get(mode, 0), 0) for mode in times}
                    total = sum(delta.values())
                    if total:
                        for mode, value in delta.items():
                            cpu_percent[(cpu, mode)] = value * 100 / total
                        cpu_percent[(cpu, "usage")] = (total - delta["idle"] - delta["iowait"]) * 100 / total
            self.previous_cpu_times = current_cpu

            disks = self.read_diskstats()
            disk_latency: dict[str, float] = {}
            for device, values in disks.items():
                previous = self.previous_diskstats.get(device)
                if previous:
                    operations = (values["read_ops"] - previous["read_ops"]) + (values["write_ops"] - previous["write_ops"])
                    weighted_time = values["weighted_io_time_ms"] - previous["weighted_io_time_ms"]
                    if operations > 0 and weighted_time >= 0:
                        disk_latency[device] = weighted_time / operations / 1000
            self.previous_diskstats = disks

            frequencies: dict[tuple[str, str], float] = {}
            for path in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/*_freq"):
                match = re.search(r"/cpu([0-9]+)/cpufreq/(.+)_freq$", path)
                number = parse_number(read_text(path).strip())
                if match and number is not None:
                    frequencies[(f"cpu{match.group(1)}", match.group(2))] = number * 1000

            temperatures: list[tuple[str, str, float]] = []
            for path in glob.glob("/sys/class/thermal/thermal_zone*/temp"):
                zone = os.path.basename(os.path.dirname(path))
                value = parse_number(read_text(path).strip())
                if value is None:
                    continue
                zone_type = read_text(os.path.join(os.path.dirname(path), "type")).strip() or zone
                temperatures.append((zone, zone_type, value / 1000 if abs(value) > 200 else value))

            throttles: list[tuple[str, str, float]] = []
            for path in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/thermal_throttle/*_throttle_count"):
                match = re.search(r"/cpu([0-9]+)/thermal_throttle/(.+)$", path)
                value = parse_number(read_text(path).strip())
                if match and value is not None:
                    throttles.append((f"cpu{match.group(1)}", match.group(2), value))

            load = read_text("/proc/loadavg").split()
            load_values = {period: float(load[index]) for index, period in enumerate(("1m", "5m", "15m")) if len(load) > index}
            uptime_values = read_text("/proc/uptime").split()
            tcp_established = 0
            for path in ("/proc/net/tcp", "/proc/net/tcp6"):
                tcp_established += sum(1 for line in read_text(path).splitlines()[1:] if len(line.split()) > 3 and line.split()[3] == "01")
            host = {
                "cpu_percent": cpu_percent, "frequencies": frequencies, "temperatures": temperatures,
                "throttles": throttles, "load": load_values, "memory": self.read_memory(),
                "psi": self.read_psi(), "filesystems": self.read_filesystems(), "disks": disks,
                "disk_latency": disk_latency,
                "network": self.read_network(), "processes": self.read_processes(),
                "uptime": parse_number(uptime_values[0]) if uptime_values else None,
                "tcp_established": tcp_established,
            }
            with self.lock:
                self.host = host
                self.host_last_success = time.time()
                self.host_up = 1
        except (OSError, ValueError, IndexError):
            with self.lock:
                self.host_up = 0

    def collect_docker(self) -> None:
        if not self.docker_command:
            return
        try:
            ps = subprocess.run(
                self.docker_command + ["ps", "-a", "--format", "{{json .}}"], check=True,
                capture_output=True, text=True, timeout=self.timeout,
            )
            containers = [json.loads(line) for line in ps.stdout.splitlines() if line.strip()]
            stats = subprocess.run(
                self.docker_command + ["stats", "--no-stream", "--format", "{{json .}}"], check=True,
                capture_output=True, text=True, timeout=self.timeout,
            )
            statistics = {item.get("ID", ""): item for item in (json.loads(line) for line in stats.stdout.splitlines() if line.strip())}
            ids = [item.get("ID", "") for item in containers if item.get("ID")]
            inspections: dict[str, Any] = {}
            if ids:
                inspect = subprocess.run(
                    self.docker_command + ["inspect"] + ids, check=True, capture_output=True,
                    text=True, timeout=self.timeout,
                )
                inspections = {item.get("Id", ""): item for item in json.loads(inspect.stdout)}
            with self.lock:
                self.docker = {"containers": containers, "statistics": statistics, "inspections": inspections}
                self.docker_last_success = time.time()
                self.docker_up = 1
        except (subprocess.SubprocessError, OSError, ValueError, json.JSONDecodeError):
            with self.lock:
                self.docker_up = 0

    def collect_services(self) -> None:
        results: dict[str, dict[str, float]] = {}
        for name, url in self.service_urls.items():
            started = time.monotonic()
            status = 0.0
            try:
                request = Request(url, headers={"User-Agent": "sensor-exporter/1"})
                with urlopen(request, timeout=min(self.timeout, 5)) as response:  # nosec B310 - user-configured health endpoint
                    status = float(response.status)
            except (OSError, URLError, ValueError):
                pass
            results[name] = {
                "up": float(200 <= status < 400), "status": status,
                "duration": time.monotonic() - started,
            }
        with self.lock:
            self.services = results
            self.services_last_success = time.time()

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
        self.collect_host()
        self.collect_docker()
        self.collect_services()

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

    @staticmethod
    def append_infrastructure_metrics(
        lines: list[str], host: dict[str, Any], host_info: dict[str, str], host_up: int,
        host_timestamp: float, docker: dict[str, Any], docker_up: int, docker_timestamp: float,
        services: dict[str, dict[str, float]], services_timestamp: float,
    ) -> None:
        """Append host, Docker and endpoint metrics using a stable, low-cardinality schema."""
        info_labels = ",".join(f'{key}="{prometheus_label(value)}"' for key, value in sorted(host_info.items()))
        lines.extend([
            "# HELP host_info Static host and operating-system identity.", "# TYPE host_info gauge",
            f"host_info{{{info_labels}}} 1",
            "# HELP host_collector_up Whether the Linux host metrics collection succeeded (1=yes).", "# TYPE host_collector_up gauge",
            f"host_collector_up {host_up}",
            "# HELP host_collector_last_update_timestamp_seconds Unix timestamp of the latest successful host collection.",
            "# TYPE host_collector_last_update_timestamp_seconds gauge", f"host_collector_last_update_timestamp_seconds {host_timestamp}",
            "# HELP host_cpu_usage_percent CPU busy time excluding idle and iowait, in percent.", "# TYPE host_cpu_usage_percent gauge",
        ])
        for (cpu, mode), value in sorted(host.get("cpu_percent", {}).items()):
            if mode == "usage":
                lines.append(f'host_cpu_usage_percent{{cpu="{prometheus_label(cpu)}"}} {value}')
        lines.extend(["# HELP host_cpu_time_percent CPU time split by mode during the collection interval.", "# TYPE host_cpu_time_percent gauge"])
        for (cpu, mode), value in sorted(host.get("cpu_percent", {}).items()):
            if mode != "usage":
                lines.append(f'host_cpu_time_percent{{cpu="{prometheus_label(cpu)}",mode="{mode}"}} {value}')
        lines.extend(["# HELP host_cpu_frequency_hertz Current, minimum and maximum CPU frequencies.", "# TYPE host_cpu_frequency_hertz gauge"])
        for (cpu, kind), value in sorted(host.get("frequencies", {}).items()):
            metric_kind = {
                "scaling_cur": "current", "cpuinfo_min": "minimum", "cpuinfo_max": "maximum",
                "scaling_min": "minimum", "scaling_max": "maximum",
            }.get(kind, kind)
            lines.append(f'host_cpu_frequency_hertz{{cpu="{prometheus_label(cpu)}",type="{metric_kind}"}} {value}')
        lines.extend(["# HELP host_thermal_zone_temperature_celsius Thermal-zone temperature in degrees Celsius.", "# TYPE host_thermal_zone_temperature_celsius gauge"])
        for zone, zone_type, value in host.get("temperatures", []):
            lines.append('host_thermal_zone_temperature_celsius{zone="%s",type="%s"} %s' % (prometheus_label(zone), prometheus_label(zone_type), value))
        lines.extend(["# HELP host_cpu_throttle_events_total Thermal CPU throttle event counters when exposed by the kernel.", "# TYPE host_cpu_throttle_events_total counter"])
        for cpu, event, value in host.get("throttles", []):
            lines.append('host_cpu_throttle_events_total{cpu="%s",event="%s"} %s' % (prometheus_label(cpu), prometheus_label(event), value))
        lines.extend(["# HELP host_cpu_load_average System load average.", "# TYPE host_cpu_load_average gauge"])
        for period, value in sorted(host.get("load", {}).items()):
            lines.append(f'host_cpu_load_average{{period="{period}"}} {value}')

        memory = host.get("memory", {})
        lines.extend(["# HELP host_memory_bytes Host memory by category.", "# TYPE host_memory_bytes gauge"])
        for kind, value in sorted(memory.items()):
            lines.append(f'host_memory_bytes{{type="{kind}"}} {value}')
        lines.extend(["# HELP host_memory_pressure_avg Memory PSI average percentage.", "# TYPE host_memory_pressure_avg gauge",
                      "# HELP host_memory_pressure_seconds_total Memory PSI accumulated stall time.", "# TYPE host_memory_pressure_seconds_total counter"])
        for (stall, kind, window), value in sorted(host.get("psi", {}).items()):
            if kind == "avg":
                lines.append(f'host_memory_pressure_avg{{stall="{stall}",window="{window}"}} {value}')
            else:
                lines.append(f'host_memory_pressure_seconds_total{{stall="{stall}"}} {value}')

        lines.extend(["# HELP host_filesystem_size_bytes Filesystem capacity by category.", "# TYPE host_filesystem_size_bytes gauge",
                      "# HELP host_filesystem_usage_percent Filesystem space used as a percentage.", "# TYPE host_filesystem_usage_percent gauge"])
        for filesystem in host.get("filesystems", []):
            labels = 'device="%s",mountpoint="%s",fstype="%s"' % tuple(prometheus_label(str(filesystem[key])) for key in ("device", "mountpoint", "fstype"))
            for kind in ("total", "free", "available", "used"):
                lines.append(f'host_filesystem_size_bytes{{{labels},type="{kind}"}} {filesystem[kind]}')
            total = filesystem["total"]
            if total:
                lines.append(f'host_filesystem_usage_percent{{{labels}}} {filesystem["used"] * 100 / total}')
        lines.extend(["# HELP host_disk_bytes_total Disk I/O bytes read or written by block device.", "# TYPE host_disk_bytes_total counter",
                      "# HELP host_disk_operations_total Disk I/O operations by block device.", "# TYPE host_disk_operations_total counter",
                      "# HELP host_disk_io_time_seconds_total Time spent doing I/O by block device.", "# TYPE host_disk_io_time_seconds_total counter"])
        for device, values in sorted(host.get("disks", {}).items()):
            safe_device = prometheus_label(device)
            for direction in ("read", "write"):
                lines.append(f'host_disk_bytes_total{{device="{safe_device}",direction="{direction}"}} {values[f"{direction}_bytes"]}')
                lines.append(f'host_disk_operations_total{{device="{safe_device}",direction="{direction}"}} {values[f"{direction}_ops"]}')
            lines.append(f'host_disk_io_time_seconds_total{{device="{safe_device}"}} {values["io_time_ms"] / 1000}')
        lines.extend(["# HELP host_disk_average_io_latency_seconds Average I/O latency during the latest collection interval.",
                      "# TYPE host_disk_average_io_latency_seconds gauge"])
        for device, value in sorted(host.get("disk_latency", {}).items()):
            lines.append(f'host_disk_average_io_latency_seconds{{device="{prometheus_label(device)}"}} {value}')
        lines.extend(["# HELP host_network_bytes_total Network bytes received or transmitted by interface.", "# TYPE host_network_bytes_total counter",
                      "# HELP host_network_packets_total Network packets received or transmitted by interface.", "# TYPE host_network_packets_total counter",
                      "# HELP host_network_errors_total Network errors by interface and direction.", "# TYPE host_network_errors_total counter",
                      "# HELP host_network_dropped_total Network dropped packets by interface and direction.", "# TYPE host_network_dropped_total counter"])
        for interface, values in sorted(host.get("network", {}).items()):
            safe_interface = prometheus_label(interface)
            for direction in ("receive", "transmit"):
                labels = f'interface="{safe_interface}",direction="{direction}"'
                lines.append(f'host_network_bytes_total{{{labels}}} {values[f"{direction}_bytes"]}')
                lines.append(f'host_network_packets_total{{{labels}}} {values[f"{direction}_packets"]}')
                lines.append(f'host_network_errors_total{{{labels}}} {values[f"{direction}_errors"]}')
                lines.append(f'host_network_dropped_total{{{labels}}} {values[f"{direction}_dropped"]}')
        lines.extend(["# HELP host_uptime_seconds Seconds since boot.", "# TYPE host_uptime_seconds gauge"])
        uptime = host.get("uptime")
        if isinstance(uptime, (int, float)) and not isinstance(uptime, bool) and math.isfinite(uptime):
            lines.append(f"host_uptime_seconds {uptime}")
        lines.extend(["# HELP host_processes Processes by scheduler state.", "# TYPE host_processes gauge"])
        for state, value in sorted(host.get("processes", {}).items()):
            lines.append(f'host_processes{{state="{state}"}} {value}')
        lines.extend(["# HELP host_tcp_connections TCP connections by state.", "# TYPE host_tcp_connections gauge",
                      f'host_tcp_connections{{state="established"}} {host.get("tcp_established", 0)}'])

        lines.extend(["# HELP docker_collector_up Whether the Docker CLI collection succeeded (1=yes).", "# TYPE docker_collector_up gauge",
                      f"docker_collector_up {docker_up}", "# HELP docker_collector_last_update_timestamp_seconds Unix timestamp of the latest successful Docker collection.",
                      "# TYPE docker_collector_last_update_timestamp_seconds gauge", f"docker_collector_last_update_timestamp_seconds {docker_timestamp}",
                      "# HELP docker_containers Number of Docker containers by state.", "# TYPE docker_containers gauge"])
        containers = docker.get("containers", [])
        states = {"running": 0, "stopped": 0}
        for container in containers:
            state = str(container.get("State") or "unknown").lower()
            states["running" if state == "running" else "stopped"] += 1
        for state, count in sorted(states.items()):
            lines.append(f'docker_containers{{state="{prometheus_label(state)}"}} {count}')
        lines.extend(["# HELP docker_container_info Docker container identity and state.", "# TYPE docker_container_info gauge",
                      "# HELP docker_container_up Whether a Docker container is running (1=yes).", "# TYPE docker_container_up gauge",
                      "# HELP docker_container_cpu_percent Container CPU use as reported by Docker.", "# TYPE docker_container_cpu_percent gauge",
                      "# HELP docker_container_memory_usage_bytes Container memory use and limit as reported by Docker.", "# TYPE docker_container_memory_usage_bytes gauge",
                      "# HELP docker_container_network_bytes_total Container network I/O as reported by Docker.", "# TYPE docker_container_network_bytes_total counter",
                      "# HELP docker_container_block_io_bytes_total Container block I/O as reported by Docker.", "# TYPE docker_container_block_io_bytes_total counter",
                      "# HELP docker_container_restarts_total Docker container restart count.", "# TYPE docker_container_restarts_total counter",
                      "# HELP docker_container_started_timestamp_seconds Docker container start timestamp.", "# TYPE docker_container_started_timestamp_seconds gauge"])
        for container in containers:
            container_id = str(container.get("ID", ""))
            name = str(container.get("Names", container_id))
            state = str(container.get("State") or "unknown").lower()
            labels = 'container="%s",id="%s",image="%s"' % (prometheus_label(name), prometheus_label(container_id), prometheus_label(str(container.get("Image", "unknown"))))
            lines.append(f'docker_container_info{{{labels},state="{prometheus_label(state)}"}} 1')
            lines.append(f'docker_container_up{{{labels}}} {int(state == "running")}')
            stat = docker.get("statistics", {}).get(container_id, {})
            cpu = parse_number(str(stat.get("CPUPerc", "")).rstrip("%"))
            if cpu is not None:
                lines.append(f'docker_container_cpu_percent{{{labels}}} {cpu}')
            memory_used, memory_limit = docker_pair(str(stat.get("MemUsage", "")))
            if memory_used is not None:
                lines.append(f'docker_container_memory_usage_bytes{{{labels},type="usage"}} {memory_used}')
            if memory_limit is not None:
                lines.append(f'docker_container_memory_usage_bytes{{{labels},type="limit"}} {memory_limit}')
            network_rx, network_tx = docker_pair(str(stat.get("NetIO", "")))
            if network_rx is not None:
                lines.append(f'docker_container_network_bytes_total{{{labels},direction="receive"}} {network_rx}')
            if network_tx is not None:
                lines.append(f'docker_container_network_bytes_total{{{labels},direction="transmit"}} {network_tx}')
            block_read, block_write = docker_pair(str(stat.get("BlockIO", "")))
            if block_read is not None:
                lines.append(f'docker_container_block_io_bytes_total{{{labels},direction="read"}} {block_read}')
            if block_write is not None:
                lines.append(f'docker_container_block_io_bytes_total{{{labels},direction="write"}} {block_write}')
            inspection = next((value for full_id, value in docker.get("inspections", {}).items() if full_id.startswith(container_id)), {})
            state_data = inspection.get("State", {}) if isinstance(inspection, dict) else {}
            restarts = state_data.get("RestartCount", inspection.get("RestartCount", 0)) if isinstance(inspection, dict) else 0
            lines.append(f'docker_container_restarts_total{{{labels}}} {restarts}')
            started_at = state_data.get("StartedAt", "") if isinstance(state_data, dict) else ""
            try:
                if started_at and not str(started_at).startswith("0001-"):
                    lines.append(f'docker_container_started_timestamp_seconds{{{labels}}} {calendar.timegm(time.strptime(started_at[:19], "%Y-%m-%dT%H:%M:%S"))}')
            except ValueError:
                pass

        lines.extend(["# HELP service_up Whether the configured HTTP service endpoint responded with a 2xx or 3xx status (1=yes).", "# TYPE service_up gauge",
                      "# HELP service_request_duration_seconds HTTP health-check duration.", "# TYPE service_request_duration_seconds gauge",
                      "# HELP service_http_status_code HTTP status code from the health check (0 when unreachable).", "# TYPE service_http_status_code gauge",
                      "# HELP service_collector_last_update_timestamp_seconds Unix timestamp of the latest service health checks.", "# TYPE service_collector_last_update_timestamp_seconds gauge",
                      f"service_collector_last_update_timestamp_seconds {services_timestamp}"])
        for name, values in sorted(services.items()):
            label = prometheus_label(name)
            lines.append(f'service_up{{service="{label}"}} {values["up"]}')
            lines.append(f'service_request_duration_seconds{{service="{label}"}} {values["duration"]}')
            lines.append(f'service_http_status_code{{service="{label}"}} {values["status"]}')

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
            host = dict(self.host)
            host_up = self.host_up
            host_last_success = self.host_last_success
            docker = dict(self.docker)
            docker_up = self.docker_up
            docker_last_success = self.docker_last_success
            services = dict(self.services)
            services_last_success = self.services_last_success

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

        self.append_infrastructure_metrics(
            lines, host, self.host_info, host_up, host_last_success, docker, docker_up,
            docker_last_success, services, services_last_success,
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
    parser.add_argument(
        "--docker-command",
        default=os.getenv("SENSOR_EXPORTER_DOCKER_COMMAND", "docker"),
        help="Docker CLI command; defaults to 'docker' (set --disable-docker when unavailable)",
    )
    parser.add_argument(
        "--disable-docker", action="store_true",
        help="do not collect Docker container metrics",
    )
    parser.add_argument(
        "--service-url", action="append", metavar="NAME=URL",
        help="HTTP endpoint to health check; repeat for more services. Overrides the defaults for a repeated NAME.",
    )
    args = parser.parse_args()
    if args.interval <= 0 or args.timeout <= 0:
        parser.error("--interval and --timeout must be positive")

    configured_services = {
        "prometheus": "http://127.0.0.1:9090/-/ready",
        "grafana": "http://127.0.0.1:3000/api/health",
    }
    raw_services = os.getenv("SENSOR_EXPORTER_SERVICE_URLS", "")
    service_arguments = ([item for item in raw_services.split(",") if item] + (args.service_url or []))
    for item in service_arguments:
        name, separator, url = item.partition("=")
        if not separator or not name or not url or not re.fullmatch(r"[A-Za-z0-9_.-]+", name):
            parser.error("--service-url and SENSOR_EXPORTER_SERVICE_URLS entries must use NAME=URL")
        configured_services[name] = url

    store = SensorStore(
        shlex.split(args.command),
        shlex.split(args.inventory_command),
        shlex.split(args.battery_command),
        args.interval,
        args.timeout,
        None if args.disable_docker else shlex.split(args.docker_command),
        configured_services,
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
