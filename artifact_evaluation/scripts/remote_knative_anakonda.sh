#!/bin/bash

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd)"

source $DIR/common.sh
source $DIR/setup.cfg

if [[ $SERVICE_MESH_ENABLE -ne 1 ]]; then
    echo "Service mesh deployment not enabled."
    exit 1
fi

ReportExpiredCertificate

if [ ! -d "$DANDELION_DIR" ]; then
    echo "DANDELION_DIR ($DANDELION_DIR) does not exist -- clone Anakonda there or update setup.cfg"
    exit 1
fi

CP_NODE=$1

RemoteExec $CP_NODE "kubectl delete namespace anakonda"
RemoteExec $CP_NODE "kubectl create namespace anakonda"

DeployK8sPodsForAnakondaPolicies $CP_NODE
ConfigureKnativeForAnakonda $CP_NODE

# Starting control plane(s)
for (( c=1; c<=$CONTROL_PLANE_REPLICAS; c++ ))
do
    shift
done

# Skip the monitoring node
shift

# Install Anakonda
SetupAnakondaOnKnativeWorkerNode ${@}
