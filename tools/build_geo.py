#!/usr/bin/env python3
"""Builds the country lookup for the visit statistics (website/stats/geo/).

Source: DB-IP "IP to Country Lite" (CC BY 4.0, https://db-ip.com), monthly CSV:
  curl -LO https://download.db-ip.com/free/dbip-country-lite-YYYY-MM.csv.gz
  python3 -I tools/build_geo.py dbip-country-lite-YYYY-MM.csv.gz

Writes country4.bin and country6.bin: sorted records "range start + 2-letter code"
(IPv4: 4 + 2 bytes, IPv6: 16 + 2 bytes); neighbouring ranges of the same country are
merged and gaps get "ZZ". stats/lib.php finds an IP by binary search, so nothing is
loaded into memory. Upload both files to stats/geo/ on the server (not in git).
"""
import csv, gzip, ipaddress, sys
from pathlib import Path

src = Path(sys.argv[1])
out = Path(__file__).resolve().parent.parent / 'website' / 'stats' / 'geo'
opener = gzip.open if src.suffix == '.gz' else open
ranges = {4: [], 6: []}
with opener(src, 'rt', newline='') as f:
    for start, end, cc in csv.reader(f):
        a, b = ipaddress.ip_address(start), ipaddress.ip_address(end)
        cc = cc.strip().upper()
        if len(cc) != 2 or not cc.isalpha():
            cc = 'ZZ'
        ranges[a.version].append((int(a), int(b), cc))

for version, size in ((4, 4), (6, 16)):
    records, next_start = [], 0
    for a, b, cc in sorted(ranges[version]):
        if a > next_start and (not records or records[-1][1] != 'ZZ'):
            records.append((next_start, 'ZZ'))
        if not records or records[-1][1] != cc:
            records.append((a, cc))
        next_start = max(next_start, b + 1)
    data = b''.join(start.to_bytes(size, 'big') + cc.encode() for start, cc in records)
    (out / f'country{version}.bin').write_bytes(data)
    print(f'IPv{version}: {len(records)} ranges, {len(data)} bytes')
