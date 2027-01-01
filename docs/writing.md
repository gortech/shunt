# Writing

Say for each folder what the program may change:

| `writes` | The program may |
|---|---|
| `.Nothing` | only read. This is the default. |
| `.Add` | add files that are not there yet |
| `.Replace` | also replace files |
| `.Delete` | also delete and rename files |

Code that saves a file in one step then works, unchanged. The file has arrived when the function returns:

```rust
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

A read that fails does not count. Say the program has read `index.json`, a colleague saves a new one, and the program's next
read breaks off. If it saves the file anyway, this fails with `Changed`. If it never got anything of the file, the save goes
through: the program got an error, and decides itself what to do.

- It works for `write`, `write_text`, `write_atomic`, `write_durable`, `AtomicFile`, copying one file, and with `.Delete`
  also for `remove` and `rename`. Everything else needs [a set of changes](#many-changes-together), such as writing in
  the middle of a file, or deleting a whole folder.
- On S3 and Google, a replaced or renamed file, or one that is copied within its source, keeps its content type, its
  caching rule and the notes that people added to it. New content does not get the checksums and dates that rclone, s3cmd,
  s3fs or gsutil have noted for the old one. Its tags, its own access rules, its storage class, its own encryption key and
  an S3 website redirect are lost.
- On S3, if somebody edits these details at the same moment as the program replaces the file, their edit is lost.
- A file that already has the same content is not sent again.
- If the answer to an upload gets lost, shunt looks whether the file has arrived. If it has not, the reason is
  `MayHaveArrived`, because a slow service can still be saving it.
- Renaming and copying download the file and send it again, except for [large files on S3](#large-files-on-s3). The old
  name is deleted last.
- A file can only be renamed within one source, because two sources can lead to the same file. Copy it instead, and delete
  the old one only if these are really two files.
- A file cannot have the name of a folder, or be inside another file.
- A folder disappears with its last file. Some buckets also have empty folders of their own. shunt cannot delete these.
- Tasks of one program that save the same file take turns, and the last one wins. If one [waits for a busy
  server](websites.md), the others wait too.
- The key must be able to read as well. If the bucket may not be listed, use `forbidden_is_missing`.
- Sending a file needs several times its size in memory, and it can have up to 5 GB. Both do not hold for
  [large files on S3](#large-files-on-s3).
- `std.fs_ops.write_atomic` does not work through shunt. It writes to the real disk.

## Many changes together

A program that writes several files can fail in the middle. With a set of changes, nothing is sent until you publish it:

```rust
/// Returns what did not arrive, with the reasons.
fn add_month(rows: str) -> Vec<shunt.Cause> needs { std.sys.Fs, shunt.Control, shunt.SetFiles, std.tasks.Tasks } fails { std.sys.IoError } {
    let changes = shunt.start()
    try {
        provide { shunt.Unsent(changes.inside()) } {
            // Any code that works with files, also in several tasks.
            std.sys.write_text("/data/2026-12.csv", rows)?
            std.sys.write_text("/data/index.txt", "2026-12")?
            std.sys.Fs.remove("/data/draft.csv")?
        }
    } catch { e => { shunt.discard(move changes); fail e } }
    match shunt.publish(move changes) {
        .Everything => [],
        .Rest { failed, rest } => {
            shunt.discard(move rest)
            failed
        },
    }
}
```

- Inside, writing in place, appending, locks, and renaming or deleting whole folders work as on a disk. Making links,
  changing a file's date and `std.sys.Fs.exchange` stay errors. Code outside, and everybody else, goes on seeing the old
  files.
- If the code inside fails, `discard` throws its changes away. A program that forgets both `publish` and `discard` does
  not compile.
- If something did not arrive, `failed` lists every such file with the reason, and `rest` holds exactly these changes.
  [Send them again](#sending-the-rest), or discard them. What has arrived stays.
- On Hugging Face, all files arrive in one commit, or none of them does. If one file cannot be sent, the others are
  `Held`.
- S3 and Google cannot change several files in one step. shunt sends 32 at a time, so others can see some of the new files
  before the others, and after a failure some have arrived.
- Files are deleted last, and only if everything else has arrived. If you renamed a file and wrote a new one under its old
  name, the old content is safe under the new name first. But each Hugging Face repository gets a commit of its own: a set
  that changes several of them can delete files in one before another one has its new files.
- shunt cannot know whether two sources lead to one place. So what a set changes through one source, it does not show in the
  folders of another one. If it deletes or renames a file through one source, and writes a file with the same address and
  name through another one, `publish` refuses with `OtherSource`, and nothing is sent: if both were the same file, it would
  be gone. If these really are two files, write in one set, and delete in a second one.
- A set keeps each file as it saw it first. If somebody else changes it meanwhile, publishing gives `Changed` for it. Where
  the program can change nothing, through this folder or another one of the same source, each read gives what is there then.
- A set also shows its changes in read-only folders of the same source on the same place, except in `.Locked` ones. A file
  that the set has not changed can be an old version in a folder with `.Kept` or `.Recording`. The set can still change the
  newest one.
- Close every changed file before publishing. Otherwise nothing is sent, and the rest is the whole set. The program can still
  write to its open files, close them, and publish the rest.
- If you catch an error inside, shunt does not know that a file is only half written, and sends it.
- A set inside another one gives its changes to the outer one, or none of them: if the outer set has changed one of the
  files since, or still has it open for writing, the rest is the whole inner set.
- Unsent changes are in memory, or in the local folder with `keep: .Folder`. They are gone when the program ends. After a
  crash, [`shunt.clean`](offline.md#removing-old-copies) removes what is left in the folder.

### Sending the rest

A connection that breaks is often back a minute later. This sends only what is missing, and gives up after three more tries:

```rust
/// Returns what did not arrive in the end, with the reasons.
fn publish_patiently(move changes: shunt.Changes) -> Vec<shunt.Cause> needs { shunt.SetFiles, std.tasks.Tasks, std.sys.Clock } {
    let said = shunt.publish(move changes)
    for minutes in [1i64, 5, 15] {
        said = match move said {
            .Everything => return [],
            .Rest { rest, .. } => {
                std.sys.Clock.sleep(std.time.seconds(60 * minutes))
                shunt.publish(move rest)
            },
        }
    }
    match move said {
        .Everything => [],
        .Rest { failed, rest } => {
            shunt.discard(move rest)
            failed
        },
    }
}
```

- Trying again can help after `Unreachable`, `Busy`, `MayHaveArrived`, `StillOpen` and `Keep`, and after `Forbidden` or
  `Refused` once somebody has given the key more rights. A file that is `Held` goes along when the other one arrives.
- It never helps after `Changed`, after `OtherSource`, or when files swapped their contents. The rest does not replace what
  somebody has saved since. Discard it, and do the work again with the new files.
- `MayHaveArrived` means that nobody knows. Before shunt sends the rest, it looks whether these files have arrived meanwhile,
  and does not send them twice. If something else is there by then, the reason stays `MayHaveArrived`. Look at such a file
  before you do its work again. shunt never finds [a large file with a KMS key](#large-files-on-s3). On S3 and at Hugging
  Face, it cannot see that somebody has put back exactly the old content, and sends the change again.
- The rest takes no new work. Reading or changing one of its files gives `SetIsOver`. For more changes, start a new set.
- The rest is gone when the program ends. A later run has to do the work again, and what has arrived is not sent twice. Work
  that renames or deletes must then first look what is already done. For example, it renames `data.csv` to `old.csv` only if
  there is no `old.csv` yet. Otherwise the second run would replace `old.csv` with the new data.
- A file that the set has renamed is only at its new name once that has arrived. If somebody deletes it there before the next
  try, that try still deletes the old name, and the file is lost.
- Until you publish or discard the rest, its unsent content stays in memory, or in the local folder with `keep: .Folder`.

### SQLite

SQLite can change a database inside a set. shunt downloads it, SQLite works on the copy, and publishing sends the whole
file. For a database of more than 5 MiB on S3, [much less is moved](#large-files-on-s3).

```rust
provide { shunt.Unsent(changes.inside()) } {
    let db = bsqlite.Database.open_rw("/data/items.db")?
    defer bsqlite.Database.close(move db)
    let _ = db.exec("INSERT INTO items VALUES (9000, 'new')")?
}
```

Upload a database only after closing it. If there is still a file such as `items.db-wal` or `items.db-journal` next to it
in the bucket, do not change it in a set: if the connection ends while it is published, the new database and the old extra
file do not fit together, and rows can be lost.

## Large files on S3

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

```rust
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

**Unfinished uploads.** If a program crashes or loses its connection while it sends parts, or if the service is too busy to
remove the parts of an upload that failed, they can stay in the bucket.
Nobody sees them, but they cost storage. This rule of the bucket removes them after 7 days. Set it with
`aws s3api put-bucket-lifecycle-configuration --bucket my-bucket --lifecycle-configuration file://rule.json`, which replaces
the rules that are there:

```json
{ "Rules": [{ "ID": "unfinished uploads", "Status": "Enabled", "Filter": { "Prefix": "" }, "AbortIncompleteMultipartUpload": { "DaysAfterInitiation": 7 } }] }
```

**Permissions.** The key needs `s3:GetObject`, `s3:PutObject` and `s3:AbortMultipartUpload`, for listings `s3:ListBucket`, and
to delete or rename `s3:DeleteObject`. For services other than Amazon, it also needs `s3:ListMultipartUploadParts`.

**Other services.** Amazon says in its manual that it checks for changes by others here, too. Any other service is tested
before the first large file is sent, with an upload that is never finished. We tested MinIO and Scaleway, and they do all of
this. If a service cannot copy parts safely, all parts are sent. If it does not check for changes, or the key may not list parts, every
file goes in one request, and one of more than 5 GB is refused. The test cannot show whether a service checks that a new file
is not there yet, so shunt looks once more directly before it finishes one.

Some services take only 1,000 parts for one file, such as Scaleway, so shunt sends no more than that to every service
except Amazon. From about 5 GB on, the parts are therefore larger there: about 100 MB for a file of 100 GB. A set sends up to
8 of them at once, which then needs about 800 MB of memory. On Amazon, 10,000 parts are allowed.

In a bucket that encrypts with its own key (KMS), shunt cannot recognize its own file by the version. If the last answer gets
lost, the result there is `MayHaveArrived`.

## Deleting on services like MinIO

shunt sends every change with a condition, such as "only if the file still has this version". The service itself checks it,
so nobody can be faster. But not every service does:

- **Amazon, Google and Hugging Face** say in their manuals that they check it for adding, replacing and deleting.
- **Scaleway** checks it for all three. We tested this.
- **MinIO** checks it for adding and replacing. We tested this. It ignores it for deleting.
- **Other services** are tested by shunt when the program starts, with a request that must be refused. If one ignores
  the condition for replacing, or gives no clear answer, the program does not start, and an empty file such as
  `.shunt-check-1735689600000000000` can be left in the folder. This test cannot show whether a service checks it for adding.
  It also asks only about a file that does not exist. To try a service with a real file as well, run
  [`acceptance/s3.sh`](development.md) from shunt's repository with a bucket of yours. If it prints that the service says
  `PUT 200` to replacing an outdated version, do not let programs write there.

With `writes: .Delete`, the program does not start on a service like MinIO. With `strict: false`, it does: shunt then
compares the version itself, directly before it deletes. If somebody saves the file in the short moment between the two,
their change is lost.
