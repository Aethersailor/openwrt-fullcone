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
    sizes = re.findall(r"^content-length:\s*(\d+)\s*$", headers, re.I | re.M)
    if not sizes or int(sizes[-1]) <= 0:
        raise ValueError("Download size unavailable")
    size = int(sizes[-1])
    print(f"Downloading {size} bytes in ranges", flush=True)

    with TemporaryDirectory(prefix="sdk-parts-", dir=destination.parent) as parts:
        def fetch(start):
            end = min(start + chunk_size, size) - 1
            part = Path(parts) / str(start)
            status = subprocess.check_output(curl + [
                "--retry", "2", "--retry-all-errors", "--retry-max-time", "240",
                "--max-time", "240", "--range", f"{start}-{end}",
                "--output", str(part), "--write-out", "%{http_code}\n", url,
            ], text=True)
            if status.strip().rsplit("\n", 1)[-1] != "206" or part.stat().st_size != end - start + 1:
                raise ValueError(f"Invalid download response for range {start}-{end}")
            return part

        with ThreadPoolExecutor(max_workers=8) as pool, destination.open("wb") as out:
            for part in pool.map(fetch, range(0, size, chunk_size)):
                with part.open("rb") as data:
                    shutil.copyfileobj(data, out)
                part.unlink()


if __name__ == "__main__":
    try:
        chunk_size = int(sys.argv[3]) if len(sys.argv) > 3 else 4 * 1024 * 1024
        download(sys.argv[1], Path(sys.argv[2]), chunk_size)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
