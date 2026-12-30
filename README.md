# shunt

[![Tests](https://github.com/gortech/shunt/actions/workflows/tests.yml/badge.svg)](https://github.com/gortech/shunt/actions/workflows/tests.yml)

shunt lets [Blood](https://github.com/anomalyco/blood) code that works with local files work with remote ones, unchanged.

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

For another kind of storage, only the source and the address change. When something fails,
[ask shunt why](#when-something-fails).

[examples/query](examples/query/main.blood) is a complete program. It asks a 481 MB SQLite database on Hugging Face one
question and downloads 0.4 MB of it. The SQLite library does not know that the file is remote. To try it, download this
repository and run `blood run examples/query`.

Remote files are only read, unless you [allow more](#writing) for a folder. That works for S3, Google and Hugging Face.

shunt is at an early stage, so its API can change at any time.

## Setup

You need [Blood 0.0.26](https://github.com/anomalyco/blood#get-started). Add this to your `package.blood`, then run
`blood pkg lock`:

```blood
deps: [
    Dep { name: "shunt", source: .Git { url: "https://github.com/gortech/shunt", branch: "main", path: "shunt" }, caps: [.Clock, .Fs, .Scheduler] }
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

| | List folders | Notice changes | Get an old version back | Compare whole files with a checksum | Give a file's date | [Write](#writing) |
|---|---|---|---|---|---|---|
| Websites | no | if the site sends a strong `ETag` | no | no | if the site sends `Last-Modified` | no |
| S3 | yes | if the service sends a strong `ETag`, as Amazon does | no | no | yes | yes |
| Google | yes | yes | if the bucket [keeps old versions](#old-versions) | yes | yes | yes |
| Hugging Face | yes | yes | as long as the repository's history has it | yes | yes: when it was last committed | yes |

A file without a date, and every folder, has the date 1 January 1970.

Leave out what you do not read from. `shunt.s3`, `shunt.gcs` and `shunt.hf` need `shunt.https`, so keep it if you use one
of them. With your own source, you need only `shunt` and no grants.

## Folder options

| Option | Default | Other choice |
|---|---|---|
| `fetch` | `.Whole`: the whole file when it is opened | `.Pieces`: only the parts that are read, when they are read |
| `keep` | `.Memory`: until the `Remote` layer ends, or until nothing needs an old version any more | `.Folder("cache")`: in a local folder, for later runs too |
| `data` | `.Newest`: the source is asked at every open | `.Kept`, `.Recording("data.lock")` or `.Locked("data.lock")`: see below |
| `forbidden_is_missing` | `false` | `true`: "forbidden" means "not found", as on S3 buckets that cannot be listed |
| `listing` | `false` | `true`: the folder and the folders inside it can be listed: see below |
| `retries` | up to 3 tries, with waits of 0.5 and 1 second | such as `shunt.Folder.Retries { tries: 5, first_wait_ms: 1000 }`: see [retries](#access-tokens-retries-and-redirects) |
| `writes` | `.Nothing` | `.Add`, `.Replace` or `.Delete`: see [writing](#writing) |
| `strict` | `true` | `false`: see [deleting on services like MinIO](#deleting-on-services-like-minio) |

- With `.Newest`, every open asks the source for the file's version. Kept bytes are used only if it is unchanged.
- An open file never mixes versions. If it changes while you read it in pieces, the read fails, unless the source can
  still give the old version.
- A file without a version is refused with `.Pieces`. With `.Newest` it is fetched at every open and never saved to a
  folder.
- Only shunt and the user running the program should be able to write to a `.Folder`. Old versions stay there until
  you [remove them](#removing-old-copies). If it cannot be written, reads fail.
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
| `Changed` | The file was replaced or deleted after shunt saw it. | Open it again. With `.Kept` or `.Recording`, [refresh it](#getting-new-data) first. With `.Locked`, refresh it while recording. |
| `Unreachable` | There was no complete answer, although shunt [tried again](#access-tokens-retries-and-redirects). | Check the connection, or try later. |
| `Busy` | The server has too much to do, or a problem of its own, although shunt [tried again](#access-tokens-retries-and-redirects). | Try later, or set more tries. |
| `BadReply` | The answer is damaged or something else than a file, such as [a redirect](#access-tokens-retries-and-redirects). | Look at the text beside it. |
| `BadAddress` | The folder's address has the wrong form, the source's `endpoint` is no web address, or its `endpoint` or `region_name` is empty. | Correct the address or the setting. Keys and passwords do not belong in an address. |
| `CannotList` | A local folder could not hold a name in the listing. | Rename the file. |
| `NoSource` | No installed source has the name that the folder gives. | Install the source, or correct the name. |

Some servers do not say everything:

- shunt first asks a website about a file with `HEAD`, which does not download it. If the site answers "not found" to that, the
  file counts as missing, even if the site would send it.
- If a website refuses `HEAD` and always sends whole files, shunt can only read files of up to 1 MiB there.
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
- Some connections can fail when you open many. shunt tries those files again: see
  [Access tokens, retries and redirects](#access-tokens-retries-and-redirects).

With `fetch: .Pieces`, code that reads a large file from start to end gets more at a time: up to 4 MiB per request, but
never more in advance than it has already read. On a slow connection, a single read can therefore take longer. Code that
jumps around a file gets 64 KiB at a time.

## Writing

Say for each folder what the program may change:

| `writes` | The program may |
|---|---|
| `.Nothing` | only read. This is the default. |
| `.Add` | add files that are not there yet |
| `.Replace` | also replace files |
| `.Delete` | also delete and rename files |

Code that saves a file in one step then works, unchanged. The file has arrived when the function returns:

```blood
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "private", address: "s3://my-bucket/reports", writes: .Replace }])
    shunt.s3.Source("private", config)
    shunt.Remote
} {
    std.sys.write_text("/data/today.txt", "42")?
}
```

**shunt never replaces or deletes a change by somebody else.** Your program reads `index.json`, a colleague saves a new one,
and then your program saves its own: this fails with the reason `Changed`, and your colleague's file stays. What counts is
the version that the program saw last. If it never looked at the file, that is the one from just before saving.

- It works for `write`, `write_text`, `write_atomic`, `write_durable`, `AtomicFile`, copying one file, and with `.Delete`
  also for `remove` and `rename`. Everything else needs [a set of changes](#many-changes-together), such as writing in
  the middle of a file, or deleting a whole folder.
- On S3 and Google, a replaced or renamed file, or one that is copied within its source, keeps its content type, its
  caching rule and the notes that people added to it. New content does not get the checksums and dates that rclone, s3cmd,
  s3fs or gsutil have noted for the old one. Its tags, its own access rules, its storage class, its own encryption key and
  an S3 website redirect are lost.
- On S3, if somebody edits these details at the same moment as the program replaces the file, their edit is lost.
- A file that already has the same content is not sent again.
- If the answer to an upload gets lost, shunt looks whether the file has arrived.
- Renaming and copying download the file and send it again, except for [large files on S3](#large-files-on-s3). The old
  name is deleted last.
- A file can only be renamed within one source, because two sources can lead to the same file. Copy it instead, and delete
  the old one only if these are really two files.
- A file cannot have the name of a folder, or be inside another file.
- A folder disappears with its last file. Some buckets also have empty folders of their own. shunt cannot delete these.
- Tasks of one program that save the same file take turns, and the last one wins.
- The key must be able to read as well. If the bucket may not be listed, use `forbidden_is_missing`.
- Sending a file needs several times its size in memory, and it can have up to 5 GB. Both do not hold for
  [large files on S3](#large-files-on-s3).
- `std.fs_ops.write_atomic` does not work through shunt. It writes to the real disk.

### Many changes together

A program that writes several files can fail in the middle. With a set of changes, nothing is sent until you publish it:

```blood
fn add_month(rows: str) needs { std.sys.Fs, shunt.Control, shunt.SetFiles, std.tasks.Tasks } fails { std.sys.IoError, shunt.Changes.Error } {
    let changes = shunt.start()
    try {
        provide { shunt.Unsent(changes.inside()) } {
            // Any code that works with files, also in several tasks.
            std.sys.write_text("/data/2026-12.csv", rows)?
            std.sys.write_text("/data/index.txt", "2026-12")?
            std.sys.Fs.remove("/data/draft.csv")?
        }
    } catch { e => { shunt.discard(move changes); fail e } }
    shunt.publish(move changes)?
}
```

- Inside, writing in place, appending, locks, and renaming or deleting whole folders work as on a disk. Making links,
  changing a file's date and `std.sys.Fs.exchange` stay errors. Code outside, and everybody else, goes on seeing the old
  files.
- If the code inside fails, `discard` throws its changes away. A program that forgets both `publish` and `discard` does
  not compile.
- If something did not arrive, `publish` fails, and `failed` in its error lists every such file with the reason.
- On Hugging Face, all files arrive in one commit, or none of them does. If one file cannot be sent, the others are
  `Held`.
- S3 and Google cannot change several files in one step. shunt sends 32 at a time, so others can see some of the new files
  before the rest, and after a failure some have arrived. Run the work again: what has arrived is not sent twice.
- Work that renames or deletes must first look what is already done. For example, it renames `data.csv` to `old.csv` only if
  there is no `old.csv` yet. Otherwise the second run would replace `old.csv` with the new data.
- Files are deleted last, and only if everything else has arrived. If you renamed a file and wrote a new one under its old
  name, the old content is safe under the new name first.
- A set keeps each file as it saw it first. If somebody else changes it meanwhile, publishing gives `Changed` for it.
- Close every changed file before publishing. Otherwise nothing is sent.
- If you catch an error inside, shunt does not know that a file is only half written, and sends it.
- A set inside another one gives its changes to the outer one.
- Unsent changes are in memory, or in the local folder with `keep: .Folder`. They are gone when the program ends. After a
  crash, [`shunt.clean`](#removing-old-copies) removes what is left in the folder.

**SQLite** can change a database inside a set. shunt downloads it, SQLite works on the copy, and publishing sends the whole
file. For a database of more than 5 MiB on S3, [much less is moved](#large-files-on-s3).

```blood
provide { shunt.Unsent(changes.inside()) } {
    let db = bsqlite.Database.open_rw("/data/items.db")?
    defer bsqlite.Database.close(move db)
    let _ = db.exec("INSERT INTO items VALUES (9000, 'new')")?
}
```

Upload a database only after closing it. If there is still a file such as `items.db-wal` or `items.db-journal` next to it
in the bucket, do not change it in a set: if the connection ends while it is published, the new database and the old extra
file do not fit together, and rows can be lost.

### Large files on S3

S3 can put a file together from parts of 5 MiB, and copy the parts that are still the same. So shunt does not send the
whole file again:

| What a program does | What is sent |
|---|---|
| It changes a file of more than 5 MiB in a set | only the parts with a change |
| It renames or copies such a file to a folder of the same source, in a set or not | nothing, because S3 copies it |
| It adds a file of more than 40 MiB, or replaces one with new content | all of it, with 8 parts at a time in a set |

With `fetch: .Pieces`, a set also downloads only what the program reads, and the rest of each part that it changes. With
`.Whole`, it downloads the file once.

This adds a row to a large database:

```blood
// shunt.Folder { path: "/data", source: "private", address: "s3://my-bucket", fetch: .Pieces, writes: .Replace }
provide { shunt.Unsent(changes.inside()) } {
    let db = bsqlite.Database.open_rw_trusted("/data/items.db")?
    defer bsqlite.Database.close(move db)
    let _ = db.exec("INSERT INTO items VALUES (9000, 'new')")?
}
```

- We measured it with a database of 546 MB that has an index: 23 MB went over the network in both directions together.
- Use `open_rw_trusted` for this. `open_rw` checks the whole database for damage first, and so downloads all of it.
- It saves nothing when the changes are everywhere. In such a database with 100 parts, 10 new rows changed 12 parts, 100 rows
  about 70, and 1,000 rows all of them, because their index entries are in random places.
- If somebody else saves the file while a set works on it, reading a part that is not downloaded yet fails with `Changed`,
  too.
- Everybody sees the old file until the new one is complete. If a part cannot be sent, shunt removes the others.
- A part is in memory while it is sent, not the whole file. With `keep: .Folder`, unsent changes and what was downloaded
  are not in memory either.
  `std.sys.Fs.write` gets the whole content at once, so write a very large file piece by piece, in a set or with `AtomicFile`.
- After renaming a file that was never read, a lockfile of a `.Whole` folder has no checksum for it. Read it once more
  with `.Recording`. A recording downloads a file that it copies for the first time, so that a locked run can read it.

**Unfinished uploads.** If a program crashes while it sends parts, they stay in the bucket. Nobody sees them, but they cost
storage. This rule of the bucket removes them after 7 days. Set it with
`aws s3api put-bucket-lifecycle-configuration --bucket my-bucket --lifecycle-configuration file://rule.json`, which replaces
the rules that are there:

```json
{ "Rules": [{ "ID": "unfinished uploads", "Status": "Enabled", "Filter": { "Prefix": "" }, "AbortIncompleteMultipartUpload": { "DaysAfterInitiation": 7 } }] }
```

**Permissions.** The key needs `s3:GetObject`, `s3:PutObject` and `s3:AbortMultipartUpload`, for listings `s3:ListBucket`, and
to delete or rename `s3:DeleteObject`. For services other than Amazon, it also needs `s3:ListMultipartUploadParts`.

**Other services.** Amazon says in its manual that it checks for changes by others here, too. Any other service is tested
before the first large file is sent, with an upload that is never finished. We tested MinIO, and it does all of this. If a
service cannot copy parts safely, all parts are sent. If it does not check for changes, or the key may not list parts, every
file goes in one request, and one of more than 5 GB is refused. The test cannot show whether a service checks that a new file
is not there yet, so shunt looks once more directly before it finishes one.

Some services take only 1,000 parts for one file, such as Scaleway, so shunt sends no more than that to every service
except Amazon. From about 5 GB on, the parts are therefore larger there: about 100 MB for a file of 100 GB. A set sends up to
8 of them at once, which then needs about 800 MB of memory. On Amazon, 10,000 parts are allowed.

In a bucket that encrypts with its own key (KMS), shunt cannot recognize its own file by the version. If the last answer gets
lost, the result there is `MayHaveArrived`.

### Deleting on services like MinIO

shunt sends every change with a condition, such as "only if the file still has this version". The service itself checks it,
so nobody can be faster. But not every service does:

- **Amazon, Google and Hugging Face** say in their manuals that they check it for adding, replacing and deleting.
- **MinIO** checks it for adding and replacing. We tested this. It ignores it for deleting.
- **Other services** are tested by shunt when the program starts, with a request that must be refused. If one ignores
  the condition for replacing, or gives no clear answer, the program does not start, and an empty file such as
  `.shunt-check-1735689600000000000` can be left in the folder. This test cannot show whether a service checks it for adding.
  It also asks only about a file that does not exist. To try a service with a real file as well, run `acceptance/s3.sh` from
  shunt's repository with a bucket of yours. If it prints that the service says `PUT 200` to replacing an outdated version, do
  not let programs write there.

With `writes: .Delete`, the program does not start on a service like MinIO. With `strict: false`, it does: shunt then
compares the version itself, directly before it deletes. If somebody saves the file in the short moment between the two,
their change is lost.

### When a change fails

Besides [the reasons from the source](#when-something-fails), these can come up:

| Reason | What it means | What helps |
|---|---|---|
| `ReadOnly` | The folder has no `writes`. | Set it, if the program may change files there. |
| `LevelTooLow` | The folder's `writes` does not allow this change. | Allow more, if that is what you want. |
| `NeedsChanges` | This cannot be sent as one finished file. | Use a set of changes. |
| `Changed` | Somebody else changed the file after the program saw it. | Read it again and repeat the work. With `.Kept` or `.Recording`, [refresh it](#getting-new-data) first. |
| `MayHaveArrived` | The connection ended, and nobody knows whether the change was made. | Read the file again, and save it only if your change is missing. |
| `TooLarge` | The service takes a file of this size only in parts, and shunt cannot use parts there. | Use smaller files, or another service. |
| `BothNames` | A renamed file is there under its new name, and the old one can still be there, too. | Look at the old one. If it is there and nobody has saved it again, delete it. |
| `OtherSource` | A file cannot be renamed between two sources. | Copy it, and delete the old one only if these are two files. |
| `StillOpen` | A changed file was still open for writing, so nothing was sent. | Close it before publishing. |
| `Held` | The file was not sent, because another one that belongs to it or must come first did not arrive. Or files swapped their names, which only Hugging Face can do safely, within one repository. | Look at the reason of the other file. Swap names in two sets. |
| `SetIsOver` | The set was already published or discarded. | Start a new one. |
| `Exists` | A file or folder with this name is in the way. | Choose another name. |
| `NoVersion` | The source gives no version, so shunt could not notice other changes. | Delete the file there and add it again. |

If two parts of a program read a file at different times, only the later version counts. The part that read the older one
can then replace the newer one.

## S3 buckets

`shunt.s3` reads and writes buckets on Amazon S3 and on services that work like it, such as Scaleway or MinIO. A bucket that is open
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
- A file that is stored compressed, with a `Content-Encoding` such as `gzip`, is given as it is stored. Your program has to
  unpack it. When the program replaces such a file, the new one no longer has this mark.
- Local copies are not encrypted, and reading them needs no key. After changing the account or the service, use another
  source name or another local folder. Otherwise the files that were saved before are used.
- Amazon redirects only when `region_name` is wrong, and the cause then names the right region. For a service that sends
  downloads from another server, set `redirects: true`: see
  [Access tokens, retries and redirects](#access-tokens-retries-and-redirects).
- For a service on your own computer, use this client instead of `http.Client.Live`:
  `http.ClientFetch(http.ClientFetchConfig { allow_http: true, allow_private_ips: true })`.

## Google buckets

`shunt.gcs` reads and writes buckets on Google Cloud Storage. A bucket that is open to everyone needs no login:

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
- With a key file, shunt asks for a token that can only read, unless one of the source's folders is writable. The token of
  a gcloud login can do everything you can.
- A new key file can take a minute or more to work. Until then, Google may answer `Invalid JWT Signature`.
- If the reader pays for a bucket, add the project to bill to `Config`, such as `bill_to: .Some("my-project")`.
- Files that are downloaded whole are compared with Google's checksum. Files that Google stores compressed are refused.
- Local copies are not encrypted, and reading them needs no login. After changing the account, use another source name or
  another local folder.
- Blood cannot make the signature that key files need, so shunt does. Somebody who can measure how long this takes on
  the same computer may learn something about the key.
- The sign-in does not use the program's HTTP client but a connection of its own, which follows no redirects. So the
  login goes to Google and nowhere else, and settings of your client, such as a proxy, have no effect on it.

### Old versions

If a bucket keeps old versions, a file that is replaced while you read it in pieces can still be read to its end, and
`.Locked` gets the recorded version back even without a local copy.

To open a version yourself, add `versions_in_names: true` to `Config` and write its number after the name:
`/data/2026.csv#1642651542972116`. `gcloud storage ls --all-versions` shows the numbers.

- A file whose own name ends in `#` and digits cannot be read then, and listing its folder fails.
- Listings do not show old versions.
- Old versions cannot be changed, so a name that ends like this cannot be written.
- After turning this on or off, use another source name, or another local folder and lockfile. shunt remembers what it
  found under a name before.

## Hugging Face

`shunt.hf` reads and writes models, datasets and Spaces. Public ones need no token:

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
  with 100 files in a folder, 1 request tells shunt about all of them, and with 1,000 files, 10. In a folder with more
  than 1,000 entries, each file that is opened costs one more. If you list it first, it is one for every 100 entries.
- Make a token at <https://huggingface.co/settings/tokens>, and let it only read unless you want to
  [write](#writing-to-hugging-face). It is used only for the folders of its own source. shunt does not look for a token,
  save it or show it in an error, and it never tries without one when a token is refused.
- Hugging Face sends files from other servers, so this source always follows redirects. The token goes only to
  `huggingface.co`.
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

### Writing to Hugging Face

Set `writes` for the folder, and use a token that may write to this repository. Every change is a commit. Save files in
[a set](#many-changes-together), and all of them go into one commit:

```blood
// shunt.Folder { path: "/data", source: "private", address: "hf://datasets/my-name/reports", writes: .Delete }
let changes = shunt.start()
try {
    provide { shunt.Unsent(changes.inside()) } {
        std.sys.write_text("/data/2026-12.csv", rows)?
        std.sys.Fs.rename("/data/draft.md", "/data/README.md")?
    }
} catch { e => { shunt.discard(move changes); fail e } }
shunt.publish(move changes)?
```

- Without a set, each saved file is a commit of its own. The history then gets long, a Space starts again after each one,
  and Hugging Face refuses more commits when there were too many in an hour.
- shunt writes the commit's message, such as `Add 2026-12.csv` or `Change 12 files`.
- The address must name a branch that is there, or none for `main`. With a tag, a commit or `refs/pr/1`, the program does
  not start.
- If somebody else commits other files at the same time, shunt makes its commit after theirs. Only a change of the same
  files gives `Changed`.
- Hugging Face decides which files are large. shunt uploads them first, up to 8 at a time, and then makes the commit.
  Running the work again does not upload them twice.
- The small files of a commit must fit into memory together. Hugging Face advises at most 50 to 100 files in one commit.
  With hundreds of large ones, the commit can take too long. Split them into several sets.
- For a large set, use `retries: shunt.Folder.Retries { tries: 10 }`. Hugging Face refuses requests for some minutes when
  there were too many.
- `MayHaveArrived` means here that the commit got no answer, and that shunt could not find out whether it was made. Run
  the work again: it sends only what is not there.
- shunt cannot upload large files to repositories that take them only over Xet, Hugging Face's newer storage. The reason
  is then `Refused`, and nothing is changed.
- Hugging Face can change `.gitattributes` in the same commit, to note which files are large.

## Access tokens, retries and redirects

**Access tokens.** For a website that needs one, set `token`. It is sent with every request for the folders of its own
source, and with no others:

```blood
shunt.https.Source("private", shunt.https.Config { token: .Some(std.Redacted.new(token)) })
```

- A site that answers 401 refuses the token, and that is an error. Some sites answer 403 instead. With
  `forbidden_is_missing`, a wrong token then looks like a missing file.
- Some sites, such as GitHub, answer "not found" for a private file when the token is wrong or not there. shunt then
  reports a missing file.

**Retries.** When a source is busy or cannot be reached, or the connection breaks, shunt asks again: up to 3 times in all,
after 0.5 and 1 second. This works for every source. Each folder can have its own setting:

```blood
shunt.Folder { path: "/data", source: "web", address: "https://example.com/files", retries: shunt.Folder.Retries { tries: 1 } }
```

- `tries` is 1 to 10, and 1 turns retries off. `first_wait_ms` is the first wait, and each wait is twice as long as the one
  before.
- An error can take a while: with 3 tries, about 30 seconds when no connection can be made, and 90 seconds when the
  server accepts it and then says nothing.

**Redirects.** Some servers send you on to another one for the file, such as GitHub for the files of a release. That is an
error unless you allow it, because the other server can be anywhere:

```blood
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "github", address: "https://github.com/jqlang/jq/releases/download/jq-1.8.1" }])
    shunt.https.Source("github", shunt.https.Config { redirects: true })
    shunt.Remote
} {
    let line = first_line("/data/sha256sum.txt")?
}
```

- `shunt.s3` and `shunt.gcs` have the same setting. `shunt.hf` needs none and always follows.
- The other server does not get the token, the keys or the login. If you have set one, a refusal by that server is an
  error and never a missing file. Without one, its "not found" means that the file is missing.
- Some sites send you to a login page instead of refusing. shunt cannot tell this page from the file.

Do not add `http.Client.Redirects` or `http.Client.Retry` from Blood's `http` package. shunt does not see what they do:
redirects are then followed even where you did not allow them, the tries multiply, and the session token of temporary S3
keys goes to the other server. Nobody can use it without the secret key.

## Working offline, and with the same data every time

With `data: .Kept`, a file stays as it was when you first read it, and a file that was missing stays missing. shunt
asks the source only for what it does not have, and never tells you that a file is out of date. You decide
[when to get new data](#getting-new-data).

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
- A folder that was looked for before `listing` was on is remembered as missing until you refresh it.
- To work offline, use `keep: .Folder`. Only what was read before is there.
- The lockfile cannot bring old data back: if the file changed and there is no local copy, reading it fails. Only
  [Google buckets that keep old versions](#old-versions) and [Hugging Face](#hugging-face) can.
- The lockfile contains the addresses, so do not put a secret in one.
- Downloads of whole files are checked by their SHA-256. Files in `.Pieces` rely on the version the source gives.
  Copies of whole files in the local folder are not checked again: if one may be damaged, delete the folder.

### Getting new data

`shunt.refresh` gets the newest version of a file, and returns what failed:

```blood
// shunt.Folder { path: "/data", source: "noaa", address: "s3://noaa-ghcn-pds", data: .Kept, listing: true }
let failed = shunt.refresh("/data/ghcnd-countries.txt")
for cause in failed { std.sys.Stdio.write_out("${cause.path}: ${cause.why}\n")? }

let failed_below = shunt.refresh("/data/csv", deep: true)
```

- For a folder, it gets the names that are now in it. With `deep: true`, it also refreshes everything below the folder
  that shunt remembers. A new file is not downloaded until it is read.
- For a SQLite database, refresh its folder with `deep: true`, not the file alone. SQLite also looks for files next to it, such
  as `items.db-wal`, and shunt remembers whether they are there.
- A changed file is downloaded at once, or when it is read with `.Pieces`. An unchanged one is not downloaded again.
- What cannot be refreshed stays as it was, and does not stop the others. A file that is gone is "not found" from then on.
- With `.Recording`, the lockfile gets the new versions. With `.Locked`, refreshing is an error, and with `.Newest`, there
  is nothing to do.
- A file that is open keeps its version. So does another program that is running and has seen the file: it gets the new
  one when it starts again.
- Without a version from the source, only whole files can be refreshed, and each time they are downloaded again.

### Removing old copies

`shunt.clean` removes the copies of older versions from a local folder, and what a crash has left of unsent changes. It
returns how many bytes that was. Call it when no program uses the folder, and outside of the `provide` with `shunt.Remote`:

```blood
let freed = shunt.clean("cache", lockfiles: ["data.lock"])?
```

It keeps what `.Kept` uses, every version in the lockfiles that you give, and the version of every file that was saved
last. Files that are not from shunt stay too.

- It removes nothing and fails while a program uses the folder, when a lockfile cannot be read, and when a lockfile was
  used with the folder and you did not give it. The error names the lockfile.
- If a lockfile was deleted or moved, write its old path in `forget`: `shunt.clean("cache", forget: ["old/data.lock"])?`.
  What only this lockfile needs is then removed.
- shunt knows a lockfile by its path. If two are used at the same path, such as in two containers or on two Git branches,
  it cannot tell them apart, and keeps only what the one that is there now needs.
- A program that may not write to the folder can read from it, but leaves no sign of its lockfile there. Give that one
  yourself.
- To remove everything, delete the folder when no program uses it.

## Your own source

Write a layer of `shunt.Source`. [acceptance/disk_source.blood](acceptance/disk_source.blood) is a short example, without
settings. In a package, call the layer `Source` and give it a `name` and a `Config`, like the packages here.

- `describe` gives a file's size and version, and its date as `modified` if you know it. Give a version only if it changes
  whenever the bytes do. When only a folder has the name, answer `Missing`.
- `fetch` gives the bytes of the file or of a range, and the version they came from. A range can be as long as the file.
- `list` gives what is directly in a folder. Without listings, answer `CannotList`.
- `abilities` says what your source can do. shunt checks the folder options against it.
- To make it writable, let the same layer also provide `shunt.Writer`. [shunt/writer.blood](shunt/writer.blood) says what its
  functions have to do. If `checks` gives a text for `together`, shunt hands over all files of a set at once, for one
  step. A source that only reads does without.
- Pass requests for other source names on to `shunt.Source`, and to `shunt.Writer`, in all of them. Write them all out: with `..`, shunt does not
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
- Paths with `..` are refused, `lock` always succeeds in folders that are only read, and memory mapping fetches the whole
  file.
- A date alone does not show whether a file changed: some sites give a new one for the same bytes.
- Each file is checked separately, so files of one dataset can come from different releases. Only a full commit in a
  Hugging Face address prevents that.
- Websites and S3 rely on the server's strong `ETag`: a change the server does not report goes unnoticed. A
  website's compressed replies are refused.
- Blood's TLS code is unaudited and supports only TLS 1.3. Website tokens, session tokens, gcloud logins, Google tokens
  and Hugging Face tokens are sent over it. An S3 secret and the key in a key file are never sent.
- Locks in a writable folder work between the parts of one program, not between programs.
- SQLite needs about 20 requests to open a database and 4 per query, so use a client that reuses connections,
  such as `http.Client.Live`. Reopen the database after it is replaced. Outside of a set, WAL mode works unless there is a
  `-shm` file.

## Development

```
blood pkg fetch                    # once, to download the packages
blood test --skip-tag live --skip-tag bucket --skip-tag google --skip-tag huggingface --skip-tag s3    # no internet needed
blood test acceptance --tag live
acceptance/local.sh                # S3 and Hugging Face on local servers, needs Docker on Linux and uv, but no account
acceptance/keys_test.sh            # how the scripts below keep your keys
acceptance/outside.sh              # the last commit, as another project gets it
```

`acceptance/local.sh` runs the tests on [floci](https://github.com/floci-io/floci), which follows Amazon, on
[MinIO](https://github.com/pgsty/minio), and on [Hangar](https://github.com/hangar-hub/hangar), which stands in for Hugging
Face. `floci.sh`, `minio.sh` and `hangar.sh` run only one of them.

The files `acceptance/*_questions.blood` hold single questions to each service, with the right answers. The same questions
go to the fake servers of the offline tests, to the local servers and to the real services, so a fake that answers
differently is noticed.

These run the tests on the real services:

```
acceptance/s3.sh scaleway          # large files in a bucket of yours, for a few cents
acceptance/hugging_face.sh         # a private dataset, needs uv
acceptance/hugging_face_s3.sh      # a bucket at Hugging Face's S3 service
acceptance/google.sh MY-PROJECT    # Google with every login, needs gcloud and costs a few cents
```

The first three ask for a key once, check it, and save it in the keyring of your desktop. You can give each S3 service a
name of its own, as `scaleway` here. The key should reach only what the test needs:

- **S3:** a key that may read, write, list and delete in one test bucket. A Scaleway key reaches a whole project, so put
  the bucket in a project of its own.
- **Hugging Face:** the scripts tell you what to make. The dataset and the bucket are both named `shunt-check`.
  **Everything in this dataset is deleted before each run.**

`secret-tool clear application shunt-tests` makes your computer forget all these keys, and
`secret-tool clear application shunt-tests service s3-scaleway` only this one.

This project does not accept outside contributions.

## License

[MIT](LICENSE)
