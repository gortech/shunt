# Working offline, and with the same data every time

With `data: .Kept`, a file stays as it was when you first read it, and a file that was missing stays missing. shunt
asks the source only for what it does not have, and never tells you that a file is out of date. You decide
[when to get new data](#getting-new-data).

With a lockfile, only the data you recorded is accepted. Record once, commit `data.lock`, and run locked from then on:

```rust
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
  [Google buckets that keep old versions](google.md#old-versions) and [Hugging Face](hugging-face.md) can.
- The lockfile contains the addresses, so do not put a secret in one.
- Downloads of whole files are checked by their SHA-256. Files in `.Pieces` rely on the version the source gives.
  Copies of whole files in the local folder are not checked again: if one may be damaged, delete the folder.

## Unfinished downloads

With `keep: .Folder`, shunt saves what has arrived of a file of more than 16 MiB, in blocks of 16 MiB. If the program is
stopped or the connection is lost for good, the next run fetches only the rest, as long as the file has the same version and
the server can send parts of it.

- At most 16 MiB are fetched twice, or so much for each of [several parts](folders.md#large-files-in-parts). After a power
  cut it can be more.
- shunt checks these blocks before it uses them, and fetches damaged ones again.
- To go on from there, shunt can need twice the size of the file in memory for a moment.
- An unfinished file is no copy. Offline, opening it fails.
- When the file is complete, its blocks are removed, and those of its older versions, too. For a moment it can take twice
  its size on the disk. If there is no room for that, shunt removes the blocks first.
- They are also removed when they are of no more use: the version is gone, the answer was damaged, or the checksum is
  wrong. After any other failure they stay, and also when the file is now smaller than 16 MiB. Then
  [`shunt.clean`](#removing-old-copies) removes them.
- Two programs can fetch the same file at the same time. Neither waits for the other one.
- Files in `.Pieces`, and files without a version, have no blocks.

## Getting new data

`shunt.refresh` gets the newest version of a file, and returns what failed:

```rust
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

## Removing old copies

`shunt.clean` removes the copies of older versions from a local folder, [unfinished downloads](#unfinished-downloads), and
what a crash has left of unsent changes. It returns how many bytes that was. Call it when no program uses the folder, and
outside of the `provide` with `shunt.Remote`:

```rust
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
