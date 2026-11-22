"""Fetch just the selected non-target originals from the CC BY 4.0 Mendeley archive.

Source: https://doi.org/10.17632/9njzry9f6m.1. Uses HTTP ranges, verifies
each original file's CRC and preserves the published filenames and PNGs.
"""

import argparse
import binascii
import concurrent.futures
import io
import os
import struct
import urllib.request
import zipfile
import zlib
from pathlib import Path

# Object returned by the publisher's file_downloaded endpoint.
URL = "https://prod-dcd-datasets-public-files-eu-west-1.s3.eu-west-1.amazonaws.com/9d96cfd4-37ed-4d45-8573-a500c22384d4"
LENGTH = 5840129690


def fetch(url, start, end):
    for attempt in range(3):
        try:
            request = urllib.request.Request(
                url, headers={"Range": f"bytes={start}-{end}"}
            )
            with urllib.request.urlopen(request, timeout=90) as response:
                if (
                    response.status != 206
                    or response.headers["Content-Range"]
                    != f"bytes {start}-{end}/{LENGTH}"
                ):
                    raise ValueError("Expected the requested partial content")
                return response.read(), response.geturl()
        except OSError:
            if attempt == 2:
                raise


class RemoteDirectory(io.RawIOBase):
    def __init__(self):
        self.end_record, self.url = fetch(URL, LENGTH - (4 << 20), LENGTH - 1)
        self.offset = 0

    def seek(self, n, whence=0):
        self.offset = (0, self.offset, LENGTH)[whence] + n
        return self.offset

    def tell(self):
        return self.offset

    def read(self, n=-1):
        start = self.offset - (LENGTH - len(self.end_record))
        if start < 0:
            raise ValueError("Directory outside ZIP tail")
        chunk = (
            self.end_record[start:] if n == -1 else self.end_record[start : start + n]
        )
        self.offset += len(chunk)
        return chunk


def download_block(url, members):
    first, last = members[0], members[-1]
    # The next local header may be far away. Read its actual variable lengths.
    end_header, _ = fetch(url, last.header_offset, last.header_offset + 29)
    end_size = sum(struct.unpack_from("<HH", end_header, 26))
    end = last.header_offset + 30 + end_size + last.compress_size - 1
    content, _ = fetch(url, first.header_offset, end)
    images = []
    for info in members:
        pos = info.header_offset - first.header_offset
        if content[pos : pos + 4] != b"PK\x03\x04":
            raise ValueError("Missing local ZIP header")
        start = pos + 30 + sum(struct.unpack_from("<HH", content, pos + 26))
        data = content[start : start + info.compress_size]
        if info.compress_type == zipfile.ZIP_DEFLATED:
            data = zlib.decompress(data, -15)
        if binascii.crc32(data) != info.CRC or not data.startswith(
            b"\x89PNG\r\n\x1a\n"
        ):
            raise ValueError(f"Invalid PNG for {info.filename}")
        images.append(("/".join(info.filename.split("/")[-2:]), data))
    return images


def main(destination):
    remote = RemoteDirectory()
    classes = {}
    with zipfile.ZipFile(remote) as archive:
        for member in archive.infolist():
            parts = member.filename.split("/")
            if not member.filename.lower().endswith(".png") or "Original" not in parts:
                continue
            if parts[-2] not in ("Mouse", "Charger"):
                classes.setdefault(parts[-2], []).append(member)
    if len(classes) != 8:
        raise ValueError(f"Unexpected classes: {list(classes)}")
    blocks = []
    for members in classes.values():
        members.sort(key=lambda x: x.header_offset)
        for i in range(8):
            start = round(i * (len(members) - 8) / 7)
            blocks.append(members[start : start + 8])
    partial = destination.with_suffix(".partial")
    with zipfile.ZipFile(partial, "w", compression=zipfile.ZIP_STORED) as output:
        with concurrent.futures.ThreadPoolExecutor(5) as pool:
            for block in pool.map(
                lambda members: download_block(remote.url, members), blocks
            ):
                for name, data in block:
                    output.writestr(name, data)
        print(len(output.namelist()), "negative originals", flush=True)
    os.replace(partial, destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("output", type=Path)
    main(parser.parse_args().output)
