# Development

```
blood pkg fetch                    # once, to download the packages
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
