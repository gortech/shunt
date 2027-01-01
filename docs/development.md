# Development

```
blood pkg fetch                    # once, to download the packages
blood lint                         # blood-lint.json has the rules that are off
blood test --skip-tag live --skip-tag bucket --skip-tag google --skip-tag huggingface --skip-tag s3    # no internet needed
blood test acceptance --tag live
acceptance/local.sh                # S3 and Hugging Face on local servers, needs Docker on Linux and uv, but no account
acceptance/keys_test.sh            # how the scripts below keep your keys
acceptance/outside.sh              # the last commit, as another project gets it
```

`acceptance/local.sh` runs the tests on [floci](https://github.com/floci-io/floci), which follows Amazon, on
[MinIO](https://github.com/pgsty/minio), and on [Hangar](https://github.com/hangar-hub/hangar), which stands in for Hugging
Face. `floci.sh`, `minio.sh` and `hangar.sh` run only one of them.

The files `acceptance/*_questions.blood` hold single questions to each service, with the right answers. The same questions
go to the fake servers of the offline tests, to the local servers and to the real services, so a fake that answers
differently is noticed.

## Random stories

Some offline tests do random work with files on the fake servers, while requests get lost, servers are busy and another
program changes the same files. The fake server writes down what really happens, and six rules compare it with what the
program was told: for example, nobody else's change may be lost, and only a missing file may be called missing.

`blood test` always runs the same stories. New ones run every night on GitHub, and here with:

```
acceptance/night.sh s3 5           # at s3, google, hub or site, for about 5 minutes
```

When a story breaks a rule, the message has its number and the command that repeats it, such as:

```
blood test "acceptance.a random story at s3 breaks no rule" --seed 1767052800123
```

Below that is a short story that breaks the same rule, as it can be copied into a test, and the requests with what they
changed. Then:

1. Find out who is wrong. If shunt does what these pages promise, the rule in `acceptance/witness.blood` or
   `acceptance/reasons.blood` is wrong. Correct it there, but only with a promise from these pages.
2. If shunt is wrong, correct it, and add the short story to `acceptance/typical_work.blood`.
3. If that has to wait, add it to `acceptance/known_problems.blood`: the short story, the rule it breaks, and a function
   that recognizes such a step. All other stories then leave such a step out, and a test says when the mistake is gone.

A new operation or a new habit of a service also goes into the stories: `acceptance/stories.blood` says what there is, and
`acceptance/random_work.blood` how often it is drawn. A new kind of trouble goes into `acceptance/stage.blood` instead of
`stories.blood`.

Random downloads are tested by themselves: a file of several blocks, connections that break at any byte, a program that
stops and starts again, damaged blocks, and another program that replaces the file. For many new ones:

```
blood test "acceptance.a random download gives one version of the file" --seeds 1000:5000
```

## The real services

These run the tests on the real services:

```
acceptance/s3.sh scaleway          # large files in a bucket of yours, for a few cents
acceptance/hugging_face.sh         # a private dataset, needs uv
acceptance/hugging_face_s3.sh      # a bucket at Hugging Face's S3 service
acceptance/google.sh MY-PROJECT    # Google with every login, needs gcloud and costs a few cents
```

The first three ask for a key once, check it, and save it in the keyring of your desktop. You can give each S3 service a
name of its own, as `scaleway` here. The key should reach only what the test needs:

- **S3:** a key that may read, write, list and delete in one test bucket. A Scaleway key reaches a whole project, so put
  the bucket in a project of its own.
- **Hugging Face:** the scripts tell you what to make. The dataset and the bucket are both named `shunt-check`.
  **Everything in this dataset is deleted before each run.**

`secret-tool clear application shunt-tests` makes your computer forget all these keys, and
`secret-tool clear application shunt-tests service s3-scaleway` only this one.
