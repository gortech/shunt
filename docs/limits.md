# Limits

- Everything outside the listed folders is refused, local disk included. But a library to which you grant `.Fs`
  can bypass shunt and open the real disk.
- Without `listing: true`, listing a folder fails, and folders inside it are not recognized.
- Paths with `..` are refused, `lock` always succeeds in folders that are only read, and memory mapping fetches the whole
  file.
- A date alone does not show whether a file changed: some sites give a new one for the same bytes.
- Each file is checked separately, so files of one dataset can come from different releases. Only a full commit in a
  Hugging Face address prevents that.
- Websites and S3 rely on the server's strong `ETag`: a change the server does not report goes unnoticed. With
  `redirects: true`, this includes an address that leads to another file with the same `ETag` and size. A website's
  compressed replies are refused.
- Blood's TLS code is unaudited and supports only TLS 1.3. Website tokens, session tokens, gcloud logins, Google tokens
  and Hugging Face tokens are sent over it. An S3 secret and the key in a key file are never sent. Your program picks the
  code: `tls.Unaudited` is written in Blood, and `tls.awslc` uses Amazon's AWS-LC, which is C code and needs `allow_ffi`.
  How Blood connects to AWS-LC is unaudited too.
- `shunt.Remote` needs a task pool, such as `std.tasks.PoolTasks`, in every program.
- Locks in a writable folder work between the parts of one program, not between programs.
- SQLite needs about 20 requests to open a database and 4 per query, so use a client that reuses connections,
  such as `http.Client.Live`. Reopen the database after it is replaced. Outside of a set, WAL mode works unless there is a
  `-shm` file.
