# Access tokens, retries and redirects

The examples leave out the function `first_line` and the outer `provide`. Both are in the [README](../README.md#one-function-any-storage).

**Access tokens.** For a website that needs one, set `token`. It is sent with every request for the folders of its own
source, and with no others:

```rust
shunt.https.Source("private", shunt.https.Config { token: .Some(std.Redacted.new(token)) })
```

- A site that answers 401 refuses the token, and that is an error. Some sites answer 403 instead. With
  `forbidden_is_missing`, a wrong token then looks like a missing file.
- Some sites, such as GitHub, answer "not found" for a private file when the token is wrong or not there. shunt then
  reports a missing file.

**Retries.** When a source is busy or cannot be reached, or the connection breaks, shunt asks again: up to 3 times in all,
after 0.5 and 1 second. It goes on where [a download broke off](#downloads-that-break-off). If a busy server says how long
to wait, shunt waits that long, up to 300 seconds. If the server wants more, shunt gives up at once, and
[the error](errors.md#when-something-fails) says how long. This works for every source. Each folder can have its own setting:

```rust
// Waits at most 10 seconds for a busy server.
shunt.Folder { path: "/data", source: "web", address: "https://example.com/files", retries: shunt.Folder.Retries { server_wait: .UpTo(10) } }
// Does not do what the server asks for, and waits only 0.5 and 1 second.
shunt.Folder { path: "/more", source: "web", address: "https://example.com/more", retries: shunt.Folder.Retries { server_wait: .Ignored } }
```

- `tries` is 1 to 10, and 1 turns retries off. `first_wait_ms` is the first wait, and each wait is twice as long as the one
  before. `server_wait` is `.UpTo` 1 to 3600 seconds, or `.Ignored`. shunt never waits for a shorter time than without it.
- One read can stand still for minutes. A web server that must answer quickly needs a small limit.
- The limit is for each wait. With 3 tries, a request that is refused again and again can take 10 minutes. There is no limit
  for a whole operation, which can need several requests, and none for a download that breaks off again and again.
- The start of a program can wait too, because shunt asks some services for their rules then.
- If the task is cancelled, shunt stops waiting within about a second.
- An error can take a while also without a busy server: with 3 tries, about 30 seconds when no connection can be made, and 90
  seconds when the server accepts it and then says nothing.

<a id="downloads-that-break-off"></a>
**Downloads that break off.** When the connection breaks in the middle of a file, shunt keeps what it has and asks only for
the rest, at the same version. This needs no setting, and works for every source.

- A try that brings new bytes does not count, and the next wait is the first one again. So a large file also arrives over a
  bad connection, however long that takes. shunt gives up after 3 tries in a row without a new byte.
- With `tries: 1`, it gives up at the first break.
- All bytes come from one version. If the file is replaced meanwhile, you get the old version where the source
  [still has it](folders.md#what-each-source-can-do), and otherwise `Changed`.
- Three things make a download start again at the first byte: the file has no version, the server sends only whole files, or
  the program uses a client such as `http.ClientFetch`, which gives nothing of an answer that broke off.
  `http.Client.Live` gives what has arrived.
- With a local folder, a download [goes on after the program was stopped](offline.md#unfinished-downloads), too.

**Redirects.** Some servers send you on to another one for the file, such as GitHub for the files of a release. That is an
error unless you allow it, because the other server can be anywhere:

```rust
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "github", address: "https://github.com/jqlang/jq/releases/download/jq-1.8.1" }])
    shunt.https.Source("github", shunt.https.Config { redirects: true })
    shunt.Remote
} {
    let line = first_line("/data/sha256sum.txt")?
}
```

- `shunt.s3` and `shunt.gcs` have the same setting. `shunt.hf` needs none and always follows.
- The other server does not get the token, the keys or the login. If you have set one, a refusal by that server is
  `Refused` and never a missing file. Without one, its "not found" means that the file is missing.
- Some sites send you to a login page instead of refusing. shunt cannot tell this page from the file.

Do not add `http.Client.Redirects` or `http.Client.Retry` from Blood's `http` package. shunt does not see what they do:
redirects are then followed even where you did not allow them, the tries multiply, and the session token of temporary S3
keys goes to the other server. Nobody can use it without the secret key.
