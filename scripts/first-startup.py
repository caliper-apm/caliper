#!/usr/bin/env python3
"""Check the demo's local policy and wait for a *new* startup on one platform."""
import argparse
import http.client
import json
import sys
import time

APP = "dev.caliper.first"


def read(route, platform, adapter=None):
    query = f"app_id={APP}&platform={platform}&env=dev"
    if adapter:
        query += f"&adapter={adapter}"
    connection = http.client.HTTPConnection("127.0.0.1", 8088, timeout=3)
    try:
        connection.request("GET", f"/v1/{route}?{query}")
        response = connection.getresponse()
        if response.status != 200:
            raise ValueError(f"{route} returned HTTP {response.status}")
        return json.load(response)
    finally:
        connection.close()


def count(platform, adapter):
    value = read("analytics/overview", platform, adapter)["startup"]["success_count"]
    if type(value) is not int or value < 0:
        raise ValueError("missing startup count")
    return value


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("android", "ios"))
    parser.add_argument("--since", type=int)
    parser.add_argument("--timeout", type=int, default=60, help="seconds to wait for a new startup")
    parser.add_argument("--adapter", choices=("native", "flutter"), default="native")
    args = parser.parse_args()
    if args.since is not None and args.since < 0:
        parser.error("baseline must be non-negative")
    if not 1 <= args.timeout <= 300:
        parser.error("timeout must be between 1 and 300 seconds")
    platform = args.platform
    policy = read("policy", platform)
    if (policy["policy_id"] != "first-event-dev" or policy["env"] != "dev"
            or policy["platform"] != platform or policy["app_id"] != APP
            or policy["rate_ppm"] != 1_000_000 or "startup" not in policy["enabled_collectors"]):
        sys.exit("Wrong local policy. Run ./scripts/first-event.sh for dev.caliper.first on port 8088.")
    if args.since is None:
        print(count(platform, args.adapter))
        return
    end = time.monotonic() + args.timeout
    while time.monotonic() < end:
        current = count(platform, args.adapter)
        if current > args.since:
            print(f"✓ {platform} · {APP} · dev · startup {args.since} → {current} ({args.adapter})")
            print(f"http://127.0.0.1:8088/?setup={APP}&env=dev&platform={platform}")
            return
        time.sleep(1)
    sys.exit(f"No new {platform} startup after {args.timeout}s. Check the receipt on the device and collector logs.")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, TypeError, ValueError, OSError, http.client.HTTPException) as error:
        sys.exit(f"Cannot verify the collector ({error}). Start ./scripts/first-event.sh on port 8088.")
