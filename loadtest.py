import json
import statistics
import time
import urllib.request
from concurrent.futures import ThreadPoolExecutor

URL = "https://75ylr8w7me.execute-api.ap-south-1.amazonaws.com/alert"
TOTAL = 200    # number of alerts to send
WORKERS = 10   # how many requests run at the same time


def send(i):
    body = json.dumps({"message": f"Load test alert {i}", "severity": "info"}).encode()
    req = urllib.request.Request(
        URL, data=body, headers={"Content-Type": "application/json"}, method="POST"
    )
    start = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            ok = r.status == 200
    except Exception:
        ok = False
    return (time.perf_counter() - start) * 1000, ok


t0 = time.perf_counter()
with ThreadPoolExecutor(max_workers=WORKERS) as ex:
    results = list(ex.map(send, range(TOTAL)))
elapsed = time.perf_counter() - t0

lat = sorted(ms for ms, ok in results if ok)
print(f"Sent: {TOTAL}  Succeeded: {len(lat)}  Failed: {TOTAL - len(lat)}")
print(f"Average latency: {statistics.mean(lat):.0f} ms")
print(f"Median latency:  {statistics.median(lat):.0f} ms")
print(f"95th percentile: {lat[int(len(lat) * 0.95) - 1]:.0f} ms")
print(f"Max latency:     {lat[-1]:.0f} ms")
print(f"Throughput:      {TOTAL / elapsed:.1f} alerts/sec")