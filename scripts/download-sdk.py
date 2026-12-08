#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory


def download(url, destination, chunk_size):
    curl = [
        "curl", "--http1.1", "--fail", "--silent", "--show-error", "--location",
        "--connect-timeout", "15",
    ]
    headers = subprocess.check_output(curl + ["--head", "--max-time", "35", url], text=True)
    sizes = re.findall(r"^content-length:[ \t]*(\d+)[ \t]*$", headers, re.I | re.M)
    if not sizes or int(sizes[-1]) <= 0:
        raise ValueError("Download size unavailable")
    size = int(sizes[-1])
    etags = re.findall(r'^etag:[ \t]*("[^"\r\n]*")[ \t]*$', headers, re.I | re.M)
    if etags:
        curl += ["--header", f"If-Range: {etags[-1]}"]
    print(f"Downloading {size} bytes in ranges", flush=True)

    with TemporaryDirectory(prefix="sdk-parts-", dir=destination.parent) as parts:
        def fetch(start):
            end = min(start + chunk_size, size) - 1
            part = Path(parts) / str(start)
            fragment = part.with_suffix(".download")
            response_headers = part.with_suffix(".headers")

            with part.open("wb") as output:
                for _ in range(6):
                    offset = start + output.tell()
                    fragment.unlink(missing_ok=True)
                    response_headers.unlink(missing_ok=True)
                    response = subprocess.run(curl + [
                        "--max-time", "90", "--range", f"{offset}-{end}",
                        "--max-filesize", str(end - offset + 1),
                        "--dump-header", str(response_headers), "--output", str(fragment),
                        "--write-out", "%{http_code}", url,
                    ], capture_output=True, text=True)

                    if response.stdout.strip() != "206" or response.returncode not in (0, 18, 28, 56):
                        continue
                    ranges = re.findall(rb"^content-range:[ \t]*bytes[ \t]+(\d+)-(\d+)/(\d+)\r?$",
                                        response_headers.read_bytes(), re.I | re.M)
                    if not ranges or not fragment.exists():
                        continue
                    first, last, total = map(int, ranges[-1])
                    received = fragment.stat().st_size
                    if first != offset or total != size or not (0 < received <= last - first + 1 <= end - offset + 1):
                        continue

                    # Keep the verified prefix of a range when the connection ends early.
                    with fragment.open("rb") as data:
                        shutil.copyfileobj(data, output)
                    fragment.unlink()
                    response_headers.unlink()
                    if start + output.tell() == end + 1:
                        return part

            raise ValueError(f"Download incomplete for range {start}-{end}")

        with ThreadPoolExecutor(max_workers=8) as pool, destination.open("wb") as out:
            jobs = [pool.submit(fetch, start) for start in range(0, size, chunk_size)]
            try:
                for job in jobs:
                    part = job.result()
                    with part.open("rb") as data:
                        shutil.copyfileobj(data, out)
                    part.unlink()
            finally:
                for job in jobs:
                    job.cancel()


if __name__ == "__main__":
    try:
        chunk_size = int(sys.argv[3]) if len(sys.argv) > 3 else 4 * 1024 * 1024
        download(sys.argv[1], Path(sys.argv[2]), chunk_size)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
