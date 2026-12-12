"""Convert two normalized cumulative counter snapshots into a NetScan report."""
import argparse
import csv
import datetime as dt
import json
from pathlib import Path


def snapshot(path):
    devices = {}
    stamp = None
    with path.open(encoding="utf-8-sig", newline="") as stream:
        rows = csv.DictReader(stream)
        required = {"time", "name", "downloadBytes", "uploadBytes"}
        if not required.issubset(rows.fieldnames or []):
            raise ValueError("Missing time, name or byte counters")
        for row in rows:
            when = dt.datetime.fromisoformat(row["time"].replace("Z", "+00:00"))
            if not when.tzinfo or when.microsecond or (stamp is not None and when != stamp):
                raise ValueError("Each file needs a single timezone-aware timestamp in whole seconds")
            stamp = when
            key = row["name"].strip()
            if not key or key in devices:
                raise ValueError("Use a unique stable device name for each row")
            counters = (int(row["downloadBytes"]), int(row["uploadBytes"]))
            if min(counters) < 0 or max(counters) >= 2**64:
                raise ValueError("Invalid byte counter")
            services = sorted({s.strip() for s in (row.get("services") or "").split(";") if s.strip()})
            if len(services) > 128:
                raise ValueError("Too many service labels")
            devices[key] = (*counters, services)
    if not devices or len(devices) > 1024:
        raise ValueError("Expected 1–1024 devices")
    return stamp, devices


def convert(first, second, network):
    start, old = snapshot(first)
    end, new = snapshot(second)
    seconds = int((end - start).total_seconds())
    if not 1 <= seconds <= 31536000 or not network.strip():
        raise ValueError("Use a network name and increasing timestamps no more than 365 days apart")
    clients = []
    skipped = set(old) ^ set(new)
    for name in sorted(old.keys() & new.keys()):
        down = new[name][0] - old[name][0]
        up = new[name][1] - old[name][1]
        if min(down, up) < 0:
            skipped.add(name)
            continue
        clients.append(dict(name=name, downloadBytes=down, uploadBytes=up, services=new[name][2]))
    if not clients:
        raise ValueError("No matching devices with monotonic counters")
    return dict(network=network, recordedAt=end.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                intervalSeconds=seconds, clients=clients, radios=[], route=[], settings={}), sorted(skipped)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("first", type=Path)
    parser.add_argument("second", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--network", required=True)
    args = parser.parse_args()
    try:
        result, skipped = convert(args.first, args.second, args.network)
        payload = json.dumps(result, ensure_ascii=False, indent=2)
        if len(payload.encode()) > 2_000_000:
            raise ValueError("Report exceeds the 2 MB import limit")
        with args.output.open("x", encoding="utf8", newline="\n") as file:
            file.write(payload)
        print(f"{len(result['clients'])} clients; {len(skipped)} omitted due to missing or reset counters")
    except (OSError, ValueError, TypeError, AttributeError) as exc:
        parser.error(str(exc))
