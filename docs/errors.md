# Errors

The examples leave out the function `first_line` and the outer `provide`. Both are in the [README](../README.md#one-function-any-storage).

## When something fails

Code that reads files gets an ordinary file error. shunt knows the reason:

```rust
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
| `Refused` | The server refuses the key, or does not know the bucket or repository. Or the key is empty, such as from an environment variable that is not set. Or a server that [a redirect](websites.md) leads to refuses, because it does not get the key. | Correct the settings. |
| `Changed` | The file was replaced or deleted after shunt saw it. | Open it again. With `.Kept` or `.Recording`, [refresh it](offline.md#getting-new-data) first. With `.Locked`, refresh it while recording. |
| `Unreachable` | There was no complete answer, although shunt [tried again](websites.md). | Check the connection, or try later. |
| `Busy` | The server has too much to do, or a problem of its own, although shunt [tried again](websites.md). Or it wants a longer wait than the folder allows. If it said how long to wait, `wait_s` has the seconds, counted from its refusal. | Try later, and not before `wait_s` is over. Or allow [longer waits](websites.md), or more tries. |
| `BadReply` | The answer is damaged or something else than a file, such as [a redirect](websites.md). | Look at the text beside it. |
| `WholeOnly` | The server sends only whole files. Reading in `.Pieces` needs parts. | Use `fetch: .Whole`. |
| `BadAddress` | The folder's address has the wrong form, the source's `endpoint` is no web address, or its `endpoint` or `region_name` is empty. | Correct the address or the setting. Keys and passwords do not belong in an address. |
| `CannotList` | A local folder could not hold a name in the listing. | Rename the file. |
| `NoSource` | No installed source has the name that the folder gives. | Install the source, or correct the name. |

Some servers do not say everything:

- shunt first asks a website about a file with `HEAD`, which does not download it. If the site answers "not found" to that, the
  file counts as missing, even if the site would send it.
- If a website refuses `HEAD` and always sends whole files, shunt can only read files of up to 1 MiB there.
- A website answers "not found" for every file when the address of the folder is wrong, and some do so for
  [a wrong token](websites.md).
- An S3 bucket that may not be listed calls a deleted file "forbidden". With `forbidden_is_missing: true`, shunt reports
  a missing file, or a changed one if the file went away while shunt was reading it.
- Hugging Face refuses whole repositories and never single files, so `forbidden_is_missing` does nothing there.

## When a change fails

Besides [the reasons from the source](#when-something-fails), these can come up:

| Reason | What it means | What helps |
|---|---|---|
| `ReadOnly` | The folder has no `writes`. | Set it, if the program may change files there. |
| `LevelTooLow` | The folder's `writes` does not allow this change. | Allow more, if that is what you want. |
| `NeedsChanges` | This cannot be sent as one finished file. | Use a set of changes. |
| `Changed` | Somebody else changed the file after the program saw it. | Read it again and repeat the work. With `.Kept` or `.Recording`, [refresh it](offline.md#getting-new-data) first. In a set, publishing the rest does not help. |
| `MayHaveArrived` | The connection ended, and nobody knows whether the change was made. | In a set, [publish the rest](writing.md#sending-the-rest): shunt looks first. Otherwise, or if the reason stays, read the file again, and save it only if your change is missing. |
| `Keep` | The local folder of `keep` or its lock failed. If the text says that the change has arrived, only shunt's note about it is missing. | Make room, or correct the rights of the folder. Then publish the rest: what has arrived is not sent again. |
| `TooLarge` | The service takes a file of this size only in parts, and shunt cannot use parts there. | Use smaller files, or another service. |
| `BothNames` | A renamed file is there under its new name, and the old one can still be there, too. | Look at the old one. If it is there and nobody has saved it again, delete it. |
| `OtherSource` | A file cannot be renamed between two sources. Or a set deletes a file through one source and writes it through another one at the same address, so nothing was sent. | Copy it, and delete the old one only if these are two files. In the second case, discard the rest, and do that in two sets. |
| `StillOpen` | The file was still open for writing, in this set or in the one around it, so nothing was sent. | Close it, and publish the rest. |
| `Held` | The file was not sent, because another one that belongs to it or must come first did not arrive. Or another file was still open, or failed with `OtherSource`, so nothing was sent. Or files swapped their names, which only Hugging Face can do safely, within one repository. | Look at the reason of the other file. When that one arrives with the rest, this one goes along. Swap names in two sets. |
| `SetIsOver` | The set was already published or discarded. The rest of a set cannot be read or changed either. | Start a new one. |
| `Exists` | A file or folder with this name is in the way. | Choose another name. |
| `NoVersion` | The source gives no version, so shunt could not notice other changes. | Delete the file there and add it again. |

If two parts of a program read a file at different times, only the later version counts. The part that read the older one
can then replace the newer one.
