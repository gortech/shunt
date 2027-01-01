# Your own source

You need only the package `shunt`, and no grants.

Write a layer of `shunt.Source`. [acceptance/disk_source.blood](../acceptance/disk_source.blood) is a short example, without
settings. In a package, call the layer `Source` and give it a `name` and a `Config`, like the packages here.

- `describe` gives a file's size and version, and its date as `modified` if you know it. Give a version only if it changes
  whenever the bytes do. When only a folder has the name, answer `Missing`.
- `fetch` hands the bytes of the file or of a range to `take`, each time with their place in the file and the version they
  came from. A range can be as long as the file. Call `take` as soon as bytes arrive, in order, and stop when it answers
  false. If the connection breaks after that, fail with `Unreachable`: shunt keeps what it got and asks for the rest. To
  hand over everything at once is fine, too. If the server sends only whole files, answer a range with `WholeOnly`.
- `verify` fails with `BadReply` if the service publishes a checksum and the whole file does not have it. Without a checksum, it
  does nothing.
- `list` gives what is directly in a folder. Without listings, answer `CannotList`.
- `abilities` says what your source can do. shunt checks the folder options against it.
- To make it writable, let the same layer also provide `shunt.Writer`. [shunt/writer.blood](../shunt/writer.blood) says what its
  functions have to do. If `checks` gives a text for `together`, shunt hands over all files of a set at once, for one
  step. A source that only reads does without.
- If `change` or `finish_parts` fails before it has sent anything, answer with `shunt.Writer.NotSent`. That is so when your
  source refuses the change itself, or first has to ask for something, such as a new token, and that fails. After any other failure without a clear answer, shunt looks at the file, and if that fails too, the
  program gets `MayHaveArrived`.
- Pass requests for other source names on to `shunt.Source`, and to `shunt.Writer`, in all of them. Write them all out: with `..`, shunt does not
  notice that one is missing.
- [When something fails](errors.md#when-something-fails) tells which failure to answer. `Busy` and `Refused` say nothing about the
  file, and never answer `Missing` for them.
- If a busy source says how long to wait, answer with `.Busy { why: "too many requests", wait_s: .Some(30) }`, and shunt waits
  for so many seconds. Otherwise, `.Busy { why: "too many requests" }` is enough.
- If the source works over HTTP, use the functions in [shunt/https/requests.blood](../shunt/https/requests.blood). They send
  the requests, check that a reply holds exactly the bytes that were asked for, and hand them over. All packages here use them.
- If the source itself uses `std.sys.Fs`, install it in a `provide` outside the one with `shunt.Remote`, and
  `shunt.Folders` with it. `shunt.Folders` ends the chain of sources, so a second one inside would hide the sources
  outside.
- To use a source without `shunt.Remote`, such as in a test, install `shunt.Folders([])` with it.
- Name a package `shunt_sftp`, not `shunt.sftp`: Blood reserves `shunt.` for this project.
