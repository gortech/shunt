# shunt

shunt lets Blood code that reads local files read remote files, unchanged. You list remote folders and the
local paths they appear under, and any library that reads through `std.sys.Fs` can open them.

It is read-only and needs Blood 0.0.23.

## Setup

`shunt` is the core. `shunt.https` reads public web addresses and public S3 buckets.

```blood
deps: [
    Dep { name: "shunt", source: .Git { url: "<this repository>", rev: "<commit>", path: "shunt" }, caps: [.Fs] }
    Dep { name: "shunt.https", source: .Git { url: "<this repository>", rev: "<commit>", path: "shunt/https" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
]
grants: [
    Grant { via: ["http", "schedule"], caps: [.Clock] }
    Grant { via: ["http", "tls"], caps: [.Fs] }
    Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
]
```

With your own source instead of `shunt.https`, you need only the first line and no grants.

```blood
let log = shunt.Log.new()
defer Shared.release_mutex<shunt.Log>(move log)
let folders = shunt.Folders.new([
    shunt.Folder { path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com" },
])?
provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, http.Client.Live } {
    provide { shunt.Source.End, shunt.https.Https("web"), shunt.Remote(folders, log) } {
        let countries = std.sys.Fs.read_text("/data/ghcnd-countries.txt")?
    }
}
```

[examples/read](examples/read/main.blood) is a complete program. When something fails, `log.last` says which
operation, path and source, and why.

## Folder options

| Option | Default | Other choice |
|---|---|---|
| `fetch` | `.Whole`: the whole file when it is opened | `.Pieces`: 64 KiB at a time, when read |
| `keep` | `.Memory`: until the `Remote` layer ends | `.Folder("cache")`: in a local folder, for later runs too |
| `forbidden_is_missing` | `false` | `true`: "forbidden" means "not found", as on S3 buckets that cannot be listed |

- Every open asks the source for the file's version. Kept bytes are used only if it is unchanged.
- An open file never mixes versions. If it changes while you read it in pieces, the read fails.
- A file without a version is fetched at every open, never saved to a folder, and refused with `.Pieces`.
- Only shunt and the user running the program should be able to write to a `.Folder`. Old versions are never
  deleted. You can delete the whole folder when no program uses it. If it cannot be written, reads fail.

## Your own source

Write a layer of `shunt.Source`. [acceptance/disk_source.blood](acceptance/disk_source.blood) is a short example.

- `describe` gives a file's size and version. Give a version only if it changes whenever the bytes do.
- `fetch` gives the bytes of the file or of a range, and the version they came from.
- Pass requests for other source names on to `shunt.Source`.
- If the source itself uses `std.sys.Fs`, install it in a `provide` outside the one with `shunt.Remote`.
- Name a package `shunt_sftp`, not `shunt.sftp`: Blood reserves `shunt.` for this project.

## Limits

- Everything outside the listed folders is refused, local disk included. But a library to which you grant `.Fs`
  can bypass shunt and open the real disk.
- Listing a folder fails, and folders inside a listed one are not recognized.
- Paths with `..` are refused, every file has the same date, `lock` always succeeds, and memory mapping fetches
  the whole file.
- Each file is checked separately, so files of one dataset can come from different releases.
- HTTPS relies on the server's strong `ETag`: a change the server does not report goes unnoticed. Compressed
  replies are refused.
- Redirects are errors unless you install `http.Client.Redirects`. They can lead outside the listed address.
- Blood's TLS code is unaudited and supports only TLS 1.3.
- SQLite needs about 20 requests to open a database and 4 per query, so use a client that reuses connections,
  such as `http.Client.Live`. Reopen the database after it is replaced. WAL mode works unless there is a `-shm`
  file.

## Development

```
blood test --skip-tag live         # no internet needed
blood test acceptance --tag live
```

## License

Copyright 2026 GorTech. Licensed under the [Apache License 2.0](LICENSE).
