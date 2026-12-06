WavePlayMP3 — waveform cache
=============================

Storage
-------
SQLite DB:  %USERPROFILE%\WavePlayMP3\wavecache\waveforms.db
JSON side:  %USERPROFILE%\WavePlayMP3\wavecache\<hash>.json

Key: full path (lower case) + file size + mtime (UTC) + bucket count.
If you change list width (bucket count) or the file is rewritten, cache misses
and the wave is analyzed again.

JSON format (audiowaveform v2 compatible)
----------------------------------------
{
  "version": 2,
  "channels": 1,
  "sample_rate": 44100,
  "samples_per_pixel": 256,
  "bits": 16,
  "length": <buckets>,
  "data": [min0, max0, min1, max1, ...]
}

App peaks are 0..255; JSON maps them to ±(peak*128).

Delphi / FireDAC
----------------
WaveCache.pas uses FireDAC SQLite (bundled with RAD Studio).
Enable packages if needed: FireDAC, FireDACCommonDriver, FireDACSqliteDriver.

If "SQLiteWrapper.Stat" fails to compile on older Delphi, remove that unit
from the uses clause and place sqlite3.dll next to the EXE instead.

API
---
TWaveCache.TryLoad / Save
TWaveCache.ExportJson / ImportJson
