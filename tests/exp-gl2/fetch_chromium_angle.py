"""Extract only ANGLE dylibs from an official Chrome-for-Testing ZIP via ranges.

No application/package installation. Run inside the isolated experiment dir.
"""
import hashlib
import io
import json
from pathlib import Path
import sys
import urllib.request
import zipfile


class RangeZip(io.RawIOBase):
    def __init__(self, url):
        self.url = url
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=20) as r:
            self.size = int(r.headers["Content-Length"])
            self.etag = r.headers.get("ETag")
        self.pos = 0
        self.downloaded = 0

    def seekable(self):
        return True

    def tell(self):
        return self.pos

    def seek(self, offset, whence=0):
        self.pos = offset if whence == 0 else self.pos + offset if whence == 1 else self.size + offset
        if self.pos < 0:
            raise ValueError("negative ZIP offset")
        return self.pos

    def read(self, n=-1):
        if self.pos >= self.size:
            return b""
        if n < 0:
            n = self.size - self.pos
        n = min(n, self.size - self.pos)
        if n == 0:
            return b""
        if n > 48 * 1024 * 1024:
            raise ValueError("refusing an unexpectedly large range")
        end = self.pos + n - 1
        req = urllib.request.Request(self.url, headers={"Range": f"bytes={self.pos}-{end}"})
        with urllib.request.urlopen(req, timeout=20) as r:
            if r.status != 206 or not r.headers.get("Content-Range", "").startswith(f"bytes {self.pos}-"):
                raise ValueError(f"server did not honor range: status={r.status} range={r.headers.get('Content-Range')}")
            if self.etag and r.headers.get("ETag") != self.etag:
                raise ValueError("archive identity changed during extraction")
            data = r.read(n + 1)
        if len(data) != n:
            raise ValueError(f"unexpected range length: wanted {n}, got {len(data)}")
        self.pos += n
        self.downloaded += n
        return data


arch = sys.argv[1] if len(sys.argv) == 2 else "mac-arm64"
assert arch in ["mac-arm64", "mac-x64"]
# Chrome 159 merges ANGLE into its framework and has no standalone dylibs.
# Use the published milestone-133 archive for this isolated feasibility probe.
# This old build is not a recommendation for production distribution.
version = "133.0.6943.141"
url = f"https://storage.googleapis.com/chrome-for-testing-public/{version}/{arch}/chrome-{arch}.zip"
remote = RangeZip(url)
out = Path(arch)
out.mkdir(exist_ok=True)
metadata = dict(source="official Google Chrome for Testing", version=version, url=url,
                archiveBytes=remote.size, etag=remote.etag, files={})
with zipfile.ZipFile(remote) as z:
    names = [n for n in z.namelist() if Path(n).name in ["libEGL.dylib", "libGLESv2.dylib"]]
    metadata["inventoryMatches"] = names
    Path(arch + "-zip-inventory.json").write_text(json.dumps(metadata, indent=2))
    print("ARCHIVE", arch, remote.size, "bytes", "ANGLE paths", names, flush=True)
    for name in names:
        data = z.read(name)  # ZIP CRC checked by zipfile.
        (out / Path(name).name).write_bytes(data)
        metadata["files"][name] = dict(bytes=len(data), sha256=hashlib.sha256(data).hexdigest())
metadata["rangeDownloadBytes"] = remote.downloaded
Path(arch + "-download.json").write_text(json.dumps(metadata, indent=2))
print(json.dumps(metadata, indent=2), flush=True)
if len(names) != 2:
    raise SystemExit("official ZIP did not contain exactly the two separate ANGLE dylibs")
