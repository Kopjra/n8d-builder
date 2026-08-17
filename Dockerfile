FROM buildpack-deps:resolute

ENV DEBIAN_FRONTEND=noninteractive

# Pinned tool versions, so a bump is a one-line change here.
# kubectl supports one minor version of skew either side of the cluster, so keep
# KUBERNETES_MINOR within one release of the clusters being deployed to.
ARG KUBERNETES_MINOR=1.36
ARG KUSTOMIZE_VERSION=5.8.1
ARG SOPS_VERSION=3.13.3

# Each apt layer runs its own update and drops the package lists afterwards.
# Sharing a single update across later layers let a cached update pair with a
# much newer install, resolving package versions against a stale index.

# Installing kubectl
RUN apt-get update \
 && apt-get install -y apt-transport-https ca-certificates curl gnupg \
 && curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR}/deb/Release.key" | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg \
 && chmod 644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg \
 && echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR}/deb/ /" > /etc/apt/sources.list.d/kubernetes.list \
 && chmod 644 /etc/apt/sources.list.d/kubernetes.list \
 && apt-get update && apt-get install -y kubectl \
 && rm -rf /var/lib/apt/lists/*

# Add Docker's official GPG key:
RUN install -m 0755 -d /etc/apt/keyrings && curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc && chmod a+r /etc/apt/keyrings/docker.asc
RUN tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Signed-By: /etc/apt/keyrings/docker.asc
EOF
RUN apt-get update \
 && apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin \
 && rm -rf /var/lib/apt/lists/*

# Installing AWS CLI v2. The bundle ships its own Python runtime, so the
# python3-venv package the earlier v1 install pulled in is no longer needed.
# The archive is unpacked under /tmp and removed, rather than being left in /.
RUN curl -fsSL "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o /tmp/awscliv2.zip \
 && unzip -q /tmp/awscliv2.zip -d /tmp \
 && /tmp/aws/install \
 && rm -rf /tmp/awscliv2.zip /tmp/aws

# Installing gcloud
RUN echo "deb [signed-by=/usr/share/keyrings/cloud.google.gpg] https://packages.cloud.google.com/apt cloud-sdk main" > /etc/apt/sources.list.d/google-cloud-sdk.list \
 && curl -fsSL https://packages.cloud.google.com/apt/doc/apt-key.gpg | gpg --dearmor -o /usr/share/keyrings/cloud.google.gpg \
 && apt-get update \
 && apt-get install -y google-cloud-cli google-cloud-cli-gke-gcloud-auth-plugin \
 && rm -rf /var/lib/apt/lists/*

# Installing kustomize (pinned release binary). This previously piped
# install_kustomize.sh from the master branch straight into a shell, so the
# installed version, and the installer itself, could change between builds.
RUN curl -fsSL "https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2Fv${KUSTOMIZE_VERSION}/kustomize_v${KUSTOMIZE_VERSION}_linux_amd64.tar.gz" -o /tmp/kustomize.tar.gz && tar -xzf /tmp/kustomize.tar.gz -C /usr/local/bin kustomize && rm /tmp/kustomize.tar.gz && chmod +x /usr/local/bin/kustomize && kustomize version

# Installing sops. -f makes curl fail on an HTTP error instead of writing the
# error page out as the binary.
RUN curl -fsSL "https://github.com/getsops/sops/releases/download/v${SOPS_VERSION}/sops-v${SOPS_VERSION}.linux.amd64" -o /usr/local/bin/sops && chmod +x /usr/local/bin/sops

# Installing binaries
COPY ./bin/docker_image_pusher /bin/docker_image_pusher
COPY ./bin/docker_registry_login /bin/docker_registry_login
COPY ./bin/gcp_run_deployer /bin/gcp_run_deployer
COPY ./bin/kube_getsecret /bin/kube_getsecret
COPY ./bin/kube_getconfig /bin/kube_getconfig
COPY ./bin/gke_deployer /bin/gke_deployer

CMD []
