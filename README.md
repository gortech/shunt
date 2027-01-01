<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/logo-dark.svg">
    <img src="docs/assets/logo.svg" alt="shunt" width="260">
  </picture>
</h1>

**Use remote files as if they were on your disk.**

A library for [Blood](https://github.com/anomalyco/blood). Your code and the libraries you use stay unchanged.

[![Tests](https://github.com/gortech/shunt/actions/workflows/tests.yml/badge.svg)](https://github.com/gortech/shunt/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-dc1f3a)](LICENSE)

[Get started](#get-started) · [Sources](#sources) · [Documentation](#documentation) · [Examples](#examples)

</div>

> [!WARNING]
> shunt is at an early stage, so its API can change at any time. Blood's TLS code, which protects its connections, is
> unaudited. Read the [limits](docs/limits.md) before you rely on it.

## One function, any storage

`first_line` knows nothing about remote files. It could be in any library. `main` puts a bucket at `/data`, and the same
function reads from it:

```rust
namespace hello

fn first_line(path: str) -> str needs { std.sys.Fs } fails { std.sys.IoError, std.Malformed } {
    std.sys.Fs.read_text(path)?.split("\n")[0].clone()
}

fn main() fails { std.sys.IoError, std.Malformed, shunt.Folder.Error } {
    provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, tls.Unaudited, http.Client.Live } {
        provide {
            shunt.Folders([shunt.Folder { path: "/data", source: "noaa", address: "s3://noaa-ghcn-pds" }])
            shunt.s3.Source("noaa", shunt.s3.Config {})
            shunt.Remote
        } {
            let line = first_line("/data/ghcnd-countries.txt")?
            std.sys.Stdio.write_out("$line\n")?    // AC Antigua and Barbuda
        }
    }
}
```

For another kind of storage, only the source and the address change.

## Highlights

- **Works with libraries that never heard of it.** The [example](examples/query/main.blood) opens a SQLite database on
  Hugging Face. The SQLite library does not know that the file is remote.
- **Can download only what is read.** With `fetch: .Pieces`, that example asks a database of 481 MB one question and
  downloads 0.4 MB.
- **Never replaces somebody else's change.** If a file changed after your program saw it, saving it
  [fails](docs/writing.md), and the other version stays.
- **Publishes many changes together.** Collect them in [a set](docs/writing.md#many-changes-together), and nothing is sent
  until you publish. On Hugging Face, they become one commit.
- **Gives the same data every time.** [A lockfile](docs/offline.md) records what was read, and a locked run accepts nothing
  else. With a local folder, it also works offline.
- **Says why something failed.** Your code gets an ordinary file error, and [shunt knows the reason](docs/errors.md), such
  as a refused key or a file that changed.
- **Read-only by default.** A program can change files only in the folders where you allow it.

## Get started

You need [Blood 0.0.30](https://github.com/anomalyco/blood#get-started). Run `blood new hello`, and replace its
`package.blood` with this:

```rust
Package {
    name: "hello"
    entry: "hello.main"
    caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio]
    deps: [
        Dep { name: "shunt", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt" }, caps: [.Clock, .Fs, .Scheduler] }
        Dep { name: "shunt.https", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt/https" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "shunt.s3", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt/s3" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
        Dep { name: "tls", source: .Blood, caps: [.Fs] }
    ]
    grants: [
        Grant { source: .Blood, via: ["http", "schedule"], caps: [.Clock] }
        Grant { source: .Blood, via: ["http", "tls.io"], caps: [.Fs, .Net] }
    ]
}
```

Put the program from [above](#one-function-any-storage) into `main.blood`. Then:

```sh
blood pkg lock
blood run
```

For Google or Hugging Face, copy the line of `shunt.s3` and change its name and path to `shunt.gcs` and `shunt/gcs`, or to
`shunt.hf` and `shunt/hf`. All of them need `shunt.https`. Leave out what you do not use.

## Examples

Download this repository to run them:

| Run this | What it does |
|---|---|
| [`blood run examples/query`](examples/query/main.blood) | Asks a SQLite database on Hugging Face one question, without downloading all of it. |
| [`blood run examples/warmest`](examples/warmest/main.blood) | Fetches the weather records of six cities from S3 at the same time, and finds the warmest day in each. |
| [`blood run examples/locked`](examples/locked/main.blood) | Reads a dataset with a lockfile, so everybody gets the same bytes. Add `-- record` to record the newest ones. |
| [`blood run examples/publish -- my-name/flowers`](examples/publish/main.blood) | Splits a dataset into three files, and publishes them in one commit to a Hugging Face dataset of yours. Needs a token in `HF_TOKEN` that may write there. |

## Sources

| Source | Package | Address | List folders | Write |
|---|---|---|---|---|
| [Amazon S3](docs/s3.md), and services like it, such as MinIO or Scaleway | `shunt.s3` | `s3://bucket/folder` | yes | yes |
| [Google Cloud Storage](docs/google.md) | `shunt.gcs` | `gs://bucket/folder` | yes | yes |
| [Hugging Face](docs/hugging-face.md) models, datasets and Spaces | `shunt.hf` | `hf://datasets/owner/name` | yes | yes |
| [Websites](docs/websites.md) | `shunt.https` | `https://example.com/files` | no | no |
| [Your own](docs/your-own-source.md) | `shunt` | you decide | you decide | you decide |

Public files need no account. For private ones, you pass the key, login or token yourself: shunt never looks for one.
[What each source can do](docs/folders.md#what-each-source-can-do) has the details.

## Documentation

| Page | What it answers |
|---|---|
| [Folders](docs/folders.md) | Which options does a folder have? How do I list files, and read many or large ones fast? |
| [Writing](docs/writing.md) | How do I save, rename and delete files, or change many together? |
| [Working offline](docs/offline.md) | How do I get the same data every time, and when do I get new data? |
| [Errors](docs/errors.md) | What does this error mean, and what helps? |
| [S3](docs/s3.md), [Google](docs/google.md), [Hugging Face](docs/hugging-face.md), [websites](docs/websites.md) | How do I connect to it, and what is special about it? |
| [Your own source](docs/your-own-source.md) | How do I add another kind of storage? |
| [Limits](docs/limits.md) | What does shunt not do? |
| [Development](docs/development.md) | How do I run the tests? |

## Bugs and ideas

Bug reports and ideas are welcome: [open an issue](https://github.com/gortech/shunt/issues). Pull requests are not accepted.

## License

[MIT](LICENSE)
