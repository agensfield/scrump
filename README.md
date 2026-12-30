# scrump

> *scrump* (verb, British): to steal apples from someone else's orchard.
> These ones are yours.

Pull originals or small versions out of iCloud Photos on a Mac, a few or all of them. Stop whenever you like.

```console
$ scrump get ~/Videos/2026 --kind videos --after 2026-01-01
3 to pull, 0 already here. Originals: 105 MB.
1/3  2026-03-02_101500_IMG_0001_1A2B3C4D.mov  15 MB  2 MB/s
2/3  2026-03-09_184210_IMG_0002_2B3C4D5E.mov  30 MB  3 MB/s
3/3  2026-04-20_120030_IMG_0003_3C4D5E6F.mov  60 MB  6 MB/s
3 pulled, 105 MB, 4 MB/s. 0 left.
```

scrump uses Apple's PhotoKit and the Photos library your Mac is already signed in to. It never asks for your Apple ID, and it never changes your library.

## Install

There is no release yet. Build it with Xcode 26 or newer on macOS 14 or newer:

```sh
git clone https://github.com/agensfield/scrump && cd scrump
scripts/build.sh          # writes dist/scrump
dist/scrump access        # macOS asks for Photos access once
```

An unsigned build gets a new identity every time, so macOS asks again after each build. Set `SCRUMP_SIGNING_IDENTITY` to a certificate from `security find-identity -v -p codesigning` to keep the permission.

The Mac must be signed in to iCloud with iCloud Photos turned on. "Optimise Mac Storage" can stay on.

## Use

```sh
scrump list --kind videos                         # what is there, and how big
scrump get DIR                                    # everything, smallest first
scrump get DIR --version small --kind videos      # Apple's 720p versions
scrump get DIR --album "Summer" --version edited  # with your edits
scrump get DIR --for 2h --max-total 20GB          # a bounded session
scrump get DIR --ids ids.txt                      # exactly these
```

| Option | Meaning |
| --- | --- |
| `--kind` | `videos`, `photos` or `all` |
| `--after`, `--before` | Days as `YYYY-MM-DD` |
| `--album` | One of your albums, by exact name |
| `--ids` | A file with one Photos id per line, or `-` for standard input |
| `--max-size` | Skip bigger originals |
| `--order` | `smallest`, `largest`, `newest` or `oldest` first |
| `--limit` | At most this many items |
| `--version` | `original`, `edited` or `small` |
| `--for`, `--max-total` | End the session after a time or an amount |
| `--jobs` | Files to download at the same time, 1 to 8. One by default |
| `--keep-free` | Disk space to leave alone, 10 GB by default |
| `--json` | One JSON object per line on standard output |

`small` is for finding, previewing or analysing videos without moving the originals. In one test, three videos of 105 MB came down as 15 MB.

## Stopping and continuing

Press Ctrl-C. Files in progress are dropped, finished files stay, and the same command continues from there. `scrump.jsonl` in the folder lists what is finished. A file that was deleted or has changed size is downloaded again.

Originals must match the size Photos reports before they get their final name. A download that stalls for two minutes is retried, three attempts in all. If anything still fails, the exit code is 1 and the next run tries it again.

## Limits

- Live Photos come down as the still picture only.
- Items in the Hidden album are left out.
- There is no speed limit setting. `--jobs` is the only control: more files at once use more of your connection.
- Photos may keep its own copy of what it downloads until it needs the space, so disk use can grow by more than the size of the folder.
- Slow-motion videos may have no `small` version. They are reported as failed; use `original` for those.

## How the permission works

macOS usually charges a command-line tool's Photos access to the app that started it. scrump restarts itself once so that it answers for itself: the prompt says "scrump", and your terminal or editor gains nothing. This uses `responsibility_spawnattrs_setdisclaim`, a private macOS call that LLDB and Qt Creator also rely on.

PhotoKit has no read-only permission, so macOS describes the access as full. scrump contains no code that changes a library.

## Related

[icloudpd](https://github.com/icloud-photos-downloader/icloud_photos_downloader) signs in to iCloud on the web and also runs on Linux and Windows. [osxphotos](https://github.com/RhetTbull/osxphotos) is the complete toolbox for querying and exporting a Photos library, with metadata. scrump only does the pulling.

MIT licensed. An [Agensfield](https://github.com/agensfield) tool.
