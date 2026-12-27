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
provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, http.Client.Live } {
    provide {
        shunt.Folders([
            shunt.Folder { path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com" },
        ])
        shunt.https.Source("web", shunt.https.Config {})
        shunt.Remote
    } {
        let line = first_line("/data/ghcnd-countries.txt")?
    }
}
```

[examples/read](examples/read/main.blood) is the complete program. For another kind of storage, only the source and the
address change. When something fails, [ask shunt why](#when-something-fails).

shunt is read-only. It is at an early stage, so its API can change at any time.

## Setup

You need [Blood 0.0.25](https://github.com/anomalyco/blood#get-started). Add this to your `package.blood`, then run
`blood pkg lock`:

```blood
deps: [
    Dep { name: "shunt", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt" }, caps: [.Fs, .Scheduler] }
    Dep { name: "shunt.https", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt/https" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    Dep { name: "shunt.s3", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt/s3" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    Dep { name: "shunt.gcs", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt/gcs" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    Dep { name: "shunt.hf", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt/hf" }, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
    Dep { name: "http", source: .Blood, caps: [.Clock, .Fs, .Net, .Process, .Random, .Scheduler] }
]
grants: [
    Grant { via: ["http", "schedule"], caps: [.Clock] }
    Grant { via: ["http", "tls"], caps: [.Fs] }
    Grant { via: ["http", "tls.io"], caps: [.Fs, .Net] }
]
```

| Package | What it is for |
|---|---|
| `shunt` | Folders, local copies and lockfiles |
| `shunt.https` | Websites, with or without an access token |
| `shunt.s3` | S3 buckets, with or without keys: see [S3 buckets](#s3-buckets) |
| `shunt.gcs` | Google Cloud Storage buckets, with or without a login: see [Google buckets](#google-buckets) |
| `shunt.hf` | Hugging Face models, datasets and Spaces, with or without a token: see [Hugging Face](#hugging-face) |

What each of them can do:

| | List folders | Notice changes | Get an old version back | Compare whole files with a checksum |
|---|---|---|---|---|
| Websites | no | if the site sends a strong `ETag` | no | no |
| S3 | yes | if the service sends a strong `ETag`, as Amazon does | no | no |
| Google | yes | yes | if the bucket [keeps old versions](#old-versions) | yes |
| Hugging Face | yes | yes | as long as the repository's history has it | yes |

Leave out what you do not read from. `shunt.s3`, `shunt.gcs` and `shunt.hf` need `shunt.https`, so keep it if you use one
of them. With your own source, you need only `shunt` and no grants.

## Folder options

| Option | Default | Other choice |
|---|---|---|
| `fetch` | `.Whole`: the whole file when it is opened | `.Pieces`: only the parts that are read, when they are read |
| `keep` | `.Memory`: until the `Remote` layer ends | `.Folder("cache")`: in a local folder, for later runs too |
| `data` | `.Newest`: the source is asked at every open | `.Kept`, `.Recording("data.lock")` or `.Locked("data.lock")`: see below |
| `forbidden_is_missing` | `false` | `true`: "forbidden" means "not found", as on S3 buckets that cannot be listed |
| `listing` | `false` | `true`: the folder and the folders inside it can be listed: see below |

- With `.Newest`, every open asks the source for the file's version. Kept bytes are used only if it is unchanged.
- An open file never mixes versions. If it changes while you read it in pieces, the read fails, unless the source can
  still give the old version.
- A file without a version is refused with `.Pieces`. With `.Newest` it is fetched at every open and never saved to a
  folder.
- Only shunt and the user running the program should be able to write to a `.Folder`. Old versions are never
  deleted. You can delete the whole folder when no program uses it. If it cannot be written, reads fail.

- shunt does not start when a source cannot do what an option asks for, such as `listing: true` for a website. The
  `why` of the error `shunt.Folder.Error` tells the reason. Blood shows only the error's name if the program does not catch it.
- While the program runs, `shunt.Control.abilities("/data")?` tells what can be done in a folder.

## When something fails

Code that reads files gets an ordinary file error. shunt knows the reason:

```blood
let line = first_line("/data/ghcnd-countries.txt") catch {
    std.sys.IoError { path, .. } => "failed: ${shunt.Control.why(path)}"
    std.Malformed { .. } => "failed: not text"
}
```

If a library does not pass the file error on, `shunt.Control.last_causes(5)` gives the last five causes, the newest
first. Each one says which operation, path and source, and why.

- Ask inside the `provide` block with `shunt.Remote`. The causes are gone when it ends.
- A file that was looked for and is not there is among the causes, although nothing may be wrong.
- `why` can give an older reason: shunt does not see every failure, such as a file that is not valid text.
- shunt remembers the last 1,000 causes.

These reasons come from the source:

| Reason | What it means | What helps |
|---|---|---|
| `Missing` | The server says that there is no such file. The program sees "not found". | Check the name. |
| `Forbidden` | The key is good, but may not read this file. | Ask for access. |
| `Refused` | The server refuses the key, or does not know the bucket or repository. Or the key is empty, such as from an environment variable that is not set. | Correct the settings. |
| `Changed` | The file was replaced or deleted after shunt saw it. | Open it again. With `.Kept`, `.Recording` or `.Locked`, [accept the new data](#working-offline-and-with-the-same-data-every-time) first. |
| `Unreachable` | There was no answer. | Try again later. |
| `Busy` | The server has too much to do, or a problem of its own. | Try again later, or [add retries](#access-tokens-retries-and-redirects). |
| `BadReply` | The answer is damaged, incomplete or something else than a file. | Look at the text beside it. |
| `BadAddress` | The folder's address has the wrong form, or the source's `endpoint` or `region_name` is empty. | Correct the address or the setting. |
| `CannotList` | A local folder could not hold a name in the listing. | Rename the file. |
| `NoSource` | No installed source has the name that the folder gives. | Install the source, or correct the name. |

Some servers do not say everything:

- A website answers "not found" for every file when the address of the folder is wrong, and some do so for
  [a wrong token](#access-tokens-retries-and-redirects).
- An S3 bucket that may not be listed calls a deleted file "forbidden". With `forbidden_is_missing: true`, shunt reports
  a missing file, or a changed one if the file went away while shunt was reading it.
- Hugging Face refuses whole repositories and never single files, so `forbidden_is_missing` does nothing there.

## Finding files

With `listing: true`, code that lists or walks folders works on remote ones, unchanged:

```blood
// shunt.Folder { path: "/data", source: "noaa", address: "s3://noaa-ghcn-pds", listing: true }
for entry in std.fs_ops.walk_dir("/data/csv/by_year")? {
    if entry.path.ends_with(".csv") { std.sys.Stdio.write_out("${entry.path}\n")? }
}
```

- `shunt.s3` and `shunt.gcs` can list buckets and the folders in them, and `shunt.hf` can list repositories. Websites
  cannot be listed.
- A missing file costs two requests instead of one, because it could be a folder.
- A listing is complete or it fails. It also fails when a local folder could not hold a name, such as a file and a
  folder with the same name. [The cause](#when-something-fails) says which one.
- Listings come in parts of 1,000 names, one after another, so 100,000 files take minutes. If the files change
  meanwhile, a listing can mix old and new. With `.Newest`, every listing asks again.
- Listing does not make reading faster: each file is still asked for when it is opened. The next section helps with that.
  Only [a Hugging Face commit](#hugging-face) needs no question for each file.

## Reading many files, or large ones

Every request waits for the network, so code that opens many files one by one is slow. Fetch the files in parallel
first, then call that code:

```blood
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
- Some connections can fail when you open many. Add retries: see
  [Access tokens, retries and redirects](#access-tokens-retries-and-redirects).

With `fetch: .Pieces`, code that reads a large file from start to end gets more at a time: up to 4 MiB per request, but
never more in advance than it has already read. On a slow connection, a single read can therefore take longer. Code that
jumps around a file gets 64 KiB at a time.

## S3 buckets

`shunt.s3` reads buckets on Amazon S3 and on services that work like it, such as Scaleway or MinIO. A bucket that is open
to everyone needs no keys:

```blood
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "noaa", address: "s3://noaa-ghcn-pds", listing: true }])
    shunt.s3.Source("noaa", shunt.s3.Config {})
    shunt.Remote
} {
    let line = first_line("/data/ghcnd-countries.txt")?
}
```

For a private bucket, give the keys. For a service other than Amazon, also give its endpoint:

```blood
let scaleway = shunt.s3.Config {
    endpoint: .Some("https://s3.fr-par.scw.cloud")
    region_name: "fr-par"
    keys: .Some(shunt.s3.Keys {
        id: std.sys.Env.var("AWS_ACCESS_KEY_ID") ?? ""
        secret: std.Redacted.new(std.sys.Env.var("AWS_SECRET_ACCESS_KEY") ?? "")
    })
}
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "private", address: "s3://my-bucket/reports", listing: true }])
    shunt.s3.Source("private", scaleway)
    shunt.Remote
} {
    let line = first_line("/data/2026.csv")?
}
```

- The keys are used only for the folders of their own source. For two accounts, add two sources with different names.
- shunt does not look for keys, save them or show them in an error. For temporary keys, also set `session_token`. shunt
  does not renew them.
- When the service refuses a key, the cause has its reason, such as `SignatureDoesNotMatch`. This is never taken for
  a missing file. An unknown bucket is refused as well, because that can mean that the region is wrong.
- If the bucket may not be listed, a missing file is "forbidden". Use `forbidden_is_missing` then.
- Local copies are not encrypted, and reading them needs no key. After changing the account or the service, use another
  source name or another local folder. Otherwise the files that were saved before are used.
- S3 needs no redirects. If other folders do, install `shunt.Folders`, with all folders, and `shunt.s3.Source` in an
  outer `provide`, and `http.Client.Redirects` with the rest inside it. Otherwise a redirected request loses its
  signature, so the file looks "forbidden", and the session token goes to the other server.
- For a service on your own computer, use this client instead of `http.Client.Live`:
  `http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true })`.

## Google buckets

`shunt.gcs` reads buckets on Google Cloud Storage. A bucket that is open to everyone needs no login:

```blood
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "landsat", address: "gs://gcp-public-data-landsat/LC08", listing: true }])
    shunt.gcs.Source("landsat", shunt.gcs.Config {})
    shunt.Remote
} {
    let there = std.sys.Fs.list("/data/01")?
}
```

For a private bucket, pass a login:

```blood
let key = std.sys.Fs.read_text("key.json")?
let config = shunt.gcs.Config { login: .Some(.File(std.Redacted.new(key))) }
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "private", address: "gs://my-bucket/reports", listing: true }])
    shunt.gcs.Source("private", config)
    shunt.Remote
} {
    let line = first_line("/data/2026.csv")?
}
```

| Login | When to use it |
|---|---|
| `.Machine` | The program runs on a Google machine and uses its account. Prefer this there: no file can leak. |
| `.File(...)` with a key file | The program runs elsewhere and has a service account. |
| `.File(...)` with gcloud's file | You run the program yourself, after `gcloud auth application-default login`. The file is `~/.config/gcloud/application_default_credentials.json`, or `%APPDATA%\gcloud\application_default_credentials.json` on Windows. |
| `.Token(...)` | You have an access token, such as from `gcloud auth print-access-token`. It ends after about an hour. |

- The login is used only for the folders of its own source. shunt does not look for a login, save it or show it in an
  error, and it never tries without one when a login is refused. Except for `.Token`, it gets new tokens by itself.
- When Google refuses access, the cause has its message. This is never taken for a missing file, and neither is an
  unknown bucket or a closed billing account.
- If the login may not list the bucket, a missing file is "forbidden". Use `forbidden_is_missing` then.
- With a key file, shunt asks for a token that can only read. The token of a gcloud login can do everything you can.
- A new key file can take a minute or more to work. Until then, Google may answer `Invalid JWT Signature`.
- If the reader pays for a bucket, add the project to bill to `Config`, such as `bill_to: .Some("my-project")`.
- Files that are downloaded whole are compared with Google's checksum. Files that Google stores compressed are refused.
- Local copies are not encrypted, and reading them needs no login. After changing the account, use another source name or
  another local folder.
- Blood cannot make the signature that key files need, so shunt does. Somebody who can measure how long this takes on
  the same computer may learn something about the key.
- If the program follows redirects and Google's sign-in service ever redirected to another server, the login would go
  there too. The token never does.

### Old versions

If a bucket keeps old versions, a file that is replaced while you read it in pieces can still be read to its end, and
`.Locked` gets the recorded version back even without a local copy.

To open a version yourself, add `versions_in_names: true` to `Config` and write its number after the name:
`/data/2026.csv#1642651542972116`. `gcloud storage ls --all-versions` shows the numbers.

- A file whose own name ends in `#` and digits cannot be read then, and listing its folder fails.
- Listings do not show old versions.
- After turning this on or off, use another source name, or another local folder and lockfile. shunt remembers what it
  found under a name before.

## Hugging Face

`shunt.hf` reads models, datasets and Spaces. Public ones need no token:

```blood
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "glue", address: "hf://datasets/nyu-mll/glue/cola", listing: true }])
    shunt.hf.Source("glue", shunt.hf.Config {})
    shunt.Remote
} {
    let files = std.sys.Fs.list("/data")?
}
```

For a private repository, pass an access token:

```blood
let config = shunt.hf.Config { token: .Some(std.Redacted.new(std.sys.Env.var("HF_TOKEN") ?? "")) }
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "private", address: "hf://datasets/my-name/reports", listing: true }])
    shunt.hf.Source("private", config)
    shunt.Remote
} {
    let line = first_line("/data/2026.csv")?
}
```

| To read | Write this address |
|---|---|
| A model | `hf://owner/name` |
| A dataset or a Space | `hf://datasets/owner/name` or `hf://spaces/owner/name` |
| A folder in it | `hf://datasets/owner/name/folder` |
| A branch or a tag | `hf://datasets/owner/name@v2/folder` |
| A branch with a `/` in its name | `hf://owner/name@feature%2Fx`. Write `@refs/convert/parquet` and `@refs/pr/1` as they are. |
| A commit | `hf://owner/name@` and all digits of the commit |

- The owner is always needed: `hf://openai-community/gpt2`, not `hf://gpt2`. Storage buckets are not supported.
- Without a commit, every open asks for the newest file. Files that are opened before and after a change can then come
  from different commits.
- Hugging Face limits the number of requests. A token raises the limit. A full commit in the address needs far fewer:
  shunt asks once about a folder with up to 1,000 entries, or once about each file in a larger one that was not listed.
- Make a token that can only read, at <https://huggingface.co/settings/tokens>. It is used only for the folders of its
  own source. shunt does not look for a token, save it or show it in an error, and it never tries without one when a
  token is refused.
- The token goes only to `huggingface.co`, not to the servers that send the files. You do not need
  `http.Client.Redirects` here. If you install it, do not set `strip_sensitive_cross_origin: false`: the token would go to
  those servers too.
- When Hugging Face refuses access, the cause has its reason. This is never taken for a missing file, and neither is an
  unknown repository or branch. Without a token, an unknown or private repository gives `Invalid username or password`.
- Hugging Face ignores a wrong token for a public repository, so shunt cannot tell you about it there.
- If you must accept terms first, everyone can list the names, but reading a file fails until your account has accepted
  them.
- Files that are downloaded whole are compared with the hash that Hugging Face publishes. Files in `.Pieces` are not.
- A whole file needs as much memory as its size. For very large ones, use `.Pieces`.
- A file that is replaced while you read it in pieces can still be read to its end, and `.Locked` gets the recorded
  version back even without a local copy, as long as the repository's history has it.
- Local copies are not encrypted, and reading them needs no token. After changing the account, use another source name or
  another local folder.

## Access tokens, retries and redirects

For a website that needs an access token, set `token` in `shunt.https.Config`. It is sent with every request for the folders of its own source, and with no
others. Retries and redirects come from Blood's `http` package. Put them between the HTTP client and the sources:

```blood
provide { std.sys.Host, std.tasks.PoolTasks, http.DnsLookup, http.Client.Live } {
    provide {
        http.Client.Redirects(http.RedirectConfig {})
        http.Client.Retry(http.RetryConfig.backoff(http.BackoffOptions {}))
    } {
        provide {
            shunt.Folders([
                shunt.Folder { path: "/data", source: "web", address: "https://noaa-ghcn-pds.s3.amazonaws.com" },
                shunt.Folder { path: "/private", source: "private", address: "https://example.com/files" },
            ])
            shunt.https.Source("web", shunt.https.Config {})
            shunt.https.Source("private", shunt.https.Config { token: .Some(std.Redacted.new(token)) })
            shunt.Remote
        } {
            let line = first_line("/data/ghcnd-countries.txt")?
        }
    }
}
```

- `Redirects` follows redirects, which some sites need, such as GitHub for the files of a release. They can lead outside
  the listed address. The token does not go to another server.
- `Retry` tries up to 3 times when a connection fails or the server is busy. It works for the other sources too.
- A site that answers 401 refuses the token, and that is an error. Some sites answer 403 instead. With
  `forbidden_is_missing`, a wrong token then looks like a missing file.
- Some sites, such as GitHub, answer "not found" for a private file when the token is wrong or not there. shunt then
  reports a missing file.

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
- The lockfile cannot bring old data back: if the file changed and there is no local copy, reading it fails. Only
  [Google buckets that keep old versions](#old-versions) and [Hugging Face](#hugging-face) can. Give locked data a local
  folder of its own, so that refreshing something else does not delete the only copy.
- The lockfile contains the addresses, so do not put a secret in one.
- Downloads of whole files are checked by their SHA-256. Files in `.Pieces` rely on the version the source gives.
  Copies of whole files in the local folder are not checked again: if one may be damaged, delete the folder.

## Your own source

Write a layer of `shunt.Source`. [acceptance/disk_source.blood](acceptance/disk_source.blood) is a short example, without
settings. In a package, call the layer `Source` and give it a `name` and a `Config`, like the packages here.

- `describe` gives a file's size and version. Give a version only if it changes whenever the bytes do. When only a folder
  has the name, answer `Missing`.
- `fetch` gives the bytes of the file or of a range, and the version they came from. A range can be as long as the file.
- `list` gives what is directly in a folder. Without listings, answer `CannotList`.
- `abilities` says what your source can do. shunt checks the folder options against it.
- Pass requests for other source names on to `shunt.Source`, in all four. Write them all out: with `..`, shunt does not
  notice that one is missing.
- [When something fails](#when-something-fails) tells which failure to answer. `Busy` and `Refused` say nothing about the
  file, and never answer `Missing` for them.
- If the source works over HTTP, use the functions in [shunt/https/requests.blood](shunt/https/requests.blood). They send
  the requests and check that a reply holds exactly the bytes that were asked for. All packages here use them.
- If the source itself uses `std.sys.Fs`, install it in a `provide` outside the one with `shunt.Remote`, and
  `shunt.Folders` with it. `shunt.Folders` ends the chain of sources, so a second one inside would hide the sources
  outside.
- To use a source without `shunt.Remote`, such as in a test, install `shunt.Folders([])` with it.
- Name a package `shunt_sftp`, not `shunt.sftp`: Blood reserves `shunt.` for this project.

## Limits

- Everything outside the listed folders is refused, local disk included. But a library to which you grant `.Fs`
  can bypass shunt and open the real disk.
- Without `listing: true`, listing a folder fails, and folders inside it are not recognized.
- Paths with `..` are refused, every file has the same date, `lock` always succeeds, and memory mapping fetches
  the whole file.
- Each file is checked separately, so files of one dataset can come from different releases. Only a full commit in a
  Hugging Face address prevents that.
- Websites and S3 rely on the server's strong `ETag`: a change the server does not report goes unnoticed. Compressed
  replies are refused.
- Redirects are errors unless you install `http.Client.Redirects`. Only `shunt.hf` follows them by itself.
- Blood's TLS code is unaudited and supports only TLS 1.3. Website tokens, session tokens, gcloud logins, Google tokens
  and Hugging Face tokens are sent over it. An S3 secret and the key in a key file are never sent.
- SQLite needs about 20 requests to open a database and 4 per query, so use a client that reuses connections,
  such as `http.Client.Live`. Reopen the database after it is replaced. WAL mode works unless there is a `-shm`
  file.

## Development

```
blood pkg fetch                    # once, to download the packages
blood test --skip-tag live --skip-tag minio --skip-tag google --skip-tag huggingface    # no internet needed
blood test acceptance --tag live
acceptance/minio.sh                # S3 with keys, needs Docker
acceptance/google.sh MY-PROJECT    # Google with every login, needs gcloud and costs a few cents
acceptance/hugging_face.sh         # a private Hugging Face dataset, needs uv and two tokens
acceptance/outside.sh              # the last commit, as another project gets it
```

This project does not accept outside contributions.

## License

[MIT](LICENSE)
