# shunt

[![Tests](https://github.com/gortech/shunt/actions/workflows/tests.yml/badge.svg)](https://github.com/gortech/shunt/actions/workflows/tests.yml)

shunt lets [Blood](https://github.com/anomalyco/blood) code that reads local files read remote files, unchanged.

This function knows nothing about remote files. It could be in any library:

```blood
fn first_line(path: str) -> str needs { std.sys.Fs } fails { std.sys.IoError, std.Malformed } {
    std.sys.Fs.read_text(path)?.split("\n")[0].clone()
}
```

List a remote folder and the local path it appears under, and the same function reads from the web:

```blood
let log = shunt.Log.new()
defer Shared.release_mutex<shunt.Log>(move log)
let folders = shunt.Folders.new([
    shunt.Folder { path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com" },
])?
provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, http.Client.Live } {
    provide { shunt.Source.End, shunt.https.Https("web"), shunt.Remote(folders, log) } {
        let line = first_line("/data/ghcnd-countries.txt")?
    }
}
```

[examples/read](examples/read/main.blood) is the complete program. When something fails, `log.last` says which
operation, path and source, and why.

shunt is read-only. It is at an early stage, so its API can change from one version to the next.

## Setup

You need [Blood 0.0.23](https://github.com/anomalyco/blood#get-started). Add this to your `package.blood`, then run
`blood pkg lock`:

```blood
deps: [
    Dep { name: "shunt", source: .Git { url: "https://github.com/gortech/shunt", tag: "v0.1.0", path: "shunt" }, caps: [.Fs] }
    Dep { name: "shunt.https", source: .Git { url: "https://github.com/gortech/shunt", tag: "v0.1.0", path: "shunt/https" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
]
grants: [
    Grant { via: ["http", "schedule"], caps: [.Clock] }
    Grant { via: ["http", "tls"], caps: [.Fs] }
    Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
]
```

`shunt` is the core. `shunt.https` reads public web addresses and public S3 buckets. With your own source instead of
`shunt.https`, you need only the first line and no grants.

## Folder options

| Option | Default | Other choice |
|---|---|---|
| `fetch` | `.Whole`: the whole file when it is opened | `.Pieces`: 64 KiB at a time, when read |
| `keep` | `.Memory`: until the `Remote` layer ends | `.Folder("cache")`: in a local folder, for later runs too |
| `data` | `.Newest`: the source is asked at every open | `.Kept`, `.Recording("data.lock")` or `.Locked("data.lock")`: see below |
| `forbidden_is_missing` | `false` | `true`: "forbidden" means "not found", as on S3 buckets that cannot be listed |
| `listing` | `false` | `true`: the folder and the folders inside it can be listed: see below |

- With `.Newest`, every open asks the source for the file's version. Kept bytes are used only if it is unchanged.
- An open file never mixes versions. If it changes while you read it in pieces, the read fails.
- A file without a version is refused with `.Pieces`. With `.Newest` it is fetched at every open and never saved to a
  folder.
- Only shunt and the user running the program should be able to write to a `.Folder`. Old versions are never
  deleted. You can delete the whole folder when no program uses it. If it cannot be written, reads fail.

## Finding files

With `listing: true`, code that lists or walks folders works on remote ones, unchanged:

```blood
// shunt.Folder { path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com", listing: true }
for entry in std.fs_ops.walk_dir("/data/csv/by_year")? {
    if entry.path.ends_with(".csv") { std.sys.Stdio.write_out("${entry.path}\n")? }
}
```

- `shunt.https` lists public S3 and Google Cloud Storage buckets, and folders in them. Other websites cannot be listed,
  so do not use the option there.
- A missing file costs two requests instead of one, because it could be a folder.
- A listing is complete or it fails. It also fails when a local folder could not hold a name, such as a file and a
  folder with the same name. `log.last` says which one.
- Listings come in parts of 1,000 names, one after another, so 100,000 files take minutes. If the bucket changes
  meanwhile, a listing can mix old and new. With `.Newest`, every listing asks again.
- Listing does not make reading faster: each file is still asked for when it is opened.

## Working offline, and with the same data every time

With `data: .Kept`, a file stays as it was when you first read it, and a file that was missing stays missing. shunt
asks the source only for what it does not have, and never tells you that a file is out of date. To refresh, delete the
local folder.

With a lockfile, only the data you recorded is accepted. Record once, commit `data.lock`, and run locked from then on:

```blood
shunt.Folder {
    path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com"
    keep: .Folder("cache")
    data: if recording { .Recording("data.lock") } else { .Locked("data.lock") }
}
```

- `.Recording` adds every file that is read, and every file that was looked for and is missing. `.Locked` refuses a
  file that is not in the lockfile. If it was only checked and not read, or read only in `.Pieces`, record again.
- `.Recording` also adds the names in every folder that is listed. A locked run gets the same names, whatever was added
  or removed since.
- To accept new data, delete the file's line and record again. A folder can have two lines, one of them with a `/` after
  its name: delete both. If a folder "changed" because it is gone, delete the line of the folder above it too.
- A folder that was looked for before `listing` was on is remembered as missing. Refresh it the same way.
- To work offline, use `keep: .Folder`. Only what was read before is there.
- The lockfile cannot bring old data back: if the file changed and there is no local copy, reading it fails. Give locked
  data a local folder of its own, so that refreshing something else does not delete the only copy.
- The lockfile contains the addresses, so do not put a secret in one.
- Downloads of whole files are checked by their SHA-256. Files in `.Pieces` rely on the version the source gives.
  Copies in the local folder are not checked again: if one may be damaged, delete the folder.

## Your own source

Write a layer of `shunt.Source`. [acceptance/disk_source.blood](acceptance/disk_source.blood) is a short example.

- `describe` gives a file's size and version. Give a version only if it changes whenever the bytes do. When only a folder
  has the name, answer `Missing`.
- `fetch` gives the bytes of the file or of a range, and the version they came from.
- `list` gives what is directly in a folder. You can leave it out: the source then has no listings.
- Pass requests for other source names on to `shunt.Source`, in `list` too. Otherwise the sources below yours cannot
  list.
- If the source itself uses `std.sys.Fs`, install it in a `provide` outside the one with `shunt.Remote`.
- Name a package `shunt_sftp`, not `shunt.sftp`: Blood reserves `shunt.` for this project.

## Limits

- Everything outside the listed folders is refused, local disk included. But a library to which you grant `.Fs`
  can bypass shunt and open the real disk.
- Without `listing: true`, listing a folder fails, and folders inside it are not recognized.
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
blood pkg fetch                    # once, to download the packages
blood test --skip-tag live         # no internet needed
blood test acceptance --tag live
```

This project does not accept outside contributions.

## License

[MIT](LICENSE)
