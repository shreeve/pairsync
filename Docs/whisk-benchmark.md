# PairSync over Thunderbolt

December 16, 2026. The controlling Mac used an Apple M5 and rsync 3.5.1. The peer used an Apple M5 Pro and rsync 3.5.2. PairSync copied one selected folder into a fresh destination on each trial. The folder contained 21,083 generated files of 329,316 random bytes each, grouped in 165 subfolders, plus an empty folder. The payload was **6,942,969,228 bytes**. No user project files were copied.

## Median times in seconds

| Direction | Engine | Preview and prepare | Copy | Verify | Total | Copy MB/s |
|---|---|---:|---:|---:|---:|---:|
| Push | Whisk | 1.03 | 4.07 | 12.97 | 17.81 | 1706.9 |
| Push | rsync | 1.06 | 23.47 | 9.82 | 34.35 | 295.8 |
| Pull | Whisk | 1.56 | 7.28 | 15.84 | 24.77 | 954.4 |
| Pull | rsync | 1.65 | 32.89 | 16.93 | 51.49 | 211.1 |

Medians are calculated independently. The copy interval includes revalidation, staging, publication, cleanup, and the remaining rsync work. The Whisk path includes an APFS clone on the sender and one encrypted data transfer. The rsync baseline uses PairSync’s reviewed manifest, compression, and SSH on the same cable. Both paths run PairSync’s final checksum verification and create an Undo record. Total time begins at preview and ends when verification finishes. SSH was already connected. Rates are decimal MB/s calculated over the copy interval.

The data resists compression. Results can change with file sizes, compressibility, cache warmth, and storage. No caches were flushed. This measures PairSync on new data. It does not measure incremental edits, bare rsync, or the peak speed of the cable.

## Trials in execution order

| Round | Engine | Direction | Preview and prepare | Copy | Verify | Total |
|---:|---|---|---:|---:|---:|---:|
| 1 | whisk | push | 1.013493 | 4.405892 | 16.029635 | 21.449019 |
| 1 | whisk | pull | 1.519967 | 7.275067 | 16.070626 | 24.865660 |
| 1 | rsync | push | 1.129578 | 23.616552 | 9.108482 | 33.854612 |
| 1 | rsync | pull | 1.666984 | 32.889174 | 16.929390 | 51.485548 |
| 2 | rsync | push | 1.062949 | 23.469511 | 9.815757 | 34.348217 |
| 2 | rsync | pull | 1.648520 | 32.548108 | 15.791943 | 49.988571 |
| 2 | whisk | push | 1.030573 | 4.067478 | 12.711713 | 17.809764 |
| 2 | whisk | pull | 1.637355 | 6.942736 | 15.838115 | 24.418206 |
| 3 | whisk | push | 1.028803 | 3.645506 | 12.967705 | 17.642013 |
| 3 | whisk | pull | 1.561661 | 7.480242 | 15.731135 | 24.773038 |
| 3 | rsync | push | 0.996586 | 22.644808 | 10.865418 | 34.506812 |
| 3 | rsync | pull | 1.495936 | 33.974467 | 21.637216 | 57.107619 |

## Small controls

Each control included two selected folders, a symlink, and generated 4 KiB files. Each cell is a single copy interval in seconds. We forced the Whisk path for the smaller two tests to measure setup cost.

| Files | Payload | Whisk push | rsync push | Whisk pull | rsync pull |
|---:|---:|---:|---:|---:|---:|
| 256 | 1 MiB | 0.738 | 0.184 | 0.419 | 0.213 |
| 1,024 | 4 MiB | 0.679 | 0.364 | 0.462 | 0.457 |
| 2,048 | 8 MiB | 0.746 | 0.546 | 0.564 | 0.811 |

PairSync uses 2,000 files as an initial threshold for small-file batches. At 2,048 files, rsync still won on push and Whisk won on pull. The crossover depends on the machines and the data. The large trials preceded final adjustments to eligibility, private folder cleanup, and error reporting. The 2,048-file control exercised those changes with the bundled Whisk.

## Reproduce

Use a verified Thunderbolt connection to a second Mac, a working noninteractive SSH login, rsync 3 on both sides, and an executable Whisk with the matching protocol. Allow room for the generated source and the copy. The test uses disposable paths and checks the staged byte count, the number of Whisk copy launches, and verification for every trial.

```sh
PAIRSYNC_TEST_PEER=other-mac.local \
PAIRSYNC_TEST_WHISK=/Applications/Whisk.app/Contents/MacOS/whisk \
PAIRSYNC_TREE_BENCH=1 swift test -c release --filter WhiskDirectoryTests.testNewTree
```
