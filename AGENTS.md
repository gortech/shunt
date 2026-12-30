# Rules for agents

## Commands

```
blood check                             # first: it finds most mistakes in seconds
blood lint                              # before every commit, a warning fails the tests on GitHub
blood test shunt/https -k "signed"      # one package, only tests with this text in their name
blood test --skip-tag live --skip-tag bucket --skip-tag google --skip-tag huggingface --skip-tag s3    # before every commit
blood test acceptance --tag live        # after a change to a source, needs internet
acceptance/local.sh                     # after a change to S3 or Hugging Face, needs Docker and uv
blood test "acceptance.a random story at s3 breaks no rule" --seed 42    # one random story again, as docs/development.md says
acceptance/keys_test.sh                 # after a change to the scripts for real services
acceptance/outside.sh                   # tests the last commit, so commit first
```

- Do not run `acceptance/google.sh`, `acceptance/s3.sh`, `acceptance/hugging_face.sh` or `acceptance/hugging_face_s3.sh` unless the user asks: they cost money or use the user's keys. Never read these keys from the keyring. Say when a change should be tested with them.
- Blood is a new language, so do not guess. Its reference is `~/.blood/toolchains/v<version>/share/skill/SKILL.md`, with the `toolchain` version from `workspace.blood`.

## What must stay true

- A wrong answer is worse than an error: programs trust the bytes, sizes and names they get.
- Only a file that is really missing may be reported as missing. Databases, for example, act on that answer.
- Never show a key, a token or a signed address in an error or a log, and never commit a real one. Keep secrets in `std.Redacted`.
- `shunt` is the core and knows no service. `shunt.s3`, `shunt.gcs` and `shunt.hf` may use `shunt.https`, but never each other, so that a program installs only what it needs.
- Every source follows the same rules. A new source or a new failure also goes into `acceptance/source_rules_tests.blood`.
- A new kind of request to a service also goes into its list of questions, such as `acceptance/s3_questions.blood`, with the answer of the real service.
- A new operation, trouble or habit of a service also goes into the random stories: `acceptance/stories.blood` (a trouble: `acceptance/stage.blood`) and `acceptance/random_work.blood`.
- Every request that changes something at a source carries a condition, or somebody else's change is lost without a word. Where a service ignores it, shunt refuses, or the user has turned `strict` off.
- A folder is read-only unless its `writes` says otherwise.
- shunt does not know file formats. Ask before changing that.

## How to work

- Old data and backward compatibility do not matter. Names, functions, local folders, notes and lockfiles may change in any way. Do not add migrations, transitions, tests with old data, notes about breaking changes, or questions about any of this.
- Make the smallest change that fully solves the problem. Mark a known limit with `// shortcut: <the limit>, <when to change it>`.
- Comments say only why, in one line where possible. The code already says what.
- Write the README and `docs/` in short, plain English, without version numbers or release notes: people install from `main`. The README shows what shunt is and gets people started. Details go into `docs/`.
- Commit messages and pull request titles look like `fix: never show what signs a download address`. Do not mention plans or their numbering, because readers cannot see them.
- Ask before you push, open a pull request, merge or release.
