"""Join NikoSync LiveView, WiFi and Controls JSON Lines locally, without emitting IDs."""
import argparse
import json
from pathlib import Path


def diagnose(rows):
    # Later exports may contain a final record for the same checkpoint.
    unique = {row["run_id"]: row for row in rows if "run_id" in row}
    result = []
    for key, run in unique.items():
        if run.get("result") != "lost":
            continue
        sample = run["sample"]
        length = sample["elapsedMS"]
        start = run.get("startMS")
        channels = [run.get("loss", "unknown")]
        if (run.get("build") in {"7", "8"} and sample.get("drawn", 0) > 0
                and run.get("restarts") == 0 and "loss" not in run):
            channels = ["event", "command"]
        report = dict(build=run.get("build"), elapsedMS=length, detected=channels,
                      lastImageAgeMS=None, marks=[], trace=[])
        result.append(report)
        if start is None:
            continue
        end = start + length
        last = run.get("lastImageMS")
        if last is not None and start <= last <= end:
            report["lastImageAgeMS"] = end - last
        for row in unique.values():
            if (run.get("sessionID") and row.get("sessionID") == run["sessionID"]
                    and row.get("outcome") == "ready" and "endMS" in row):
                # Relative times use the same transport clock. The interface
                # indication alone does not diagnose the source of the EOF.
                link = report["link"] = {"endAfterPreviewMS": row["endMS"] - end}
                wifi = row.get("wifi", {})
                for field in ("hasLocalIPv4", "changes"):
                    if field in wifi:
                        link[field] = wifi[field]
                if "lastChangeMS" in wifi:
                    link["lastChangeBeforeEndMS"] = end - wifi["lastChangeMS"]
                if "lastEventPollMS" in row:
                    link["lastPollBeforeEndMS"] = end - row["lastEventPollMS"]
                    link["pollRTTMS"] = row.get("lastEventPollRTT")
            if (row.get("previewID") == key and run.get("sessionID")
                    and row.get("sessionID") == run["sessionID"] and "body" in row
                    and start <= row["ms"] <= end):
                report["marks"].append(dict(beforeEndMS=end - row["ms"], body=row["body"]))
        report["marks"].sort(key=lambda mark: -mark["beforeEndMS"])
        for entry in run.get("trace", {}).get("entries", []):
            # The terminal read can complete just after the UI stopped.
            if entry["ms"] < start:
                continue
            item = dict(beforeEndMS=end - entry["ms"], kind=entry["kind"])
            for field in ("code", "response"):
                if field in entry:
                    item[field] = f"0x{entry[field]:04X}"
            report["trace"].append(item)
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    args = parser.parse_args()
    rows = []
    for path in args.files:
        with path.open(encoding="utf-8-sig") as stream:
            for number, line in enumerate(stream, 1):
                if not line.strip():
                    continue
                try:
                    row = json.loads(line)
                    if not isinstance(row, dict):
                        raise ValueError
                except ValueError:
                    parser.error(f"{path.name} の {number} 行目を読めません")
                rows.append(row)
    print(json.dumps(diagnose(rows), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
