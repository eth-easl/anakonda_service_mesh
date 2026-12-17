#!/bin/bash

# Generates all certificates, keys, and SPIFFE IDs needed for the mutual TLS policy.
# Usage: ./generate_certificates.sh [--force]

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd)"
OUT="$DIR/anakonda_policies/mtls_certificates"

CA_DAYS=3650
CERT_DAYS=365
# Has to match the host in anakonda_policies/knative_tls_passthrough_gateway.yaml
INGRESS_DOMAIN="*.10.200.3.4.sslip.io"
DATA_PLANE_SPIFFE_ID="spiffe://cluster-manager.local/role/data-plane"
WORKER_SPIFFE_ID="spiffe://cluster-manager.local/role/worker-node"

if [[ "${1:-}" != "--force" ]] && compgen -G "$OUT/*/*.pem" > /dev/null; then
    echo "Certificates already exist in $OUT. Use --force to replace them."
    exit 1
fi

# The CA key is only needed for signing, so it is deleted on exit
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$OUT"/{activator_inbound,activator_outbound,worker_inbound}

function GenerateKey() {
    openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -pkeyopt ec_param_enc:named_curve -out "$1"
}

# Arguments: key, subject, extensions, days, output certificate, signing options
function GenerateCertificate() {
    local key=$1 subject=$2 extensions=$3 days=$4 crt=$5
    shift 5

    printf "[req]\ndistinguished_name = dn\n[dn]\n" > "$TMP/req.cnf"
    printf "%b\n" "$extensions" > "$TMP/ext.cnf"
    openssl req -new -config "$TMP/req.cnf" -key "$key" -subj "$subject" -out "$TMP/req.csr"
    openssl x509 -req -sha256 -in "$TMP/req.csr" -days "$days" -set_serial "0x$(openssl rand -hex 16)" \
        -extfile "$TMP/ext.cnf" -out "$crt" "$@"
}

LEAF="basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature"

# CA that signs the certificates for Activator <-> Anakonda traffic
GenerateKey "$TMP/ca.key.pem"
GenerateCertificate "$TMP/ca.key.pem" "/O=cluster-manager/CN=cluster-manager startup root CA" \
    "basicConstraints=critical,CA:TRUE,pathlen:1\nkeyUsage=critical,digitalSignature,keyCertSign,cRLSign\nsubjectKeyIdentifier=hash" \
    $CA_DAYS "$TMP/ca.crt.pem" -signkey "$TMP/ca.key.pem"
CA_ARGS=(-CA "$TMP/ca.crt.pem" -CAkey "$TMP/ca.key.pem")

# Activator -> Anakonda (client side)
GenerateKey "$OUT/activator_outbound/mtls.key.pem"
GenerateCertificate "$OUT/activator_outbound/mtls.key.pem" "/O=cluster-manager/CN=${DATA_PLANE_SPIFFE_ID//\//\\/}" \
    "$LEAF\nextendedKeyUsage=clientAuth\nauthorityKeyIdentifier=keyid\nsubjectAltName=URI:$DATA_PLANE_SPIFFE_ID" \
    $CERT_DAYS "$OUT/activator_outbound/mtls.crt.pem" "${CA_ARGS[@]}"
cp "$TMP/ca.crt.pem" "$OUT/activator_outbound/ca.crt.pem"
printf "%s" "$WORKER_SPIFFE_ID" > "$OUT/activator_outbound/expected_data_plane_spiffe_id.txt"

# Activator -> Anakonda (server side)
GenerateKey "$OUT/worker_inbound/worker.key.pem"
GenerateCertificate "$OUT/worker_inbound/worker.key.pem" "/O=cluster-manager/CN=${WORKER_SPIFFE_ID//\//\\/}" \
    "$LEAF\nextendedKeyUsage=serverAuth\nauthorityKeyIdentifier=keyid\nsubjectAltName=DNS:worker.cluster-manager.local,URI:$WORKER_SPIFFE_ID" \
    $CERT_DAYS "$OUT/worker_inbound/worker.crt.pem" "${CA_ARGS[@]}"
cp "$TMP/ca.crt.pem" "$OUT/worker_inbound/ca.crt.pem"
printf "%s" "$DATA_PLANE_SPIFFE_ID" > "$OUT/worker_inbound/expected_data_plane_spiffe_id.txt"

# Loader -> Activator through the ingress gateway (self-signed)
GenerateKey "$OUT/activator_inbound/server.key.pem"
GenerateCertificate "$OUT/activator_inbound/server.key.pem" "/O=ETH Zurich/OU=D-INFK - EASL Group" \
    "$LEAF\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:localhost,DNS:$INGRESS_DOMAIN" \
    $CERT_DAYS "$OUT/activator_inbound/server.crt.pem" -signkey "$OUT/activator_inbound/server.key.pem"

# rsync keeps these permissions, and user 'anakonda' on the worker nodes has to be able to read the files
chmod 644 "$OUT"/*/*.pem "$OUT"/*/*.txt

echo "Generated certificates in $OUT"
