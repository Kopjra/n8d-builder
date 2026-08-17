# n8d-builder

A CI toolbox image for building a Node.js application's Docker image and
deploying it to Kubernetes (GKE) or Cloud Run.

The image bundles `kubectl`, `kustomize`, `sops`, the Docker CLI, the AWS CLI
and the gcloud CLI, plus the six commands below on `PATH`. It is meant to be
used as the image for a CI job, with credentials supplied through environment
variables.

```
docker build -t n8d-builder .
```

The Docker CLI talks to a daemon, so the job needs one: mount the host socket
or run a Docker-in-Docker service alongside it.

## Commands

Every command takes `--flag value` arguments. Common exit codes:

| code | meaning                                                                    |
|------|----------------------------------------------------------------------------|
| `0`  | success                                                                    |
| `1`  | a mandatory argument is missing (also: key not found, for the two getters) |
| `2`  | a required credential or environment variable is missing                   |
| `3`  | an unrecognised option was passed                                          |

The four deploy and push commands print their resolved arguments on start;
`kube_getsecret` and `kube_getconfig` print only the value they were asked
for, so their output can be captured directly. Where a credential appears in
that output it is shown as `<set>` / `<unset>` rather than its value, so it
does not end up in build logs.

### `docker_registry_login`

Authenticates the Docker CLI against a registry.

| flag                | required         | notes                                                               |
|---------------------|------------------|---------------------------------------------------------------------|
| `--use_gcp`         | one of the two   | authenticate to Artifact Registry / GCR                             |
| `--use_aws`         | one of the two   | authenticate to ECR                                                 |
| `--gcp_project`     | with `--use_gcp` |                                                                     |
| `--docker_registry` | with `--use_gcp` | with `--use_aws` it is resolved from the caller identity if omitted |

Environment: `GOOGLE_AUTH` (GCP), or `AWS_ACCESS_KEY_ID` /
`AWS_SECRET_ACCESS_KEY` / `AWS_DEFAULT_REGION` (AWS).

```
docker_registry_login --use_gcp \
  --gcp_project my-project \
  --docker_registry europe-west1-docker.pkg.dev/my-project/my-repo
```

`--docker_registry` may include a path prefix; only its host is used for the
login.

### `docker_image_pusher`

Tags a locally built image and pushes it. Logs in first, so it does not need
`docker_registry_login` to have run.

| flag                            | required         | notes                                       |
|---------------------------------|------------------|---------------------------------------------|
| `--use_gcp` / `--use_aws`       | one of the two   |                                             |
| `--docker_local_image_fullname` | yes              | the local image to tag, e.g. `myapp:latest` |
| `--docker_registry`             | yes              |                                             |
| `--docker_repository`           | yes              |                                             |
| `--docker_tag`                  | yes              |                                             |
| `--gcp_project`                 | with `--use_gcp` |                                             |
| `--export_path`                 | no               | also `docker save` the image to this path   |

Environment: as `docker_registry_login`.

The pushed reference is `<registry>/<repository>:<tag>`.

```
docker_image_pusher --use_gcp \
  --gcp_project my-project \
  --docker_local_image_fullname myapp:latest \
  --docker_registry europe-west1-docker.pkg.dev/my-project/my-repo \
  --docker_repository myapp \
  --docker_tag "$CI_COMMIT_SHA"
```

### `gke_deployer`

Renders a kustomization, decrypting its sops-encrypted secrets, and applies it
to a GKE cluster.

| flag                                        | required                     | notes                                                          |
|---------------------------------------------|------------------------------|----------------------------------------------------------------|
| `--kustomization_path`                      | yes                          | directory holding `kustomization.yaml`                         |
| `--gcp_project`                             | yes                          |                                                                |
| `--gke_cluster_name`                        | yes                          |                                                                |
| `--gke_cluster_region`                      | yes                          |                                                                |
| `--docker_registry`                         | yes                          |                                                                |
| `--docker_repository`                       | yes                          | also the kustomize image name to replace                       |
| `--docker_tag`                              | yes                          |                                                                |
| `--k8s_configmap_name`                      | with either patch flag below |                                                                |
| `--k8s_configmap_namespace`                 | with either patch flag below |                                                                |
| `--k8s_configmap_manual_dockerimage_sha256` | no                           | adds `DOCKERIMAGE_SHA256` to the ConfigMap                     |
| `--k8s_configmap_auto_dockerimage_url`      | no                           | adds `DOCKERIMAGE_URL` (the pushed reference) to the ConfigMap |

Environment: `GOOGLE_AUTH`.

Expected in `--kustomization_path`:

- `kustomization.yaml` — required.
- `secret.yaml` — required, sops-encrypted. Decrypted to
  `secret_unencrypted.yaml` for kustomize to consume.
- `secfiles.yaml` — optional, sops-encrypted. Decrypted to
  `secfiles_unencrypted.yaml` when present.

Resources in `<kustomization_path>/../../common/`, if that directory exists,
are applied afterwards. A layout that satisfies this is:

```
deploy/
  common/            # applied to every environment
    namespace.yaml
  k8s/
    prod/            # --kustomization_path deploy/k8s/prod
      kustomization.yaml
      secret.yaml
```

Decrypted secrets and the rendered `kubernetes.yaml` are removed on exit,
including when the run fails partway.

### `gcp_run_deployer`

Deploys a pushed image to Cloud Run.

| flag                  | required | notes                                          |
|-----------------------|----------|------------------------------------------------|
| `--name`              | yes      | Cloud Run service name                         |
| `--params`            | yes      | extra `gcloud run deploy` flags, as one string |
| `--gcp_project`       | yes      |                                                |
| `--docker_registry`   | yes      |                                                |
| `--docker_repository` | yes      |                                                |
| `--docker_tag`        | yes      |                                                |

Environment: `GOOGLE_AUTH`.

```
gcp_run_deployer --name my-service \
  --gcp_project my-project \
  --docker_registry europe-west1-docker.pkg.dev/my-project/my-repo \
  --docker_repository myapp \
  --docker_tag "$CI_COMMIT_SHA" \
  --params '--region europe-west1 --allow-unauthenticated'
```

`--params` is split into separate arguments the way a shell would, so quoted
values containing spaces stay intact. It is not evaluated as shell code.

### `kube_getsecret`

Prints one decoded value from a sops-encrypted `secret.yaml`.

| flag                   | required |
|------------------------|----------|
| `--kustomization_path` | yes      |
| `--secret-key`         | yes      |

```
DB_PASSWORD=$(kube_getsecret --kustomization_path deploy/k8s/prod --secret-key DB_PASSWORD)
```

The key is matched exactly, and the value is base64-decoded. Exits `1` if the
key is absent.

### `kube_getconfig`

Prints one value from a plaintext `configmap.yaml`.

| flag                   | required                                            |
|------------------------|-----------------------------------------------------|
| `--kustomization_path` | yes                                                 |
| `--config_key`         | yes (`--secret-key` is accepted as the former name) |

```
API_URL=$(kube_getconfig --kustomization_path deploy/k8s/prod --config_key API_URL)
```

The key is matched exactly, the value is returned whole — including any colons
or internal spaces — and the first match wins if a key repeats. Exits `1` if
the key is absent.

## Credentials

| variable                | used by       | contents                           |
|-------------------------|---------------|------------------------------------|
| `GOOGLE_AUTH`           | the GCP paths | a GCP service-account key, as JSON |
| `AWS_ACCESS_KEY_ID`     | the AWS paths |                                    |
| `AWS_SECRET_ACCESS_KEY` | the AWS paths |                                    |
| `AWS_DEFAULT_REGION`    | the AWS paths |                                    |

`GOOGLE_AUTH` is written to a temporary file with `0600` permissions for
`gcloud` to read, and removed when the command exits.

## Cluster permissions

`gke_deployer` authenticates as whichever service account `GOOGLE_AUTH`
identifies. In-cluster, deployments were historically performed by a
`deployer` ServiceAccount in the `default` namespace, bound per target
namespace to:

- the built-in `edit` ClusterRole;
- a ClusterRole granting `get,list,watch,create,update,patch,delete` on
  `managedcertificates` in `networking.gke.io`;
- a ClusterRole granting the same verbs on `backendconfigs` in
  `cloud.google.com`.

The last two exist because the built-in roles do not cover the GKE ingress
CRDs. A manifest for this previously lived at `bin/deployer_access.yaml`; it
had gone stale and was removed, but it can be recovered from git history
(`git show 2b704e7:bin/deployer_access.yaml`) as a starting point.

## Updating the tooling

Versions and checksums are `ARG`s at the top of the `Dockerfile`:

| arg                                      | notes                                                                                                                                                           |
|------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------------------------------------------|
| `KUBERNETES_MINOR`                       | installed from the Kubernetes apt repository, so patches arrive automatically within the minor. `kubectl` supports one minor of skew either side of the cluster |
| `KUSTOMIZE_VERSION` + `KUSTOMIZE_SHA256` | pinned release tarball                                                                                                                                          |
| `SOPS_VERSION` + `SOPS_SHA256`           | pinned release binary                                                                                                                                           |
| `AWSCLI_VERSION` + `AWSCLI_SHA256`       | pinned versioned zip, so it no longer tracks the latest release on its own                                                                                      |

The three pinned downloads are verified against their recorded SHA-256, so a
version bump must update the checksum in the same change or the build fails.
Upstream publishes its own values at `checksums.txt` (kustomize) and
`sops-vX.Y.Z.checksums.txt` (sops); for the AWS CLI, compute it from the
versioned zip.

Any can be overridden for a one-off build:

```
docker build --build-arg KUBERNETES_MINOR=1.35 -t n8d-builder .
```

`.github/workflows/build.yml` builds the image, runs each tool, and scans it
with Trivy — on push, on pull request, and weekly. The weekly run matters
because the apt packages and the base image are not pinned by digest, so the
image drifts even when this repository does not. It pushes nothing and needs
no secrets.

## Behaviour worth knowing

All six commands run under `set -euo pipefail`. A failing `sops`, `kustomize`,
`kubectl`, `gcloud` or `docker` aborts the command and fails the CI job,
rather than being ignored.
