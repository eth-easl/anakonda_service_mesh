#!/bin/bash

# Creates combined.pem, which the loader uses as RootCAPath, and copies it to the loader node.
# Usage: ./create_combined_pem.sh [user@node0.cloudlab.us]

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd)"
CERTS="$DIR/anakonda_policies/mtls_certificates"

if [ ! -f "$CERTS/activator_inbound/server.crt.pem" ]; then
    echo "Certificates not found. Run $DIR/generate_certificates.sh first."
    exit 1
fi

# Only certificates belong here - the loader does not need the private key
cat "$CERTS"/activator_inbound/*.crt.pem > "$CERTS/combined.pem"
echo "Created $CERTS/combined.pem"

if [ $# -ge 1 ]; then
    scp "$CERTS/combined.pem" "$1:~/invitro-loader/combined.pem"
    echo "Copied combined.pem to $1:~/invitro-loader/combined.pem"
fi
