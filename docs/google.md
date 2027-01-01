# Google buckets

The examples leave out the function `first_line` and the outer `provide`. Both are in the [README](../README.md#one-function-any-storage).

`shunt.gcs` reads and writes buckets on Google Cloud Storage. A bucket that is open to everyone needs no login:

```rust
provide {
    shunt.Folders([shunt.Folder { path: "/data", source: "landsat", address: "gs://gcp-public-data-landsat/LC08", listing: true }])
    shunt.gcs.Source("landsat", shunt.gcs.Config {})
    shunt.Remote
} {
    let there = std.sys.Fs.list("/data/01")?
}
```

For a private bucket, pass a login:

```rust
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
- Files that are downloaded whole are compared with Google's checksum, also if they came in several parts. Files that Google stores compressed are refused.
- Local copies are not encrypted, and reading them needs no login. After changing the account, use another source name or
  another local folder.
- Blood cannot make the signature that key files need, so shunt does. Somebody who can measure how long this takes on
  the same computer may learn something about the key.
- The sign-in does not use the program's HTTP client but a connection of its own, which follows no redirects. So the
  login goes to Google and nowhere else, and settings of your client, such as a proxy, have no effect on it.

## Old versions

If a bucket keeps old versions, a file that is replaced while you read it in pieces can still be read to its end, and
`.Locked` gets the recorded version back even without a local copy.

To open a version yourself, add `versions_in_names: true` to `Config` and write its number after the name:
`/data/2026.csv#1642651542972116`. `gcloud storage ls --all-versions` shows the numbers.

- A file whose own name ends in `#` and digits cannot be read then, and listing its folder fails.
- Listings do not show old versions.
- Old versions cannot be changed, so a name that ends like this cannot be written.
- After turning this on or off, use another source name, or another local folder and lockfile. shunt remembers what it
  found under a name before.
