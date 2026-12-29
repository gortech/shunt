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
after 0.5 and 1 second. This works for every source. Each folder can have its own setting:

```rust
shunt.Folder { path: "/data", source: "web", address: "https://example.com/files", retries: shunt.Folder.Retries { tries: 1 } }
```

- `tries` is 1 to 10, and 1 turns retries off. `first_wait_ms` is the first wait, and each wait is twice as long as the one
  before.
- An error can take a while: with 3 tries, about 30 seconds when no connection can be made, and 90 seconds when the
  server accepts it and then says nothing.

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
- The other server does not get the token, the keys or the login. If you have set one, a refusal by that server is an
  error and never a missing file. Without one, its "not found" means that the file is missing.
- Some sites send you to a login page instead of refusing. shunt cannot tell this page from the file.

Do not add `http.Client.Redirects` or `http.Client.Retry` from Blood's `http` package. shunt does not see what they do:
redirects are then followed even where you did not allow them, the tries multiply, and the session token of temporary S3
keys goes to the other server. Nobody can use it without the secret key.
