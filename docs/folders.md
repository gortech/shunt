# Folders

## Folder options

| Option | Default | Other choice |
|---|---|---|
| `fetch` | `.Whole`: the whole file when it is opened | `.Pieces`: only the parts that are read, when they are read |
| `keep` | `.Memory`: until the `Remote` layer ends, or until nothing needs an old version any more | `.Folder("cache")`: in a local folder, for later runs too |
| `data` | `.Newest`: the source is asked at every open | `.Kept`, `.Recording("data.lock")` or `.Locked("data.lock")`: see [working offline](offline.md) |
| `forbidden_is_missing` | `false` | `true`: "forbidden" means "not found", as on S3 buckets that cannot be listed |
| `listing` | `false` | `true`: the folder and the folders inside it can be listed: see [finding files](#finding-files) |
| `retries` | up to 3 tries, with waits of 0.5 and 1 second, or as long as a busy server asks, up to 300 seconds | such as `shunt.Folder.Retries { tries: 5, server_wait: .UpTo(10) }`: see [retries](websites.md) |
| `parts_at_once` | `1` | up to `8`, only with `.Whole`: see [large files in parts](#large-files-in-parts) |
| `writes` | `.Nothing` | `.Add`, `.Replace` or `.Delete`: see [writing](writing.md) |
| `strict` | `true` | `false`: see [deleting on services like MinIO](writing.md#deleting-on-services-like-minio) |

- With `.Newest`, every open asks the source for the file's version. Kept bytes are used only if it is unchanged.
- An open file never mixes versions. If it changes while you read it in pieces, the read fails, unless the source can
  still give the old version.
- A file without a version is refused with `.Pieces`. With `.Newest` it is fetched at every open and never saved to a
  folder.
- Only shunt and the user running the program should be able to write to a `.Folder`. Old versions stay there until
  you [remove them](offline.md#removing-old-copies). If it cannot be written, reads fail.
- shunt does not start when a source cannot do what an option asks for, such as `listing: true` for a website. The
  `why` of the error `shunt.Folder.Error` tells the reason. Blood shows only the error's name if the program does not catch it.
- While the program runs, `shunt.Control.abilities("/data")?` tells what can be done in a folder.

## What each source can do

| | List folders | Notice changes | Get an old version back | Compare whole files with a checksum | Give a file's date | [Write](writing.md) |
|---|---|---|---|---|---|---|
| Websites | no | if the site sends a strong `ETag` | no | no | if the site sends `Last-Modified` | no |
| S3 | yes | if the service sends a strong `ETag`, as Amazon does | no | no | yes | yes |
| Google | yes | yes | if the bucket [keeps old versions](google.md#old-versions) | yes | yes | yes |
| Hugging Face | yes | yes | as long as the repository's history has it | yes | yes: when it was last committed | yes |

A file without a date, and every folder, has the date 1 January 1970.

## Finding files

With `listing: true`, code that lists or walks folders works on remote ones, unchanged:

```rust
// shunt.Folder { path: "/data", source: "noaa", address: "s3://noaa-ghcn-pds", listing: true }
for entry in std.fs_ops.walk_dir("/data/csv/by_year")? {
    if entry.path.ends_with(".csv") { std.sys.Stdio.write_out("${entry.path}\n")? }
}
```

- `shunt.s3` and `shunt.gcs` can list buckets and the folders in them, and `shunt.hf` can list repositories. Websites
  cannot be listed.
- A missing file costs two requests instead of one, because it could be a folder.
- A listing is complete or it fails. It also fails when a local folder could not hold a name, such as a file and a
  folder with the same name. [The cause](errors.md#when-something-fails) says which one.
- Listings come in parts of 1,000 names, one after another, so 100,000 files take minutes. If the files change
  meanwhile, a listing can mix old and new. With `.Newest`, every listing asks again.
- Listing does not make reading faster: each file is still asked for when it is opened. [Fetching them first](#reading-many-files-or-large-ones) helps with that.
  Only [a Hugging Face commit](hugging-face.md) needs no question for each file.

## Reading many files, or large ones

Every request waits for the network, so code that opens many files one by one is slow. Fetch the files in parallel
first, then call that code:

```rust
// shunt.Folder { path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com", data: .Kept }
let failed = shunt.fetch_all(["/data/ghcnd-countries.txt", "/data/ghcnd-states.txt"])
for cause in failed { std.sys.Stdio.write_out("${cause.path}: ${cause.why}\n")? }
```

- It fetches 32 files at once. `shunt.fetch_all(paths, 8)` fetches 8 at once. The most is 64.
- It fetches everything it can and returns the files that failed. To try again, call it again: files that
  were fetched are not downloaded twice.
- With `data: .Kept`, opening a fetched file sends no request. With `.Newest`, every open still asks whether the file
  changed.
- Fetched files stay in memory unless you use `keep: .Folder`. With `.Recording`, all of them are added to the lockfile,
  even if nothing reads them, and recording a very long list is slow.
- Some connections can fail when you open many. shunt tries those files again: see
  [Access tokens, retries and redirects](websites.md).

### Large files in parts

With `fetch: .Whole`, a folder can fetch each large file in several parts at the same time:

```rust
shunt.Folder { path: "/data", source: "noaa", address: "s3://noaa-ghcn-pds", parts_at_once: 4 }
```

- Try whether it helps. From a computer in Europe, 4 parts made a download from an S3 bucket in the USA about 30 % faster,
  and brought nothing at Google and Hugging Face.
- Each part has at least 16 MiB, so smaller files have fewer parts, and one of less than 32 MiB has one.
- The numbers multiply: `shunt.fetch_all` with 32 files at once and 4 parts opens up to 128 connections.
- Each part [goes on after a break](websites.md#downloads-that-break-off) by itself. If one gives up, the others stop.
- A file without a version, or from a server that sends only whole files, is fetched in one request.

### Code that reads in pieces

With `fetch: .Pieces`, code that reads a large file from start to end gets more at a time: up to 4 MiB per request, but
never more in advance than it has already read. On a slow connection, a single read can therefore take longer. Code that
jumps around a file gets 64 KiB at a time.
