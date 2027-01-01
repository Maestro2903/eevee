#!/usr/bin/env python3
import glob
import json
import os

for path in sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/Eevee*.ips"))):
    with open(path) as f:
        f.readline()
        report = json.load(f)
    images = report["usedImages"]
    print("==", os.path.basename(path), report.get("osVersion", {}).get("train"), report["exception"], json.dumps(report.get("asi"))[:900])
    traces = [("exception", report.get("lastExceptionBacktrace") or [])] + [(f"thread {t.get('name') or t.get('queue') or ''}", t["frames"]) for t in report["threads"] if t.get("triggered")]
    for name, frames in traces:
        if frames:
            print(name)
        for frame in frames[:30]:
            print("  ", images[frame["imageIndex"]].get("name"), frame.get("symbol", "?")[:160], os.path.basename(frame.get("sourceFile", "")), frame.get("sourceLine", ""))
