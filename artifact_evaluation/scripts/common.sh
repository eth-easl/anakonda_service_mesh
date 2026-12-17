#!/bin/bash

readonly DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd)"
source $DIR/setup.cfg

# Colors as useful indicators to users running these scripts.
readonly color_white="\033[0;37m"
readonly color_green="\033[1;32m"
readonly color_red="\033[1;31m"
readonly color_cyan="\033[1;36m"
readonly color_reset="\033[0m"

function RemoteExec() {
    ssh -oStrictHostKeyChecking=no -p 22 "$1" "$2"
}

function CloneDandelion() {
    if [ "$DANDELION_DIR" == "" ]
    then
        echo -e "Skipping Dandelion cloning because ${color_cyan}\$DANDELION_DIR${color_reset} is empty."
        return
    elif [ -d "$DANDELION_DIR" ]
    then
        pushd "$DANDELION_DIR"
        current_branch=$(git rev-parse --abbrev-ref HEAD)
        default_branch=$(git symbolic-ref refs/remotes/origin/HEAD | sed 's@^refs/remotes/origin/@@')
        remote_branch=$(git rev-parse --abbrev-ref --symbolic-full-name @{u} >/dev/null 2>&1 && echo "$current_branch" || echo "$default_branch")

        if RemoteExec $1 "[ ! -d ~/anakonda ]"
        then
            # Dandelion does not exist remotely
            RemoteExec $1 "git clone --branch=$remote_branch https://github.com/eth-easl/anakonda_service_mesh.git ~/anakonda"
        else
            # Dandelion exists remotely --> just pull and checkout out to the new branch
            RemoteExec $1 "cd ~/anakonda; git pull; git checkout $remote_branch; git pull"
        fi

        popd
    else
        echo -e "${color_red}WARNING: ${color_cyan}\$DANDELION_DIR${color_white} is not a valid directory!"
        echo "If you wish to clone Dandelion, please set it to a valid directory."
        echo -e "If you do not wish to see this warning, set ${color_cyan}\$DANDELION_DIR${color_white} to empty.${color_reset}"
    fi
}

function StartDandelion() {
    BLOCKING_ARG=""
    if [[ $BLOCKING_EXECUTOR_LOOP -eq 1 ]]; then
        BLOCKING_ARG=",engine_queue_blocking"
    fi

    WHO_STARTS_DANDELION=$2

    # Compile Dandelion and run it in the background
    if RemoteExec $1 "[ -d ~/anakonda ]"
    then
        RemoteExec $1 "cd ~/anakonda; git pull; git lfs pull; RUSTFLAGS='-C target-feature=+crt-static' ~/.cargo/bin/cargo build --bin mmu_worker --features mmu --target \$(arch)-unknown-linux-gnu --release"
        RemoteExec $1 "tmux new -s dandelion -d"
        RemoteExec $1 "sudo rm -f /dev/shm/shm_0"
        RemoteExec $1 "tmux send-keys -t dandelion 'sudo usermod -aG kvm \$USER && newgrp kvm' ENTER"

        # Paths to executables
        NGHTTP2_CODEC_PATH="~/nghttp2_codec3"
        AUTHORIZATION_POLICY_PATH="~/policies/authorization_policy"
        JWT_POLICY_PATH="~/policies/jwt"
        JWT_POLICY_PEM_PATH="~/policies/jwks_key.pem"
        RATE_LIMITING_PATH="~/policies/rate_limiting"
        TELEMETRY_PATH="~/policies/telemetry"

        # Build the service mesh
        RemoteExec $1 "cd ~/anakonda; ~/.cargo/bin/cargo build --bin dandelion_server \
        -F $SERVICE_MESH_RUNTIME,unpin_proxy,reqwest_io$BLOCKING_ARG \
        --release"

        # Configure users
        ANAKONDA_USER="anakonda"
        RemoteExec $1 "sudo useradd $ANAKONDA_USER"
        RemoteExec $1 "sudo usermod -aG kvm $ANAKONDA_USER && newgrp kvm"

        # Enable policies as given in setup.cfg
        POLICY_ARGS=""
        if [[ $AUTHORIZATION_POLICY -eq 1 ]]; then
            POLICY_ARGS="$POLICY_ARGS --enable-authorization-policy"
        fi
        CIRCUIT_BREAKING_ARGS=""
        if [[ $CIRCUIT_BREAKING -eq 1 ]]; then
            CIRCUIT_BREAKING_ARGS="$CIRCUIT_BREAKING_ARGS --max-tcp-connections 100"
            CIRCUIT_BREAKING_ARGS="$CIRCUIT_BREAKING_ARGS --max-http2-pending-requests 100"
            CIRCUIT_BREAKING_ARGS="$CIRCUIT_BREAKING_ARGS --consecutive-5xx-errors 3"
            CIRCUIT_BREAKING_ARGS="$CIRCUIT_BREAKING_ARGS --outlier-check-interval-seconds 1"
            CIRCUIT_BREAKING_ARGS="$CIRCUIT_BREAKING_ARGS --base-ejection-time-seconds 10"

            POLICY_ARGS="$POLICY_ARGS --enable-circuit-breaking"
        fi
        if [[ $JWT_POLICY -eq 1 ]]; then
            POLICY_ARGS="$POLICY_ARGS --enable-jwt-policy"
        fi
        if [[ $MUTUAL_TLS -eq 1 ]]; then
            POLICY_ARGS="$POLICY_ARGS --enable-mtls"

            RemoteExec $1 "sudo mkdir -p /var/lib/cluster_manager/worker-mtls"
            RemoteExec $1 "mkdir -p certs"
            rsync $DIR/anakonda_policies/mtls_certificates/worker_inbound/* $1:~/certs
            RemoteExec $1 "sudo mv ~/certs/* /var/lib/cluster_manager/worker-mtls"
            # TODO: restrict certificate permissions to be readable only be user 'anakonda'

            # Pods get IP address from the range Calico allocated
            NODE_CIDR=$(RemoteExec $1 "kubectl get node \$(hostname) -o jsonpath='{.metadata.annotations.projectcalico\.org/IPv4IPIPTunnelAddr}'")
            NODE_CIDR="${NODE_CIDR}/24"

            RemoteExec $1 "tmux new -s iptables_manager -d"
            RemoteExec $1 "cd ~/anakonda/anakonda_iptables_manager && ~/.cargo/bin/cargo build --release"
            RemoteExec $1 "tmux send-keys -t iptables_manager 'cd ~/anakonda; RUST_LOG=info sudo ./target/release/anakonda_iptables_manager \$(hostname) $NODE_CIDR' ENTER"
        fi
        RATE_LIMITING_ADDR=""
        if [[ $RATE_LIMITING -eq 1 ]]; then
            POLICY_ARGS="$POLICY_ARGS --enable-rate-limiting"

            if [[ "$WHO_STARTS_DANDELION" == "knative_anakonda" ]]; then
                # Redis will be running in the cluster and reachable through localhost:30379 on each node
                RATE_LIMITING_ADDR="--rate-limiting-redis-addr localhost"
            else
                echo "Should not have started Dandelion deployment function without enabling service mesh."
                exit 1
            fi
        fi
        if [[ $RETRY_POLICY -eq 1 ]]; then
            POLICY_ARGS="$POLICY_ARGS --enable-retry-policy"
        fi
        if [[ $TELEMETRY -eq 1 ]]; then
            POLICY_ARGS="$POLICY_ARGS --enable-zipkin-telemetry"
        fi

        # Run the service mesh
        RemoteExec $1 "tmux send-keys -t dandelion 'cd ~/anakonda; sudo -u $ANAKONDA_USER ./target/release/dandelion_server \
        --nghttp2-codec-bin-local-path $NGHTTP2_CODEC_PATH \
        --authorization-policy-bin-local-path $AUTHORIZATION_POLICY_PATH \
        $CIRCUIT_BREAKING_ARGS \
        --jwt-policy-bin-local-path $JWT_POLICY_PATH \
        --jwt-policy-pem-file-local-path $JWT_POLICY_PEM_PATH \
        $RATE_LIMITING_ADDR \
        --rate-limiting-redis-port 30379 \
        --rate-limiting-policy-bin-local-path $RATE_LIMITING_PATH \
        --max-retry-times 3 \
        --per-retry-timeout-milliseconds 250 \
        --telemetry-policy-bin-local-path $TELEMETRY_PATH \
        --zipkin-port 30400 \
        --total-cores $SERVICE_MESH_CORES \
        $POLICY_ARGS \
        ' ENTER"
    else
        echo -e "${color_red}WARNING:${color_white} Dandelion has not been cloned. Please rerun ${color_cyan}remote_install.sh${color_white} with the correct ${color_cyan}\$DANDELION_DIR${color_white} setting.${color_reset}"
    fi
}

function SetupAnakondaOnKnativeWorkerNode() {
    function internal_setup() {
        CloneDandelion $1

        RemoteExec $1 "ps aux | grep anakonda_iptables_manager | grep -v grep | tr -s ' ' | cut -d' ' -f2 | xargs sudo kill -9"
        RemoteExec $1 "sudo pkill -9 -f anakonda_iptables_manager || true"
        RemoteExec $1 "sudo iptables-legacy -F" # cleaning leftover rules
        RemoteExec $1 "tmux kill-session -t iptables_manager"

        RemoteExec $1 "sudo pkill -9 -f dandelion_server || true"
        RemoteExec $1 "tmux kill-session -t dandelion"

        RemoteExec $1 "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y"

        rsync $SERVICE_MESH_EXECUTABLE $1:~/nghttp2_codec3
        rsync $DIR_WITH_POLICIES/* $1:~/policies

        StartDandelion $1 "knative_anakonda"
    }

    for NODE in "$@"
    do
        internal_setup $NODE &
    done

    wait
}

function ReportExpiredCertificate() {
    CERT_FILE=$DIR/anakonda_policies/mtls_certificates/activator_inbound/server.crt.pem

    if [ ! -f "$CERT_FILE" ]; then
        echo "Certificates not found -- run $DIR/generate_certificates.sh"
        exit 1
    fi

    if openssl x509 -checkend 0 -noout -in "$CERT_FILE" > /dev/null 2>&1; then
        echo "Certificate HAS NOT yet expired"
    else
        echo "Certificate has EXPIRED -- run $DIR/generate_certificates.sh --force"
        exit 1
    fi
}

function DeployK8sPodsForAnakondaPolicies() {
    CP_NODE=$1

    # Removing old ones
    RemoteExec $CP_NODE "kubectl delete -f ~/rate-limiting-redis.yaml"
    RemoteExec $CP_NODE "kubectl delete -f ~/telemetry_server.yaml"
    echo "Removed rate limiting and telemetry deployments (if existing)"

    if [[ $RATE_LIMITING -eq 1 ]]; then
        rsync $DIR/anakonda_policies/rate_limiting_redis_server.yaml $CP_NODE:~/rate-limiting-redis.yaml

        RemoteExec $CP_NODE "kubectl apply -f ~/rate-limiting-redis.yaml"
        RemoteExec $CP_NODE "kubectl wait --for=condition=available deployment/anakonda-rate-limiting-redis -n anakonda --timeout=120s"

        echo "Applied rate limiting deployment"
    fi

    if [[ $TELEMETRY -eq 1 ]]; then
        rsync $DIR/anakonda_policies/telemetry_server.yaml $CP_NODE:~/telemetry_server.yaml

        RemoteExec $CP_NODE "kubectl apply -f ~/telemetry_server.yaml"
        RemoteExec $CP_NODE "kubectl wait --for=condition=available deployment/zipkin -n anakonda --timeout=120s"
        RemoteExec $CP_NODE "kubectl wait --for=condition=available deployment/elasticsearch -n anakonda --timeout=120s"

        echo "Applied telemetry deployment"
    fi

    echo "------------------------"
}

function ConfigureKnativeForAnakonda() {
    CP_NODE=$1

    rsync $DIR/anakonda_policies/knative_activator_permission.yaml $CP_NODE:~/knative_activator_permission.yaml
    RemoteExec $CP_NODE "kubectl apply -f ~/knative_activator_permission.yaml"
    RemoteExec $CP_NODE "kubectl patch serviceaccount default -n default \
      -p '{\"automountServiceAccountToken\": false}'"
    echo "Applied permissions to Knative Activator"

    RemoteExec $CP_NODE "kubectl delete -f ~/knative_tls_passthrough_gateway.yaml"
    echo "Deleted Knative/Istio TLS passthrough gateway"
    RemoteExec $CP_NODE "kubectl delete secret anakonda-certs -n anakonda"
    echo "Deleted old anakonda-cert secret"

    if [[ $MUTUAL_TLS -eq 1 ]]; then
        rsync $DIR/anakonda_policies/mtls_certificates/activator_inbound/* $CP_NODE:~/
        rsync $DIR/anakonda_policies/mtls_certificates/activator_outbound/* $CP_NODE:~/

        # For TLS passthrough from the ingress gateway
        rsync $DIR/anakonda_policies/knative_tls_passthrough_gateway.yaml $CP_NODE:~/
        RemoteExec $CP_NODE "kubectl apply -f ~/knative_tls_passthrough_gateway.yaml"

        # First 4 files are for Activator <-> connection
        # Last 2 files are for socket on which Activator listens for TLS traffic from the ingress gateway
        RemoteExec $CP_NODE "kubectl create secret generic anakonda-certs -n anakonda \
        --from-file=tls.crt=mtls.crt.pem \
        --from-file=tls.key=mtls.key.pem \
        --from-file=ca.crt=ca.crt.pem \
        --from-file=spiffe=expected_data_plane_spiffe_id.txt \
        --from-file=server.crt=server.crt.pem \
        --from-file=server.key=server.key.pem"
        echo "Created new anakonda-cert secret"

        # USE_ANAKONDA_TLS is Activator <-> Anakonda runtime traffic
        # SERVE_TLS is Gateway <-> Activator traffic
        echo "Settings env vars for deployment/activator..."
        RemoteExec $CP_NODE "kubectl set env deployment/activator -n knative-serving \
                             USE_ANAKONDA_TLS=True \
                             SERVE_TLS=True"

        # USE_ANAKONDA_TLS will affect virtual services for each function to route traffic to port 443
        # of the per-function Kubernetes service, which will forward traffic from 443 to 8112, which is
        # the port on which the Activator listens for TLS traffic
        echo "Settings env vars for deployment/controller..."
        RemoteExec $CP_NODE "kubectl set env deployment/controller -n knative-serving \
                             USE_ANAKONDA_TLS=True"
    else
        echo "Settings env vars for deployment/activator..."
        RemoteExec $CP_NODE "kubectl set env deployment/activator -n knative-serving \
                             USE_ANAKONDA_TLS=False \
                             SERVE_TLS=False"

        echo "Settings env vars for deployment/controller..."
        RemoteExec $CP_NODE "kubectl set env deployment/controller -n knative-serving \
                             USE_ANAKONDA_TLS=False"
    fi

    RemoteExec $CP_NODE "kubectl set image deployment/activator -n knative-serving \
      activator=docker.io/cvetkovic/activator_anakonda_mtls@sha256:f0fe8ce813b3ecf44256aab67cc600700abc9959503ea70c5e6c9103ac6d7369"
    RemoteExec $CP_NODE "kubectl set image deployment/controller -n knative-serving \
      controller=docker.io/cvetkovic/controller_anakonda_mtls@sha256:6d0e3b7a292dcd4062672ab6d9a4e734076804730f1824de6165de8dfade84d4"
    RemoteExec $CP_NODE "kubectl patch configmap config-deployment -n knative-serving \
      --type=merge \
      -p '{\"data\":{\"queue-sidecar-image\":\"docker.io/cvetkovic/queue_anakonda_mtls@sha256:3b7c23643c40581935a8d20283fe076d8cd49e5ad41eedeb64e673b325e2e0db\"}}'"
    echo "Changed image for Activator, Controller, and Queue-Proxy images"

    RemoteExec $CP_NODE "kubectl rollout restart deployment/activator -n knative-serving"
    RemoteExec $CP_NODE "kubectl rollout restart deployment/controller -n knative-serving"
    echo "Restarted Activator and Controller deployments"

    echo "------------------------"
}