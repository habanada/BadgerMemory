# VirusTotal

State of the files of release 1.0.0, scanned 2027-01-01 18:50. The column links to the report of the file, which shows the current result.

| File | Detections | SHA-256 |
|---|---|---|
| `badger.exe` | [1 / 68](https://www.virustotal.com/gui/file/82eb20414a74752e41c2c503b252de753a20c8c9631262e7fffc28a0f8828199) | `82eb20414a74752e41c2c503b252de753a20c8c9631262e7fffc28a0f8828199` |
| `dcu32int.exe` | [1 / 70](https://www.virustotal.com/gui/file/a4f93b778ab0757fd02d99e58d7898537da8205cb2d4220e8b80577abfe2c7aa) | `a4f93b778ab0757fd02d99e58d7898537da8205cb2d4220e8b80577abfe2c7aa` |
| `badgermemory-win32-x64-1.0.0.vsix` | [0 / 66](https://www.virustotal.com/gui/file/ab4914253b2a34d4c1c6e7b3ac04676e42ca0b71a348fc48760e8418b035102d) | `ab4914253b2a34d4c1c6e7b3ac04676e42ca0b71a348fc48760e8418b035102d` |
| `BadgerMemory-1.0.0-win64.zip` | [0 / 64](https://www.virustotal.com/gui/file/a68f14807df2bcf3b611a9a5af0c022f7d224798d81a4323b30e2a70030eed67) | `a68f14807df2bcf3b611a9a5af0c022f7d224798d81a4323b30e2a70030eed67` |

## Engines that report a file

* `badger.exe`: Microsoft: Trojan:Win32/Wacatac.B!ml
* `dcu32int.exe`: Microsoft: Trojan:Win32/Wacatac.B!ml

## About the detections

The detections are false positives. Names ending in `!ml` come from a machine learning model, not from a signature of a known program; new, unsigned programs are often hit. Microsoft Defender may remove such a file while the archive is downloaded or extracted. The source code is public and `badger.exe` can be built from it; `dcu32int.exe` is built from the sources in NativeLens-KBDCU.
