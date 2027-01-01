# Hugging Face

The examples leave out the function `first_line` and the outer `provide`. Both are in the [README](../README.md#one-function-any-storage).

`shunt.hf` reads and writes models, datasets and Spaces. Public ones need no token:

```rust
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "glue", address: "hf://datasets/nyu-mll/glue/cola", listing: true }])
    shunt.hf.Source("glue", shunt.hf.Config {})
    shunt.Remote
} {
    let files = std.sys.Fs.list("/data")?
}
```

For a private repository, pass an access token:

```rust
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
- Files that are downloaded whole are compared with the hash that Hugging Face publishes, also if they came in several
  parts. Files in `.Pieces` are not.
- A whole file needs as much memory as its size, and a little more when it is fetched in several parts. For very large ones, use `.Pieces`.
- A file that is replaced while you read it in pieces can still be read to its end, and `.Locked` gets the recorded
  version back even without a local copy, as long as the repository's history has it.
- Local copies are not encrypted, and reading them needs no token. After changing the account, use another source name or
  another local folder.

## Writing to Hugging Face

Set `writes` for the folder, and use a token that may write to this repository. Every change is a commit. Save files in
[a set](writing.md#many-changes-together), and all of them go into one commit:

```rust
// shunt.Folder { path: "/data", source: "private", address: "hf://datasets/my-name/reports", writes: .Delete }
let changes = shunt.start()
try {
    provide { shunt.Unsent(changes.inside()) } {
        std.sys.write_text("/data/2026-12.csv", rows)?
        std.sys.Fs.rename("/data/draft.md", "/data/README.md")?
    }
} catch { e => { shunt.discard(move changes); fail e } }
match shunt.publish(move changes) {
    .Everything => std.sys.Stdio.eprintln("Everything is there"),
    .Rest { failed, rest } => {
        // Or publish the rest again.
        shunt.discard(move rest)
        std.sys.Stdio.eprintln("Not there: $failed")
    },
}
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
- After too many requests, Hugging Face refuses more for some minutes, and says for how long. shunt
  [waits until then](websites.md), so reading many files or publishing a large set can take longer.
- `MayHaveArrived` means here that the commit got no answer, and that shunt could not find out whether it was made.
  After a set, [publish the rest again](writing.md#sending-the-rest): it sends only what is not there.
- shunt cannot upload large files to repositories that take them only over Xet, Hugging Face's newer storage. The reason
  is then `Refused`, and nothing is changed.
- Hugging Face can change `.gitattributes` in the same commit, to note which files are large.
